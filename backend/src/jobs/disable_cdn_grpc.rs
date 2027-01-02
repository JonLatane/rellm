//! Tells clients to call the server directly again rather than through its CDN.

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::{marshaling::*, models, protos, rpcs, schema};

pub fn run(conn: &mut PgPooledConnection) {
    log::info!("Loading Server Configuration...");
    let mut server_configuration_model: models::ServerConfiguration =
        rpcs::get_server_configuration_model(conn)
            .or_else(|_| {
                log::warn!("Failed to load server configuration, regenerating...");
                rpcs::create_default_server_configuration(conn)
            })
            .expect("Failed to load or regenerate server configuration");
    let server_configuration: protos::ServerConfiguration = server_configuration_model.to_proto();

    let external_cdn_config = server_configuration.external_cdn_config;
    let cdn_grpc = match external_cdn_config {
        None => {
            log::info!("No External CDN configuration found.");
            return;
        }
        Some(ref external_cdn_config) => {
            log::info!(
                "Using external CDN configuration: {:?}",
                external_cdn_config
            );
            external_cdn_config.cdn_grpc
        }
    };

    if !cdn_grpc {
        log::info!("gRPC CDN support is already disabled.");
        return;
    }

    let mut external_cdn_config = external_cdn_config.unwrap();
    external_cdn_config.cdn_grpc = false;
    server_configuration_model.external_cdn_config = serde_json::to_value(external_cdn_config).ok();

    diesel::update(schema::server_configurations::table.find(server_configuration_model.id))
        .set(&server_configuration_model)
        .execute(conn)
        .expect("Failed to update server configuration. Bootloops likely.");

    log::info!("Done Disabling gRPC CDN support.");
}
