//! Records panics, and errors logged with `log::error!`, in the `server_failures` table for admins to read
//! (`GetServerFailures`), saying whether each came from an RPC, a web page, a background job or the server's own tasks.
//!
//! Processes call [`start`] (by way of `init_service_logging`/`init_bin_logging`). From then on a panic hook and a logger
//! ([`RecordingLogger`]) note every failure in memory, and one thread writes them down over a connection of its own: a panic
//! may well be *about* the connection pool, and nothing that fails should wait on the database. What can't be written yet is
//! kept and tried again. What a failure belongs to is the [`Scope`] it happens in.
//!
//! Messages are stored without what might be personal data or a secret ([`scrub`]).

use std::collections::HashMap;
use std::future::Future;
use std::panic::PanicHookInfo;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::{Duration, Instant, SystemTime};

use diesel::connection::SimpleConnection;
use diesel::dsl::case_when;
use diesel::prelude::*;
use diesel::upsert::excluded;
use tokio::task::JoinHandle;

pub use crate::protos::{ServerFailureKind as Kind, ServerFailureSource as Source};
use crate::schema::server_failures::dsl as table;

/// How long a failure is listed after it was last seen.
pub const RETENTION: Duration = Duration::from_secs(30 * 24 * 60 * 60);
/// A server's failures are written at most this often, so that one in a loop isn't a write per turn.
const WRITE_INTERVAL: Duration = Duration::from_secs(5);
const RETRY_INTERVAL: Duration = Duration::from_secs(30);
/// How long a process about to end waits for its last failures to be written.
const FLUSH_TIMEOUT: Duration = Duration::from_secs(5);
/// Distinct failures kept in memory while they can't be written.
const MAX_PENDING: usize = 200;
const MAX_MESSAGE_CHARS: usize = 500;
/// How long connecting, or any one statement, may take: the one thread that writes must always get to try again.
const ATTEMPT_TIMEOUT: Duration = Duration::from_secs(5);
/// How long one turn of writing may go on; what is left waits for the next.
const TURN_TIMEOUT: Duration = Duration::from_secs(30);

/// What the code running now belongs to.
#[derive(Clone)]
pub struct Scope {
    source: Source,
    component: Arc<str>,
    /// Whether a failure was recorded in this scope, so that "it answered 500" isn't recorded on top of why.
    recorded: Arc<AtomicBool>,
}

impl Scope {
    /// `component` is the RPC's or route's name, or the task's: never anything from the request itself, such as its path.
    pub fn new(source: Source, component: &str) -> Self {
        Scope { source, component: component.into(), recorded: Arc::default() }
    }

    pub async fn run<T>(self, future: impl Future<Output = T>) -> T {
        SCOPE.scope(self, future).await
    }

    pub fn run_sync<T>(self, body: impl FnOnce() -> T) -> T {
        SCOPE.sync_scope(self, body)
    }

    /// Whether a failure was recorded in this scope.
    pub fn recorded(&self) -> bool {
        self.recorded.load(Ordering::Relaxed)
    }

    /// Records that this scope's request was answered with an internal error, unless what caused it is recorded already.
    pub fn answered_with_error(&self, message: &str) {
        if !self.recorded() {
            record(Kind::ServerFailureError, Some(self.clone()), "", "", message);
        }
    }
}

tokio::task_local! {
    static SCOPE: Scope;
}

/// `tokio::spawn` for work that belongs to the scope it is started in, which a new task would otherwise not have.
pub fn spawn<T: Send + 'static>(future: impl Future<Output = T> + Send + 'static) -> JoinHandle<T> {
    match SCOPE.try_with(Scope::clone) {
        Ok(scope) => tokio::spawn(scope.run(future)),
        Err(_) => tokio::spawn(future),
    }
}

/// `tokio::task::spawn_blocking`, likewise.
pub fn spawn_blocking<T: Send + 'static>(body: impl FnOnce() -> T + Send + 'static) -> JoinHandle<T> {
    let scope = SCOPE.try_with(Scope::clone).ok();
    tokio::task::spawn_blocking(move || match scope {
        Some(scope) => scope.run_sync(body),
        None => body(),
    })
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
struct Key {
    kind: Kind,
    source: Source,
    component: Arc<str>,
    location: String,
}

#[derive(Clone, Debug)]
struct Seen {
    message: String,
    occurrences: i64,
    first_at: SystemTime,
    last_at: SystemTime,
}

type Failures = HashMap<Key, Seen>;

struct Recorder {
    /// A background job's (or tool's) name; `None` in the server.
    job: Option<Arc<str>>,
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Default)]
struct State {
    pending: Failures,
    writing: bool,
    /// Someone is waiting for everything to be written.
    flush: bool,
    /// The last turn couldn't write everything.
    failing: bool,
}

static RECORDER: OnceLock<Recorder> = OnceLock::new();

impl Recorder {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn record(&self, kind: Kind, scope: Option<Scope>, component: &str, location: &str, message: &str) {
        let (source, component) = match (&self.job, scope) {
            (Some(job), _) => (Source::ServerFailureBackgroundJob, job.clone()),
            (None, Some(scope)) => (scope.source, scope.component),
            (None, None) => (Source::ServerFailureServerTask, component.into()),
        };
        let now = SystemTime::now();
        let seen = Seen { message: scrub(message), occurrences: 1, first_at: now, last_at: now };
        note(&mut self.state().pending, Key { kind, source, component, location: location.to_string() }, seen);
        self.changed.notify_all();
        if self.job.is_some() {
            // A job can end at any moment, without telling anyone.
            self.flush();
        }
    }

    fn flush(&self) {
        let mut state = self.state();
        if state.failing {
            return;
        }
        state.flush = true;
        self.changed.notify_all();
        let waited =
            self.changed.wait_timeout_while(state, FLUSH_TIMEOUT, |s| !s.failing && (s.writing || !s.pending.is_empty()));
        waited.unwrap_or_else(PoisonError::into_inner).0.flush = false;
    }
}

/// Starts recording this process's failures. `job` is the name of a background job's (or tool's) process. Does nothing in one
/// without a database, or when called again.
pub fn start(job: Option<&str>) {
    dotenvy::dotenv().ok();
    let Some(database_url) = crate::env_var("DATABASE_URL") else { return };
    let recorder = Recorder { job: job.map(Arc::from), state: Mutex::default(), changed: Condvar::new() };
    if RECORDER.set(recorder).is_err() {
        return;
    }
    let writer = std::thread::Builder::new()
        .name("failure-recorder".to_string())
        .spawn(move || write_forever(RECORDER.get().expect("set above"), &database_url));
    if writer.is_err() {
        return;
    }
    let previous = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        previous(info);
        record_panic(info);
    }));
}

fn record_panic(info: &PanicHookInfo<'_>) {
    let message = info.payload_as_str().unwrap_or("(no message)");
    let location = info.location().map(|l| format!("{}:{}", short_path(l.file()), l.line())).unwrap_or_default();
    let thread = std::thread::current();
    let name = thread.name().unwrap_or_default();
    record(Kind::ServerFailurePanic, None, name, &location, message);
    if name == "main" {
        // Most likely the end of the process.
        flush();
    }
}

/// `src/web/media.rs` of this crate as it is; a dependency's or the standard library's without the building machine's folders.
fn short_path(file: &str) -> &str {
    ["/registry/src/", "/library/"]
        .iter()
        .find_map(|folder| file.split_once(folder).map(|(_, rest)| rest))
        .map(|rest| if rest.starts_with("index.") { rest.split_once('/').map_or(rest, |(_, path)| path) } else { rest })
        .unwrap_or(file)
}

/// Notes a failure. `component` is for one outside any [`Scope`].
fn record(kind: Kind, scope: Option<Scope>, component: &str, location: &str, message: &str) {
    let scope = scope.or_else(|| SCOPE.try_with(Scope::clone).ok());
    if let Some(scope) = &scope {
        scope.recorded.store(true, Ordering::Relaxed);
    }
    if let Some(recorder) = RECORDER.get() {
        recorder.record(kind, scope, component, location, message);
    }
}

/// Adds `seen` to what `failures` has for `key`; a new one is dropped when there are too many.
fn note(failures: &mut Failures, key: Key, seen: Seen) {
    if let Some(known) = failures.get_mut(&key) {
        known.occurrences += seen.occurrences;
        known.first_at = known.first_at.min(seen.first_at);
        if seen.last_at >= known.last_at {
            known.last_at = seen.last_at;
            known.message = seen.message;
        }
    } else if failures.len() < MAX_PENDING {
        failures.insert(key, seen);
    }
}

/// Waits (not for long, and not at all while the database can't be reached) until what was recorded is written: for a process
/// about to end.
pub fn flush() {
    if let Some(recorder) = RECORDER.get() {
        recorder.flush();
    }
}

fn write_forever(recorder: &Recorder, database_url: &str) {
    loop {
        let mut state = recorder.state();
        while state.pending.is_empty() {
            state = recorder.changed.wait(state).unwrap_or_else(PoisonError::into_inner);
        }
        let failures = std::mem::take(&mut state.pending);
        state.writing = true;
        drop(state);

        // (Nothing here may use `log::error!` or panic: it would be recording its own failure to record.)
        let left = match connect(database_url, ATTEMPT_TIMEOUT) {
            Ok(mut conn) => write(failures, &mut conn),
            Err(_) => failures,
        };

        let mut state = recorder.state();
        state.writing = false;
        state.failing = !left.is_empty();
        for (key, seen) in left {
            note(&mut state.pending, key, seen);
        }
        recorder.changed.notify_all();
        let (pause, until) = if state.failing { (RETRY_INTERVAL, false) } else { (WRITE_INTERVAL, true) };
        let deadline = Instant::now() + pause;
        // A process about to end doesn't wait for the next turn.
        while !(until && state.flush) {
            let Some(left) = deadline.checked_duration_since(Instant::now()) else { break };
            state = recorder.changed.wait_timeout(state, left).unwrap_or_else(PoisonError::into_inner).0;
        }
    }
}

/// A connection that gives up rather than wait: for a server that doesn't answer, one that is gone, or a lock.
fn connect(database_url: &str, timeout: Duration) -> Result<PgConnection, Box<dyn std::error::Error>> {
    let seconds = timeout.as_secs();
    let limits = [
        ("connect_timeout", seconds),
        ("tcp_user_timeout", seconds * 1000),
        ("keepalives_idle", seconds),
        ("keepalives_interval", 1),
        ("keepalives_count", 3),
    ];
    // (A URL, or `key=value` pairs; in both a later value wins.)
    let mut separator = match (database_url.contains("://"), database_url.contains('?')) {
        (true, false) => '?',
        (true, true) => '&',
        (false, _) => ' ',
    };
    let mut url = database_url.to_string();
    for (name, value) in limits {
        url.push_str(&format!("{separator}{name}={value}"));
        separator = if separator == ' ' { ' ' } else { '&' };
    }
    let mut conn = PgConnection::establish(&url)?;
    conn.batch_execute(&format!("SET statement_timeout = '{seconds}s'"))?;
    Ok(conn)
}

/// Adds `failures` to what is stored, each on its own so that one the database refuses doesn't keep the others out, and returns
/// what is still to be written. Another process may have stored later ones already, this one having had to retry.
fn write(failures: Failures, conn: &mut PgConnection) -> Failures {
    let deadline = Instant::now() + TURN_TIMEOUT;
    let mut left = Failures::new();
    for (key, seen) in failures {
        if Instant::now() >= deadline || write_one(&key, &seen, conn).is_err() {
            left.insert(key, seen);
        }
    }
    left
}

fn write_one(key: &Key, seen: &Seen, conn: &mut PgConnection) -> QueryResult<usize> {
    conn.transaction(|conn| {
        let newer = || excluded(table::last_at).ge(table::last_at);
        diesel::insert_into(table::server_failures)
            .values((
                table::kind.eq(key.kind.as_str_name()),
                table::source.eq(key.source.as_str_name()),
                table::component.eq(key.component.as_ref()),
                table::location.eq(&key.location),
                table::message.eq(&seen.message),
                table::server_version.eq(crate::rpcs::service_version()),
                table::occurrences.eq(seen.occurrences),
                table::first_at.eq(seen.first_at),
                table::last_at.eq(seen.last_at),
            ))
            .on_conflict((table::kind, table::source, table::component, table::location))
            .do_update()
            .set((
                table::message.eq(case_when(newer(), excluded(table::message)).otherwise(table::message)),
                table::server_version.eq(case_when(newer(), excluded(table::server_version)).otherwise(table::server_version)),
                table::occurrences.eq(table::occurrences + excluded(table::occurrences)),
                table::first_at.eq(case_when(excluded(table::first_at).lt(table::first_at), excluded(table::first_at))
                    .otherwise(table::first_at)),
                table::last_at.eq(case_when(newer(), excluded(table::last_at)).otherwise(table::last_at)),
            ))
            .execute(conn)
    })
}

/// Deletes failures not seen for [`RETENTION`].
pub fn prune(conn: &mut PgConnection) -> QueryResult<usize> {
    diesel::delete(table::server_failures.filter(table::last_at.lt(SystemTime::now() - RETENTION))).execute(conn)
}

/// A panic's or log line's message without what might be personal data or a secret. Panics quote values: `unwrap()` prints an
/// error with the row it is about, slicing a string prints the string.
fn scrub(message: &str) -> String {
    lazy_static! {
        static ref QUOTED_OR_URL: regex::Regex =
            regex::Regex::new(r#"(?s)"(?:[^"\\]|\\.)*(?:"|$)|([A-Za-z][A-Za-z0-9+.-]*://[^\s"]*)(".*)?"#).unwrap();
        static ref CODE: regex::Regex = regex::Regex::new(r"^`(?:[A-Z][a-z]+::[a-z_]+\(\)|Err|None|Ok|Some)`").unwrap();
    }
    // Both in one pass, so that neither takes the other's quotes. A quote right after a URL may be part of it (a connection
    // string's password can hold any) or start a value: nothing after it can be told apart. (`scrub_text` does the web's URLs.)
    let message = QUOTED_OR_URL.replace_all(message, |found: &regex::Captures<'_>| match (found.get(1), found.get(2)) {
        (None, _) => "\"...\"".to_string(),
        (Some(web), None) if web.as_str().starts_with("http") => web.as_str().to_string(),
        (Some(_), None) => "<url>".to_string(),
        (Some(_), Some(_)) => "<url><redacted>".to_string(),
    });
    // `Option::unwrap()` is code; any other backtick starts a quoted value, which may hold backticks itself.
    let value = message.match_indices('`').step_by(2).find(|(at, _)| !CODE.is_match(&message[*at..])).map(|(at, _)| at);
    let message = value.map_or_else(|| message.to_string(), |at| format!("{}<redacted>", &message[..at]));
    // (Control characters: the database refuses a NUL.)
    let message = message.split(|c: char| c.is_whitespace() || c.is_control()).filter(|word| !word.is_empty()).collect::<Vec<_>>().join(" ");
    crate::logic::log_redaction::scrub_text(&message).0.chars().take(MAX_MESSAGE_CHARS).collect()
}

/// A logger that also records the errors this code base logs (not its dependencies', whose messages nobody has vetted).
pub struct RecordingLogger(pub env_logger::Logger);

impl RecordingLogger {
    pub fn install(self) {
        let level = self.0.filter().max(log::LevelFilter::Error);
        if log::set_boxed_logger(Box::new(self)).is_ok() {
            log::set_max_level(level);
        }
    }

    fn records(metadata: &log::Metadata<'_>) -> bool {
        let krate = metadata.target().split("::").next().unwrap_or_default();
        let job = || RECORDER.get().and_then(|r| r.job.as_deref()).is_some_and(|job| job == krate);
        metadata.level() == log::Level::Error && (krate == "rellm" || job())
    }
}

impl log::Log for RecordingLogger {
    fn enabled(&self, metadata: &log::Metadata<'_>) -> bool {
        Self::records(metadata) || self.0.enabled(metadata)
    }

    fn log(&self, entry: &log::Record<'_>) {
        self.0.log(entry);
        if Self::records(entry.metadata()) {
            let location = format!("{}:{}", entry.file().unwrap_or_default(), entry.line().unwrap_or_default());
            record(Kind::ServerFailureError, None, entry.target(), &location, &entry.args().to_string());
        }
    }

    fn flush(&self) {
        self.0.flush();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests::factories::test_conn;

    #[test]
    fn messages_lose_what_may_be_personal() {
        for (message, expected) in [
            ("index out of bounds: the len is 0 but the index is 0", "index out of bounds: the len is 0 but the index is 0"),
            ("called `Option::unwrap()` on a `None` value", "called `Option::unwrap()` on a `None` value"),
            (
                r#"called `Result::unwrap()` on an `Err` value: DatabaseError(UniqueViolation, "Key (username)=(\"jon\") exists")"#,
                "called `Result::unwrap()` on an `Err` value: DatabaseError(UniqueViolation, \"...\")",
            ),
            (
                "byte index 3 is not a char boundary; it is inside 'é' (bytes 2..4) of `my `secret` diary`",
                "byte index 3 is not a char boundary; it is inside 'é' (bytes 2..4) of <redacted>",
            ),
            ("Error connecting to postgres://jon:p`w\"d@db/rellm", "Error connecting to <url><redacted>"),
            ("Error connecting to postgres://jon:pw@db/rellm now", "Error connecting to <url> now"),
            (r#"Row { url: "ftp://host/a", name: "jon", real_name: "Jon L" }"#, r#"Row { url: "...", name: "...", real_name: "..." }"#),
            (r#"from s3://media,"jon doe" and "jane""#, "from <url><redacted>"),
            ("no such user:\n  jon@example.com", "no such user: <redacted>"),
            ("a field named a\0b\u{1b}[1m", "a field named a b [1m"),
            ("unterminated \"secret", "unterminated \"...\""),
        ] {
            assert_eq!(scrub(message), expected);
        }
        assert_eq!(scrub(&"é".repeat(2000)).chars().count(), MAX_MESSAGE_CHARS);
    }

    #[test]
    fn paths_lose_the_building_machines_folders() {
        assert_eq!(short_path("src/web/media.rs"), "src/web/media.rs");
        assert_eq!(short_path("/home/me/.cargo/registry/src/index.crates.io-1949/diesel-2.4.1/src/a.rs"), "diesel-2.4.1/src/a.rs");
        assert_eq!(short_path("/rustc/abc123/library/core/src/option.rs"), "core/src/option.rs");
    }

    fn seen(message: &str, at: u64) -> Seen {
        let at = SystemTime::UNIX_EPOCH + Duration::from_secs(at);
        Seen { message: message.to_string(), occurrences: 1, first_at: at, last_at: at }
    }

    fn key(component: &str) -> Key {
        Key { kind: Kind::ServerFailurePanic, source: Source::ServerFailureRpc, component: component.into(), location: "a.rs:1".into() }
    }

    #[test]
    fn repeats_are_one_failure_and_there_are_not_too_many() {
        let mut failures = Failures::new();
        note(&mut failures, key("GetPosts"), seen("new", 20));
        note(&mut failures, key("GetPosts"), seen("old", 10));
        let only = &failures[&key("GetPosts")];
        assert_eq!((only.occurrences, only.message.as_str()), (2, "new"));
        for n in 0..MAX_PENDING + 5 {
            note(&mut failures, key(&n.to_string()), seen("", 1));
        }
        assert_eq!(failures.len(), MAX_PENDING);
    }

    #[test]
    fn writing_again_adds_to_the_row_and_old_rows_are_pruned() {
        test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
            let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap().as_secs();
            assert!(write(Failures::from([(key("written"), seen("first", now - 100))]), conn).is_empty());
            assert!(write(Failures::from([(key("written"), seen("second", now)), (key("ancient"), seen("", 5))]), conn).is_empty());
            // Another process's, which it couldn't write until now.
            assert!(write(Failures::from([(key("written"), seen("late", now - 200))]), conn).is_empty());
            prune(conn)?;
            let rows: Vec<(String, String, i64, SystemTime, SystemTime)> = table::server_failures
                .filter(table::component.eq_any(["written", "ancient"]))
                .select((table::component, table::message, table::occurrences, table::first_at, table::last_at))
                .load(conn)?;
            let (first, last) = (seen("", now - 200).first_at, seen("", now).last_at);
            assert_eq!(rows, vec![("written".to_string(), "second".to_string(), 3, first, last)]);
            Ok(())
        });
    }

    #[test]
    fn writing_gives_up_on_a_lock() {
        dotenvy::dotenv().ok();
        test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
            let failures = Failures::from([(key("locked"), seen("", 5))]);
            assert!(write(failures.clone(), conn).is_empty());
            let mut other = connect(&std::env::var("TEST_DATABASE_URL").unwrap(), Duration::from_secs(1)).unwrap();
            assert_eq!(write(failures, &mut other).len(), 1);
            Ok(())
        });
    }

    #[test]
    fn a_failure_the_database_refuses_is_kept_and_keeps_no_other_out() {
        test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
            let failures = Failures::from([(key("refused"), seen("a\0b", 5)), (key("fine"), seen("", 5))]);
            let left = write(failures, conn);
            assert_eq!(left.keys().collect::<Vec<_>>(), [&key("refused")]);
            let stored: i64 = table::server_failures.filter(table::component.eq("fine")).count().get_result(conn)?;
            assert_eq!(stored, 1);
            Ok(())
        });
    }

    /// A recorder of a process of its own, writing to `database_url`.
    fn recorder(job: Option<&str>, database_url: String) -> &'static Recorder {
        let recorder: &Recorder = Box::leak(Box::new(Recorder { job: job.map(Arc::from), state: Mutex::default(), changed: Condvar::new() }));
        std::thread::spawn(move || write_forever(recorder, &database_url));
        recorder
    }

    #[test]
    fn what_is_recorded_is_written_by_the_time_a_flush_returns() {
        test_conn(); // migrates the database if need be
        let url = std::env::var("TEST_DATABASE_URL").unwrap();
        let mut conn = PgConnection::establish(&url).unwrap();
        // A table of its own: what the recorder's own connections write isn't rolled back.
        conn.batch_execute("DROP SCHEMA IF EXISTS recorder_spec CASCADE; CREATE SCHEMA recorder_spec; \
            CREATE TABLE recorder_spec.server_failures (LIKE public.server_failures INCLUDING ALL); SET search_path = recorder_spec")
            .unwrap();
        let url = format!("{url}?options=-csearch_path%3Drecorder_spec");

        // A job's is written at once, whatever it was doing.
        let scope = || Some(Scope::new(Source::ServerFailureRpc, "GetPosts"));
        recorder(Some("a_job"), url.clone()).record(Kind::ServerFailurePanic, scope(), "main", "a.rs:1", "it broke for \"jon\"");
        let server = recorder(None, url);
        server.record(Kind::ServerFailureError, scope(), "", "b.rs:2", "one");
        server.record(Kind::ServerFailureError, None, "a task", "c.rs:3", "two");
        server.flush();

        let mut rows: Vec<(String, String, String, String)> = table::server_failures
            .select((table::component, table::kind, table::source, table::message))
            .load(&mut conn)
            .unwrap();
        rows.sort();
        let row = |name: &str, kind: Kind, source: Source, message: &str| (name.to_string(), kind.as_str_name().to_string(), source.as_str_name().to_string(), message.to_string());
        conn.batch_execute("DROP SCHEMA recorder_spec CASCADE").unwrap();
        assert_eq!(rows, [
            row("GetPosts", Kind::ServerFailureError, Source::ServerFailureRpc, "one"),
            row("a task", Kind::ServerFailureError, Source::ServerFailureServerTask, "two"),
            row("a_job", Kind::ServerFailurePanic, Source::ServerFailureBackgroundJob, "it broke for \"...\""),
        ]);
    }

    #[test]
    fn nothing_waits_for_a_database_that_cannot_be_reached_and_nothing_is_lost() {
        let started = Instant::now();
        let job = recorder(Some("job"), "postgres://127.0.0.1:1/rellm?sslmode=disable".to_string());
        job.record(Kind::ServerFailureError, None, "", "a.rs:1", "one");
        job.record(Kind::ServerFailureError, None, "", "a.rs:1", "two");
        assert!(started.elapsed() < FLUSH_TIMEOUT, "it learns that writing fails, and doesn't wait again");
        let state = job.state();
        let kept: Vec<_> = state.pending.values().map(|seen| (seen.occurrences, seen.message.as_str())).collect();
        assert_eq!(kept, [(2, "two")]);
    }

    #[test]
    fn only_this_code_bases_errors_are_recorded() {
        let logger = RecordingLogger(env_logger::Builder::new().filter_level(log::LevelFilter::Off).build());
        for (target, level, expected) in [
            ("rellm::web::media", log::Level::Error, true),
            ("rellm", log::Level::Error, true),
            ("rellm::web::media", log::Level::Warn, false),
            ("hyper::proto", log::Level::Error, false),
        ] {
            let scope = Scope::new(Source::ServerFailureWeb, "media");
            let inside = scope.clone();
            scope.run_sync(|| {
                use log::Log;
                let entry = log::Record::builder().target(target).level(level).args(format_args!("oops")).build();
                assert_eq!(logger.enabled(entry.metadata()), expected);
                logger.log(&entry);
                logger.flush();
            });
            assert_eq!(inside.recorded(), expected, "{target} {level}");
        }
        let quiet = Scope::new(Source::ServerFailureWeb, "quiet");
        quiet.answered_with_error("500");
        assert!(quiet.recorded());
    }

    #[tokio::test]
    async fn work_started_in_a_scope_belongs_to_it() {
        let scope = Scope::new(Source::ServerFailureRpc, "StreamInbox");
        let current = || SCOPE.try_with(|s| s.component.to_string()).ok();
        let started = async { (spawn(async move { current() }).await.unwrap(), spawn_blocking(current).await.unwrap()) };
        let expected = Some("StreamInbox".to_string());
        assert_eq!(scope.run(started).await, (expected.clone(), expected));
        assert_eq!(spawn_blocking(current).await.unwrap(), None);
    }
}
