// use super::OperationType;
// use super::{validate_email, validate_phone, validate_username};
use std::collections::HashSet;

use base64::{prelude::BASE64_URL_SAFE_NO_PAD, Engine};
use tonic::{Code, Status};

// use crate::conversions::*;
use crate::protos::*;

/// The structural rules for a `CustomNavigationTabSet`, shared by `ConfigureServer` (`ServerConfiguration.custom_tabs`)
/// and `SaveSubdomainSettings` (`SubdomainSettings.custom_tabs`): the home page's target, distinct tab paths and
/// built-in targets, valid paths, and the reserved paths only pointing at their own tab. What only one of the two
/// allows (a subdomain has no People/Market tab) is checked by the caller.
/// The longest a DNS name can be.
const MAX_HOST_LENGTH: usize = 253;

pub fn validate_custom_tab_set(custom_tabs: &CustomNavigationTabSet) -> Result<(), Status> {
    // `CustomHomePage`'s own proto doc restricts `target` to only `HOME_TAB` (i.e.
    // unset/default), `EVENTS_TAB`, `POSTS_TAB`, or a `post_id` -- its `oneof` doesn't even
    // have a `PEOPLE_TAB`/`ABOUT_TAB`/`is_profile` branch to construct in the first place
    // (see `CustomHomePage.target`), so only `tab` needs narrowing here. The Elm admin editor
    // (`CustomTabsConfiguration.applyCustomTabs`/`UI.CustomNav.toProtoHome`, gated on
    // `UI.CustomNav.selectableHomeTargetKinds`) never constructs anything else, so this only
    // ever actually fires for a hand-edited/future-versioned config.
    if let Some(home) = custom_tabs.home.as_ref() {
        let home_target_ok = match home.target.as_ref() {
            None => true,
            Some(custom_home_page::Target::Tab(tab)) => {
                *tab == NavigationTab::HomeTab as i32
                    || *tab == NavigationTab::EventsTab as i32
                    || *tab == NavigationTab::PostsTab as i32
            }
            Some(custom_home_page::Target::PostId(_)) => true,
        };
        if !home_target_ok {
            return Err(Status::new(
                Code::InvalidArgument,
                "home_target_must_be_home_events_posts_tab_or_post_id",
            ));
        }
    }

    let mut seen_paths = HashSet::new();
    // Each built-in page (Posts, Events, Media, ...) may back at most one custom tab.
    let mut seen_tab_targets = HashSet::new();
    for tab in &custom_tabs.tabs {
        let is_profile_tab = matches!(
            tab.target.as_ref(),
            Some(custom_navigation_tab::Target::IsProfile(_))
        );
        super::validate_custom_tab_path(&tab.path, is_profile_tab)?;
        if !seen_paths.insert(tab.path.as_str()) {
            return Err(Status::new(
                Code::InvalidArgument,
                "custom_tab_paths_must_be_distinct",
            ));
        }

        if let Some(custom_navigation_tab::Target::Tab(builtin)) = tab.target.as_ref() {
            if !seen_tab_targets.insert(*builtin) {
                return Err(Status::new(
                    Code::InvalidArgument,
                    "custom_tab_targets_must_be_distinct",
                ));
            }
        }

        // "events", "posts", "people", "about", and "market" are reserved as top-level paths
        // (see `RESERVED_PATHS`/`CUSTOM_TAB_RESERVED_PATHS`), but still permitted as custom
        // tab paths since they're the predefined tabs' own paths. Make sure they're only ever
        // used to point to their matching `NavigationTab`, not remapped to a different tab
        // or a Post.
        let required_tab = match tab.path.as_str() {
            "events" => Some((NavigationTab::EventsTab, "events_path_must_point_to_events_tab")),
            "posts" => Some((NavigationTab::PostsTab, "posts_path_must_point_to_posts_tab")),
            "people" => Some((NavigationTab::PeopleTab, "people_path_must_point_to_people_tab")),
            "about" => Some((NavigationTab::AboutTab, "about_path_must_point_to_about_tab")),
            "market" => Some((NavigationTab::MarketTab, "market_path_must_point_to_market_tab")),
            "media" => Some((NavigationTab::MediaTab, "media_path_must_point_to_media_tab")),
            "video" | "videos" => Some((NavigationTab::VideoTab, "video_path_must_point_to_video_tab")),
            "audio" => Some((NavigationTab::AudioTab, "audio_path_must_point_to_audio_tab")),
            "images" => Some((NavigationTab::ImagesTab, "images_path_must_point_to_images_tab")),
            _ => None,
        };
        if let Some((required_tab, error_message)) = required_tab {
            if tab.target != Some(custom_navigation_tab::Target::Tab(required_tab as i32)) {
                return Err(Status::new(Code::InvalidArgument, error_message));
            }
        }
    }
    Ok(())
}

pub fn validate_configuration(config: &ServerConfiguration) -> Result<(), Status> {
    if let Some(apple) = config.market_settings.as_ref().and_then(|m| m.apple_config.as_ref()) {
        validate_apple_config(apple)?;
    }
    if let Some(custom_tabs) = config.custom_tabs.as_ref() {
        validate_custom_tab_set(custom_tabs)?;
    }

    if config.people_settings.as_ref().unwrap().default_visibility
        == Visibility::GlobalPublic as i32
        && !config
            .default_user_permissions
            .contains(&(Permission::PublishUsersGlobally as i32))
    {
        return Err(Status::new(
            Code::InvalidArgument,
            "global_public_users_require_PUBLISH_USERS_GLOBALLY_permission",
        ));
    }

    let external_edn_config = config.external_cdn_config.to_owned();
    let backend_host = external_edn_config.to_owned().map(|c| c.backend_host);
    let frontend_host = external_edn_config.map(|c| c.frontend_host);
    // A DNS name is at most 253 characters; the frontend address is repeated in every push notification's deep link, which
    // Apple limits to 4 KB in all (the push code still copes with an older, longer one already stored).
    if [&backend_host, &frontend_host].into_iter().flatten().any(|host| host.len() > MAX_HOST_LENGTH) {
        return Err(Status::new(Code::InvalidArgument, "client_domain_too_long"));
    }
    match (backend_host, frontend_host) {
        (None, None) => (),
        (Some(be), Some(fe)) if !be.is_empty() && !fe.is_empty() => (),
        _ => {
            return Err(Status::new(
                Code::InvalidArgument,
                "default_client_domain_cannot_be_empty",
            ))
        }
    }

    if let Some(web_push_config) = config.web_push_config.as_ref() {
        validate_vapid_public_key(&web_push_config.public_vapid_key)?;
        validate_vapid_private_key(&web_push_config.private_vapid_key)?;
    }

    // `ContactProtocol.supported_contact_protocols`'s own proto doc: the server enforces these
    // invariants by *erroring*, not silently dropping the offending entry -- an admin who checks
    // "Enable SMS Sending" without a configured provider, or "Enable Email Sending" without an
    // enabled email provider, gets a clear rejection back on save rather than a silent no-op.
    // Checked against the provider configs from this *same* request (not whatever's currently
    // stored) -- `SignInAndContactTab.elm` always resends the whole config it has loaded, so a
    // request that both disables an admin's only provider and still claims `CONTACT_PROTOCOL_TEL`
    // (or `_MAILTO`) is exactly the case this must catch.
    let sms_provider_enabled = config.twilio_config.as_ref().is_some_and(|c| c.twilio_enabled)
        || config.bird_config.as_ref().is_some_and(|c| c.bird_enabled)
        || config.telnyx_config.as_ref().is_some_and(|c| c.telnyx_enabled);
    let email_provider_enabled = config.postmark_config.as_ref().is_some_and(|c| c.postmark_enabled)
        || config.sendgrid_config.as_ref().is_some_and(|c| c.sendgrid_enabled)
        || config.mailgun_config.as_ref().is_some_and(|c| c.mailgun_enabled)
        || config
            .stalwart_config
            .as_ref()
            .is_some_and(|c| c.stalwart_sending_enabled);
    for protocol in &config.supported_contact_protocols {
        match ContactProtocol::try_from(*protocol) {
            Ok(ContactProtocol::Tel) if !sms_provider_enabled => {
                return Err(Status::new(
                    Code::FailedPrecondition,
                    "sms_contact_protocol_requires_a_configured_provider",
                ));
            }
            Ok(ContactProtocol::Mailto) if !email_provider_enabled => {
                return Err(Status::new(
                    Code::FailedPrecondition,
                    "email_contact_protocol_requires_a_configured_provider",
                ));
            }
            _ => {}
        }
    }

    validate_email_provider_fields(config)?;

    Ok(())
}

fn invalid(message: &'static str) -> Status {
    Status::new(Code::InvalidArgument, message)
}

/// A plausible bare email address: one `@`, a dotted domain, no whitespace/control characters or
/// header-smuggling punctuation. Blank is *not* valid here -- callers skip blank fields themselves.
pub fn looks_like_email_address(address: &str) -> bool {
    let Some((local, domain)) = address.split_once('@') else {
        return false;
    };
    let bad = |c: char| c.is_whitespace() || c.is_control() || matches!(c, '<' | '>' | ',' | ';' | '"' | '@');
    !local.is_empty()
        && domain.contains('.')
        && !domain.starts_with('.')
        && !domain.ends_with('.')
        && !local.chars().any(bad)
        && !domain.chars().any(bad)
}

fn is_valid_email_or_blank(address: &str) -> bool {
    address.is_empty() || looks_like_email_address(address)
}

fn is_http_url_or_blank(url: &str) -> bool {
    url.is_empty()
        || ((url.starts_with("http://") || url.starts_with("https://"))
            && !url.chars().any(|c| c.is_whitespace() || c.is_control()))
}

/// Shape checks for the email provider configs (secrets and "is it complete" are not checked
/// here -- an enabled-but-incomplete provider is simply not *available*, see
/// `logic::available_email_apis`).
fn validate_email_provider_fields(config: &ServerConfiguration) -> Result<(), Status> {
    if let Some(c) = config.postmark_config.as_ref() {
        if !is_valid_email_or_blank(c.postmark_from_address.trim()) {
            return Err(invalid("postmark_from_address_invalid"));
        }
    }
    if let Some(c) = config.sendgrid_config.as_ref() {
        if !is_valid_email_or_blank(c.sendgrid_from_address.trim()) {
            return Err(invalid("sendgrid_from_address_invalid"));
        }
        if !matches!(c.sendgrid_region.as_str(), "" | "eu") {
            return Err(invalid("sendgrid_region_invalid"));
        }
    }
    if let Some(c) = config.mailgun_config.as_ref() {
        if !is_valid_email_or_blank(c.mailgun_from_address.trim()) {
            return Err(invalid("mailgun_from_address_invalid"));
        }
        if !matches!(c.mailgun_region.as_str(), "" | "us" | "eu") {
            return Err(invalid("mailgun_region_invalid"));
        }
        let domain = c.mailgun_domain.trim();
        if !domain.chars().all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, '.' | '-' | '_')) {
            return Err(invalid("mailgun_domain_invalid"));
        }
    }
    if let Some(c) = config.stalwart_config.as_ref() {
        if !is_valid_email_or_blank(c.stalwart_from_address.trim()) {
            return Err(invalid("stalwart_from_address_invalid"));
        }
        if !(0..=65535).contains(&c.stalwart_smtp_port) {
            return Err(invalid("stalwart_smtp_port_invalid"));
        }
        let host = c.stalwart_smtp_host.trim();
        if host.chars().any(|ch| ch.is_whitespace() || ch.is_control() || matches!(ch, '/' | '@')) {
            return Err(invalid("stalwart_smtp_host_invalid"));
        }
        if !is_http_url_or_blank(c.stalwart_management_url.trim()) {
            return Err(invalid("stalwart_management_url_invalid"));
        }
    }
    Ok(())
}

/// A VAPID public key is a P-256 point in SEC1 uncompressed form -- `0x04` followed by 32-byte X
/// and Y coordinates, 65 bytes total, base64url-no-pad encoded (87 characters). Rejects anything
/// else up front, at save time, with a clear error -- confirmed in production: a corrupted paste
/// (a handful of characters from the *private* key, sitting right next to the public key in
/// `web-push generate-vapid-keys`'s own output, swept up in the same copy) saved successfully and
/// only surfaced later as a cryptic "applicationServerKey is not valid" browser error the moment
/// someone actually tried to subscribe.
fn validate_vapid_public_key(public_vapid_key: &str) -> Result<(), Status> {
    if public_vapid_key.is_empty() {
        // Not yet configured -- see `WebPushPublicKeyEditClicked`'s own initial blank pending
        // value, and `applyWebPushPrivateKey`'s `existingPublicKey` fallback.
        return Ok(());
    }
    let decoded = BASE64_URL_SAFE_NO_PAD
        .decode(public_vapid_key)
        .map_err(|_| Status::new(Code::InvalidArgument, "public_vapid_key_is_not_valid_base64url"))?;
    if decoded.len() != 65 || decoded[0] != 0x04 {
        return Err(Status::new(
            Code::InvalidArgument,
            "public_vapid_key_must_be_a_65_byte_uncompressed_p256_point",
        ));
    }
    Ok(())
}

/// A VAPID private key is the raw 32-byte P-256 scalar, base64url-no-pad encoded (43 characters).
/// Blank means "leave whatever's already stored alone" (see `configure_server`'s merge-on-blank
/// block) -- not validated here, since a blank incoming value is never actually what ends up
/// stored either way. A non-blank value that's the wrong shape, though, previously saved
/// successfully and only surfaced much later as either a production panic (`jwt_simple`'s bare
/// `assert_eq!` on the decoded byte count) or, once that crash was fixed to a graceful error
/// instead, a permanently and silently broken send (see `web_push::validate_private_vapid_key`'s
/// own doc comment for both) -- catching it here means neither ever happens.
fn validate_vapid_private_key(private_vapid_key: &str) -> Result<(), Status> {
    if private_vapid_key.is_empty() {
        return Ok(());
    }
    let decoded = BASE64_URL_SAFE_NO_PAD
        .decode(private_vapid_key)
        .map_err(|_| Status::new(Code::InvalidArgument, "private_vapid_key_is_not_valid_base64url"))?;
    if decoded.len() != 32 {
        return Err(Status::new(
            Code::InvalidArgument,
            "private_vapid_key_must_be_a_32_byte_p256_scalar",
        ));
    }
    Ok(())
}

/// An enabled `AppleConfig` needs the app's bundle identifier -- reverse-DNS-looking text (letters, digits, `.` and `-`).
fn validate_apple_config(apple: &AppleConfig) -> Result<(), Status> {
    let bundle_id = apple.apple_bundle_id.trim();
    if apple.apple_enabled && bundle_id.is_empty() {
        return Err(Status::new(Code::InvalidArgument, "apple_bundle_id_required"));
    }
    if bundle_id.len() > 155 || !bundle_id.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-')) {
        return Err(Status::new(Code::InvalidArgument, "invalid_apple_bundle_id"));
    }
    Ok(())
}
