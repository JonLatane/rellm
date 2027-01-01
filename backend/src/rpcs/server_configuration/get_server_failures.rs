use std::time::SystemTime;

use diesel::*;
use prost_wkt_types::Timestamp;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validations::*;
use crate::schema::server_failures::dsl as server_failures;

const DEFAULT_LIMIT: u32 = 100;
const MAX_LIMIT: u32 = 500;

#[derive(Queryable, Selectable)]
#[diesel(table_name = crate::schema::server_failures)]
struct Row {
    id: i64,
    kind: String,
    source: String,
    component: String,
    location: String,
    message: String,
    server_version: String,
    occurrences: i64,
    first_at: SystemTime,
    last_at: SystemTime,
}

/// The panics and errors `failures` recorded, most recently seen first. `ADMIN` only.
pub fn get_server_failures(
    request: GetServerFailuresRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<GetServerFailuresResponse, Status> {
    validate_permission(&Some(user), Permission::Admin)?;
    let limit = request.limit.unwrap_or(DEFAULT_LIMIT).clamp(1, MAX_LIMIT) as usize;
    let mut rows: Vec<Row> = server_failures::server_failures
        .filter(server_failures::last_at.ge(SystemTime::now() - crate::failures::RETENTION))
        .order((server_failures::last_at.desc(), server_failures::id.desc()))
        .limit(limit as i64 + 1)
        .select(Row::as_select())
        .load(conn)
        .map_err(|e| {
            log::error!("Failed to load server failures: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "data_error")
        })?;
    let has_more = rows.len() > limit;
    rows.truncate(limit);
    Ok(GetServerFailuresResponse {
        failures: rows
            .into_iter()
            .map(|row| ServerFailure {
                id: row.id.to_proto_id(),
                kind: ServerFailureKind::from_str_name(&row.kind).unwrap_or_default().into(),
                source: ServerFailureSource::from_str_name(&row.source).unwrap_or_default().into(),
                component: row.component,
                location: row.location,
                message: row.message,
                server_version: row.server_version,
                occurrences: row.occurrences as u64,
                first_at: Some(Timestamp::from(row.first_at)),
                last_at: Some(Timestamp::from(row.last_at)),
            })
            .collect(),
        has_more,
    })
}
