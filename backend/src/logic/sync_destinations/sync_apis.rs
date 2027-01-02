//! Where each network's API is, and which of them a destination's posts go to.

use tonic::{Code, Status};

use super::*;
use crate::db_connection::PgPooledConnection;
use crate::marshaling::destination_configuration_to_proto;
use crate::models;
use crate::protos::sync_destination::Configuration;

/// The addresses of the networks' APIs. `Default` is the real ones; specs pass servers of their own.
pub struct SyncApis {
    pub facebook: String,
    pub threads: String,
    pub x_twitter: String,
    pub bluesky: String,
    /// The address of a Mastodon instance's API, from its host.
    pub mastodon: Box<dyn Fn(&str) -> String>,
}

impl Default for SyncApis {
    fn default() -> Self {
        SyncApis {
            facebook: "https://graph.facebook.com".to_string(),
            threads: "https://graph.threads.net".to_string(),
            x_twitter: "https://api.x.com".to_string(),
            bluesky: "https://bsky.social".to_string(),
            mastodon: Box::new(|host| format!("https://{host}")),
        }
    }
}

impl SyncApis {
    /// Posts `message` to `destination`, on whichever network it is: the new post's ID there and its address.
    pub fn post(
        &self,
        destination: &models::SyncDestination,
        message: &SyncMessage,
        conn: &mut PgPooledConnection,
    ) -> Result<(String, String), Status> {
        match destination_configuration_to_proto(&destination.configuration) {
            Some(Configuration::FacebookPage(_)) => post_to_page_at(&self.facebook, destination, message),
            Some(Configuration::InstagramAccount(_)) => post_to_instagram_at(&self.facebook, destination, message),
            Some(Configuration::MastodonAccount(account)) => {
                post_status_at(&(self.mastodon)(&account.instance_host), destination, message)
            }
            Some(Configuration::BlueskyAccount(_)) => post_record_at(&self.bluesky, destination, message),
            Some(Configuration::XTwitterAccount(_)) => {
                let (client_id, client_secret) = server_x_twitter_app_credentials(conn)?;
                post_tweet_at(&self.x_twitter, &client_id, &client_secret, destination, message, conn)
            }
            Some(Configuration::ThreadsAccount(_)) => post_thread_at(&self.threads, destination, message),
            None => Err(Status::new(Code::FailedPrecondition, "sync_destination_not_configured")),
        }
    }
}
