//! The whole server in one process, for specs that go through its front doors: [`TestApi`] calls the gRPC API with the generated client,
//! through every layer of `servers::tonic`, and [`TestSite`] asks the website (`servers::rocket`) for pages. Both use one database
//! connection, in a transaction that is never committed, which a spec sets up its data with too (`conn()`; give it back before the
//! next call, as there is no second one).

use std::sync::Arc;
use std::time::Duration;

use diesel::PgConnection;
use diesel::r2d2::{ConnectionManager, Pool, TestCustomizer};
use rocket::local::blocking::{Client, LocalResponse};
use tonic::{Request, Status};

use crate::auth::generate_refresh_and_access_token;
use crate::db_connection::{PgPool, PgPooledConnection};
use crate::models;
use crate::protos::rellm_client::RellmClient;
use crate::servers::{GrpcService, create_website, grpc_service};
use crate::tests::factories::{test_bucket, test_pool};

/// The test database through a single connection, whose transaction is rolled back at the end.
pub fn rolled_back_pool() -> Arc<PgPool> {
    test_pool(); // migrates the database if need be
    let url = std::env::var("TEST_DATABASE_URL").expect("TEST_DATABASE_URL");
    Arc::new(
        Pool::builder()
            .max_size(1)
            .connection_timeout(Duration::from_secs(20))
            .connection_customizer(Box::new(TestCustomizer))
            .build(ConnectionManager::<PgConnection>::new(url))
            .expect("connect to the test database"),
    )
}

pub fn access_token(conn: &mut PgPooledConnection, user: &models::User) -> String {
    generate_refresh_and_access_token(user.id, conn, &None, None).access_token.unwrap().token
}

/// `message` as the holder of `token` sends it.
pub fn with_token<T>(token: &str, message: T) -> Request<T> {
    let mut request = Request::new(message);
    request.metadata_mut().insert("authorization", token.parse().unwrap());
    request
}

/// The `(code, message)` a call was refused with.
pub fn refusal<T: std::fmt::Debug>(result: Result<T, Status>) -> (tonic::Code, String) {
    let status = result.expect_err("expected a refusal");
    (status.code(), status.message().to_string())
}

pub struct TestApi {
    pub pool: Arc<PgPool>,
    pub client: RellmClient<GrpcService>,
}

impl TestApi {
    /// Needs a multi-threaded Tokio runtime, like the server.
    pub fn new() -> TestApi {
        let pool = rolled_back_pool();
        crate::init_crypto();
        // The bucket is set up on a runtime of its own, which can't be waited for from inside this one.
        let bucket = std::thread::spawn(|| Arc::new(test_bucket().bucket.clone())).join().unwrap();
        // (A `https` origin is what lets the client send its requests without a connection to take one from.)
        let client = RellmClient::with_origin(grpc_service(pool.clone(), bucket), "https://rellm.test".parse().unwrap());
        TestApi { pool, client }
    }

    pub fn conn(&self) -> PgPooledConnection {
        self.pool.get().expect("the connection is still in use")
    }
}

pub struct TestSite {
    pub pool: Arc<PgPool>,
    pub client: Client,
}

impl TestSite {
    pub fn new() -> TestSite {
        let pool = rolled_back_pool();
        crate::init_crypto();
        let website = create_website(
            rocket::Config::figment().merge(("log_level", "off")),
            pool.clone(),
            Arc::new(test_bucket().bucket.clone()),
            Arc::new(tempfile::tempdir().unwrap()),
        );
        TestSite { pool, client: Client::untracked(website).expect("the website starts") }
    }

    pub fn conn(&self) -> PgPooledConnection {
        self.pool.get().expect("the connection is still in use")
    }

    /// `path` as a browser on `https://<host>` gets it.
    pub fn get_from(&self, host: &str, path: &str) -> LocalResponse<'_> {
        let mut request = self.client.get(path.to_string());
        request.set_host(rocket::http::uri::Host::parse_owned(host.to_string()).unwrap());
        request.add_header(rocket::http::Header::new("Host", host.to_string()));
        request.dispatch()
    }

    pub fn get(&self, path: &str) -> LocalResponse<'_> {
        self.get_from("site.test", path)
    }

    /// The body of a page that is there.
    pub fn page(&self, path: &str) -> String {
        let response = self.get(path);
        assert_eq!(response.status(), rocket::http::Status::Ok, "{path}");
        response.into_string().expect("a text body")
    }
}
