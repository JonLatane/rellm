use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::{subdomain_site, subdomains, validate_custom_css_configuration};
use crate::models;
use crate::protos::*;
use crate::schema::user_subdomains;

/// *Authenticated*, the caller's own subdomain only. Saves the user-editable part of their Rellm Subdomain -- the
/// `share_content_from_*` toggles, `custom_css_configuration`, `custom_frontend_host`, and the site's own `site_name`,
/// `site_short_name`, `site_description` and `custom_tabs` -- and nothing else (`subdomain_of`/`subdomain` are
/// server-assigned and ignored). The subdomain must be enabled (a subscription in force, or an admin's grant). The CSS
/// is validated exactly like `ConfigureCustomCSS`; an unset `custom_css` keeps the stored text, and no
/// `custom_css_configuration` at all keeps the stored stylesheet settings. An unset `custom_frontend_host` keeps the
/// stored domain, `""` clears it, anything else is validated and claimed (`subdomains::set_custom_frontend_host`). The
/// name, short name and description keep when unset and clear when blank (`subdomain_site::text_change`); `custom_tabs`
/// keeps when unset (`subdomain_site::validate_site_tabs` for the rest). Everything is validated before anything is
/// written, and the writes are one transaction: a refused part saves nothing.
pub fn save_subdomain_settings(
    request: SaveSubdomainSettingsRequest,
    current_user: &models::User,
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
                log::error!("Failed to serialize CustomCSSConfiguration: {:?}", e);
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
                subdomain_site::stored_tabs(tabs)
                    .map(|tabs| {
                        serde_json::to_value(tabs).map_err(|e| {
                            log::error!("Failed to serialize CustomNavigationTabSet: {:?}", e);
                            Status::new(Code::Internal, "failed_to_serialize_details")
                        })
                    })
                    .transpose()?,
            )
        }
    };

    subdomains::in_transaction(conn, |conn| {
        // The owner's own frontend domain: unset keeps it, an empty string clears it. Inside the transaction (a
        // savepoint of it), so a refusal (invalid, reserved, taken) -- or a failure below -- saves nothing.
        if let Some(requested) = incoming.custom_frontend_host.as_deref() {
            subdomains::set_custom_frontend_host(current_user, requested, conn)?;
        }
        // What a `Keep` keeps is read under the user's row lock, so two saves of different parts (the About tab's name,
        // the Theme tab's tabs) racing each other can't write back each other's stale copy.
        subdomains::lock_user_row(current_user.id, conn)?;
        let stored = models::get_subdomain_summary(current_user.id, conn)?;
        write_settings(
            current_user,
            &stored,
            request.keep_sharing_settings,
            &incoming,
            css_json,
            site_name.apply(stored.site_name.clone()),
            site_short_name.apply(stored.site_short_name.clone()),
            site_description.apply(stored.site_description.clone()),
            custom_tabs_json,
            conn,
        )
    })?;

    subdomains::invalidate_cache();
    let frontend_host = models::get_subdomain_frontend_host(current_user.id, conn)?;
    Ok(subdomains::user_subdomain_proto(&models::get_subdomain_summary(current_user.id, conn)?, subscribed, frontend_host))
}

/// The writes of `save_subdomain_settings`, all in the caller's transaction.
#[allow(clippy::too_many_arguments)]
fn write_settings(
    current_user: &models::User,
    summary: &models::UserSubdomainSummary,
    keep_sharing_settings: bool,
    incoming: &SubdomainSettings,
    css_json: Option<serde_json::Value>,
    site_name: Option<String>,
    site_short_name: Option<String>,
    site_description: Option<String>,
    custom_tabs_json: Option<Option<serde_json::Value>>,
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
    diesel::insert_into(user_subdomains::table)
        .values((
            user_subdomains::user_id.eq(current_user.id),
            user_subdomains::share_followers.eq(followers),
            user_subdomains::share_following.eq(following),
            user_subdomains::share_friends.eq(friends),
            user_subdomains::site_name.eq(site_name.clone()),
            user_subdomains::site_short_name.eq(site_short_name.clone()),
            user_subdomains::site_description.eq(site_description.clone()),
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
        ))
        .execute(conn)
        .map_err(|e| {
            log::error!("Failed to save subdomain settings: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_update_user")
        })?;
    // No stylesheet sent at all -> the stored one is untouched.
    if let Some(css_json) = css_json {
        diesel::insert_into(user_subdomains::table)
            .values((user_subdomains::user_id.eq(current_user.id), user_subdomains::custom_css.eq(Some(css_json.clone()))))
            .on_conflict(user_subdomains::user_id)
            .do_update()
            .set(user_subdomains::custom_css.eq(Some(css_json)))
            .execute(conn)
            .map_err(|e| {
                log::error!("Failed to save subdomain stylesheet: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "failed_to_update_user")
            })?;
    }
    // No navigation sent at all -> the stored one is untouched.
    if let Some(tabs_json) = custom_tabs_json {
        diesel::insert_into(user_subdomains::table)
            .values((user_subdomains::user_id.eq(current_user.id), user_subdomains::custom_tabs.eq(tabs_json.clone())))
            .on_conflict(user_subdomains::user_id)
            .do_update()
            .set(user_subdomains::custom_tabs.eq(tabs_json))
            .execute(conn)
            .map_err(|e| {
                log::error!("Failed to save subdomain navigation: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "failed_to_update_user")
            })?;
    }
    Ok(())
}
