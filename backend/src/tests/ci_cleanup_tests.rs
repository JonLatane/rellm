//! Specs for `logic::ci_cleanup`: the `ci_cleanup` binary only ever deletes the e2e simulation videos' own throwaway users.

use std::time::{Duration, SystemTime};

use diesel::prelude::*;

use crate::logic::ci_cleanup::{find_ci_users, has_ci_password, is_ci_throwaway_username, CI_PASSWORD};
use crate::schema::users;
use crate::tests::factories::*;

#[test]
fn only_the_simulations_throwaway_usernames_match() {
    for ok in ["ci_author_mx2qe1wh", "ci_tagee_mx2qe1wh", "ci_author_abcd", "ci_tagee_0123456789abcdef"] {
        assert!(is_ci_throwaway_username(ok), "{ok}");
    }
    for bad in [
        "", "ci_author_", "ci_author_abc", "ci_author_Mx2qe1wh", "ci_author_mx2-qe1wh", "ci_author_mx2qe1wh_",
        "ci_author_0123456789abcdefg", "ci_authors_mx2qe1wh", "xci_author_mx2qe1wh", "ci_admin_mx2qe1wh", "demo_admin", "regular_mx2qe1wh",
    ] {
        assert!(!is_ci_throwaway_username(bad), "{bad}");
    }
}

#[test]
fn a_user_is_only_a_candidate_with_the_ci_name_and_the_ci_password_and_old_enough() {
    let mut conn = test_conn();
    conn.test_transaction::<_, diesel::result::Error, _>(|conn| {
        let ci_hash = bcrypt::hash(CI_PASSWORD, 4).unwrap();
        let other_hash = bcrypt::hash("somebody-elses-password", 4).unwrap();
        let with_hash = |conn: &mut crate::db_connection::PgPooledConnection, name: &str, hash: &str| {
            let user = create_user(conn, name);
            diesel::update(users::table.filter(users::id.eq(user.id))).set(users::password_salted_hash.eq(hash)).execute(conn).unwrap();
            user
        };
        let author = with_hash(conn, "ci_author_zzz11111", &ci_hash);
        let tagee = with_hash(conn, "ci_tagee_zzz22222", &ci_hash);
        // A real person who happens to have a CI-shaped name (but their own password), and CI-password accounts with other names.
        with_hash(conn, "ci_author_zzz33333", &other_hash);
        with_hash(conn, "demo_admin_zzz", &ci_hash);
        with_hash(conn, "ci_something_zzz44444", &ci_hash);

        assert!(has_ci_password(&crate::models::get_user(author.id, conn).unwrap()));

        let now = SystemTime::now();
        // Created just now: a run in progress keeps its users...
        assert!(find_ci_users(conn, Duration::from_secs(3600), now)?.iter().all(|u| u.id != author.id && u.id != tagee.id));
        // ...and an hour later they are leftovers -- exactly the two.
        let mut found: Vec<String> =
            find_ci_users(conn, Duration::from_secs(3600), now + Duration::from_secs(7200))?.into_iter().map(|u| u.username).collect();
        found.sort();
        assert_eq!(found, vec!["ci_author_zzz11111".to_string(), "ci_tagee_zzz22222".to_string()]);
        Ok(())
    });
}
