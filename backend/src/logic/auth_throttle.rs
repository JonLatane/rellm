//! Limits on guessing the things people prove who they are with: passwords and one-time codes.
//!
//! Every attempt -- a password at `Login`, a `current_password` at `ResetPassword`, a code from an SMS/email at `Login` or when
//! confirming a first password -- goes through [`begin`] *before* it is checked. `begin` takes a lock on what is being guessed at,
//! counts the failures against it within the windows below, refuses (`too_many_attempts`) if there are too many -- even if what
//! is then presented would have been right -- and otherwise records the attempt as a failure. The caller marks it a success with
//! [`succeeded`] once it passes; failures from before the last success no longer count. Recording first, under the lock, is what
//! stops many concurrent guesses all slipping through on the same count.
//!
//! What is limited:
//! - **per subject** ([`account_subject`], [`contact_subject`]): one account's passwords (the `Login` password and
//!   `ResetPassword`'s `current_password` are two ways at the same secret, so they share a budget), or one contact method's codes
//!   (SMS/email `Login` and the first-password confirmation share one). A username that doesn't exist is throttled exactly like
//!   one that does, so the limit reveals nothing about which names are taken;
//! - **per client** ([`crate::auth::client_key`]), but only where the deployment says client addresses can be trusted
//!   (`RELLM_CLIENT_IP_SOURCE`): password spraying -- one guess at many accounts -- never trips a per-account limit.
//!
//! Limiting guesses lets someone who only knows a username or a phone number keep its owner from signing in *that way* for a
//! while by guessing wrongly on purpose. That is the usual trade, and it is bounded: the windows are short, passwords and codes are
//! limited separately (so an account locked out of one still has the other), and a successful sign-in is never what is refused.
//!
//! Keys are SHA-256 hashes, so the table holds no usernames, phone numbers, emails or addresses of people who never signed up.
//! (For addresses that is pseudonymization, not anonymity -- the space is small enough to brute-force -- which is why failed attempts
//! are removed after two days, by `delete_expired_tokens` and, as attempts come in, by `begin` itself; successful ones after 30.)

use std::time::{Duration, SystemTime};

use diesel::dsl::max;
use diesel::sql_types::Text;
use diesel::*;
use rand::RngExt;
use ring::digest::{digest, SHA256};
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::schema::auth_attempts;

/// What is being guessed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AttemptKind {
    /// A password at `Login`.
    Password,
    /// The `current_password` of `ResetPassword`.
    CurrentPassword,
    /// A one-time code sent to a phone or email.
    Code,
}

impl AttemptKind {
    fn as_str(self) -> &'static str {
        match self {
            AttemptKind::Password => "password",
            AttemptKind::CurrentPassword => "current_password",
            AttemptKind::Code => "code",
        }
    }

    /// Kinds that are guesses at the same secret, and so are counted together.
    fn counted_together(self) -> &'static [&'static str] {
        match self {
            AttemptKind::Password | AttemptKind::CurrentPassword => &["password", "current_password"],
            AttemptKind::Code => &["code"],
        }
    }

    /// `(window, failures allowed within it)` per subject: a short, strict one and a longer one that catches slow guessing.
    pub fn subject_limits(self) -> &'static [(Duration, i64)] {
        match self {
            AttemptKind::Password | AttemptKind::CurrentPassword => PASSWORD_LIMITS,
            AttemptKind::Code => CODE_LIMITS,
        }
    }

    /// `(window, failures allowed within it)` for one client, across all the subjects it tries.
    pub fn client_limit(self) -> (Duration, i64) {
        match self {
            AttemptKind::Password | AttemptKind::CurrentPassword => (Duration::from_secs(15 * 60), 20),
            AttemptKind::Code => (Duration::from_secs(15 * 60), 30),
        }
    }
}

const PASSWORD_LIMITS: &[(Duration, i64)] = &[(Duration::from_secs(15 * 60), 5), (Duration::from_secs(24 * 60 * 60), 20)];
// Each code already has its own cap of five wrong guesses; this is the cap over many codes. (Sends are limited separately: one a
// minute, ten an hour, per contact method.)
const CODE_LIMITS: &[(Duration, i64)] = &[(Duration::from_secs(60 * 60), 10), (Duration::from_secs(24 * 60 * 60), 30)];

/// A recorded attempt; hand it to [`succeeded`] if what was presented was right.
#[derive(Debug)]
pub struct Attempt {
    id: i64,
}

fn sha256_hex(text: &str) -> String {
    digest(&SHA256, text.as_bytes())
        .as_ref()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// What is being guessed at: `key` is what the ledger records (a hash), `lock` is what attempts at it serialize on.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Subject {
    key: String,
    lock: String,
}

impl Subject {
    /// The hashed key under which attempts at this subject are recorded.
    pub fn key(&self) -> &str {
        &self.key
    }
}

/// The subject for guesses at an account's passwords: the account itself if there is one (however it was named -- username or
/// id), otherwise the name that was tried, so a name that doesn't exist is limited just like one that does.
pub fn account_subject(user_id: Option<i64>, username: &str) -> Subject {
    let raw = match user_id {
        Some(id) => format!("account:{id}"),
        None => format!("name:{}", username.trim().to_lowercase()),
    };
    Subject { key: sha256_hex(&format!("rellm:auth-attempts:{raw}")), lock: format!("auth-attempts:{raw}") }
}

/// The subject for guesses at the codes sent to one contact method (its normalized `tel:`/`mailto:` value), whether or not any
/// account has it. Its lock is the one every other flow touching the contact method takes (`lock_contact_value`) -- the same key,
/// so that flows taking several locks always take them in the same order.
pub fn contact_subject(normalized_contact: &str) -> Subject {
    let contact = normalized_contact.trim().to_lowercase();
    Subject { key: sha256_hex(&format!("rellm:auth-attempts:contact:{contact}")), lock: format!("contact:{contact}") }
}

/// The key under which a client address is recorded (see `crate::auth::client_key`).
pub fn client_subject(address: &str) -> String {
    sha256_hex(&format!("rellm:auth-attempts:client:{address}"))
}

fn too_many_attempts() -> Status {
    Status::new(Code::ResourceExhausted, "too_many_attempts")
}

fn data_error(what: &str, e: &diesel::result::Error) -> Status {
    log::error!("Failed to {what}: {:?}", crate::logic::log_redaction::safe_error(e));
    Status::new(Code::Internal, "data_error")
}

/// Records an attempt of `kind` at `subject` (made from `client_key`, if known) and returns it -- or refuses with
/// `too_many_attempts`, recording nothing, if that subject or client has used up its allowance.
pub fn begin(
    conn: &mut PgPooledConnection,
    kind: AttemptKind,
    subject: &Subject,
    user_id: Option<i64>,
    client_key: Option<&str>,
) -> Result<Attempt, Status> {
    let allowed: Result<Option<i64>, diesel::result::Error> = conn.transaction(|conn| {
        // One guess at a time per subject, whatever its kind: serializes the count below with the insert.
        sql_query("SELECT pg_advisory_xact_lock(hashtext($1))")
            .bind::<Text, _>(&subject.lock)
            .execute(conn)?;
        let subject_key = subject.key.as_str();
        // And, where clients are told apart, one at a time per client as well -- or concurrent guesses at *different* accounts from
        // one client would each read the same client count. Always taken after the subject's lock, so lock order is the same everywhere.
        if let Some(client_key) = client_key {
            sql_query("SELECT pg_advisory_xact_lock(hashtext($1))")
                .bind::<Text, _>(format!("auth-attempts:client:{client_key}"))
                .execute(conn)?;
        }
        let now = SystemTime::now();
        let kinds = kind.counted_together();

        // Failures before the last success are forgiven.
        let last_success: Option<SystemTime> = auth_attempts::table
            .filter(auth_attempts::kind.eq_any(kinds))
            .filter(auth_attempts::subject_key.eq(subject_key))
            .filter(auth_attempts::succeeded.eq(true))
            .select(max(auth_attempts::attempted_at))
            .first(conn)?;
        for (window, allowed) in kind.subject_limits() {
            let since = (now - *window).max(last_success.unwrap_or(SystemTime::UNIX_EPOCH));
            let failures: i64 = auth_attempts::table
                .filter(auth_attempts::kind.eq_any(kinds))
                .filter(auth_attempts::subject_key.eq(subject_key))
                .filter(auth_attempts::succeeded.eq(false))
                .filter(auth_attempts::attempted_at.gt(since))
                .count()
                .get_result(conn)?;
            if failures >= *allowed {
                return Ok(None);
            }
        }
        if let Some(client_key) = client_key {
            let (window, allowed) = kind.client_limit();
            let failures: i64 = auth_attempts::table
                .filter(auth_attempts::kind.eq_any(kinds))
                .filter(auth_attempts::client_key.eq(client_key))
                .filter(auth_attempts::succeeded.eq(false))
                .filter(auth_attempts::attempted_at.gt(now - window))
                .count()
                .get_result(conn)?;
            if failures >= allowed {
                return Ok(None);
            }
        }
        let id = insert_into(auth_attempts::table)
            .values((
                auth_attempts::kind.eq(kind.as_str()),
                auth_attempts::subject_key.eq(subject_key),
                auth_attempts::client_key.eq(client_key),
                auth_attempts::user_id.eq(user_id),
            ))
            .returning(auth_attempts::id)
            .get_result::<i64>(conn)?;
        Ok(Some(id))
    });
    // About one attempt in a hundred also tidies up (outside the transaction, best effort, bounded).
    if rand::rng().random_range(0..100) == 0 {
        prune_old_failures(conn, 1000);
    }
    match allowed.map_err(|e| data_error("record an authentication attempt", &e))? {
        Some(id) => Ok(Attempt { id }),
        None => {
            log::warn!("Too many {} attempts; refusing", kind.as_str());
            Err(too_many_attempts())
        }
    }
}

/// What was presented was right: marks the attempt a success, so the subject's earlier failures stop counting.
pub fn succeeded(conn: &mut PgPooledConnection, attempt: &Attempt) {
    if let Err(e) = update(auth_attempts::table.find(attempt.id))
        .set(auth_attempts::succeeded.eq(true))
        .execute(conn)
    {
        log::warn!(
            "Failed to mark an authentication attempt as succeeded: {:?}",
            crate::logic::log_redaction::safe_error(&e)
        );
    }
}

/// How long a *failed* attempt is kept: the longest window anything counts over is a day, so a failure older than this is of no use.
pub const FAILURE_RETENTION: Duration = Duration::from_secs(2 * 24 * 60 * 60);
/// How long a *successful* attempt is kept (for the owner to review their account's sign-ins; bounded by real sign-ins).
pub const SUCCESS_RETENTION: Duration = Duration::from_secs(30 * 24 * 60 * 60);

/// Removes up to `limit` failed attempts older than [`FAILURE_RETENTION`]; returns how many went. Called by the `delete_expired_tokens`
/// job, and by [`begin`] now and then so the table stays bounded even where that job isn't running -- every attempt at an
/// account that doesn't exist is a row, and `Login` is public.
pub fn prune_old_failures(conn: &mut PgConnection, limit: i64) -> usize {
    sql_query(
        "DELETE FROM auth_attempts WHERE id IN \
         (SELECT id FROM auth_attempts WHERE NOT succeeded AND attempted_at < $1 LIMIT $2)",
    )
    .bind::<diesel::sql_types::Timestamp, _>(SystemTime::now() - FAILURE_RETENTION)
    .bind::<diesel::sql_types::BigInt, _>(limit)
    .execute(conn)
    .unwrap_or(0)
}
