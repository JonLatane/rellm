mod custom_css;
pub use custom_css::*;

pub mod media_stars;
pub mod stars;

mod tags;
pub use tags::*;

pub mod inbox;
pub mod inbox_dispatcher;

mod text_search_logic;
pub use text_search_logic::*;

mod moderation_logic;
pub use moderation_logic::*;

mod visibility_logic;
pub use visibility_logic::*;

mod sync_sources;
pub use sync_sources::*;

pub(crate) mod http_client;

mod geocoding;
pub use geocoding::*;

mod server_storage_usage;
pub use server_storage_usage::*;

mod cluster_lock;
pub use cluster_lock::*;

mod sync_destinations;
pub use sync_destinations::*;

pub mod auth_throttle;

pub mod mastodon_oauth;

pub mod policies;

pub mod device_names;
pub mod sign_in_codes;

mod contact_methods;
pub use contact_methods::*;

pub mod contact_integrations_status;

pub mod ci_cleanup;

mod users;
pub use users::*;

mod media;
pub use media::*;

mod ai;
pub use ai::*;

mod market;
pub use market::*;

pub mod domain_verification;
pub mod subdomain_site;
pub mod subdomains;

pub(crate) use contact_methods::{bird_sms, telnyx_sms, twilio_sms};
// Reached directly only by specs (`tests/email_providers_tests.rs`).
#[cfg(test)]
#[allow(unused_imports)] // the `rellm` bin's duplicate module tree has no specs that use these
pub(crate) use contact_methods::{mailgun_email, sendgrid_email, stalwart_email};
pub(crate) use market::stripe_payments;

pub mod log_redaction;
pub mod embeddings;
