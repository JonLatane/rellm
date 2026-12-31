//! Specs for the limits on guessing passwords and codes (`logic::auth_throttle`) as `Login` applies them: password login
//! (per account, and the same for names that don't exist), the ledger that records every attempt, and the one budget
//! SMS/email codes share however they are submitted.

use std::time::{Duration, SystemTime};

use diesel::prelude::*;
use diesel::Connection;
use tonic::{Code, Status};

use crate::logic::auth_throttle::{self, AttemptKind};
use crate::protos::*;
use crate::rpcs::login_at;
use crate::schema::{auth_attempts, users};
use crate::tests::factories::*;

type Conn = crate::db_connection::PgPooledConnection;

/// A fresh random password each time -- never a literal.
fn new_password() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

/// A user with a real password (bcrypt at its minimum cost -- the specs hash a lot).
fn user_with_password(conn: &mut Conn, username: &str) -> (crate::models::User, String) {
    let password = new_password();
    let user = create_user(conn, username);
    let user = diesel::update(users::table.find(user.id))
        .set((users::password_salted_hash.eq(bcrypt::hash(&password, 4).unwrap()), users::has_password.eq(true)))
        .returning(crate::models::USER_COLUMNS)
        .get_result::<crate::models::User>(conn)
        .unwrap();
    (user, password)
}

fn password_login(
    conn: &mut Conn,
    username: &str,
    password: &str,
    user_id: Option<String>,
) -> Result<RefreshTokenResponse, Status> {
    login_at(
        None,
        LoginRequest {
            request: Some(login_request::Request::UsernamePassword(UsernamePasswordLoginRequest {
                username: username.to_string(),
                password: password.to_string(),
                expires_at: None,
                device_name: None,
                user_id,
            })),
            code_challenge: None,
        },
        conn,
    )
}

fn wrong() -> String {
    new_password()
}

fn attempts_of(conn: &mut Conn, user_id: i64) -> Vec<(String, bool)> {
    auth_attempts::table
        .filter(auth_attempts::user_id.eq(user_id))
        .order(auth_attempts::id.asc())
        .select((auth_attempts::kind, auth_attempts::succeeded))
        .load(conn)
        .unwrap()
}

#[test]
fn five_wrong_passwords_lock_the_account_for_a_while_even_against_the_right_one() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, password) = user_with_password(conn, "lt_lock");
        for _ in 0..5 {
            let e = password_login(conn, "lt_lock", &wrong(), None).unwrap_err();
            assert_eq!((e.code(), e.message()), (Code::PermissionDenied, "invalid_username_or_password"));
        }
        let e = password_login(conn, "lt_lock", &password, None).unwrap_err();
        assert_eq!((e.code(), e.message()), (Code::ResourceExhausted, "too_many_attempts"));

        // Nothing was issued, and the refusal wasn't recorded as another attempt.
        let tokens: i64 = crate::schema::user_refresh_tokens::table
            .filter(crate::schema::user_refresh_tokens::user_id.eq(user.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(tokens, 0);
        assert_eq!(attempts_of(conn, user.id).len(), 5);
        Ok(())
    });
}

#[test]
fn a_right_password_forgives_the_failures_before_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (_user, password) = user_with_password(conn, "lt_forgive");
        for _ in 0..4 {
            password_login(conn, "lt_forgive", &wrong(), None).unwrap_err();
        }
        assert!(password_login(conn, "lt_forgive", &password, None).is_ok());
        // Four more are fine: the count started over.
        for _ in 0..4 {
            assert_eq!(password_login(conn, "lt_forgive", &wrong(), None).unwrap_err().message(), "invalid_username_or_password");
        }
        assert!(password_login(conn, "lt_forgive", &password, None).is_ok());
        Ok(())
    });
}

#[test]
fn logging_in_by_username_or_by_id_draws_on_one_budget() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        use crate::marshaling::ToProtoId;
        let (user, password) = user_with_password(conn, "lt_both");
        let id = user.id.to_proto_id();
        for i in 0..5 {
            // Alternating the way the account is named doesn't buy more guesses.
            let by_id = if i % 2 == 0 { Some(id.clone()) } else { None };
            password_login(conn, "lt_both", &wrong(), by_id).unwrap_err();
        }
        assert_eq!(password_login(conn, "lt_both", &password, Some(id)).unwrap_err().message(), "too_many_attempts");
        assert_eq!(password_login(conn, "lt_both", &password, None).unwrap_err().message(), "too_many_attempts");
        Ok(())
    });
}

#[test]
fn a_name_that_does_not_exist_is_limited_exactly_like_one_that_does() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let ghost = format!("lt_ghost_{}", uuid::Uuid::new_v4().simple());
        let subject = auth_throttle::account_subject(None, &ghost);
        // The same answer for a name nobody has as for a wrong password on a real account...
        let (_user, _pw) = user_with_password(conn, "lt_real_for_ghost");
        let real = password_login(conn, "lt_real_for_ghost", &wrong(), None).unwrap_err();
        let unknown = password_login(conn, &ghost, &wrong(), None).unwrap_err();
        assert_eq!((real.code(), real.message()), (unknown.code(), unknown.message()));
        // ...and the same lockout (four more attempts, recorded the quick way, bring it to five).
        for _ in 0..4 {
            auth_throttle::begin(conn, AttemptKind::Password, &subject, None).unwrap();
        }
        let locked = password_login(conn, &ghost, &wrong(), None).unwrap_err();
        assert_eq!((locked.code(), locked.message()), (Code::ResourceExhausted, "too_many_attempts"));
        Ok(())
    });
}

#[test]
fn every_attempt_is_recorded_without_the_name_that_was_tried() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, password) = user_with_password(conn, "lt_tracked_name");
        password_login(conn, "lt_tracked_name", &wrong(), None).unwrap_err();
        password_login(conn, "lt_tracked_name", &password, None).unwrap();
        assert_eq!(attempts_of(conn, user.id), vec![("password".to_string(), false), ("password".to_string(), true)]);

        // What is stored is a hash: not the username.
        let subject: String = auth_attempts::table
            .filter(auth_attempts::user_id.eq(user.id))
            .select(auth_attempts::subject_key)
            .first(conn)
            .unwrap();
        assert_eq!(subject.len(), 64);
        assert!(!subject.contains("lt_tracked_name"));
        Ok(())
    });
}

#[test]
fn slow_guessing_is_caught_by_the_day_long_window() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, password) = user_with_password(conn, "lt_slow");
        let subject = auth_throttle::account_subject(Some(user.id), "lt_slow");
        // Twenty failures, none in the last fifteen minutes: a guess every few minutes would never trip the short window.
        // (Inserted already aged -- going through `begin` they would trip it as they happen.)
        for _ in 0..20 {
            diesel::insert_into(auth_attempts::table)
                .values((
                    auth_attempts::kind.eq("password"),
                    auth_attempts::subject_key.eq(subject.key()),
                    auth_attempts::user_id.eq(user.id),
                    auth_attempts::attempted_at.eq(SystemTime::now() - Duration::from_secs(60 * 60)),
                ))
                .execute(conn)
                .unwrap();
        }
        assert_eq!(password_login(conn, "lt_slow", &password, None).unwrap_err().message(), "too_many_attempts");

        // A day on, they are history.
        diesel::update(auth_attempts::table.filter(auth_attempts::user_id.eq(user.id)))
            .set(auth_attempts::attempted_at.eq(SystemTime::now() - Duration::from_secs(25 * 60 * 60)))
            .execute(conn)
            .unwrap();
        assert!(password_login(conn, "lt_slow", &password, None).is_ok());
        Ok(())
    });
}

#[test]
fn guessing_at_login_and_at_reset_password_share_one_budget() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, password) = user_with_password(conn, "lt_shared");
        for _ in 0..3 {
            password_login(conn, "lt_shared", &wrong(), None).unwrap_err();
        }
        for _ in 0..2 {
            crate::rpcs::reset_password_keeping_session(
                ResetPasswordRequest { user_id: None, password: new_password(), current_password: Some(wrong()), verification_code: None },
                &user,
                None,
                conn,
            )
            .unwrap_err();
        }
        // Five wrong tries between them: both ways at the secret are shut.
        assert_eq!(password_login(conn, "lt_shared", &password, None).unwrap_err().message(), "too_many_attempts");
        let e = crate::rpcs::reset_password_keeping_session(
            ResetPasswordRequest { user_id: None, password: new_password(), current_password: Some(password), verification_code: None },
            &user,
            None,
            conn,
        )
        .unwrap_err();
        assert_eq!(e.message(), "too_many_attempts");
        Ok(())
    });
}

#[test]
fn passwords_and_codes_are_separate_budgets() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let contact = format!("tel:+1555{}", uuid::Uuid::new_v4().as_u128() % 10_000_000);
        let code_subject = auth_throttle::contact_subject(&contact);
        let (user, _pw) = user_with_password(conn, "lt_separate");
        let account = auth_throttle::account_subject(Some(user.id), "lt_separate");
        for _ in 0..10 {
            auth_throttle::begin(conn, AttemptKind::Code, &code_subject, None).unwrap();
        }
        // The contact's codes are used up; the account's passwords are not (and vice versa) -- someone locked out of one way in
        // still has the other.
        assert_eq!(auth_throttle::begin(conn, AttemptKind::Code, &code_subject, None).unwrap_err().message(), "too_many_attempts");
        assert!(auth_throttle::begin(conn, AttemptKind::Password, &account, Some(user.id)).is_ok());
        Ok(())
    });
}

#[test]
fn attempts_older_than_the_retention_are_pruned_and_recent_ones_kept() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "lt_prune");
        let row = |conn: &mut Conn, succeeded: bool, age_hours: u64| {
            diesel::insert_into(auth_attempts::table)
                .values((
                    auth_attempts::kind.eq("password"),
                    auth_attempts::subject_key.eq("prune-test"),
                    auth_attempts::user_id.eq(user.id),
                    auth_attempts::succeeded.eq(succeeded),
                    auth_attempts::attempted_at.eq(SystemTime::now() - Duration::from_secs(age_hours * 3600)),
                ))
                .execute(conn)
                .unwrap();
        };
        for _ in 0..5 {
            row(conn, false, 72); // three days old: no window looks that far back
        }
        row(conn, true, 72); // nor does a success forgive anything that old
        row(conn, false, 1); // a recent failure: still counts
        row(conn, true, 30); // a day-old success can still forgive failures from just before it
        let pruned = auth_throttle::prune_old_attempts(conn, 1000);
        assert!(pruned >= 6, "the old rows went ({pruned})");
        let left: Vec<(bool, bool)> = auth_attempts::table
            .filter(auth_attempts::user_id.eq(user.id))
            .order(auth_attempts::id.asc())
            .select((auth_attempts::succeeded, auth_attempts::attempted_at.gt(SystemTime::now() - Duration::from_secs(2 * 3600))))
            .load(conn)
            .unwrap();
        assert_eq!(left, vec![(false, true), (true, false)]);
        Ok(())
    });
}

#[test]
fn pruning_works_in_bounded_batches_until_nothing_old_is_left() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let subject = format!("batch-{}", uuid::Uuid::new_v4().simple());
        for _ in 0..5 {
            diesel::insert_into(auth_attempts::table)
                .values((
                    auth_attempts::kind.eq("code"),
                    auth_attempts::subject_key.eq(&subject),
                    auth_attempts::attempted_at.eq(SystemTime::now() - Duration::from_secs(3 * 24 * 3600)),
                ))
                .execute(conn)
                .unwrap();
        }
        let remaining = |conn: &mut Conn| -> i64 {
            auth_attempts::table.filter(auth_attempts::subject_key.eq(&subject)).count().get_result(conn).unwrap()
        };
        // `delete_expired_tokens` loops this until it returns 0; each pass takes no more than its limit.
        let mut passes = 0;
        loop {
            let took = auth_throttle::prune_old_attempts(conn, 2);
            assert!(took <= 2, "a pass takes at most its limit ({took})");
            // (Other old rows in the database may be taken first; they just make it take more passes.)
            passes += 1;
            if remaining(conn) == 0 || passes > 10_000 {
                break;
            }
        }
        assert_eq!(remaining(conn), 0);
        Ok(())
    });
}
