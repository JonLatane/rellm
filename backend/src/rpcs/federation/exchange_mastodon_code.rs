use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::protos::*;
use crate::rpcs::get_server_configuration_model;

/// What `ExchangeMastodonCode` needs from the database: read before the instance is called, so that call holds no
/// connection. Carries the app's secret -- never log it.
pub struct MastodonApp {
    pub domain: String,
    pub app_id: String,
    pub app_secret: String,
}

/// The app this server's admin registered on `instance_host`. Only an instance the admin listed is ever called: this RPC
/// needs no account, so the host must not be the caller's to choose.
pub fn registered_mastodon_app(
    instance_host: &str,
    conn: &mut PgPooledConnection,
) -> Result<MastodonApp, Status> {
    let federation_info: FederationInfo =
        serde_json::from_value(get_server_configuration_model(conn)?.federation_info)
            .map_err(|_| Status::new(Code::Internal, "data_error"))?;
    let server = federation_info
        .mastodon_servers
        .into_iter()
        .find(|server| server.domain == instance_host && !server.app_id.trim().is_empty())
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "mastodon_server_not_configured"))?;
    if server.app_secret.trim().is_empty() {
        return Err(Status::new(Code::FailedPrecondition, "mastodon_app_secret_missing"));
    }
    Ok(MastodonApp {
        domain: server.domain,
        app_id: server.app_id.trim().to_string(),
        app_secret: server.app_secret.trim().to_string(),
    })
}
