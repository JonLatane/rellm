use std::{convert::Infallible, sync::Arc};

use crate::db_connection::PgPool;
use crate::failures::{Scope, Source};
use crate::protos::rellm_server::RellmServer;
use crate::rellm_service::RellmService;

use tonic::{body::Body, server::NamedService, service::Routes, Code};
use tonic_web::GrpcWebLayer;
use tower::{util::BoxCloneSyncService, ServiceBuilder};
use tower_http::{catch_panic::CatchPanicLayer, cors::CorsLayer};

/// Copies each request's host (`:authority` for HTTP/2, `Host` for HTTP/1.1 gRPC-Web) into the request's
/// extensions as a [`RequestHost`], which Tonic hands on to the RPC (`request.extensions()`) -- how
/// `GetPosts`/`GetEvents`/`GetServerConfiguration`/... know whether they were addressed to a Rellm Subdomain
/// (see `logic::subdomains`).
#[derive(Clone, Copy, Default)]
pub struct RequestHostLayer;

impl<S> tower::Layer<S> for RequestHostLayer {
    type Service = RequestHostService<S>;
    fn layer(&self, inner: S) -> Self::Service {
        RequestHostService { inner }
    }
}

#[derive(Clone)]
pub struct RequestHostService<S> {
    inner: S,
}

/// The host a request is addressed to, port included: `:authority` for HTTP/2, `Host` for HTTP/1.1.
pub(super) fn request_host<B>(request: &http::Request<B>) -> Option<String> {
    request.uri().authority().map(|a| a.as_str().to_string()).or_else(|| {
        request
            .headers()
            .get(http::header::HOST)
            .and_then(|h| h.to_str().ok())
            .map(str::to_string)
    })
}

impl<S, B> tower::Service<http::Request<B>> for RequestHostService<S>
where
    S: tower::Service<http::Request<B>>,
{
    type Response = S::Response;
    type Error = S::Error;
    type Future = S::Future;

    fn poll_ready(
        &mut self,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<Result<(), Self::Error>> {
        self.inner.poll_ready(cx)
    }

    fn call(&mut self, mut request: http::Request<B>) -> Self::Future {
        if let Some(host) = request_host(&request) {
            request.extensions_mut().insert(crate::logic::subdomains::RequestHost(host));
        }

        self.inner.call(request)
    }
}

const FILE_DESCRIPTOR_SET: &[u8] = tonic::include_file_descriptor_set!("greeter_descriptor");

/// The gRPC reflection service (`grpcurl ... list`), whose requests are recognized by path like the API's own.
const REFLECTION_SERVICE: &str = "grpc.reflection.v1.ServerReflection";

/// Rellm's gRPC API as a plain HTTP service: native gRPC (HTTP/2, with trailers -- what `grpcurl` speaks), gRPC-Web
/// (HTTP/1.1 or HTTP/2 -- what every Rellm client speaks), its CORS preflights, and reflection. It owns no port:
/// `servers::front` hands it the gRPC requests that arrive on the ports it shares with the website.
pub type GrpcService = BoxCloneSyncService<http::Request<Body>, http::Response<Body>, Infallible>;

pub fn grpc_service(pool: Arc<PgPool>, bucket: Arc<s3::Bucket>) -> GrpcService {
    let inbox = crate::logic::inbox_dispatcher::InboxDispatcher::start(pool.clone());
    let rellm = Arc::new(RellmService { pool, bucket, inbox });
    let reflection_service = tonic_reflection::server::Builder::configure()
        .register_encoded_file_descriptor_set(FILE_DESCRIPTOR_SET)
        .build_v1()
        .unwrap();
    let routes = Routes::new(RellmServer::from_arc(rellm)).add_service(reflection_service).prepare();

    BoxCloneSyncService::new(
        ServiceBuilder::new()
            .layer(RequestHostLayer)
            .layer(CorsLayer::permissive())
            .layer(GrpcWebLayer::new())
            .map_response(|response: http::Response<_>| response.map(Body::new))
            .layer(FailureScopeLayer)
            .layer(CatchPanicLayer::custom(panicked))
            .service(routes),
    )
}

/// Has the failures of an RPC recorded as that RPC's (see `failures`), an otherwise unexplained internal error included.
#[derive(Clone, Copy)]
struct FailureScopeLayer;

impl<S> tower::Layer<S> for FailureScopeLayer {
    type Service = FailureScopeService<S>;
    fn layer(&self, inner: S) -> Self::Service {
        FailureScopeService { inner }
    }
}

#[derive(Clone)]
struct FailureScopeService<S> {
    inner: S,
}

impl<S, B, R> tower::Service<http::Request<B>> for FailureScopeService<S>
where
    S: tower::Service<http::Request<B>, Response = http::Response<R>>,
    S::Future: Send + 'static,
{
    type Response = S::Response;
    type Error = S::Error;
    type Future = futures::future::BoxFuture<'static, Result<Self::Response, Self::Error>>;

    fn poll_ready(&mut self, cx: &mut std::task::Context<'_>) -> std::task::Poll<Result<(), Self::Error>> {
        self.inner.poll_ready(cx)
    }

    fn call(&mut self, request: http::Request<B>) -> Self::Future {
        let rpc = request.uri().path().strip_prefix("/rellm.Rellm/").unwrap_or("Reflection");
        let scope = Scope::new(Source::ServerFailureRpc, rpc);
        // (The call itself too, not only its future: a handler may run in either.)
        let answer = scope.clone().run_sync(|| self.inner.call(request));
        Box::pin(async move {
            let response = scope.clone().run(answer).await?;
            if let Some(status) = tonic::Status::from_header_map(response.headers())
                && matches!(status.code(), Code::Internal | Code::Unknown | Code::DataLoss)
            {
                scope.answered_with_error(&format!("Answered {:?}: {}", status.code(), status.message()));
            }
            Ok(response)
        })
    }
}

/// The answer to a call whose handler panicked. Without one the panic would end its whole connection, with every other
/// call and page sharing it.
fn panicked(_panic: Box<dyn std::any::Any + Send>) -> http::Response<Body> {
    // (The panic hook has recorded it: see `failures`.)
    tonic::Status::internal("internal_error").into_http()
}

/// Whether a request on a shared port is gRPC's rather than the website's.
///
/// Every gRPC call is a `POST` to `/<package.Service>/<Method>`, and a browser precedes a gRPC-Web one with an
/// `OPTIONS` to the same path. Both the path *and* the method have to match, so nothing is taken from the website's
/// namespace: its pages are all `GET`s, and a username or custom tab called `rellm.Rellm` would still work. A gRPC
/// call to a service this server doesn't have (told by its content type) is gRPC's too, so its caller gets gRPC's
/// `Unimplemented` rather than a web page.
pub fn is_grpc<B>(request: &http::Request<B>) -> bool {
    let service = request.uri().path().strip_prefix('/').and_then(|p| p.split_once('/')).map(|(service, _)| service);
    let known = service.is_some_and(|s| {
        s == <RellmServer<RellmService> as NamedService>::NAME || s == REFLECTION_SERVICE
    });
    match *request.method() {
        http::Method::OPTIONS => known,
        http::Method::POST => {
            known
                || request
                    .headers()
                    .get(http::header::CONTENT_TYPE)
                    .is_some_and(|t| t.as_bytes().starts_with(b"application/grpc"))
        }
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn grpc(method: &str, path: &str, content_type: Option<&str>) -> bool {
        let mut request = http::Request::builder().method(method).uri(path);
        if let Some(content_type) = content_type {
            request = request.header("content-type", content_type);
        }
        is_grpc(&request.body(()).unwrap())
    }

    #[tokio::test]
    async fn a_panicking_rpc_is_answered() {
        let service = ServiceBuilder::new()
            .layer(CatchPanicLayer::custom(panicked))
            .service_fn(|_: http::Request<Body>| async {
                if true {
                    panic!("expected by this test");
                }
                Ok::<_, Infallible>(http::Response::new(Body::empty()))
            });
        let response = tower::ServiceExt::oneshot(service, http::Request::new(Body::empty())).await.unwrap();
        assert_eq!(response.headers()["grpc-status"], "13");
    }

    #[test]
    fn grpc_calls_and_their_preflights_are_grpc() {
        assert!(grpc("POST", "/rellm.Rellm/GetPosts", Some("application/grpc")));
        assert!(grpc("POST", "/rellm.Rellm/GetPosts", Some("application/grpc-web+proto")));
        assert!(grpc("POST", "/rellm.Rellm/GetPosts", None), "gRPC answers a malformed call, not the website");
        assert!(grpc("OPTIONS", "/rellm.Rellm/GetPosts", None));
        assert!(grpc("POST", "/grpc.reflection.v1.ServerReflection/ServerReflectionInfo", Some("application/grpc")));
        assert!(grpc("POST", "/some.Other/Method", Some("application/grpc")), "answered Unimplemented");
    }

    #[test]
    fn the_website_keeps_everything_else() {
        assert!(!grpc("GET", "/", None));
        assert!(!grpc("GET", "/rellm.Rellm", None), "a user could be called this");
        assert!(!grpc("GET", "/rellm.Rellm/events", None), "and have sub-pages");
        assert!(!grpc("POST", "/media", Some("image/png")));
        assert!(!grpc("POST", "/webhooks/stripe", Some("application/json")));
        assert!(!grpc("OPTIONS", "/media", None));
        assert!(!grpc("POST", "/rellm.RellmX/GetPosts", Some("application/json")));
    }
}
