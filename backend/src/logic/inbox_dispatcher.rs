//! Tells open `StreamInbox` streams what changed, without any stream touching the database to find out.
//!
//! One [`InboxDispatcher`] per server process (made in `servers::tonic::start_tonic_server`, held by `RellmService`). Streams
//! [`register`](InboxDispatcher::register) themselves under their user's id; a single background task wakes every
//! [`POLL_INTERVAL`] and -- *only if some stream is registered* -- runs one indexed query for the registered users' new
//! `inbox_events` rows, then hands each stream the set of entities that changed for its user. So the database sees one cheap query
//! per process per second however many streams there are, none at all while nobody is streaming, and no stream holds a
//! connection: a stream takes one from the pool only to re-read the entities it was told about, and gives it back.
//!
//! Correctness without a queue system or `LISTEN`:
//! - **Time, not ids, is the cursor.** `inbox_events.id` comes from a sequence, but a transaction holding a lower id can commit after
//!   one holding a higher id, so "everything above the last id I saw" can skip rows. `created_at` is the transaction's start
//!   time, and each poll re-reads the last [`OVERLAP`] of it (a transaction that takes longer than that to commit is the only way
//!   to be missed), skipping rows already dispatched via `recent`. All times are the *database's* clock (`database_now`), so
//!   replicas with skewed clocks agree.
//! - **Duplicates are harmless.** A delivered event is "re-read this entity", which is idempotent, so the occasional repeat (a
//!   stream that registers while a poll is running, the overlap on a resume) costs a re-read, never a wrong state.
//! - **A stream's pending changes are a set** (`StreamState::pending`), so a burst of changes to one entity is one re-read, and a
//!   stalled client holds a bounded amount of memory.
//! - **Rows are pruned** ([`RETENTION`]) by the same task, every [`PRUNE_INTERVAL`], even on a process with no streams.

use std::collections::{BTreeSet, HashMap};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, SystemTime};

use tokio::sync::Notify;

use crate::critical::critical;
use crate::db_connection::{PgPool, PgPooledConnection};
use crate::models::{self, InboxKind};

/// How often the poller looks for new events -- also the delay before a change reaches an open stream.
pub const POLL_INTERVAL: Duration = Duration::from_secs(1);
/// How far back each poll re-reads, to catch a row whose (older) transaction committed after a later one's -- see the module doc.
pub const OVERLAP: Duration = Duration::from_secs(10);
/// How long events are kept. A stream resumes only from a cursor newer than [`RESUME_WINDOW`], well inside this.
pub const RETENTION: Duration = Duration::from_secs(24 * 60 * 60);
/// How far back a stream may resume from (see `InboxFrame.cursor`); an older cursor gets a fresh snapshot instead.
pub const RESUME_WINDOW: Duration = Duration::from_secs(3 * 60 * 60);
const PRUNE_INTERVAL: Duration = Duration::from_secs(10 * 60);
const PRUNE_BATCH: i64 = 5000;
/// Most streams one user may hold open on this process, and in all. Past either, a new stream is refused
/// (`ResourceExhausted`) rather than letting one account (or one client's reconnect loop) starve everyone else.
pub const MAX_STREAMS_PER_USER: usize = 8;
pub const MAX_STREAMS: usize = 5000;

/// What changed, for one stream: the kind of entity and its (database) id.
pub type Change = (InboxKind, i64);

/// One registered stream's mailbox: the dispatcher adds to `pending` and wakes the stream, which drains it.
pub struct StreamState {
    pending: Mutex<BTreeSet<Change>>,
    notify: Notify,
}

impl StreamState {
    fn new() -> Arc<StreamState> {
        Arc::new(StreamState {
            pending: Mutex::new(BTreeSet::new()),
            notify: Notify::new(),
        })
    }

    fn push(&self, change: Change) {
        self.pending.lock().unwrap_or_else(PoisonError::into_inner).insert(change);
        self.notify.notify_one();
    }

    /// Everything that changed since the last call.
    pub fn drain(&self) -> Vec<Change> {
        std::mem::take(&mut *self.pending.lock().unwrap_or_else(PoisonError::into_inner)).into_iter().collect()
    }

    /// Resolves when something has been pushed since the stream last waited (a permit is kept if it arrived in between).
    pub async fn notified(&self) {
        self.notify.notified().await
    }
}

struct Registered {
    stream_id: u64,
    state: Arc<StreamState>,
}

#[derive(Default)]
struct Registry {
    by_user: HashMap<i64, Vec<Registered>>,
    total: usize,
}

/// What the poller carries between polls (see the module doc).
#[derive(Default)]
struct PollState {
    /// The database time of the previous poll that had streams to serve; `None` after an idle stretch.
    watermark: Option<SystemTime>,
    /// Events already dispatched, by id -> their `created_at`, while still inside the re-read window.
    recent: HashMap<i64, SystemTime>,
}

pub struct InboxDispatcher {
    pool: Arc<PgPool>,
    registry: Mutex<Registry>,
    poll_state: Mutex<PollState>,
    next_stream_id: AtomicU64,
    /// The latest `watermark`, in microseconds since the epoch (0 = none yet): what a stream stamps on its frames as `cursor`.
    watermark_micros: AtomicU64,
}

/// Registration of one stream; dropping it (the stream ended, however it ended) deregisters it.
pub struct StreamRegistration {
    pub state: Arc<StreamState>,
    dispatcher: Arc<InboxDispatcher>,
    user_id: i64,
    stream_id: u64,
}

impl Drop for StreamRegistration {
    fn drop(&mut self) {
        self.dispatcher.deregister(self.user_id, self.stream_id);
    }
}

fn micros(time: SystemTime) -> u64 {
    time.duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_micros() as u64).unwrap_or(0)
}

impl InboxDispatcher {
    /// Makes the dispatcher and starts its poller task (so it needs a Tokio runtime).
    pub fn start(pool: Arc<PgPool>) -> Arc<InboxDispatcher> {
        let dispatcher = Arc::new(InboxDispatcher::new(pool));
        let poller = dispatcher.clone();
        tokio::spawn(critical("The inbox poller", async move {
            let mut last_prune = std::time::Instant::now();
            loop {
                tokio::time::sleep(POLL_INTERVAL).await;
                let prune = last_prune.elapsed() >= PRUNE_INTERVAL;
                if prune {
                    last_prune = std::time::Instant::now();
                }
                let this = poller.clone();
                // Diesel is synchronous: never run it on the async executor's own threads.
                if tokio::task::spawn_blocking(move || this.tick(prune)).await.is_err() {
                    // One bad poll is no reason to end the server: the next one makes up for it.
                    log::error!("An inbox poll panicked.");
                    poller.forget_dispatched();
                }
            }
        }));
        dispatcher
    }

    /// A dispatcher with no poller of its own -- for specs, which call [`poll`](InboxDispatcher::poll) themselves.
    pub fn new(pool: Arc<PgPool>) -> InboxDispatcher {
        InboxDispatcher {
            pool,
            registry: Mutex::new(Registry::default()),
            poll_state: Mutex::new(PollState::default()),
            next_stream_id: AtomicU64::new(1),
            watermark_micros: AtomicU64::new(0),
        }
    }

    /// Registers a stream for `user_id`, or `None` if that user (or the process) is already at its limit.
    pub fn register(self: &Arc<Self>, user_id: i64) -> Option<StreamRegistration> {
        let mut registry = self.registry.lock().unwrap_or_else(PoisonError::into_inner);
        if registry.total >= MAX_STREAMS || registry.by_user.get(&user_id).map_or(0, Vec::len) >= MAX_STREAMS_PER_USER {
            return None;
        }
        let stream_id = self.next_stream_id.fetch_add(1, Ordering::Relaxed);
        let state = StreamState::new();
        registry.by_user.entry(user_id).or_default().push(Registered {
            stream_id,
            state: state.clone(),
        });
        registry.total += 1;
        Some(StreamRegistration {
            state,
            dispatcher: self.clone(),
            user_id,
            stream_id,
        })
    }

    fn deregister(&self, user_id: i64, stream_id: u64) {
        let mut registry = self.registry.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(streams) = registry.by_user.get_mut(&user_id) {
            let before = streams.len();
            streams.retain(|s| s.stream_id != stream_id);
            let removed = before - streams.len();
            if streams.is_empty() {
                registry.by_user.remove(&user_id);
            }
            registry.total -= removed;
        }
    }

    /// How many streams are registered (for specs and logs).
    pub fn stream_count(&self) -> usize {
        self.registry.lock().unwrap_or_else(PoisonError::into_inner).total
    }

    /// The database time up to which the poller has dispatched everything (see `InboxFrame.cursor`); `None` before its first poll with
    /// streams to serve.
    pub fn watermark(&self) -> Option<SystemTime> {
        match self.watermark_micros.load(Ordering::Relaxed) {
            0 => None,
            m => Some(SystemTime::UNIX_EPOCH + Duration::from_micros(m)),
        }
    }

    /// After a poll that panicked partway: some of what it noted as dispatched may not have reached its streams, so the next poll
    /// dispatches all of it again (the watermark hasn't moved, and a change announced twice is only looked at twice).
    pub(crate) fn forget_dispatched(&self) {
        self.poll_state.lock().unwrap_or_else(PoisonError::into_inner).recent.clear();
    }

    fn tick(&self, prune: bool) {
        // No streams and nothing to prune: don't even take a connection from the pool.
        if !prune && self.stream_count() == 0 {
            let mut state = self.poll_state.lock().unwrap_or_else(PoisonError::into_inner);
            state.watermark = None;
            state.recent.clear();
            return;
        }
        match self.pool.get() {
            Ok(mut conn) => {
                if let Err(status) = self.poll(&mut conn) {
                    log::warn!("Inbox poll failed: {}", status.message());
                }
                if prune {
                    self.prune(&mut conn);
                }
            }
            // The pool is exhausted or the database is down: try again next tick (streams just hear about changes late).
            Err(e) => log::warn!("Inbox poll could not get a connection: {:?}", crate::logic::log_redaction::safe_error(&e)),
        }
    }

    /// One poll: dispatches the new events of every registered user to their streams. Does nothing (and queries nothing) when no
    /// stream is registered.
    pub fn poll(&self, conn: &mut PgPooledConnection) -> Result<(), tonic::Status> {
        let user_ids: Vec<i64> = self.registry.lock().unwrap_or_else(PoisonError::into_inner).by_user.keys().copied().collect();
        if user_ids.is_empty() {
            // The next poll starts afresh: nobody was listening, so there is nothing to catch up on.
            let mut state = self.poll_state.lock().unwrap_or_else(PoisonError::into_inner);
            state.watermark = None;
            state.recent.clear();
            return Ok(());
        }
        // Read the clock *before* the events: a row that commits in between is then simply re-read by the next poll's overlap.
        let now = models::database_now(conn)?;
        let since = {
            let state = self.poll_state.lock().unwrap_or_else(PoisonError::into_inner);
            state.watermark.unwrap_or(now).checked_sub(OVERLAP).unwrap_or(SystemTime::UNIX_EPOCH)
        };
        let events = models::inbox_events_since(&user_ids, since, conn)?;

        let mut state = self.poll_state.lock().unwrap_or_else(PoisonError::into_inner);
        state.recent.retain(|_, created_at| *created_at > since);
        let registry = self.registry.lock().unwrap_or_else(PoisonError::into_inner);
        for event in events {
            if state.recent.insert(event.id, event.created_at).is_some() {
                continue;
            }
            let (Some(kind), Some(streams)) = (InboxKind::parse(&event.kind), registry.by_user.get(&event.user_id)) else {
                continue;
            };
            for stream in streams {
                stream.state.push((kind, event.entity_id));
            }
        }
        state.watermark = Some(now);
        self.watermark_micros.store(micros(now), Ordering::Relaxed);
        Ok(())
    }

    fn prune(&self, conn: &mut PgPooledConnection) {
        loop {
            match models::prune_inbox_events(RETENTION, PRUNE_BATCH, conn) {
                Ok(deleted) if deleted as i64 >= PRUNE_BATCH => continue,
                Ok(_) => break,
                Err(e) => {
                    log::warn!("Pruning inbox events failed: {:?}", crate::logic::log_redaction::safe_error(&e));
                    break;
                }
            }
        }
    }
}
