//! Counts every user's followers, posts and so on again.

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::logic::update_all_counts;
use crate::schema::users;

pub fn run(conn: &mut PgPooledConnection) {
    let user_ids = users::table
        .select(users::id)
        .order(users::id)
        .load::<i64>(conn)
        .expect("Failed to load User ids");
    log::info!("{} User(s) to update.", user_ids.len());

    // A failure names the User by its place in ascending ID order rather than by the ID itself.
    for (index, user_id) in user_ids.into_iter().enumerate() {
        if let Err(e) = update_all_counts(user_id, conn) {
            log::error!(
                "Failed to update counts for User #{} in ID order: {:?}. Proceeding through remaining Users.",
                index + 1,
                crate::logic::log_redaction::safe_error(&e)
            );
        }
    }
    log::info!("Done Updating User counts.");
}
