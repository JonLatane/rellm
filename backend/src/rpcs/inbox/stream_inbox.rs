use std::collections::BTreeSet;
use std::pin::Pin;
use std::sync::Arc;
use std::time::{Duration, SystemTime};

use futures::Stream;
use tokio::sync::mpsc;
use tokio::time::Instant;
use tokio_stream::wrappers::ReceiverStream;
use tonic::{Code, Request, Response, Status};

use crate::auth;
use crate::db_connection::PgPool;
use crate::logic::inbox;
use crate::logic::inbox_dispatcher::{Change, InboxDispatcher, StreamRegistration, OVERLAP, RESUME_WINDOW};
use crate::marshaling::*;
use crate::models;
use crate::protos::*;

pub type InboxStream = Pin<Box<dyn Stream<Item = Result<InboxFrame, Status>> + Send>>;

/// How often an idle stream sends a heartbeat frame -- under the idle timeouts proxies commonly apply to a response that is silent.
const HEARTBEAT_INTERVAL: Duration = Duration::from_secs(25);
/// Frames buffered between the stream's task and the connection: a client that stops reading only ever stalls its own task.
const FRAME_BUFFER: usize = 16;

fn unavailable() -> Status {
    Status::new(Code::Unavailable, "inbox_unavailable")
}

/// `StreamInbox` -- see `inbox.proto` for what the stream carries and `logic::inbox_dispatcher` for how it hears of changes
/// without polling the database itself. *Authenticated.*
///
/// Authenticates the access token when the stream opens, ends it when that token (or the refresh token it came from) would have
/// expired, and checks the session again -- re-reading the user, so a demotion takes effect too -- every time the stream wakes (a
/// change, or the 25 s heartbeat) before anything is delivered. A signed-out session (or a reset password) therefore ends its streams
/// `Unauthenticated` within a heartbeat, which sends the client through `AccessToken` like any other expired token.
pub async fn stream_inbox(
    request: Request<StreamInboxRequest>,
    pool: Arc<PgPool>,
    dispatcher: Arc<InboxDispatcher>,
) -> Result<Response<InboxStream>, Status> {
    let access_token = request
        .metadata()
        .get("authorization")
        .ok_or(Status::new(Code::Unauthenticated, "authentication_required"))?
        .to_str()
        .map_err(|_| Status::new(Code::Unauthenticated, "invalid_auth_token"))?
        .to_owned();
    let resume_from = request
        .into_inner()
        .resume_from
        .filter(|t| t.seconds >= 0)
        .map(|t| t.to_db());

    let auth_pool = pool.clone();
    let token_for_auth = access_token.clone();
    let (user, remaining) = crate::failures::spawn_blocking(move || {
        let mut conn = auth_pool.get().map_err(|_| unavailable())?;
        auth::user_and_session_lifetime(&token_for_auth, &mut conn)
    })
    .await
    .map_err(|_| unavailable())??;

    let registration = dispatcher.register(user.id).ok_or(Status::new(
        Code::ResourceExhausted,
        "too_many_streams",
    ))?;
    let (tx, rx) = mpsc::channel(FRAME_BUFFER);
    crate::failures::spawn(run_stream(
        user,
        access_token,
        registration,
        dispatcher,
        pool,
        resume_from,
        remaining,
        tx,
    ));
    Ok(Response::new(Box::pin(ReceiverStream::new(rx))))
}

/// How a stream begins: a full snapshot, or (a recent enough `resume_from`) just the entities that changed since.
pub enum Start {
    Snapshot(Inbox),
    Replay(BTreeSet<Change>),
}

/// Decides how to begin and returns the database time everything up to which that start delivers (the first frames' `cursor`).
pub fn begin(
    user: &models::User,
    resume_from: Option<SystemTime>,
    conn: &mut crate::db_connection::PgPooledConnection,
) -> Result<(SystemTime, Start), Status> {
    // Read the clock before anything else: a change that commits while the snapshot is built is announced again, harmlessly.
    let now = models::database_now(conn)?;
    let resumable = resume_from.filter(|from| {
        // A cursor from the future is a confused client (or clock): start over rather than trust it.
        *from <= now + Duration::from_secs(5) && now.duration_since(*from).unwrap_or_default() <= RESUME_WINDOW
    });
    match resumable {
        Some(from) => {
            let since = from.checked_sub(OVERLAP).unwrap_or(SystemTime::UNIX_EPOCH);
            // A backlog bigger than a replay is meant for (a long absence, or a user who sent themself thousands of messages) is not
            // replayed -- each change costs several reads -- but answered with a snapshot, which is bounded.
            let rows = models::inbox_events_since_limited(&[user.id], since, MAX_REPLAY_EVENTS + 1, conn)?;
            // More raw rows than a replay holds is a snapshot even if repeats (read marks, edits of one subscription) would fold them
            // into fewer changes: the read stopped at the limit, so the rest were never seen.
            let truncated = rows.len() as i64 > MAX_REPLAY_EVENTS;
            let changes = rows
                .into_iter()
                .filter_map(|event| models::InboxKind::parse(&event.kind).map(|kind| (kind, event.entity_id)))
                .collect::<BTreeSet<Change>>();
            if truncated || wants_snapshot(user, &changes, conn)? {
                return Ok((now, Start::Snapshot(inbox::snapshot(user, conn)?)));
            }
            Ok((now, Start::Replay(changes)))
        }
        None => Ok((now, Start::Snapshot(inbox::snapshot(user, conn)?))),
    }
}

/// The most distinct changes a stream replays or delivers in one batch; more is answered with a fresh snapshot.
pub const MAX_REPLAY_EVENTS: i64 = 200;

/// Whether `changes` are better answered with a fresh snapshot than one event each:
///   - the user's permissions (or a setting the snapshot carries) changed (`Reset`): what they may see is not the old inbox plus a
///     few changes, so start over;
///   - there are more than a batch is meant for (`MAX_REPLAY_EVENTS`);
///   - a tag changed while the user has as many pending tags as a snapshot holds: the oldest may have been left out, and deciding
///     the newest makes room for them.
fn wants_snapshot(
    user: &models::User,
    changes: &BTreeSet<Change>,
    conn: &mut crate::db_connection::PgPooledConnection,
) -> Result<bool, Status> {
    if changes.iter().any(|(kind, _)| *kind == models::InboxKind::Reset) || changes.len() as i64 > MAX_REPLAY_EVENTS {
        return Ok(true);
    }
    let tag_changes = changes.iter().filter(|(kind, _)| *kind == models::InboxKind::Tag).count() as i64;
    if tag_changes > 0 {
        return crate::logic::pending_tags_may_have_overflowed(user, tag_changes, conn);
    }
    Ok(false)
}

/// The user `access_token` belongs to *now*, or why that session is over (`Unauthenticated`: signed out, reset, expired).
async fn current_user(access_token: &str, pool: &Arc<PgPool>) -> Result<models::User, Status> {
    let token = access_token.to_owned();
    let pool = pool.clone();
    crate::failures::spawn_blocking(move || {
        let mut conn = pool.get().map_err(|_| unavailable())?;
        auth::user_and_session_lifetime(&token, &mut conn).map(|(user, _)| user)
    })
    .await
    .map_err(|_| unavailable())?
}

/// A fresh snapshot of `user`'s inbox.
async fn snapshot_for(user: &Arc<models::User>, pool: &Arc<PgPool>) -> Result<Inbox, Status> {
    let user = user.clone();
    let pool = pool.clone();
    crate::failures::spawn_blocking(move || {
        let mut conn = pool.get().map_err(|_| unavailable())?;
        inbox::snapshot(&user, &mut conn)
    })
    .await
    .map_err(|_| unavailable())?
}

/// Re-reads `changes` as `user` may see them.
fn events_for(
    user: &models::User,
    changes: Vec<Change>,
    pool: &PgPool,
) -> Result<Vec<InboxEvent>, Status> {
    let mut conn = pool.get().map_err(|_| unavailable())?;
    changes
        .into_iter()
        .map(|(kind, entity_id)| inbox::event_for(user, kind, entity_id, &mut conn))
        .collect()
}

fn frame(cursor: SystemTime, snapshot: Option<Inbox>, event: Option<InboxEvent>) -> InboxFrame {
    InboxFrame {
        cursor: Some(cursor.to_proto()),
        snapshot,
        event,
    }
}

/// Runs one stream until it is over: the client goes away, a read fails, or the session's tokens run out (`remaining`).
///
/// The deadline bounds the *whole* task, not just the idle wait: a client that stops reading while keeping its connection open
/// parks the task inside a frame send (the channel's buffer is full), where no `select!` arm could end it -- and the stream
/// would keep its slot (and its per-user and per-process cap) forever. Cancelling the future drops the registration.
async fn run_stream(
    user: models::User,
    access_token: String,
    registration: StreamRegistration,
    dispatcher: Arc<InboxDispatcher>,
    pool: Arc<PgPool>,
    resume_from: Option<SystemTime>,
    remaining: Duration,
    tx: mpsc::Sender<Result<InboxFrame, Status>>,
) {
    let deadline = Instant::now() + remaining;
    let _ = tokio::time::timeout_at(
        deadline,
        stream_until_over(user, access_token, registration, dispatcher, pool, resume_from, deadline, tx),
    )
    .await;
}

async fn stream_until_over(
    user: models::User,
    access_token: String,
    registration: StreamRegistration,
    dispatcher: Arc<InboxDispatcher>,
    pool: Arc<PgPool>,
    resume_from: Option<SystemTime>,
    deadline: Instant,
    tx: mpsc::Sender<Result<InboxFrame, Status>>,
) {
    let mut user = Arc::new(user);

    // Everything below holds a database connection only inside `spawn_blocking`, and only for as long as one read takes.
    let user_for_start = user.clone();
    let start_pool = pool.clone();
    let started = crate::failures::spawn_blocking(move || {
        let mut conn = start_pool.get().map_err(|_| unavailable())?;
        begin(&user_for_start, resume_from, &mut conn)
    })
    .await;
    let (mut cursor, start) = match started {
        Ok(Ok(started)) => started,
        Ok(Err(status)) => {
            let _ = tx.send(Err(status)).await;
            return;
        }
        Err(_) => {
            let _ = tx.send(Err(unavailable())).await;
            return;
        }
    };
    match start {
        Start::Snapshot(snapshot) => {
            if tx.send(Ok(frame(cursor, Some(snapshot), None))).await.is_err() {
                return;
            }
        }
        Start::Replay(changes) => {
            // Until all of it is sent the client's cursor stays where it resumed from: a connection that drops halfway must
            // resume from there, not from `cursor`, or what it hadn't yet been sent would be skipped.
            let resumed_from = resume_from.unwrap_or(cursor);
            if !send_events(&user, changes.into_iter().collect(), resumed_from, cursor, &pool, &tx).await {
                return;
            }
            // Even with nothing to replay, the client learns right away that it resumed (and the cursor moves).
            if tx.send(Ok(frame(cursor, None, None))).await.is_err() {
                return;
            }
        }
    }

    let mut next_heartbeat = Instant::now() + HEARTBEAT_INTERVAL;
    loop {
        tokio::select! {
            _ = registration.state.notified() => {}
            _ = tokio::time::sleep_until(next_heartbeat) => {}
            _ = tokio::time::sleep_until(deadline) => return,
            _ = tx.closed() => return,
        }
        // Still signed in, and still allowed what they were? A revoked session ends here, before anything is delivered to it.
        match current_user(&access_token, &pool).await {
            Ok(fresh) => user = Arc::new(fresh),
            Err(status) => {
                let _ = tx.send(Err(status)).await;
                return;
            }
        }
        // The watermark first, then the changes: whatever the poller adds after this is simply delivered with the next wake-up.
        let previous_cursor = cursor;
        if let Some(watermark) = dispatcher.watermark() {
            cursor = cursor.max(watermark);
        }
        let changes = registration.state.drain();
        // See `wants_snapshot`: a fresh snapshot says everything the changes would, and more.
        if !changes.is_empty() {
            let change_set: BTreeSet<Change> = changes.iter().cloned().collect();
            let check_user = user.clone();
            let check_pool = pool.clone();
            let snapshot_wanted = crate::failures::spawn_blocking(move || {
                let mut conn = check_pool.get().map_err(|_| unavailable())?;
                wants_snapshot(&check_user, &change_set, &mut conn)
            })
            .await
            .map_err(|_| unavailable())
            .and_then(|result| result);
            match snapshot_wanted {
                Ok(false) => {}
                Ok(true) => match snapshot_for(&user, &pool).await {
                    Ok(snapshot) => {
                        if tx.send(Ok(frame(cursor, Some(snapshot), None))).await.is_err() {
                            return;
                        }
                        next_heartbeat = Instant::now() + HEARTBEAT_INTERVAL;
                        continue;
                    }
                    Err(status) => {
                        let _ = tx.send(Err(status)).await;
                        return;
                    }
                },
                Err(status) => {
                    let _ = tx.send(Err(status)).await;
                    return;
                }
            }
        }
        if changes.is_empty() {
            if Instant::now() >= next_heartbeat {
                if tx.send(Ok(frame(cursor, None, None))).await.is_err() {
                    return;
                }
                next_heartbeat = Instant::now() + HEARTBEAT_INTERVAL;
            }
            continue;
        }
        if !send_events(&user, changes, previous_cursor, cursor, &pool, &tx).await {
            return;
        }
        next_heartbeat = Instant::now() + HEARTBEAT_INTERVAL;
    }
}

/// Re-reads `changes` and sends one event frame each. `false` if the stream is over (the client went away, or a read failed -- in which
/// case the client is told to reconnect, which resumes from its last cursor).
///
/// Every event but the last carries `previous_cursor`, and the last carries `cursor`: a client whose connection drops partway through
/// the batch resumes from the last cursor it actually received, so the rest is sent again rather than skipped.
async fn send_events(
    user: &Arc<models::User>,
    changes: Vec<Change>,
    previous_cursor: SystemTime,
    cursor: SystemTime,
    pool: &Arc<PgPool>,
    tx: &mpsc::Sender<Result<InboxFrame, Status>>,
) -> bool {
    if changes.is_empty() {
        return true;
    }
    let user = user.clone();
    let pool = pool.clone();
    let events = match crate::failures::spawn_blocking(move || events_for(&user, changes, &pool)).await {
        Ok(Ok(events)) => events,
        Ok(Err(status)) => {
            log::warn!("Inbox stream could not read a change: {}", status.message());
            let _ = tx.send(Err(unavailable())).await;
            return false;
        }
        Err(_) => {
            let _ = tx.send(Err(unavailable())).await;
            return false;
        }
    };
    let last = events.len().saturating_sub(1);
    for (i, event) in events.into_iter().enumerate() {
        let frame_cursor = if i == last { cursor } else { previous_cursor };
        if tx.send(Ok(frame(frame_cursor, None, Some(event)))).await.is_err() {
            return false;
        }
    }
    true
}
