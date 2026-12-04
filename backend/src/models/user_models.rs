use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::schema::{follows, subdomain_frontend_hosts, user_subdomains, users};

/// The ids of every user holding the `ADMIN` permission -- the people who can handle fulfillment of
/// Market orders (`UpdateMarketSubscription` and the Fulfillment tab require it), so who a new
/// `FulfillmentNote` is announced to (see `web_push::fulfillment_note_recipients`).
pub fn get_admin_user_ids(conn: &mut PgPooledConnection) -> Result<Vec<i64>, Status> {
    users::table
        .filter(users::permissions.contains(serde_json::json!([crate::protos::Permission::Admin.as_str_name()])))
        .select(users::id)
        .load::<i64>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_admin_users"))
}

pub fn get_user(user_id: i64, conn: &mut PgPooledConnection) -> Result<User, Status> {
    users::table
        .select(USER_COLUMNS)
        .filter(users::id.eq(user_id))
        .first::<User>(conn)
        .map_err(|_| Status::new(Code::NotFound, "user_not_found"))
}
pub fn get_author(user_id: i64, conn: &mut PgPooledConnection) -> Result<Author, Status> {
    users::table
        .select(AUTHOR_COLUMNS)
        .filter(users::id.eq(user_id))
        .first::<Author>(conn)
        .map_err(|_| Status::new(Code::NotFound, "user_not_found"))
}

/// Batched variant of `get_author` -- every `Author` for `user_ids`, in one query. Used wherever a
/// batch-attach step (e.g. `marshaling::build_ai_models_for_users`) needs several users'
/// `Author`s at once instead of one `get_author` call per row.
pub fn get_authors(user_ids: &[i64], conn: &mut PgPooledConnection) -> Vec<Author> {
    if user_ids.is_empty() {
        return vec![];
    }
    users::table
        .select(AUTHOR_COLUMNS)
        .filter(users::id.eq_any(user_ids))
        .load::<Author>(conn)
        .unwrap_or_default()
}

#[derive(Debug, Queryable, Identifiable, AsChangeset, Clone)]
// Diesel's `AsChangeset` otherwise skips `Option<T>` fields entirely (no `SET`
// clause at all) when they're `None`, rather than setting the column to
// `NULL` -- without this, `update_user.rs`'s `existing_user.avatar_media_id =
// None` (clearing a user's avatar) silently no-ops instead of persisting.
// Safe for every other `Option` field here (`email`, `phone`) too: every
// `.set(&existing_user)`/`.set(&user)` caller only ever reassigns fields it
// actually means to change, leaving the rest at whatever was just fetched --
// so a `None` reaching this changeset always means "actually `NULL` in the
// DB already", never "leave whatever's there alone".
#[diesel(treat_none_as_null = true)]
pub struct User {
    pub id: i64,
    pub username: String,
    pub password_salted_hash: String,
    pub real_name: String,
    pub email: Option<serde_json::Value>,
    pub phone: Option<serde_json::Value>,
    /// A serialized (by name) list of [crate::protos::Permission]s.
    pub permissions: serde_json::Value,
    pub avatar_media_id: Option<i64>,
    pub bio: String,
    pub visibility: String,
    pub moderation: String,
    pub default_follow_moderation: String,
    pub follower_count: i32,
    pub following_count: i32,
    pub group_count: i32,
    pub post_count: i32,
    pub event_count: i32,
    pub response_count: i32,
    pub created_at: SystemTime,
    pub updated_at: SystemTime,
    pub friend_count: i32,
    pub occasion_count: i32,
    pub media_storage_limit_bytes: Option<i64>,
    pub media_storage_bytes_used: i64,
    /// Whether the account has a password it can sign in with -- see `User.has_password`.
    pub has_password: bool,
    /// `PENDING` or `UNMODERATED` -- whether friends may tag the user without approval (`User.friend_tag_moderation`).
    /// Never part of this struct's whole-row `AsChangeset` write: an unrelated update (a moderator's, say) that read the
    /// row before the user changed their choice would otherwise write the stale value back. `update_user` writes it on
    /// its own, only when it is being changed.
    #[diesel(skip_update)]
    pub friend_tag_moderation: String,
}

/// Explicit column list for `users`, excluding `search_text` (a generated tsvector used only for
/// full-text search filtering/indexing - it has no corresponding field on `User` since it's never
/// read back into application code, mirroring `post_models::POST_COLUMNS`).
pub const USER_COLUMNS: (
    users::id,
    users::username,
    users::password_salted_hash,
    users::real_name,
    users::email,
    users::phone,
    users::permissions,
    users::avatar_media_id,
    users::bio,
    users::visibility,
    users::moderation,
    users::default_follow_moderation,
    users::follower_count,
    users::following_count,
    users::group_count,
    users::post_count,
    users::event_count,
    users::response_count,
    users::created_at,
    users::updated_at,
    users::friend_count,
    users::occasion_count,
    users::media_storage_limit_bytes,
    users::media_storage_bytes_used,
    users::has_password,
    users::friend_tag_moderation,
) = (
    users::id,
    users::username,
    users::password_salted_hash,
    users::real_name,
    users::email,
    users::phone,
    users::permissions,
    users::avatar_media_id,
    users::bio,
    users::visibility,
    users::moderation,
    users::default_follow_moderation,
    users::follower_count,
    users::following_count,
    users::group_count,
    users::post_count,
    users::event_count,
    users::response_count,
    users::created_at,
    users::updated_at,
    users::friend_count,
    users::occasion_count,
    users::media_storage_limit_bytes,
    users::media_storage_bytes_used,
    users::has_password,
    users::friend_tag_moderation,
);

pub const AUTHOR_COLUMNS: (
    users::id,
    users::username,
    users::avatar_media_id,
    users::real_name,
    users::permissions,
) = (
    users::id,
    users::username,
    users::avatar_media_id,
    users::real_name,
    users::permissions,
);

#[derive(Debug, Queryable, Identifiable, AsChangeset, Clone)]
#[diesel(table_name = users)]
pub struct Author {
    pub id: i64,
    pub username: String,
    pub avatar_media_id: Option<i64>,
    pub real_name: String,
    pub permissions: serde_json::Value,
}

#[derive(Debug, Queryable, Identifiable, AsChangeset, Clone)]
pub struct Follow {
    pub id: i64,
    pub user_id: i64,
    pub target_user_id: i64,
    pub target_user_moderation: String,
    pub created_at: SystemTime,
    pub updated_at: SystemTime,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = follows)]
pub struct NewFollow {
    pub user_id: i64,
    pub target_user_id: i64,
    pub target_user_moderation: String,
}

/// The small, public-ish part of a user's Rellm Subdomain state, stored in `user_subdomains` (see
/// `migrations/2026-11-29-000100_subdomain_settings_own_table`): the label they hold, whether an admin enabled it for
/// them, the three sharing toggles, and the site's own name/short name/description/navigation. The stylesheet
/// (`user_subdomains.custom_css`, up to 64 KiB) is deliberately not here -- `get_subdomain_custom_css` loads it only where it is served. A user with no `user_subdomains` row has
/// the `Default` -- nothing held, granted or shared.
#[derive(Queryable, Clone, Debug, Default, PartialEq, Eq)]
pub struct UserSubdomainSummary {
    pub id: i64,
    pub subdomain: Option<String>,
    pub subdomain_granted_by_admin: bool,
    pub subdomain_share_followers: bool,
    pub subdomain_share_following: bool,
    pub subdomain_share_friends: bool,
    /// The owner's own site name / short name / description (`SubdomainSettings.site_*`); `None` = never set.
    pub site_name: Option<String>,
    pub site_short_name: Option<String>,
    pub site_description: Option<String>,
    /// A serialized `CustomNavigationTabSet` (at most 12 tabs, see `logic::subdomain_site`); `None` = the default tabs.
    pub custom_tabs: Option<serde_json::Value>,
    /// A serialized `ServerLogo` / `ServerColors`, the site's own policies (shown after the server's), and its
    /// Countabilibar override (`SubdomainSettings.site_logo` ...); `None` = never set.
    pub site_logo: Option<serde_json::Value>,
    pub site_colors: Option<serde_json::Value>,
    pub site_privacy_policy: Option<String>,
    pub site_media_policy: Option<String>,
    pub disable_countabilibar: Option<bool>,
}

const SUBDOMAIN_SUMMARY_COLUMNS: (
    user_subdomains::user_id,
    user_subdomains::subdomain,
    user_subdomains::granted_by_admin,
    user_subdomains::share_followers,
    user_subdomains::share_following,
    user_subdomains::share_friends,
    user_subdomains::site_name,
    user_subdomains::site_short_name,
    user_subdomains::site_description,
    user_subdomains::custom_tabs,
    user_subdomains::site_logo,
    user_subdomains::site_colors,
    user_subdomains::site_privacy_policy,
    user_subdomains::site_media_policy,
    user_subdomains::disable_countabilibar,
) = (
    user_subdomains::user_id,
    user_subdomains::subdomain,
    user_subdomains::granted_by_admin,
    user_subdomains::share_followers,
    user_subdomains::share_following,
    user_subdomains::share_friends,
    user_subdomains::site_name,
    user_subdomains::site_short_name,
    user_subdomains::site_description,
    user_subdomains::custom_tabs,
    user_subdomains::site_logo,
    user_subdomains::site_colors,
    user_subdomains::site_privacy_policy,
    user_subdomains::site_media_policy,
    user_subdomains::disable_countabilibar,
);

/// The user holding the subdomain `label`, if any (an index probe on `idx_user_subdomains_subdomain`). Holding the label is not
/// the same as being entitled to it -- see `logic::subdomains::is_enabled`.
pub fn get_user_by_subdomain_label(label: &str, conn: &mut PgPooledConnection) -> Result<Option<User>, Status> {
    users::table
        .inner_join(user_subdomains::table)
        .select(USER_COLUMNS)
        .filter(user_subdomains::subdomain.eq(label))
        .first::<User>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Failed to look up a subdomain: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_user")
        })
}

/// A user's claim on a custom frontend domain (`subdomain_frontend_hosts`): the domain, the random token whose `TXT` record
/// proves it (`logic::domain_verification`), and whether that proof has been seen. A pending claim is stored and shown to its
/// owner but never serves anything.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FrontendHostClaim {
    pub host: String,
    pub verification_token: String,
    pub verified: bool,
}

type ClaimRow = (i64, String, String, Option<std::time::SystemTime>);

fn claim_from_row((_, host, verification_token, verified_at): ClaimRow) -> FrontendHostClaim {
    FrontendHostClaim { host, verification_token, verified: verified_at.is_some() }
}

/// The user whose *verified* claim on `host` (lower case) this is (a primary-key probe on `subdomain_frontend_hosts`) -- what
/// resolves a request's `Host` to a subdomain. A pending claim never matches. Like `get_user_by_subdomain_label`, holding it
/// is not being entitled to it.
pub fn get_user_by_subdomain_frontend_host(host: &str, conn: &mut PgPooledConnection) -> Result<Option<User>, Status> {
    users::table
        .inner_join(subdomain_frontend_hosts::table)
        .filter(subdomain_frontend_hosts::host.eq(host))
        .filter(subdomain_frontend_hosts::verified_at.is_not_null())
        .select(USER_COLUMNS)
        .first::<User>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Failed to look up a subdomain frontend host: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_user")
        })
}

/// Whoever has claimed `host` (lower case), verified or not, and whether the claim is verified -- for deciding whether a new
/// claim may replace it.
pub fn get_holder_of_subdomain_frontend_host(
    host: &str,
    conn: &mut PgPooledConnection,
) -> Result<Option<(User, bool)>, Status> {
    users::table
        .inner_join(subdomain_frontend_hosts::table)
        .filter(subdomain_frontend_hosts::host.eq(host))
        .select((USER_COLUMNS, subdomain_frontend_hosts::verified_at.is_not_null()))
        .first::<(User, bool)>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Failed to look up a subdomain frontend host: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_user")
        })
}

/// The custom frontend domain claims of `user_ids` (those that have one), in one query.
pub fn get_subdomain_frontend_hosts(
    user_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<std::collections::HashMap<i64, FrontendHostClaim>, Status> {
    subdomain_frontend_hosts::table
        .filter(subdomain_frontend_hosts::user_id.eq_any(user_ids))
        .select((
            subdomain_frontend_hosts::user_id,
            subdomain_frontend_hosts::host,
            subdomain_frontend_hosts::verification_token,
            subdomain_frontend_hosts::verified_at,
        ))
        .load::<ClaimRow>(conn)
        .map(|rows| rows.into_iter().map(|row| (row.0, claim_from_row(row))).collect())
        .map_err(|e| {
            log::error!("Failed to load subdomain frontend hosts: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_users")
        })
}

/// `get_subdomain_frontend_hosts` for one user.
pub fn get_subdomain_frontend_host(user_id: i64, conn: &mut PgPooledConnection) -> Result<Option<FrontendHostClaim>, Status> {
    Ok(get_subdomain_frontend_hosts(&[user_id], conn)?.remove(&user_id))
}

/// `get_subdomain_summaries` for one user (`NotFound` if there is no such user).
pub fn get_subdomain_summary(user_id: i64, conn: &mut PgPooledConnection) -> Result<UserSubdomainSummary, Status> {
    get_subdomain_summaries(&[user_id], conn)?
        .into_iter()
        .next()
        .ok_or(Status::new(Code::NotFound, "user_not_found"))
}

/// The subdomain state of `user_ids` (those that exist), in two queries.
pub fn get_subdomain_summaries(
    user_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<UserSubdomainSummary>, Status> {
    let internal = |e: diesel::result::Error| {
        log::error!("Failed to load subdomain summaries: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_load_users")
    };
    let existing = users::table.filter(users::id.eq_any(user_ids)).select(users::id).load::<i64>(conn).map_err(internal)?;
    let mut stored: std::collections::HashMap<i64, UserSubdomainSummary> = user_subdomains::table
        .filter(user_subdomains::user_id.eq_any(user_ids))
        .select(SUBDOMAIN_SUMMARY_COLUMNS)
        .load::<UserSubdomainSummary>(conn)
        .map_err(internal)?
        .into_iter()
        .map(|summary| (summary.id, summary))
        .collect();
    Ok(existing
        .into_iter()
        .map(|id| stored.remove(&id).unwrap_or(UserSubdomainSummary { id, ..Default::default() }))
        .collect())
}

/// A user's stored `CustomCSSConfiguration` (as JSON, `custom_css` text included), if they ever set one.
pub fn get_subdomain_custom_css(
    user_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<Option<serde_json::Value>, Status> {
    user_subdomains::table
        .filter(user_subdomains::user_id.eq(user_id))
        .select(user_subdomains::custom_css)
        .first::<Option<serde_json::Value>>(conn)
        .optional()
        .map(Option::flatten)
        .map_err(|e| {
            log::error!("Failed to load a subdomain stylesheet: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_user")
        })
}
