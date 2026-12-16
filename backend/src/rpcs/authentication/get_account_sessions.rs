use std::collections::HashMap;
use std::time::SystemTime;

use diesel::dsl::max;
use diesel::*;
use prost_wkt_types::Timestamp;
use tonic::{Code, Status};

use super::get_current_user_refresh_tokens::{session_metadata, SessionRow, SESSION_COLUMNS};
use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validations::*;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;
use crate::schema::users;

const DEFAULT_LIMIT: u32 = 100;
const MAX_LIMIT: u32 = 500;

/// Every account on the server that has (unexpired) sessions, with them, the most recently active account first: the `/sessions`
/// page's Admin tab. Read-only, and `ADMIN` only. An account's `last_active_at` is the latest of its sessions'; each account's
/// sessions are most recently active first, with `is_this_device` marking the caller's own session (`current_refresh_token_id`).
/// At most `limit` accounts (default 100, never more than 500): `has_more` says some were left out.
pub fn get_account_sessions(
    request: GetAccountSessionsRequest,
    user: &models::User,
    current_refresh_token_id: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<GetAccountSessionsResponse, Status> {
    validate_permission(&Some(user), Permission::Admin)?;
    let limit = request.limit.unwrap_or(DEFAULT_LIMIT).clamp(1, MAX_LIMIT) as i64;
    let internal = |what: &str, e: diesel::result::Error| {
        log::error!(
            "Failed to load {}: {:?}",
            what,
            crate::logic::log_redaction::safe_error(&e)
        );
        Status::new(Code::Internal, "data_error")
    };
    let live = user_refresh_tokens::expires_at
        .is_null()
        .or(user_refresh_tokens::expires_at.gt(diesel::dsl::now.nullable()));

    // The accounts, by when they were last active (one more than asked for, to know whether there are more).
    let mut ranked: Vec<(i64, Option<SystemTime>)> = user_refresh_tokens::user_refresh_tokens
        .filter(live)
        .group_by(user_refresh_tokens::user_id)
        .select((user_refresh_tokens::user_id, max(user_refresh_tokens::last_active_at)))
        .order((max(user_refresh_tokens::last_active_at).desc(), user_refresh_tokens::user_id.asc()))
        .limit(limit + 1)
        .load(conn)
        .map_err(|e| internal("accounts with sessions", e))?;
    let has_more = ranked.len() as i64 > limit;
    ranked.truncate(limit as usize);
    let user_ids: Vec<i64> = ranked.iter().map(|(id, _)| *id).collect();

    let rows: Vec<(i64, SessionRow)> = user_refresh_tokens::user_refresh_tokens
        .filter(live)
        .filter(user_refresh_tokens::user_id.eq_any(&user_ids))
        .order((
            user_refresh_tokens::last_active_at.desc(),
            user_refresh_tokens::created_at.desc(),
        ))
        .select((user_refresh_tokens::user_id, SESSION_COLUMNS))
        .load(conn)
        .map_err(|e| internal("sessions", e))?;
    let mut listed: Vec<(i64, RefreshTokenMetadata)> = rows
        .into_iter()
        .map(|(owner, row)| (owner, session_metadata(row, current_refresh_token_id)))
        .collect();
    super::session_push::attach_push_registrations(&mut listed.iter_mut().map(|(_, session)| session).collect::<Vec<_>>(), conn)?;
    let mut sessions: HashMap<i64, Vec<RefreshTokenMetadata>> = HashMap::new();
    for (owner, session) in listed {
        sessions.entry(owner).or_default().push(session);
    }

    let authors: HashMap<i64, models::Author> = users::table
        .select(models::AUTHOR_COLUMNS)
        .filter(users::id.eq_any(&user_ids))
        .load::<models::Author>(conn)
        .map_err(|e| internal("accounts", e))?
        .into_iter()
        .map(|author| (author.id, author))
        .collect();
    let avatar_ids: Vec<i64> = authors.values().filter_map(|a| a.avatar_media_id).collect();
    let lookup = models::get_all_media(avatar_ids, conn)
        .unwrap_or_default()
        .to_media_lookup();

    Ok(GetAccountSessionsResponse {
        accounts: ranked
            .into_iter()
            .filter_map(|(id, last_active)| {
                // (An account deleted since the first query has no row: it simply isn't listed.)
                let author = authors.get(&id)?;
                Some(AccountSessions {
                    user: Some(author.to_proto(lookup.as_ref())),
                    last_active_at: last_active.map(Timestamp::from),
                    sessions: sessions.remove(&id).unwrap_or_default(),
                })
            })
            .collect(),
        has_more,
    })
}
