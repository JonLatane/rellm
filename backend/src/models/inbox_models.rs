//! `inbox_events` (the change log behind `StreamInbox`, written by database triggers -- see migration
//! `2026-12-04-000000_inbox_events`) and `fulfillment_admin_reads` (each host admin's own read marker on a subscription's
//! fulfillment chat).

use std::collections::HashMap;
use std::time::{Duration, SystemTime};

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::schema::{fulfillment_admin_reads, inbox_events};

/// What an `inbox_events` row is about -- its `kind` column (the values the migration's `CHECK` allows).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum InboxKind {
    Message,
    Tag,
    Subscription,
    Fulfillment,
    /// The user's permissions changed (`entity_id` is their own id): not an entity at all, but "send me a fresh snapshot".
    Reset,
}

impl InboxKind {
    pub fn as_str(self) -> &'static str {
        match self {
            InboxKind::Message => "MESSAGE",
            InboxKind::Tag => "TAG",
            InboxKind::Subscription => "SUBSCRIPTION",
            InboxKind::Fulfillment => "FULFILLMENT",
            InboxKind::Reset => "RESET",
        }
    }

    pub fn parse(kind: &str) -> Option<InboxKind> {
        match kind {
            "MESSAGE" => Some(InboxKind::Message),
            "TAG" => Some(InboxKind::Tag),
            "SUBSCRIPTION" => Some(InboxKind::Subscription),
            "FULFILLMENT" => Some(InboxKind::Fulfillment),
            "RESET" => Some(InboxKind::Reset),
            _ => None,
        }
    }
}

#[derive(Debug, Queryable, Identifiable, Clone)]
#[diesel(table_name = inbox_events)]
pub struct InboxEvent {
    pub id: i64,
    pub user_id: i64,
    pub kind: String,
    pub entity_id: i64,
    pub created_at: SystemTime,
}

/// The database's own clock. Everything time-based about the inbox (event `created_at`, stream cursors) is in *database* time, so
/// server processes with skewed clocks agree.
pub fn database_now(conn: &mut PgPooledConnection) -> Result<SystemTime, Status> {
    select(dsl::sql::<sql_types::Timestamp>("(now() AT TIME ZONE 'UTC')")).get_result::<SystemTime>(conn).map_err(|e| {
        log::error!("Failed to read the database clock: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "internal_error")
    })
}

/// Events of `user_ids` created after `since`, oldest first. `since` is a database time (see `database_now`).
pub fn inbox_events_since(
    user_ids: &[i64],
    since: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<Vec<InboxEvent>, Status> {
    inbox_events_since_limited(user_ids, since, i64::MAX, conn)
}

/// Like `inbox_events_since`, but at most `limit` rows (the oldest): a caller that only wants to know "is it more than N" doesn't read
/// an unbounded backlog to find out.
pub fn inbox_events_since_limited(
    user_ids: &[i64],
    since: SystemTime,
    limit: i64,
    conn: &mut PgPooledConnection,
) -> Result<Vec<InboxEvent>, Status> {
    if user_ids.is_empty() {
        return Ok(vec![]);
    }
    inbox_events::table
        .filter(inbox_events::user_id.eq_any(user_ids))
        .filter(inbox_events::created_at.gt(since))
        .order(inbox_events::id.asc())
        .limit(limit)
        .load::<InboxEvent>(conn)
        .map_err(|e| {
            log::error!("Failed to load inbox events: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "internal_error")
        })
}

/// Deletes up to `limit` events older than `max_age` (by database time) and returns how many went. Several server processes
/// pruning at once is fine: each takes different rows (`SKIP LOCKED`).
///
/// The batch is a `MATERIALIZED` CTE, evaluated exactly once. As a plain `id IN (SELECT ... LIMIT n FOR UPDATE SKIP LOCKED)`
/// subquery, Postgres may plan the `IN` as a nested-loop semi join and re-run the subquery for each row of the table,
/// each run locking (and so deleting) up to `limit` more rows -- more than `limit` go, depending on the plan the table's
/// statistics happen to pick.
pub fn prune_inbox_events(max_age: Duration, limit: i64, conn: &mut PgPooledConnection) -> QueryResult<usize> {
    let cutoff = database_now(conn).map_err(|_| result::Error::NotFound)? - max_age;
    sql_query(
        "WITH batch AS MATERIALIZED \
         (SELECT id FROM inbox_events WHERE created_at < $1 ORDER BY id LIMIT $2 FOR UPDATE SKIP LOCKED) \
         DELETE FROM inbox_events USING batch WHERE inbox_events.id = batch.id",
    )
    .bind::<sql_types::Timestamp, _>(cutoff)
    .bind::<sql_types::BigInt, _>(limit)
    .execute(conn)
}

/// `admin_id`'s read markers (`fulfillment_admin_reads`) on `subscription_ids`: subscription id -> when they last read its chat.
pub fn get_fulfillment_admin_reads(
    admin_id: i64,
    subscription_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<HashMap<i64, SystemTime>, Status> {
    if subscription_ids.is_empty() {
        return Ok(HashMap::new());
    }
    fulfillment_admin_reads::table
        .filter(fulfillment_admin_reads::admin_user_id.eq(admin_id))
        .filter(fulfillment_admin_reads::market_subscription_id.eq_any(subscription_ids))
        .select((
            fulfillment_admin_reads::market_subscription_id,
            fulfillment_admin_reads::last_read_at,
        ))
        .load::<(i64, SystemTime)>(conn)
        .map(|rows| rows.into_iter().collect())
        .map_err(|e| {
            log::error!("Failed to load fulfillment admin reads: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "internal_error")
        })
}

/// Stamps `admin_id`'s marker on `subscription_id` with now (creating it the first time).
pub fn mark_fulfillment_admin_read(
    admin_id: i64,
    subscription_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let now = SystemTime::now();
    insert_into(fulfillment_admin_reads::table)
        .values((
            fulfillment_admin_reads::admin_user_id.eq(admin_id),
            fulfillment_admin_reads::market_subscription_id.eq(subscription_id),
            fulfillment_admin_reads::last_read_at.eq(now),
        ))
        .on_conflict((
            fulfillment_admin_reads::admin_user_id,
            fulfillment_admin_reads::market_subscription_id,
        ))
        .do_update()
        .set(fulfillment_admin_reads::last_read_at.eq(now))
        .execute(conn)
        .map(|_| ())
        .map_err(|e| {
            log::error!("Failed to mark fulfillment notes read as admin: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_update_subscription")
        })
}
