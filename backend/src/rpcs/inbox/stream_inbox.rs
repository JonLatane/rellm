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
/// Authenticates the access token *once*, then ends the stream when that token (or the refresh token it came from) would have expired
/// -- so a signed-out or expired session can't keep receiving for longer than the 15 minutes an access token lives, and the client's
/// reconnect (with a fresh token, resuming from its last cursor) is also what refreshes the permissions the stream was opened with.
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
    let (user, remaining) = tokio::task::spawn_blocking(move || {
        let mut conn = auth_pool.get().map_err(|_| unavailable())?;
        auth::user_and_session_lifetime(&access_token, &mut conn)
    })
    .await
    .map_err(|_| unavailable())??;

    let registration = dispatcher.register(user.id).ok_or(Status::new(
        Code::ResourceExhausted,
        "too_many_streams",
    ))?;
    let (tx, rx) = mpsc::channel(FRAME_BUFFER);
    tokio::spawn(run_stream(
        user,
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
            let changes = models::inbox_events_since(&[user.id], since, conn)?
                .into_iter()
                .filter_map(|event| models::InboxKind::parse(&event.kind).map(|kind| (kind, event.entity_id)))
                .collect();
            Ok((now, Start::Replay(changes)))
        }
        None => Ok((now, Start::Snapshot(inbox::snapshot(user, conn)?))),
    }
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
        stream_until_over(user, registration, dispatcher, pool, resume_from, deadline, tx),
    )
    .await;
}

async fn stream_until_over(
    user: models::User,
    registration: StreamRegistration,
    dispatcher: Arc<InboxDispatcher>,
    pool: Arc<PgPool>,
    resume_from: Option<SystemTime>,
    deadline: Instant,
    tx: mpsc::Sender<Result<InboxFrame, Status>>,
) {
    let user = Arc::new(user);

    // Everything below holds a database connection only inside `spawn_blocking`, and only for as long as one read takes.
    let user_for_start = user.clone();
    let start_pool = pool.clone();
    let started = tokio::task::spawn_blocking(move || {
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
            if !send_events(&user, changes.into_iter().collect(), cursor, &pool, &tx).await {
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
        // The watermark first, then the changes: whatever the poller adds after this is simply delivered with the next wake-up.
        if let Some(watermark) = dispatcher.watermark() {
            cursor = cursor.max(watermark);
        }
        let changes = registration.state.drain();
        if changes.is_empty() {
            if Instant::now() >= next_heartbeat {
                if tx.send(Ok(frame(cursor, None, None))).await.is_err() {
                    return;
                }
                next_heartbeat = Instant::now() + HEARTBEAT_INTERVAL;
            }
            continue;
        }
        if !send_events(&user, changes, cursor, &pool, &tx).await {
            return;
        }
        next_heartbeat = Instant::now() + HEARTBEAT_INTERVAL;
    }
}

/// Re-reads `changes` and sends one event frame each. `false` if the stream is over (the client went away, or a read failed -- in which
/// case the client is told to reconnect, which resumes from its last cursor).
async fn send_events(
    user: &Arc<models::User>,
    changes: Vec<Change>,
    cursor: SystemTime,
    pool: &Arc<PgPool>,
    tx: &mpsc::Sender<Result<InboxFrame, Status>>,
) -> bool {
    if changes.is_empty() {
        return true;
    }
    let user = user.clone();
    let pool = pool.clone();
    let events = match tokio::task::spawn_blocking(move || events_for(&user, changes, &pool)).await {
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
    for event in events {
        if tx.send(Ok(frame(cursor, None, Some(event)))).await.is_err() {
            return false;
        }
    }
    true
}
