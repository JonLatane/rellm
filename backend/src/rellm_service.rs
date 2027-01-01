use crate::models;
use crate::protos::*;
use rellm_server::Rellm;
use std::sync::Arc;
use tonic::{Code, Request, Response, Status};

use crate::auth;
use crate::db_connection::*;
use crate::rpcs;

use futures::Stream;
use std::{pin::Pin, time::Duration};
use tokio::sync::mpsc;
use tokio_stream::{wrappers::ReceiverStream, StreamExt};

pub struct RellmService {
    pub pool: Arc<PgPool>,
    pub bucket: Arc<s3::Bucket>,
    /// Tells open `StreamInbox` streams what changed; one per server process (see `logic::inbox_dispatcher`).
    pub inbox: Arc<crate::logic::inbox_dispatcher::InboxDispatcher>,
}

impl Clone for RellmService {
    fn clone(&self) -> Self {
        RellmService {
            pool: self.pool.clone(),
            bucket: self.bucket.clone(),
            inbox: self.inbox.clone(),
        }
    }
}

type ReplyStreamResult<T> = Result<Response<T>, Status>;
type ReplyStream = Pin<Box<dyn Stream<Item = Result<Post, Status>> + Send>>;

/// `ok` or `error <code>: <message>` -- the only part of an RPC's result that is logged (see the
/// macros below). Error messages here are fixed machine-readable keys (`username_already_exists`...).
fn rpc_outcome<T>(result: &Result<T, Status>) -> String {
    match result {
        Ok(_) => "ok".to_string(),
        // Messages are meant to be fixed machine-readable keys (`username_already_exists`), but some
        // carry interpolated text; only identifier-like ones are logged.
        Err(status) => {
            let message = status.message();
            let message = if crate::logic::log_redaction::is_identifier_like(message) {
                message
            } else {
                "<redacted>"
            };
            format!("error {:?}: {}", status.code(), message)
        }
    }
}

/// The macro for `Login`/`CreateAccount`/`AccessToken` -- the RPCs that need no authentication -- which first gives a request that
/// names no device one described from the request's `User-Agent` -- and `Origin`, when that isn't this server's own frontend (`logic::device_names`):
/// what the Elm SPA's sign-ins are named by.
/// `$fill` is that module's function for the request's type.
macro_rules! auth_rpc_naming_device {
    ($self: expr, $rpc:expr, $fill:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        log::info!(
            "Auth RPC called: {} (request/result hidden)",
            stringify!($rpc)
        );
        let user_agent = crate::logic::device_names::user_agent(&$request);
        let via_host = crate::logic::device_names::request_via_host(&$request, &mut conn);
        let mut inner = $request.into_inner();
        $fill(&mut inner, user_agent.as_deref(), via_host.as_deref());
        $rpc(inner, &mut conn).map(Response::new)
    }};
}

/// Like `authenticated_rpc!`, but also resolves the session making the call -- the refresh token its
/// access token was minted from -- and hands `$rpc` its id (as `Some`, always: the user and the session
/// come from one lookup, see `auth::get_auth_user_and_session`, so there is no request that has a user but
/// "no session" and so skips what depends on one) after the user: for RPCs that act on "this session" or
/// "every session but this one", or that trust a contact method only if it predates the session.
macro_rules! session_rpc {
    ($self: expr, $rpc:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let (user, session) = auth::get_auth_user_and_session(&$request, &mut conn)?.ok_or(Status::new(
            Code::Unauthenticated,
            "authentication_required",
        ))?;
        let inner = $request.into_inner();
        let result = $rpc(inner, &user, Some(session), &mut conn);
        log::info!(
            "Authenticated RPC: {} user_id={} {}",
            stringify!($rpc),
            user.id,
            rpc_outcome(&result)
        );
        result.map(Response::new)
    }};
}

/// Like `unauthenticated_rpc!`, but also resolves whether the request addressed a Rellm Subdomain
/// (`jon.bullcity.social`, via the `RequestHost` extension `servers::tonic::RequestHostLayer` adds) and hands
/// `$rpc` that `Option<SubdomainContext>` -- see `rpcs::subdomain_rpcs`.
macro_rules! subdomain_rpc {
    ($self: expr, $rpc:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let user: Option<models::User> = auth::get_auth_user(&$request, &mut conn)?;
        let host = $request
            .extensions()
            .get::<crate::logic::subdomains::RequestHost>()
            .map(|h| h.0.clone());
        let scope = crate::logic::subdomains::resolve_subdomain(host.as_deref(), &mut conn)?;
        let inner = $request.into_inner();
        let request_log = format!("{:?}", &inner);
        let result = $rpc(inner, &user.as_ref(), &scope, &mut conn);
        let truncated_result = format!("{:?}", &result)
            .chars()
            .take(1000)
            .collect::<String>();
        log::info!(
            "Unauthenticated RPC: {}\tSubdomain: {:?}\tRequest: {:?}\tResult: {:?}",
            stringify!($rpc),
            scope.as_ref().map(|s| s.settings.subdomain.clone()),
            request_log,
            truncated_result
        );
        result.map(Response::new)
    }};
}

macro_rules! authenticated_rpc {
    ($self: expr, $rpc:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let user = auth::get_auth_user(&$request, &mut conn)?.ok_or(Status::new(
            Code::Unauthenticated,
            "authentication_required",
        ))?;
        let inner = $request.into_inner();
        let result = $rpc(inner, &user, &mut conn);
        // Never log the request or result themselves: they carry user content and PII (names,
        // emails, post/message text, ...). RPC name, user id and outcome are enough.
        log::info!(
            "Authenticated RPC: {} user_id={} {}",
            stringify!($rpc),
            user.id,
            rpc_outcome(&result)
        );
        result.map(Response::new)
    }};
}

/// Like `authenticated_rpc!`, but for RPCs that also need object storage access (e.g. to clean up
/// objects backing deleted Media) and are therefore `async fn`s themselves.
macro_rules! authenticated_bucket_rpc {
    ($self: expr, $rpc:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let user = auth::get_auth_user(&$request, &mut conn)?.ok_or(Status::new(
            Code::Unauthenticated,
            "authentication_required",
        ))?;
        let inner = $request.into_inner();
        let result = $rpc(inner, &user, &mut conn, &$self.bucket).await;
        // Never log the request or result themselves: they carry user content and PII (names,
        // emails, post/message text, ...). RPC name, user id and outcome are enough.
        log::info!(
            "Authenticated RPC: {} user_id={} {}",
            stringify!($rpc),
            user.id,
            rpc_outcome(&result)
        );
        result.map(Response::new)
    }};
}

macro_rules! unauthenticated_rpc {
    ($self: expr, $rpc:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let user: Option<models::User> = auth::get_auth_user(&$request, &mut conn)?;
        let inner = $request.into_inner();
        let result = $rpc(inner, &user.as_ref(), &mut conn);
        log::info!(
            "Unauthenticated RPC: {} user_id={:?} {}",
            stringify!($rpc),
            user.as_ref().map(|u| u.id),
            rpc_outcome(&result)
        );
        result.map(Response::new)
    }};
}

/// For `LockClusterResources`/`FreeClusterResources` -- cluster-internal, server-to-server calls
/// with no per-user auth at all. Authorization is instead the `cluster-shared-secret` gRPC
/// metadata header, checked against the conductor's own stored
/// `ClusterResources.cluster_shared_secret` inside `$rpc` itself (see
/// `lock_cluster_resources::validate_conductor`).
macro_rules! cluster_rpc {
    ($self: expr, $rpc:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let shared_secret = $request
            .metadata()
            .get("cluster-shared-secret")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("")
            .to_string();
        let inner = $request.into_inner();
        log::info!("Cluster RPC called: {} (request/secret hidden)", stringify!($rpc));
        let result = $rpc(inner, &shared_secret, &mut conn);
        result.map(Response::new)
    }};
}

/// For `FreeClusterResources` only -- like `cluster_rpc!`, but also resolves the normal
/// per-user auth (an `Authorization` header, same as `unauthenticated_rpc!`) alongside the
/// `cluster-shared-secret` one, since `rpcs::free_cluster_resources` accepts either (see that
/// function's own doc): an authenticated admin with `EDIT_CLUSTER_SETTINGS` calling from the
/// `ClusterTab` UI, or a cluster-internal caller presenting the shared secret. A bad/expired
/// bearer token still fails outright here (via `?`), same as every other RPC that reads one --
/// only its *absence* falls through to the shared-secret path.
macro_rules! cluster_rpc_or_authenticated {
    ($self: expr, $rpc:expr, $request:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let user: Option<models::User> = auth::get_auth_user(&$request, &mut conn)?;
        let shared_secret = $request
            .metadata()
            .get("cluster-shared-secret")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("")
            .to_string();
        let inner = $request.into_inner();
        log::info!(
            "Cluster RPC called: {} (request/secret hidden, authenticated: {})",
            stringify!($rpc),
            user.is_some()
        );
        let result = $rpc(inner, &user.as_ref(), &shared_secret, &mut conn);
        result.map(Response::new)
    }};
}

/// For the RPCs that take federated post or media IDs: also hands `$rpc` the hosts this server is known by (`logic::stars::own_hosts`), so
/// that an ID naming one of its own is recognized. `$user` turns the optional caller into what `$rpc` takes, or fails.
macro_rules! federated_id_rpc {
    ($self: expr, $rpc:expr, $request:expr, $user:expr) => {{
        let mut conn = get_connection(&$self.pool)?;
        let caller: Option<models::User> = auth::get_auth_user(&$request, &mut conn)?;
        let user = $user(&caller)?;
        let request_host =
            $request.extensions().get::<crate::logic::subdomains::RequestHost>().map(|h| h.0.clone());
        let own_hosts = crate::logic::stars::own_hosts(request_host.as_deref(), &mut conn);
        let result = $rpc($request.into_inner(), &user, &own_hosts, &mut conn);
        log::info!(
            "Federated ID RPC: {} user_id={:?} {}",
            stringify!($rpc),
            caller.as_ref().map(|u| u.id),
            rpc_outcome(&result)
        );
        result.map(Response::new)
    }};
}

fn required_user(caller: &Option<models::User>) -> Result<&models::User, Status> {
    caller.as_ref().ok_or(Status::new(Code::Unauthenticated, "authentication_required"))
}

fn optional_user(caller: &Option<models::User>) -> Result<Option<&models::User>, Status> {
    Ok(caller.as_ref())
}

#[tonic::async_trait]
impl Rellm for RellmService {
    async fn get_service_version(
        &self,
        _request: Request<()>,
    ) -> Result<Response<GetServiceVersionResponse>, Status> {
        rpcs::get_service_version().map(Response::new)
    }

    async fn get_server_configuration(
        &self,
        request: Request<()>,
    ) -> Result<Response<ServerConfiguration>, Status> {
        subdomain_rpc!(self, rpcs::get_server_configuration_for, request)
    }

    async fn configure_server(
        &self,
        request: Request<ServerConfiguration>,
    ) -> Result<Response<ServerConfiguration>, Status> {
        authenticated_rpc!(self, rpcs::configure_server, request)
    }

    async fn get_server_failures(
        &self,
        request: Request<GetServerFailuresRequest>,
    ) -> Result<Response<GetServerFailuresResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_server_failures, request)
    }

    async fn get_contact_integrations_status(
        &self,
        request: Request<()>,
    ) -> Result<Response<ContactIntegrationsStatus>, Status> {
        authenticated_rpc!(self, rpcs::get_contact_integrations_status, request)
    }

    async fn get_custom_css(
        &self,
        request: Request<()>,
    ) -> Result<Response<CustomCssConfiguration>, Status> {
        subdomain_rpc!(self, rpcs::get_custom_css_for, request)
    }

    async fn configure_custom_css(
        &self,
        request: Request<CustomCssConfiguration>,
    ) -> Result<Response<CustomCssConfiguration>, Status> {
        authenticated_rpc!(self, rpcs::configure_custom_css, request)
    }

    async fn delete_link_preview_images(&self, request: Request<()>) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_link_preview_images, request)
    }

    async fn delete_unowned_media(&self, request: Request<()>) -> Result<Response<()>, Status> {
        authenticated_bucket_rpc!(self, rpcs::delete_unowned_media, request)
    }

    async fn reset_data(&self, request: Request<()>) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::reset_data, request)
    }

    async fn lock_cluster_resources(
        &self,
        request: Request<LockClusterResourcesRequest>,
    ) -> Result<Response<LockClusterResourcesResponse>, Status> {
        cluster_rpc!(self, rpcs::lock_cluster_resources, request)
    }

    async fn free_cluster_resources(
        &self,
        request: Request<FreeClusterResourcesRequest>,
    ) -> Result<Response<()>, Status> {
        cluster_rpc_or_authenticated!(self, rpcs::free_cluster_resources, request)
    }

    async fn create_account(
        &self,
        request: Request<CreateAccountRequest>,
    ) -> Result<Response<RefreshTokenResponse>, Status> {
        auth_rpc_naming_device!(
            self,
            rpcs::create_account,
            crate::logic::device_names::default_create_account_device_name,
            request
        )
    }

    async fn login(
        &self,
        request: Request<LoginRequest>,
    ) -> Result<Response<RefreshTokenResponse>, Status> {
        auth_rpc_naming_device!(
            self,
            rpcs::login,
            crate::logic::device_names::default_login_device_name,
            request
        )
    }

    async fn redeem_sign_in_code(
        &self,
        request: Request<RedeemSignInCodeRequest>,
    ) -> Result<Response<RefreshTokenResponse>, Status> {
        auth_rpc_naming_device!(
            self,
            rpcs::redeem_sign_in_code,
            crate::logic::device_names::default_redeem_device_name,
            request
        )
    }

    async fn access_token(
        &self,
        request: Request<AccessTokenRequest>,
    ) -> Result<Response<AccessTokenResponse>, Status> {
        auth_rpc_naming_device!(
            self,
            rpcs::access_token,
            crate::logic::device_names::default_access_token_device_name,
            request
        )
    }

    async fn reset_password(
        &self,
        request: Request<ResetPasswordRequest>,
    ) -> Result<Response<()>, Status> {
        session_rpc!(self, rpcs::reset_password_keeping_session, request)
    }

    async fn get_current_user_refresh_tokens(
        &self,
        request: Request<()>,
    ) -> Result<Response<UserRefreshTokensResponse>, Status> {
        session_rpc!(self, rpcs::get_current_user_refresh_tokens, request)
    }

    async fn delete_refresh_tokens(
        &self,
        request: Request<DeleteRefreshTokensRequest>,
    ) -> Result<Response<()>, Status> {
        session_rpc!(self, rpcs::delete_refresh_tokens, request)
    }

    async fn get_account_sessions(
        &self,
        request: Request<GetAccountSessionsRequest>,
    ) -> Result<Response<GetAccountSessionsResponse>, Status> {
        session_rpc!(self, rpcs::get_account_sessions, request)
    }

    async fn update_refresh_token(
        &self,
        request: Request<UpdateRefreshTokenRequest>,
    ) -> Result<Response<RefreshTokenMetadata>, Status> {
        session_rpc!(self, rpcs::update_refresh_token, request)
    }

    async fn get_current_user(&self, request: Request<()>) -> Result<Response<User>, Status> {
        authenticated_rpc!(self, rpcs::get_current_user, request)
    }

    async fn accept_policies(
        &self,
        request: Request<AcceptPoliciesRequest>,
    ) -> Result<Response<User>, Status> {
        authenticated_rpc!(self, rpcs::accept_policies, request)
    }

    async fn update_user(&self, request: Request<User>) -> Result<Response<User>, Status> {
        session_rpc!(self, rpcs::update_user_for_session, request)
    }

    async fn save_subdomain_settings(
        &self,
        request: Request<SaveSubdomainSettingsRequest>,
    ) -> Result<Response<UserSubdomain>, Status> {
        // Not `authenticated_rpc!`: re-saving a pending custom domain looks for its DNS challenge, which can take seconds,
        // and the pool has only a few connections -- so the claim is read on one connection that goes back to the pool,
        // the lookup is awaited holding none, and the save runs on a fresh one (re-authenticating, so a session that ended
        // meanwhile saves nothing).
        let pending = {
            let mut conn = get_connection(&self.pool)?;
            let user = auth::get_auth_user(&request, &mut conn)?
                .ok_or(Status::new(Code::Unauthenticated, "authentication_required"))?;
            rpcs::pending_frontend_host_claim(request.get_ref(), &user, &mut conn)?
        };
        let proven_token = match pending {
            Some(claim) => crate::logic::domain_verification::prove(&claim.host, &claim.verification_token)
                .await?
                .then_some(claim.verification_token),
            None => None,
        };
        let mut conn = get_connection(&self.pool)?;
        let user = auth::get_auth_user(&request, &mut conn)?
            .ok_or(Status::new(Code::Unauthenticated, "authentication_required"))?;
        let result = rpcs::save_subdomain_settings_proven(request.into_inner(), &user, proven_token, &mut conn);
        log::info!("Authenticated RPC: save_subdomain_settings user_id={} {}", user.id, rpc_outcome(&result));
        result.map(Response::new)
    }

    async fn set_user_subdomain(
        &self,
        request: Request<SetUserSubdomainRequest>,
    ) -> Result<Response<UserSubdomain>, Status> {
        authenticated_rpc!(self, rpcs::set_user_subdomain, request)
    }

    async fn start_contact_method_verification(
        &self,
        request: Request<ContactMethod>,
    ) -> Result<Response<ContactMethod>, Status> {
        authenticated_rpc!(self, rpcs::start_contact_method_verification, request)
    }

    async fn verify_contact_method(
        &self,
        request: Request<VerifyContactMethodRequest>,
    ) -> Result<Response<ContactMethod>, Status> {
        authenticated_rpc!(self, rpcs::verify_contact_method, request)
    }

    async fn delete_user(&self, request: Request<User>) -> Result<Response<()>, Status> {
        authenticated_bucket_rpc!(self, rpcs::delete_user, request)
    }
    async fn get_users(
        &self,
        request: Request<GetUsersRequest>,
    ) -> Result<Response<GetUsersResponse>, Status> {
        unauthenticated_rpc!(self, rpcs::get_users, request)
    }

    async fn send_message(
        &self,
        request: Request<SendMessageRequest>,
    ) -> Result<Response<Message>, Status> {
        // Not `unauthenticated_rpc!` -- `rpcs::send_message` takes an extra `pool` (beyond
        // `unauthenticated_rpc!`'s usual `request`/`user`/`conn`) to spawn
        // `web_push::notify_message_recipients` with its own connection; see that fn's own doc
        // comment on why it can't just reuse this method's `conn`.
        let mut conn = get_connection(&self.pool)?;
        let user: Option<models::User> = auth::get_auth_user(&request, &mut conn)?;
        let inner = request.into_inner();
        let result = rpcs::send_message(inner, &user.as_ref(), &mut conn, self.pool.clone());
        result.map(Response::new)
    }
    async fn get_messages(
        &self,
        request: Request<GetMessagesRequest>,
    ) -> Result<Response<GetMessagesResponse>, Status> {
        unauthenticated_rpc!(self, rpcs::get_messages, request)
    }
    async fn mark_messages_read(
        &self,
        request: Request<MarkMessagesReadRequest>,
    ) -> Result<Response<MarkMessagesReadResponse>, Status> {
        authenticated_rpc!(self, rpcs::mark_messages_read, request)
    }

    async fn get_inbox(&self, request: Request<GetInboxRequest>) -> Result<Response<Inbox>, Status> {
        authenticated_rpc!(self, rpcs::get_inbox, request)
    }

    type StreamInboxStream = rpcs::InboxStream;
    async fn stream_inbox(
        &self,
        request: Request<StreamInboxRequest>,
    ) -> Result<Response<Self::StreamInboxStream>, Status> {
        // Not `authenticated_rpc!`: the stream outlives the call, so it authenticates once itself and holds no connection
        // (see `rpcs::stream_inbox`). Like every RPC wrapper, logs only that it happened.
        log::info!("Authenticated RPC: stream_inbox (stream opened)");
        rpcs::stream_inbox(request, self.pool.clone(), self.inbox.clone()).await
    }

    async fn register_push_subscription(
        &self,
        request: Request<RegisterPushSubscriptionRequest>,
    ) -> Result<Response<PushSubscription>, Status> {
        session_rpc!(self, rpcs::register_push_subscription, request)
    }
    async fn unregister_push_subscription(
        &self,
        request: Request<UnregisterPushSubscriptionRequest>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::unregister_push_subscription, request)
    }
    async fn register_apns_device(&self, request: Request<RegisterApnsDeviceRequest>) -> Result<Response<()>, Status> {
        session_rpc!(self, rpcs::register_apns_device, request)
    }
    async fn unregister_apns_device(&self, request: Request<UnregisterApnsDeviceRequest>) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::unregister_apns_device, request)
    }
    async fn register_fcm_device(&self, request: Request<RegisterFcmDeviceRequest>) -> Result<Response<()>, Status> {
        session_rpc!(self, rpcs::register_fcm_device, request)
    }
    async fn unregister_fcm_device(&self, request: Request<UnregisterFcmDeviceRequest>) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::unregister_fcm_device, request)
    }
    async fn get_push_subscription_status(
        &self,
        request: Request<GetPushSubscriptionStatusRequest>,
    ) -> Result<Response<GetPushSubscriptionStatusResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_push_subscription_status, request)
    }

    async fn create_follow(&self, request: Request<Follow>) -> Result<Response<Follow>, Status> {
        authenticated_rpc!(self, rpcs::create_follow, request)
    }
    async fn update_follow(&self, request: Request<Follow>) -> Result<Response<Follow>, Status> {
        authenticated_rpc!(self, rpcs::update_follow, request)
    }
    async fn delete_follow(&self, request: Request<Follow>) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_follow, request)
    }

    async fn get_media(
        &self,
        request: Request<GetMediaRequest>,
    ) -> Result<Response<GetMediaResponse>, Status> {
        unauthenticated_rpc!(self, rpcs::get_media, request)
    }

    async fn delete_media(&self, request: Request<Media>) -> Result<Response<()>, Status> {
        authenticated_bucket_rpc!(self, rpcs::delete_media, request)
    }

    async fn update_media(&self, request: Request<Media>) -> Result<Response<Media>, Status> {
        authenticated_bucket_rpc!(self, rpcs::update_media, request)
    }

    async fn delete_media_sizes(
        &self,
        request: Request<Media>,
    ) -> Result<Response<Media>, Status> {
        authenticated_bucket_rpc!(self, rpcs::delete_media_sizes, request)
    }

    async fn star_media(&self, request: Request<MediaStarRequest>) -> Result<Response<MediaStars>, Status> {
        federated_id_rpc!(self, rpcs::star_media, request, required_user)
    }

    async fn unstar_media(&self, request: Request<MediaStarRequest>) -> Result<Response<MediaStars>, Status> {
        federated_id_rpc!(self, rpcs::unstar_media, request, required_user)
    }

    async fn save_media(&self, request: Request<MediaStarRequest>) -> Result<Response<MediaStars>, Status> {
        federated_id_rpc!(self, rpcs::save_media, request, required_user)
    }

    async fn unsave_media(&self, request: Request<MediaStarRequest>) -> Result<Response<MediaStars>, Status> {
        federated_id_rpc!(self, rpcs::unsave_media, request, required_user)
    }

    async fn get_media_stars(
        &self,
        request: Request<GetMediaStarsRequest>,
    ) -> Result<Response<GetMediaStarsResponse>, Status> {
        federated_id_rpc!(self, rpcs::get_media_stars, request, optional_user)
    }

    async fn get_starred_media(
        &self,
        request: Request<GetStarredMediaRequest>,
    ) -> Result<Response<GetStarredMediaResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_starred_media, request)
    }

    async fn get_saved_media(
        &self,
        request: Request<GetSavedMediaRequest>,
    ) -> Result<Response<GetSavedMediaResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_saved_media, request)
    }

    async fn get_groups(
        &self,
        request: Request<GetGroupsRequest>,
    ) -> Result<Response<GetGroupsResponse>, Status> {
        unauthenticated_rpc!(self, rpcs::get_groups, request)
    }

    async fn create_group(&self, request: Request<Group>) -> Result<Response<Group>, Status> {
        authenticated_rpc!(self, rpcs::create_group, request)
    }

    async fn update_group(&self, request: Request<Group>) -> Result<Response<Group>, Status> {
        authenticated_rpc!(self, rpcs::update_group, request)
    }
    async fn delete_group(&self, request: Request<Group>) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_group, request)
    }

    async fn create_membership(
        &self,
        request: Request<Membership>,
    ) -> Result<Response<Membership>, Status> {
        authenticated_rpc!(self, rpcs::create_membership, request)
    }
    async fn update_membership(
        &self,
        request: Request<Membership>,
    ) -> Result<Response<Membership>, Status> {
        authenticated_rpc!(self, rpcs::update_membership, request)
    }
    async fn delete_membership(
        &self,
        request: Request<Membership>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_membership, request)
    }
    async fn get_members(
        &self,
        request: Request<GetMembersRequest>,
    ) -> Result<Response<GetMembersResponse>, Status> {
        unauthenticated_rpc!(self, rpcs::get_members, request)
    }

    async fn create_post(&self, request: Request<Post>) -> Result<Response<Post>, Status> {
        authenticated_rpc!(self, rpcs::create_post, request)
    }
    async fn update_post(&self, request: Request<Post>) -> Result<Response<Post>, Status> {
        authenticated_rpc!(self, rpcs::update_post, request)
    }
    async fn delete_post(&self, request: Request<Post>) -> Result<Response<Post>, Status> {
        authenticated_rpc!(self, rpcs::delete_post, request)
    }
    async fn set_post_tags(
        &self,
        request: Request<SetPostTagsRequest>,
    ) -> Result<Response<Post>, Status> {
        authenticated_rpc!(self, rpcs::set_post_tags, request)
    }
    async fn get_tags(
        &self,
        request: Request<GetTagsRequest>,
    ) -> Result<Response<GetTagsResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_tags, request)
    }
    async fn update_tag(&self, request: Request<Tag>) -> Result<Response<Tag>, Status> {
        authenticated_rpc!(self, rpcs::update_tag, request)
    }

    async fn sync_post(&self, request: Request<SyncPostRequest>) -> Result<Response<Post>, Status> {
        authenticated_rpc!(self, rpcs::sync_post, request)
    }
    async fn delete_post_sync_destination(
        &self,
        request: Request<DeletePostSyncDestinationRequest>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_post_sync_destination, request)
    }

    async fn star_post(&self, request: Request<Post>) -> Result<Response<Post>, Status> {
        unauthenticated_rpc!(self, rpcs::star_post, request)
    }

    async fn unstar_post(&self, request: Request<Post>) -> Result<Response<Post>, Status> {
        unauthenticated_rpc!(self, rpcs::unstar_post, request)
    }

    async fn save_post(&self, request: Request<Post>) -> Result<Response<Post>, Status> {
        authenticated_rpc!(self, rpcs::save_post, request)
    }

    async fn unsave_post(&self, request: Request<Post>) -> Result<Response<Post>, Status> {
        authenticated_rpc!(self, rpcs::unsave_post, request)
    }

    async fn star_federated_post(
        &self,
        request: Request<FederatedPostRequest>,
    ) -> Result<Response<FederatedPostStars>, Status> {
        federated_id_rpc!(self, rpcs::star_federated_post, request, required_user)
    }

    async fn unstar_federated_post(
        &self,
        request: Request<FederatedPostRequest>,
    ) -> Result<Response<FederatedPostStars>, Status> {
        federated_id_rpc!(self, rpcs::unstar_federated_post, request, required_user)
    }

    async fn save_federated_post(
        &self,
        request: Request<FederatedPostRequest>,
    ) -> Result<Response<FederatedPostStars>, Status> {
        federated_id_rpc!(self, rpcs::save_federated_post, request, required_user)
    }

    async fn unsave_federated_post(
        &self,
        request: Request<FederatedPostRequest>,
    ) -> Result<Response<FederatedPostStars>, Status> {
        federated_id_rpc!(self, rpcs::unsave_federated_post, request, required_user)
    }

    async fn get_federated_stars(
        &self,
        request: Request<GetFederatedStarsRequest>,
    ) -> Result<Response<GetFederatedStarsResponse>, Status> {
        federated_id_rpc!(self, rpcs::get_federated_stars, request, optional_user)
    }

    async fn get_starred_posts(
        &self,
        request: Request<GetStarredPostsRequest>,
    ) -> Result<Response<GetStarredPostsResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_starred_posts, request)
    }

    async fn get_saved_posts(
        &self,
        request: Request<GetSavedPostsRequest>,
    ) -> Result<Response<GetSavedPostsResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_saved_posts, request)
    }

    async fn create_group_post(
        &self,
        request: Request<GroupPost>,
    ) -> Result<Response<GroupPost>, Status> {
        authenticated_rpc!(self, rpcs::create_group_post, request)
    }
    async fn update_group_post(
        &self,
        request: Request<GroupPost>,
    ) -> Result<Response<GroupPost>, Status> {
        authenticated_rpc!(self, rpcs::update_group_post, request)
    }
    async fn delete_group_post(&self, request: Request<GroupPost>) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_group_post, request)
    }

    async fn get_group_posts(
        &self,
        request: Request<GetGroupPostsRequest>,
    ) -> Result<Response<GetGroupPostsResponse>, Status> {
        unauthenticated_rpc!(self, rpcs::get_group_posts, request)
    }

    async fn get_posts(
        &self,
        request: Request<GetPostsRequest>,
    ) -> Result<Response<GetPostsResponse>, Status> {
        subdomain_rpc!(self, rpcs::get_posts_for, request)
    }

    async fn create_event(&self, request: Request<Event>) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::create_event, request)
    }
    async fn update_event(&self, request: Request<Event>) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::update_event, request)
    }
    async fn delete_event(&self, request: Request<Event>) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::delete_event, request)
    }
    async fn update_event_details(
        &self,
        request: Request<Event>,
    ) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::update_event_details, request)
    }
    async fn create_new_occasions(
        &self,
        request: Request<Event>,
    ) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::create_new_occasions, request)
    }
    async fn update_occasions(
        &self,
        request: Request<Event>,
    ) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::update_occasions, request)
    }
    async fn delete_removed_occasions(
        &self,
        request: Request<Event>,
    ) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::delete_removed_occasions, request)
    }
    async fn delete_occasion(
        &self,
        request: Request<Occasion>,
    ) -> Result<Response<Event>, Status> {
        authenticated_rpc!(self, rpcs::delete_occasion, request)
    }
    async fn get_events(
        &self,
        request: Request<GetEventsRequest>,
    ) -> Result<Response<GetEventsResponse>, Status> {
        subdomain_rpc!(self, rpcs::get_events_for, request)
    }

    async fn get_sync_sources(
        &self,
        request: Request<User>,
    ) -> Result<Response<GetSyncSourcesResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_sync_sources, request)
    }
    async fn create_sync_source(
        &self,
        request: Request<SyncSource>,
    ) -> Result<Response<SyncSource>, Status> {
        authenticated_rpc!(self, rpcs::create_sync_source, request)
    }
    async fn update_sync_source(
        &self,
        request: Request<SyncSource>,
    ) -> Result<Response<SyncSource>, Status> {
        authenticated_rpc!(self, rpcs::update_sync_source, request)
    }
    async fn delete_sync_source(
        &self,
        request: Request<DeleteSyncSourceRequest>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_sync_source, request)
    }

    async fn get_sync_destinations(
        &self,
        request: Request<User>,
    ) -> Result<Response<GetSyncDestinationsResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_sync_destinations, request)
    }
    async fn create_sync_destination(
        &self,
        request: Request<SyncDestination>,
    ) -> Result<Response<SyncDestination>, Status> {
        authenticated_rpc!(self, rpcs::create_sync_destination, request)
    }
    async fn update_sync_destination(
        &self,
        request: Request<SyncDestination>,
    ) -> Result<Response<SyncDestination>, Status> {
        authenticated_rpc!(self, rpcs::update_sync_destination, request)
    }
    async fn delete_sync_destination(
        &self,
        request: Request<DeleteSyncDestinationRequest>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_sync_destination, request)
    }
    async fn sync_occasion(
        &self,
        request: Request<SyncOccasionRequest>,
    ) -> Result<Response<Occasion>, Status> {
        authenticated_rpc!(self, rpcs::sync_occasion, request)
    }
    async fn delete_occasion_sync_destination(
        &self,
        request: Request<DeleteOccasionSyncDestinationRequest>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_occasion_sync_destination, request)
    }

    async fn get_ai_providers(
        &self,
        request: Request<User>,
    ) -> Result<Response<GetAiProvidersResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_ai_providers, request)
    }
    async fn create_ai_provider(
        &self,
        request: Request<AiProvider>,
    ) -> Result<Response<AiProvider>, Status> {
        authenticated_rpc!(self, rpcs::create_ai_provider, request)
    }
    async fn update_ai_provider(
        &self,
        request: Request<AiProvider>,
    ) -> Result<Response<AiProvider>, Status> {
        authenticated_rpc!(self, rpcs::update_ai_provider, request)
    }
    async fn delete_ai_provider(
        &self,
        request: Request<DeleteAiProviderRequest>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::delete_ai_provider, request)
    }
    async fn grant_ai_provider(
        &self,
        request: Request<GrantAiProviderRequest>,
    ) -> Result<Response<AiProviderGrant>, Status> {
        authenticated_rpc!(self, rpcs::grant_ai_provider, request)
    }
    async fn revoke_ai_provider(
        &self,
        request: Request<RevokeAiProviderRequest>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::revoke_ai_provider, request)
    }
    async fn generate_media(
        &self,
        request: Request<GenerateMediaRequest>,
    ) -> Result<Response<Media>, Status> {
        authenticated_bucket_rpc!(self, rpcs::generate_media, request)
    }

    async fn get_market_products(
        &self,
        request: Request<GetMarketProductsRequest>,
    ) -> Result<Response<GetMarketProductsResponse>, Status> {
        unauthenticated_rpc!(self, rpcs::get_market_products, request)
    }
    async fn create_market_product(
        &self,
        request: Request<MarketProduct>,
    ) -> Result<Response<MarketProduct>, Status> {
        authenticated_rpc!(self, rpcs::create_market_product, request)
    }
    async fn update_market_product(
        &self,
        request: Request<MarketProduct>,
    ) -> Result<Response<MarketProduct>, Status> {
        authenticated_rpc!(self, rpcs::update_market_product, request)
    }
    async fn get_market_subscriptions(
        &self,
        request: Request<GetMarketSubscriptionsRequest>,
    ) -> Result<Response<GetMarketSubscriptionsResponse>, Status> {
        authenticated_rpc!(self, rpcs::get_market_subscriptions, request)
    }
    async fn cancel_market_subscription(
        &self,
        request: Request<MarketSubscription>,
    ) -> Result<Response<MarketSubscription>, Status> {
        authenticated_rpc!(self, rpcs::cancel_market_subscription, request)
    }
    async fn update_market_subscription(
        &self,
        request: Request<MarketSubscription>,
    ) -> Result<Response<MarketSubscription>, Status> {
        // Not `authenticated_rpc!` -- needs `self.pool` too, to spawn the fulfillment-chat push
        // notifications with their own connection (see `update_market_subscription_and_notify`).
        let mut conn = get_connection(&self.pool)?;
        let user = auth::get_auth_user(&request, &mut conn)?.ok_or(Status::new(
            Code::Unauthenticated,
            "authentication_required",
        ))?;
        rpcs::update_market_subscription_and_notify(request.into_inner(), &user, &mut conn, self.pool.clone())
            .map(Response::new)
    }

    async fn mark_fulfillment_notes_read(
        &self,
        request: Request<MarkFulfillmentNotesReadRequest>,
    ) -> Result<Response<MarketSubscription>, Status> {
        authenticated_rpc!(self, rpcs::mark_fulfillment_notes_read, request)
    }
    async fn make_market_purchase(
        &self,
        request: Request<MakeMarketPurchaseRequest>,
    ) -> Result<Response<MakeMarketPurchaseResponse>, Status> {
        authenticated_rpc!(self, rpcs::make_market_purchase, request)
    }
    async fn redeem_apple_transaction(
        &self,
        request: Request<RedeemAppleTransactionRequest>,
    ) -> Result<Response<MarketSubscription>, Status> {
        authenticated_rpc!(self, rpcs::redeem_apple_transaction, request)
    }

    async fn sync_apple_price(
        &self,
        request: Request<SyncApplePriceRequest>,
    ) -> Result<Response<SyncApplePriceResponse>, Status> {
        // Not `authenticated_rpc!`: the calls to Apple take seconds, and the pool has only a few connections -- so what the
        // call needs is read on one connection that goes back to the pool, and Apple is called holding none.
        let (user, planned) = {
            let mut conn = get_connection(&self.pool)?;
            let user = auth::get_auth_user(&request, &mut conn)?
                .ok_or(Status::new(Code::Unauthenticated, "authentication_required"))?;
            let planned = rpcs::plan_apple_price(request.get_ref(), &user, &mut conn);
            (user, planned)
        };
        // A refused request (not an admin, no key saved, ...) is logged like any other RPC's outcome.
        let result = match planned {
            Ok(plan) => crate::failures::spawn_blocking(move || rpcs::run_price_plan(&plan))
                .await
                .unwrap_or_else(|_| Err(Status::new(Code::Internal, "app_store_price_failed"))),
            Err(status) => Err(status),
        };
        log::info!("Authenticated RPC: sync_apple_price user_id={} {}", user.id, rpc_outcome(&result));
        result.map(Response::new)
    }

    async fn set_up_app_store(
        &self,
        request: Request<SetUpAppStoreRequest>,
    ) -> Result<Response<SetUpAppStoreResponse>, Status> {
        // Three parts, like `sync_apple_price`'s two: read (one connection), call Apple (none), save (another).
        let request_host = request.extensions().get::<crate::logic::subdomains::RequestHost>().map(|h| h.0.clone());
        let (user, planned) = {
            let mut conn = get_connection(&self.pool)?;
            let user = auth::get_auth_user(&request, &mut conn)?
                .ok_or(Status::new(Code::Unauthenticated, "authentication_required"))?;
            let planned = rpcs::plan_app_store_setup(request.get_ref(), request_host.as_deref(), &user, &mut conn);
            (user, planned)
        };
        let applied = match planned {
            Ok(plan) => crate::failures::spawn_blocking(move || rpcs::run_app_store_plan(&plan))
                .await
                .unwrap_or_else(|_| Err(Status::new(Code::Internal, "app_store_setup_failed"))),
            Err(status) => Err(status),
        };
        let result = applied.and_then(|response| rpcs::finish_app_store_setup(response, &user, &mut get_connection(&self.pool)?));
        log::info!("Authenticated RPC: set_up_app_store user_id={} {}", user.id, rpc_outcome(&result));
        result.map(Response::new)
    }

    async fn create_apple_product(
        &self,
        request: Request<CreateAppleProductRequest>,
    ) -> Result<Response<CreateAppleProductResponse>, Status> {
        let request_host = request.extensions().get::<crate::logic::subdomains::RequestHost>().map(|h| h.0.clone());
        let (user, planned) = {
            let mut conn = get_connection(&self.pool)?;
            let user = auth::get_auth_user(&request, &mut conn)?
                .ok_or(Status::new(Code::Unauthenticated, "authentication_required"))?;
            let planned = rpcs::plan_apple_product(request.get_ref(), request_host.as_deref(), &user, &mut conn);
            (user, planned)
        };
        let applied = match planned {
            Ok(plan) => crate::failures::spawn_blocking(move || rpcs::run_apple_product_plan(&plan).map(|created| (plan, created)))
                .await
                .unwrap_or_else(|_| Err(Status::new(Code::Internal, "app_store_product_failed"))),
            Err(status) => Err(status),
        };
        let result = applied.and_then(|(plan, created)| rpcs::finish_apple_product(&plan, created, &mut get_connection(&self.pool)?));
        log::info!("Authenticated RPC: create_apple_product user_id={} {}", user.id, rpc_outcome(&result));
        result.map(Response::new)
    }

    async fn get_apple_product_statuses(
        &self,
        request: Request<GetAppleProductStatusesRequest>,
    ) -> Result<Response<GetAppleProductStatusesResponse>, Status> {
        // Like `sync_apple_price`: Apple is called holding no connection.
        let (user, planned) = {
            let mut conn = get_connection(&self.pool)?;
            let user = auth::get_auth_user(&request, &mut conn)?
                .ok_or(Status::new(Code::Unauthenticated, "authentication_required"))?;
            let planned = rpcs::plan_apple_statuses(&user, &mut conn);
            (user, planned)
        };
        let result = match planned {
            Ok(plan) => crate::failures::spawn_blocking(move || rpcs::run_apple_status_plan(&plan))
                .await
                .unwrap_or_else(|_| Err(Status::new(Code::Internal, "app_store_status_failed"))),
            Err(status) => Err(status),
        };
        log::info!("Authenticated RPC: get_apple_product_statuses user_id={} {}", user.id, rpc_outcome(&result));
        result.map(Response::new)
    }

    async fn upsert_rsvp(
        &self,
        request: Request<Rsvp>,
    ) -> Result<Response<Rsvp>, Status> {
        unauthenticated_rpc!(self, rpcs::upsert_rsvp, request)
    }
    async fn delete_rsvp(
        &self,
        request: Request<Rsvp>,
    ) -> Result<Response<()>, Status> {
        unauthenticated_rpc!(self, rpcs::delete_rsvp, request)
    }
    async fn get_rsvps(
        &self,
        request: Request<GetRsvpsRequest>,
    ) -> Result<Response<Rsvps>, Status> {
        unauthenticated_rpc!(self, rpcs::get_rsvps, request)
    }

    async fn federate_profile(
        &self,
        request: Request<FederatedAccount>,
    ) -> Result<Response<FederatedAccount>, Status> {
        authenticated_rpc!(self, rpcs::federate_profile, request)
    }
    async fn defederate_profile(
        &self,
        request: Request<FederatedAccount>,
    ) -> Result<Response<()>, Status> {
        authenticated_rpc!(self, rpcs::defederate_profile, request)
    }

    async fn exchange_mastodon_code(
        &self,
        request: Request<ExchangeMastodonCodeRequest>,
    ) -> Result<Response<ExchangeMastodonCodeResponse>, Status> {
        // Not `unauthenticated_rpc!`: that logs the request, which here is a sign-in's code and verifier, and would hold a
        // connection while the instance answers.
        let request = request.into_inner();
        let app = {
            let mut conn = get_connection(&self.pool)?;
            rpcs::registered_mastodon_app(&request.instance_host, &mut conn)
        };
        let result = match app {
            Ok(app) => crate::logic::mastodon_oauth::exchange_code(app, request).await,
            Err(status) => Err(status),
        };
        log::info!("Unauthenticated RPC: exchange_mastodon_code {}", rpc_outcome(&result));
        result.map(Response::new)
    }

    type StreamRepliesStream = ReplyStream;
    async fn stream_replies(
        &self,
        _req: Request<Post>,
    ) -> ReplyStreamResult<Self::StreamRepliesStream> {
        println!("Rellm::stream_replies");
        // (The client's address is deliberately not logged: it is PII.)

        // creating infinite stream with requested message
        let repeat = std::iter::repeat(Post {
            content: Some("Hello World!".to_string()),
            ..Default::default()
        });
        let mut stream = Box::pin(tokio_stream::iter(repeat).throttle(Duration::from_millis(200)));

        // spawn and channel are required if you want handle "disconnect" functionality
        // the `out_stream` will not be polled after client disconnect
        let (tx, rx) = mpsc::channel(128);
        crate::failures::spawn(async move {
            while let Some(item) = stream.next().await {
                match tx.send(Result::<_, Status>::Ok(item)).await {
                    Ok(_) => {
                        // item (server response) was queued to be send to client
                    }
                    Err(_item) => {
                        // output_stream was build from rx and both are dropped
                        break;
                    }
                }
            }
            println!("\tclient disconnected");
        });

        let output_stream = ReceiverStream::new(rx);
        Ok(Response::new(
            Box::pin(output_stream) as Self::StreamRepliesStream
        ))
    }
}

fn get_connection(pool: &PgPool) -> Result<PgPooledConnection, Status> {
    match pool.get() {
        Err(_) => Err(Status::new(Code::DataLoss, "database_connection_failure")),
        Ok(conn) => Ok(conn),
    }
}
