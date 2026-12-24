extern crate diesel;
extern crate rellm;
use diesel::*;
use rellm::logic::update_all_counts;
use rellm::schema::users;
use rellm::{db_connection, init_bin_logging, init_crypto};

pub fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Updating User counts...");
    log::info!("Connecting to DB...");
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");

    let user_ids = users::table
        .select(users::id)
        .order(users::id)
        .load::<i64>(&mut conn)
        .expect("Failed to load User ids");
    log::info!("{} User(s) to update.", user_ids.len());

    // A failure names the User by its place in ascending ID order rather than by the ID itself.
    for (index, user_id) in user_ids.into_iter().enumerate() {
        if let Err(e) = update_all_counts(user_id, &mut conn) {
            log::error!(
                "Failed to update counts for User #{} in ID order: {:?}. Proceeding through remaining Users.",
                index + 1,
                rellm::logic::log_redaction::safe_error(&e)
            );
        }
    }
    log::info!("Done Updating User counts.");
}
