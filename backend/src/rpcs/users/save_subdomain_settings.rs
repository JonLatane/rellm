use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::{domain_verification, subdomain_site, subdomains, validate_custom_css_configuration};
use crate::models;
use crate::protos::*;
use crate::schema::user_subdomains;

/// *Authenticated*, the caller's own subdomain only. Saves the user-editable part of their Rellm Subdomain -- the
/// `share_content_from_*` toggles, `custom_css_configuration`, `custom_frontend_host`, and the site's own `site_name`,
/// `site_short_name`, `site_description`, `custom_tabs`, `site_logo`, `site_colors`, `site_privacy_policy`,
/// `site_media_policy` and `disable_countabilibar` -- and nothing else (`subdomain_of`/`subdomain` are
/// server-assigned and ignored). The subdomain must be enabled (a subscription in force, or an admin's grant). The CSS
/// is validated exactly like `ConfigureCustomCSS`; an unset `custom_css` keeps the stored text, and no
/// `custom_css_configuration` at all keeps the stored stylesheet settings. An unset `custom_frontend_host` keeps the
/// stored domain, `""` clears it, anything else is validated and claimed (`subdomains::set_custom_frontend_host`). The
/// name, short name, description and policies keep when unset and clear when blank (`subdomain_site::text_change`);
/// `custom_tabs`, `site_logo` and `site_colors` keep when unset (`subdomain_site::validate_site_tabs`, `logo_change` and
/// `colors_change` for the rest), as does `disable_countabilibar`. Everything is validated before anything is
/// written, and the writes are one transaction: a refused part saves nothing.
pub fn save_subdomain_settings(
    request: SaveSubdomainSettingsRequest,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<UserSubdomain, Status> {
    save_subdomain_settings_checking(request, current_user, &domain_verification::DnsTxtLookup, conn)
}

/// `save_subdomain_settings` with the DNS lookup behind a custom domain's proof of ownership given -- the real one in the
/// server's own use of it below, a fixed answer in specs. Holds `conn` throughout, so the server doesn't use this: it
/// calls `pending_frontend_host_claim`, awaits `domain_verification::prove` with no connection, and then
/// `save_subdomain_settings_proven` on a fresh one.
pub fn save_subdomain_settings_checking(
    request: SaveSubdomainSettingsRequest,
    current_user: &models::User,
    txt: &dyn domain_verification::TxtLookup,
    conn: &mut PgPooledConnection,
) -> Result<UserSubdomain, Status> {
    let proven_token = subdomains::proven_pending_claim(
        current_user,
        request.subdomain_settings.as_ref().and_then(|s| s.custom_frontend_host.as_deref()),
        txt,
        conn,
    )?;
    save_subdomain_settings_proven(request, current_user, proven_token, conn)
}

/// The caller's *pending* custom-domain claim, if this save re-sends that same domain -- i.e. asks the server to look for
/// its DNS challenge again. The caller proves it (`domain_verification::prove`) *without holding a database connection*,
/// then passes the claim's token to `save_subdomain_settings_proven` if it was found.
pub fn pending_frontend_host_claim(
    request: &SaveSubdomainSettingsRequest,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<Option<models::FrontendHostClaim>, Status> {
    subdomains::pending_claim_for(
        current_user,
        request.subdomain_settings.as_ref().and_then(|s| s.custom_frontend_host.as_deref()),
        conn,
    )
}

/// `save_subdomain_settings` once the DNS check is done: `proven_token` is the token of the caller's pending claim if (and
/// only if) its challenge was found.
pub fn save_subdomain_settings_proven(
    request: SaveSubdomainSettingsRequest,
    current_user: &models::User,
    proven_token: Option<String>,
    conn: &mut PgPooledConnection,
) -> Result<UserSubdomain, Status> {
    let incoming = request
        .subdomain_settings
        .ok_or_else(|| Status::new(Code::InvalidArgument, "subdomain_settings_required"))?;
    let summary = models::get_subdomain_summary(current_user.id, conn)?;
    let subscribed = subdomains::has_subscription(current_user.id, conn)?;
    if !(summary.subdomain_granted_by_admin || subscribed) {
        return Err(Status::new(Code::FailedPrecondition, "subdomain_not_enabled"));
    }

    let mut css = incoming.custom_css_configuration.clone();
    let stored_css_json = if css.is_some() { models::get_subdomain_custom_css(current_user.id, conn)? } else { None };
    if let Some(css) = css.as_mut() {
        if css.custom_css.is_none() {
            css.custom_css = stored_css_json
                .and_then(|v| serde_json::from_value::<CustomCssConfiguration>(v).ok())
                .and_then(|c| c.custom_css);
        }
        validate_custom_css_configuration(css, conn)?;
    }
    let css_json = css
        .map(|css| {
            serde_json::to_value(&css).map_err(|e| {
                log::error!("Failed to serialize CustomCSSConfiguration: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "failed_to_serialize_details")
            })
        })
        .transpose()?;

    // The site's own identity and navigation, validated before anything is written.
    let site_name = subdomain_site::site_name_change(incoming.site_name.as_deref())?;
    let site_short_name = subdomain_site::site_short_name_change(incoming.site_short_name.as_deref())?;
    let site_description = subdomain_site::site_description_change(incoming.site_description.as_deref())?;
    // `None` = keep what is stored; `Some(None)` = clear it (a set that customizes nothing is the default).
    let custom_tabs_json: Option<Option<serde_json::Value>> = match incoming.custom_tabs.as_ref() {
        None => None,
        Some(tabs) => {
            subdomain_site::validate_site_tabs(tabs, current_user.id, conn)?;
            Some(
                subdomain_site::stored_tabs(tabs, &subdomains::subdomain_tabs())
                    .map(|tabs| {
                        serde_json::to_value(tabs).map_err(|e| {
                            log::error!("Failed to serialize CustomNavigationTabSet: {:?}", crate::logic::log_redaction::safe_error(&e));
                            Status::new(Code::Internal, "failed_to_serialize_details")
                        })
                    })
                    .transpose()?,
            )
        }
    };
    let site_logo = subdomain_site::logo_change(incoming.site_logo.as_ref(), conn)?;
    let site_colors = subdomain_site::colors_change(incoming.site_colors.as_ref())?;
    let site_privacy_policy = subdomain_site::site_privacy_policy_change(incoming.site_privacy_policy.as_deref())?;
    let site_media_policy = subdomain_site::site_media_policy_change(incoming.site_media_policy.as_deref())?;

    let changes = SiteChanges {
        site_name,
        site_short_name,
        site_description,
        site_privacy_policy,
        site_media_policy,
        site_logo,
        site_colors,
        custom_tabs: custom_tabs_json,
        disable_countabilibar: incoming.disable_countabilibar,
    };

    subdomains::in_transaction(conn, |conn| {
        // The owner's own frontend domain: unset keeps it, an empty string clears it. Inside the transaction (a
        // savepoint of it), so a refusal (invalid, reserved, taken) -- or a failure below -- saves nothing.
        if let Some(requested) = incoming.custom_frontend_host.as_deref() {
            subdomains::set_custom_frontend_host(current_user, requested, proven_token.as_deref(), conn)?;
        }
        // What a `Keep` keeps is read under the user's row lock, so two saves of different parts (the About tab's name,
        // the Theme tab's tabs) racing each other can't write back each other's stale copy.
        subdomains::lock_user_row(current_user.id, conn)?;
        let stored = models::get_subdomain_summary(current_user.id, conn)?;
        write_settings(current_user, &stored, request.keep_sharing_settings, &incoming, css_json, changes, conn)
    })?;

    subdomains::invalidate_cache();
    let frontend_host = models::get_subdomain_frontend_host(current_user.id, conn)?;
    Ok(subdomains::user_subdomain_proto(&models::get_subdomain_summary(current_user.id, conn)?, subscribed, frontend_host))
}

/// The validated site-identity part of a save: each field is what `subdomain_site` made of what was sent -- a
/// `TextChange` (keep / clear / set) for text, a `JsonChange`-shaped `Option<Option<_>>` (unset / clear / set) for the
/// rest -- applied to what is stored under the user's row lock.
struct SiteChanges {
    site_name: subdomain_site::TextChange,
    site_short_name: subdomain_site::TextChange,
    site_description: subdomain_site::TextChange,
    site_privacy_policy: subdomain_site::TextChange,
    site_media_policy: subdomain_site::TextChange,
    site_logo: subdomain_site::JsonChange,
    site_colors: subdomain_site::JsonChange,
    custom_tabs: subdomain_site::JsonChange,
    /// Unset keeps the stored value.
    disable_countabilibar: Option<bool>,
}

/// `Some(change)` replaces what is `stored` (the inner `None` clears it); `None` keeps it.
fn keep_or<T>(change: Option<Option<T>>, stored: Option<T>) -> Option<T> {
    change.unwrap_or(stored)
}

fn failed(what: &'static str) -> impl Fn(diesel::result::Error) -> Status {
    move |e| {
        log::error!("Failed to save subdomain {what}: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_update_user")
    }
}

/// The writes of `save_subdomain_settings`, all in the caller's transaction.
fn write_settings(
    current_user: &models::User,
    summary: &models::UserSubdomainSummary,
    keep_sharing_settings: bool,
    incoming: &SubdomainSettings,
    css_json: Option<serde_json::Value>,
    changes: SiteChanges,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let (followers, following, friends) = if keep_sharing_settings {
        (summary.subdomain_share_followers, summary.subdomain_share_following, summary.subdomain_share_friends)
    } else {
        (
            incoming.share_content_from_followers,
            incoming.share_content_from_following,
            incoming.share_content_from_friends,
        )
    };
    let site_name = changes.site_name.apply(summary.site_name.clone());
    let site_short_name = changes.site_short_name.apply(summary.site_short_name.clone());
    let site_description = changes.site_description.apply(summary.site_description.clone());
    let site_privacy_policy = changes.site_privacy_policy.apply(summary.site_privacy_policy.clone());
    let site_media_policy = changes.site_media_policy.apply(summary.site_media_policy.clone());
    let site_logo = keep_or(changes.site_logo, summary.site_logo.clone());
    let site_colors = keep_or(changes.site_colors, summary.site_colors.clone());
    let disable_countabilibar = changes.disable_countabilibar.or(summary.disable_countabilibar);
    diesel::insert_into(user_subdomains::table)
        .values((
            user_subdomains::user_id.eq(current_user.id),
            user_subdomains::share_followers.eq(followers),
            user_subdomains::share_following.eq(following),
            user_subdomains::share_friends.eq(friends),
            user_subdomains::site_name.eq(site_name.clone()),
            user_subdomains::site_short_name.eq(site_short_name.clone()),
            user_subdomains::site_description.eq(site_description.clone()),
            user_subdomains::site_privacy_policy.eq(site_privacy_policy.clone()),
            user_subdomains::site_media_policy.eq(site_media_policy.clone()),
            user_subdomains::site_logo.eq(site_logo.clone()),
            user_subdomains::site_colors.eq(site_colors.clone()),
            user_subdomains::disable_countabilibar.eq(disable_countabilibar),
        ))
        .on_conflict(user_subdomains::user_id)
        .do_update()
        .set((
            user_subdomains::share_followers.eq(followers),
            user_subdomains::share_following.eq(following),
            user_subdomains::share_friends.eq(friends),
            user_subdomains::site_name.eq(site_name),
            user_subdomains::site_short_name.eq(site_short_name),
            user_subdomains::site_description.eq(site_description),
            user_subdomains::site_privacy_policy.eq(site_privacy_policy),
            user_subdomains::site_media_policy.eq(site_media_policy),
            user_subdomains::site_logo.eq(site_logo),
            user_subdomains::site_colors.eq(site_colors),
            user_subdomains::disable_countabilibar.eq(disable_countabilibar),
        ))
        .execute(conn)
        .map_err(failed("settings"))?;
    // No stylesheet sent at all -> the stored one is untouched.
    if let Some(css_json) = css_json {
        diesel::update(user_subdomains::table.filter(user_subdomains::user_id.eq(current_user.id)))
            .set(user_subdomains::custom_css.eq(Some(css_json)))
            .execute(conn)
            .map_err(failed("stylesheet"))?;
    }
    // No navigation sent at all -> the stored one is untouched.
    if let Some(tabs_json) = changes.custom_tabs {
        diesel::update(user_subdomains::table.filter(user_subdomains::user_id.eq(current_user.id)))
            .set(user_subdomains::custom_tabs.eq(tabs_json))
            .execute(conn)
            .map_err(failed("navigation"))?;
    }
    Ok(())
}
