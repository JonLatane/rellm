use std::time::SystemTime;

use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::app_store_connect::{self, AppStoreConnectApi, ConnectCredentials, HttpApi};
use crate::logic::app_store_setup;
use crate::models;
use crate::protos::*;
use crate::rpcs::{configure_server, get_server_configuration, get_server_configuration_proto, validate_permission};

/// Everything `SetUpAppStore` needs from the database, so Apple is called without holding a pooled connection.
#[derive(Debug, Clone)]
pub struct AppStorePlan {
    pub credentials: ConnectCredentials,
    /// Blank: only list the apps.
    pub bundle_id: String,
    /// Where this server takes App Store Server Notifications (blank only when it has no public address, and so can only list).
    pub notification_url: String,
    pub replace_notification_url: bool,
}

/// *Authenticated*, requires `Permission::Admin`: checks the request and reads what the calls to Apple need. `request_host` is
/// the host the request was addressed to, for a server with no hosts configured.
pub fn plan_app_store_setup(
    request: &SetUpAppStoreRequest,
    request_host: Option<&str>,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<AppStorePlan, Status> {
    validate_permission(&Some(current_user), Permission::Admin)?;
    let credentials = app_store_connect::server_connect_credentials(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_connect_not_configured"))?;
    let cdn = get_server_configuration_proto(conn)?.external_cdn_config;
    let bundle_id = request.bundle_id.trim().to_string();
    let notification_url = app_store_setup::notification_url(cdn.as_ref(), request_host).unwrap_or_default();
    if !bundle_id.is_empty() && notification_url.is_empty() {
        return Err(Status::new(Code::FailedPrecondition, "app_store_needs_public_host"));
    }
    Ok(AppStorePlan { credentials, bundle_id, notification_url, replace_notification_url: request.replace_notification_url })
}

/// Calls Apple through `api` (no database).
pub fn apply_app_store_plan(plan: &AppStorePlan, api: &dyn AppStoreConnectApi) -> Result<SetUpAppStoreResponse, Status> {
    let apps = if plan.bundle_id.is_empty() {
        app_store_setup::list_apps(api)?
    } else {
        app_store_setup::point_notifications_here(api, &plan.bundle_id, &plan.notification_url, plan.replace_notification_url)?
    };
    Ok(SetUpAppStoreResponse { apps, notification_url: plan.notification_url.clone(), configured_bundle_id: plan.bundle_id.clone() })
}

/// `apply_app_store_plan` against Apple's real API (blocking).
pub fn run_app_store_plan(plan: &AppStorePlan) -> Result<SetUpAppStoreResponse, Status> {
    let token = app_store_connect::bearer_token(&plan.credentials, SystemTime::now())?;
    apply_app_store_plan(plan, &HttpApi { token })
}

/// Turns the App Store on for the app that was set up (nothing, when the apps were only listed): the server's current
/// configuration with only `AppleConfig`'s app changed, saved the way an admin's own edit is.
pub fn finish_app_store_setup(
    response: SetUpAppStoreResponse,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<SetUpAppStoreResponse, Status> {
    if response.configured_bundle_id.is_empty() {
        return Ok(response);
    }
    let app_id = response.apps.iter().find(|a| a.bundle_id == response.configured_bundle_id).map(|a| a.app_id.clone()).unwrap_or_default();
    let mut config = get_server_configuration((), &Some(current_user), conn)?;
    let apple = config.market_settings.get_or_insert_default().apple_config.get_or_insert_default();
    apple.apple_enabled = true;
    apple.apple_bundle_id = response.configured_bundle_id.clone();
    apple.apple_app_id = app_id;
    configure_server(config, current_user, conn)?;
    Ok(response)
}
