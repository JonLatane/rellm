pub mod subdomain_web;

pub mod rocket_state;
pub use rocket_state::*;


// This module contains Rocket routes and handlers for the web interface.

pub mod cors;
pub mod headers;

pub mod catchers;
pub use catchers::*;

pub mod elm_web;
pub use elm_web::*;

pub mod spa_cache;

pub mod custom_css;
pub use custom_css::*;

pub mod elm_preview;
pub use elm_preview::*;
pub mod elm_pages;
pub use elm_pages::*;
pub mod elm_username_or_custom_tab;
pub mod federated_preview;
pub mod short_url_preview;
pub mod legacy_frontends;
pub use legacy_frontends::*;

pub mod main_index;
pub use main_index::*;

pub mod secure_redirect;
pub use secure_redirect::*;

pub mod robots_sitemap;
pub use robots_sitemap::*;

pub mod android_asset_links;
pub use android_asset_links::*;
pub mod apple_app_site_association;
pub use apple_app_site_association::*;

pub mod media;
pub use media::*;

pub mod media_streaming;

pub mod media_uploads;
pub use media_uploads::*;

pub mod media_hls;
pub use media_hls::*;

pub mod server_information;
pub use server_information::*;

pub mod external_cdn;
pub use external_cdn::*;

pub mod ical_subscription;
pub use ical_subscription::*;

pub mod rss_subscription;
pub use rss_subscription::*;

pub mod atom_subscription;
pub use atom_subscription::*;

pub mod email;
pub use email::*;

pub mod apple_webhook;
pub use apple_webhook::*;

pub mod stripe_webhook;
pub use stripe_webhook::*;

pub mod contact_integrations_webhook;
pub use contact_integrations_webhook::*;
