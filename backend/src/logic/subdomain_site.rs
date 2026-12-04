//! A Rellm Subdomain's own site identity -- name, short name, description, logo, colors, policies -- and navigation tabs
//! (`SubdomainSettings.site_name`/`site_short_name`/`site_description`/`custom_tabs`/`site_logo`/..., see
//! `server_configuration.proto`):
//! what an owner may send (`SaveSubdomainSettings`) and how it is folded into the virtual `ServerConfiguration`
//! (`SubdomainContext::virtual_server_configuration`).
//!
//! Everything here is *public text the owner chose*: it is shown to every visitor, in the nav, the browser title, link
//! previews and the web app manifest, whatever the visibility of their profile -- which is also why every limit is
//! enforced on the way in, not on the way out.

use std::collections::{HashMap, HashSet};

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::{ToDbId, ToStringVisibility};
use crate::protos::*;
use crate::rpcs::validations::validate_custom_tab_set;
use crate::rpcs::PASSING_MODERATIONS;
use crate::schema::{media, media_filter, posts};

pub const MAX_SITE_NAME_CHARS: usize = 100;
pub const MAX_SITE_SHORT_NAME_CHARS: usize = 30;
pub const MAX_SITE_DESCRIPTION_CHARS: usize = 10_000;
pub const MAX_TABS: usize = 12;
pub const MAX_TAB_TITLE_CHARS: usize = 40;
pub const MAX_TAB_EMOJI_CHARS: usize = 16;
pub const MAX_PINNED_POSTS: usize = 10;
pub const MAX_POLICY_CHARS: usize = 20_000;

/// What an optional text field of `SaveSubdomainSettings` asks for.
#[derive(Debug, PartialEq, Eq)]
pub enum TextChange {
    /// Unset: leave the stored value alone.
    Keep,
    /// Empty (after trimming): back to the default (the owner's display name / username / bio).
    Clear,
    /// A new, trimmed value.
    Set(String),
}

impl TextChange {
    /// The column value after this change, given what is `stored` now.
    pub fn apply(self, stored: Option<String>) -> Option<String> {
        match self {
            TextChange::Keep => stored,
            TextChange::Clear => None,
            TextChange::Set(value) => Some(value),
        }
    }
}

/// Reads one optional text field: unset keeps, blank clears, otherwise the trimmed text -- at most `max_chars`
/// characters and free of control characters (`allow_newlines` lets Markdown keep its line breaks and tabs). The error
/// codes are `too_long`/`invalid` as given.
pub fn text_change(
    incoming: Option<&str>,
    max_chars: usize,
    allow_newlines: bool,
    too_long: &'static str,
    invalid: &'static str,
) -> Result<TextChange, Status> {
    let Some(raw) = incoming else {
        return Ok(TextChange::Keep);
    };
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(TextChange::Clear);
    }
    if trimmed.chars().count() > max_chars {
        return Err(Status::new(Code::InvalidArgument, too_long));
    }
    let allowed = |c: char| !c.is_control() || (allow_newlines && matches!(c, '\n' | '\r' | '\t'));
    if !trimmed.chars().all(allowed) {
        return Err(Status::new(Code::InvalidArgument, invalid));
    }
    Ok(TextChange::Set(trimmed.to_string()))
}

pub fn site_name_change(incoming: Option<&str>) -> Result<TextChange, Status> {
    text_change(incoming, MAX_SITE_NAME_CHARS, false, "site_name_too_long", "invalid_site_name")
}

pub fn site_short_name_change(incoming: Option<&str>) -> Result<TextChange, Status> {
    text_change(incoming, MAX_SITE_SHORT_NAME_CHARS, false, "site_short_name_too_long", "invalid_site_short_name")
}

pub fn site_description_change(incoming: Option<&str>) -> Result<TextChange, Status> {
    text_change(incoming, MAX_SITE_DESCRIPTION_CHARS, true, "site_description_too_long", "invalid_site_description")
}

pub fn site_privacy_policy_change(incoming: Option<&str>) -> Result<TextChange, Status> {
    text_change(incoming, MAX_POLICY_CHARS, true, "site_privacy_policy_too_long", "invalid_site_privacy_policy")
}

pub fn site_media_policy_change(incoming: Option<&str>) -> Result<TextChange, Status> {
    text_change(incoming, MAX_POLICY_CHARS, true, "site_media_policy_too_long", "invalid_site_media_policy")
}

/// The policy a subdomain shows: the server's own (accounts live on the server, so it always applies) followed, under a
/// rule, by the site's -- or just whichever of the two there is.
pub fn combined_policy(server: Option<String>, site: &Option<String>) -> Option<String> {
    let site = site.as_deref().map(str::trim).filter(|p| !p.is_empty());
    let server = server.filter(|p| !p.trim().is_empty());
    match (server, site) {
        (Some(server), Some(site)) => Some(format!("{}\n\n---\n\n{}", server.trim_end(), site)),
        (None, Some(site)) => Some(site.to_string()),
        (server, None) => server,
    }
}

/// What a `site_logo` / `site_colors` of `SaveSubdomainSettings` asks for, as the JSON to store: `None` = unset, keep
/// what is stored; `Some(None)` = clear it; `Some(Some(json))` = store this.
pub type JsonChange = Option<Option<serde_json::Value>>;

fn to_json<T: serde::Serialize>(value: &T) -> Result<serde_json::Value, Status> {
    serde_json::to_value(value).map_err(|e| {
        log::error!("Failed to serialize a subdomain setting: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_serialize_details")
    })
}

/// A logo as it would be stored: blank ids dropped, and a `ServerLogo` left with no id at all clears the stored one.
/// Every id must be an existing, `GLOBAL_PUBLIC` image -- the favicon, manifest icon and link-preview image are fetched
/// by anonymous visitors and crawlers.
pub fn logo_change(incoming: Option<&ServerLogo>, conn: &mut PgPooledConnection) -> Result<JsonChange, Status> {
    let Some(logo) = incoming else {
        return Ok(None);
    };
    let clean = |id: &Option<String>| id.as_deref().map(str::trim).filter(|id| !id.is_empty()).map(str::to_string);
    let logo = ServerLogo {
        square_media_id: clean(&logo.square_media_id),
        square_media_id_dark: clean(&logo.square_media_id_dark),
        wide_media_id: clean(&logo.wide_media_id),
        wide_media_id_dark: clean(&logo.wide_media_id_dark),
    };
    let ids: Vec<&str> = [&logo.square_media_id, &logo.square_media_id_dark, &logo.wide_media_id, &logo.wide_media_id_dark]
        .into_iter()
        .flatten()
        .map(String::as_str)
        .collect();
    if ids.is_empty() {
        return Ok(Some(None));
    }
    check_media_is_public(&ids, "subdomain_logo", conn)?;
    check_media_is_image(&ids, conn)?;
    Ok(Some(Some(to_json(&logo)?)))
}

/// `logo` with every media id that is not `GLOBAL_PUBLIC` *now* dropped (and `None` if none is left). The logo was public
/// when it was saved, but its owner can make the media private later, and the favicon / manifest icon / preview image
/// are served without a visibility check of their own -- so what a request resolves to is re-checked here (a query only
/// when the site has a logo, and resolution is cached for seconds).
pub fn only_public_logo(logo: Option<ServerLogo>, conn: &mut PgPooledConnection) -> Result<Option<ServerLogo>, Status> {
    let Some(logo) = logo else {
        return Ok(None);
    };
    let ids: Vec<i64> = [&logo.square_media_id, &logo.square_media_id_dark, &logo.wide_media_id, &logo.wide_media_id_dark]
        .into_iter()
        .flatten()
        .filter_map(|id| id.clone().to_db_id_or_err("media_id").ok())
        .collect();
    let public: HashSet<i64> = media::table
        .filter(media::id.eq_any(&ids))
        .filter(media::visibility.eq(Visibility::GlobalPublic.to_string_visibility()))
        .select(media::id)
        .load::<i64>(conn)
        .map_err(lookup_failed)?
        .into_iter()
        .collect();
    let keep = |id: Option<String>| id.filter(|id| id.clone().to_db_id_or_err("media_id").is_ok_and(|id| public.contains(&id)));
    let logo = ServerLogo {
        square_media_id: keep(logo.square_media_id),
        square_media_id_dark: keep(logo.square_media_id_dark),
        wide_media_id: keep(logo.wide_media_id),
        wide_media_id_dark: keep(logo.wide_media_id_dark),
    };
    let any = logo.square_media_id.is_some() || logo.square_media_id_dark.is_some() || logo.wide_media_id.is_some() || logo.wide_media_id_dark.is_some();
    Ok(any.then_some(logo))
}

/// The site's colors as they would be stored: a `ServerColors` with no color at all clears the stored ones.
pub fn colors_change(incoming: Option<&ServerColors>) -> Result<JsonChange, Status> {
    let Some(colors) = incoming else {
        return Ok(None);
    };
    let none_set = [colors.primary, colors.navigation, colors.author, colors.admin, colors.moderator].iter().all(Option::is_none);
    Ok(Some(if none_set { None } else { Some(to_json(colors)?) }))
}

/// The pages a one-user site has: what a tab may point at (besides a post). No People, Groups or Market -- they are
/// switched off on a subdomain (`virtual_server_configuration`) -- and no Home tab, which is the nav's own logo.
const ALLOWED_TAB_TARGETS: [NavigationTab; 7] = [
    NavigationTab::EventsTab,
    NavigationTab::PostsTab,
    NavigationTab::MediaTab,
    NavigationTab::VideoTab,
    NavigationTab::AudioTab,
    NavigationTab::ImagesTab,
    NavigationTab::AboutTab,
];

/// An incoming `custom_tabs` as it would be stored: `None` (clear the stored navigation) for a set that customizes
/// nothing -- no `home`, no `tabs`, the default style. A tab list that is exactly `default_tabs` is stored as *no* tab
/// list, so a site that saved the tabs it already had keeps following the default set as it changes, rather than freezing
/// a copy of today's.
pub fn stored_tabs(tabs: &CustomNavigationTabSet, default_tabs: &CustomNavigationTabSet) -> Option<CustomNavigationTabSet> {
    let mut tabs = tabs.clone();
    if tabs.tabs == default_tabs.tabs {
        tabs.tabs.clear();
    }
    let customizes_nothing = tabs.home.is_none() && tabs.tabs.is_empty() && tabs.tab_style == 0;
    (!customizes_nothing).then_some(tabs)
}

/// Everything about `tabs` a subdomain owner may not get wrong: the generic rules (`validate_custom_tab_set`), then the
/// one-user-site rules -- see `SubdomainSettings.custom_tabs`. Posts must be the `owner_id`'s own and media
/// `GLOBAL_PUBLIC`. Reads the database only for the posts and media it names.
pub fn validate_site_tabs(
    tabs: &CustomNavigationTabSet,
    owner_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let invalid = |code: &'static str| Status::new(Code::InvalidArgument, code);
    if tabs.tabs.len() > MAX_TABS {
        return Err(invalid("too_many_subdomain_tabs"));
    }
    if NavigationTabStyle::try_from(tabs.tab_style).is_err() {
        return Err(invalid("invalid_tab_style"));
    }
    validate_custom_tab_set(tabs)?;

    let mut post_ids: Vec<&str> = vec![];
    let mut media_ids: Vec<&str> = vec![];
    for tab in &tabs.tabs {
        match tab.target.as_ref() {
            Some(custom_navigation_tab::Target::Tab(builtin)) => {
                let allowed = NavigationTab::try_from(*builtin).is_ok_and(|t| ALLOWED_TAB_TARGETS.contains(&t));
                if !allowed {
                    return Err(invalid("subdomain_tab_target_not_allowed"));
                }
            }
            Some(custom_navigation_tab::Target::PostId(post_id)) => post_ids.push(post_id),
            // The About tab already is the owner's profile.
            Some(custom_navigation_tab::Target::IsProfile(_)) => {
                return Err(invalid("subdomain_tab_target_not_allowed"));
            }
            None => return Err(invalid("subdomain_tab_target_required")),
        }
        match tab.icon.as_ref() {
            Some(custom_navigation_tab::Icon::EmojiIcon(emoji)) => {
                if emoji.chars().count() > MAX_TAB_EMOJI_CHARS || emoji.chars().any(char::is_control) {
                    return Err(invalid("invalid_subdomain_tab_icon"));
                }
            }
            Some(custom_navigation_tab::Icon::IconMediaId(media_id)) => media_ids.push(media_id),
            None => {}
        }
        if let Some(title) = tab.title.as_deref() {
            if title.chars().count() > MAX_TAB_TITLE_CHARS || title.chars().any(char::is_control) {
                return Err(invalid("invalid_subdomain_tab_title"));
            }
        }
    }
    if let Some(home) = tabs.home.as_ref() {
        if let Some(custom_home_page::Target::PostId(post_id)) = home.target.as_ref() {
            post_ids.push(post_id);
        }
        if home.pinned_post_ids.len() > MAX_PINNED_POSTS {
            return Err(invalid("too_many_pinned_posts"));
        }
        post_ids.extend(home.pinned_post_ids.iter().map(String::as_str));
    }

    check_posts_are_owners(&post_ids, owner_id, conn)?;
    check_media_is_public(&media_ids, "subdomain_tab", conn)
}

fn lookup_failed(e: diesel::result::Error) -> Status {
    log::error!("Failed to validate subdomain tabs: {:?}", crate::logic::log_redaction::safe_error(&e));
    Status::new(Code::Internal, "failed_to_validate_subdomain_tabs")
}

/// Every post id must exist, be written by `owner_id` and be shown to everyone -- `GLOBAL_PUBLIC` and passing moderation:
/// a tab linking to someone else's post would show nothing (the site's feeds are scoped to its owner and what they
/// share) and must not be a way to feature other people's words under the owner's name, and one the site's anonymous
/// visitors can't see would be an empty tab.
fn check_posts_are_owners(post_ids: &[&str], owner_id: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    if post_ids.is_empty() {
        return Ok(());
    }
    let wanted: HashSet<i64> = post_ids
        .iter()
        .map(|id| id.to_string().to_db_id_or_err("post_id"))
        .collect::<Result<_, _>>()?;
    let found: HashMap<i64, (Option<i64>, String, String)> = posts::table
        .filter(posts::id.eq_any(wanted.iter().copied().collect::<Vec<_>>()))
        .select((posts::id, posts::user_id, posts::visibility, posts::moderation))
        .load::<(i64, Option<i64>, String, String)>(conn)
        .map_err(lookup_failed)?
        .into_iter()
        .map(|(id, author, visibility, moderation)| (id, (author, visibility, moderation)))
        .collect();
    let public = Visibility::GlobalPublic.to_string_visibility();
    for id in &wanted {
        match found.get(id) {
            None => return Err(Status::new(Code::InvalidArgument, "subdomain_tab_post_not_found")),
            Some((author, _, _)) if *author != Some(owner_id) => {
                return Err(Status::new(Code::InvalidArgument, "subdomain_tab_post_not_owned"));
            }
            Some((_, visibility, moderation)) if *visibility != public || !PASSING_MODERATIONS.contains(&moderation.as_str()) => {
                return Err(Status::new(Code::InvalidArgument, "subdomain_tab_post_not_public"));
            }
            Some(_) => {}
        }
    }
    Ok(())
}

/// Every media id must exist and be `GLOBAL_PUBLIC` -- anything less would not load for the site's anonymous visitors
/// (or, for `PRIVATE`, would leak), exactly like a stylesheet's `media_ids`. `what` prefixes the refusals:
/// `<what>_media_not_found` / `<what>_media_must_be_global_public`.
fn check_media_is_public(media_ids: &[&str], what: &'static str, conn: &mut PgPooledConnection) -> Result<(), Status> {
    if media_ids.is_empty() {
        return Ok(());
    }
    let wanted: HashSet<i64> = media_ids
        .iter()
        .map(|id| id.to_string().to_db_id_or_err("media_id"))
        .collect::<Result<_, _>>()?;
    let found: HashMap<i64, String> = media::table
        .filter(media::id.eq_any(wanted.iter().copied().collect::<Vec<_>>()))
        .select((media::id, media::visibility))
        .load::<(i64, String)>(conn)
        .map_err(lookup_failed)?
        .into_iter()
        .collect();
    let public = Visibility::GlobalPublic.to_string_visibility();
    for id in &wanted {
        match found.get(id) {
            None => return Err(Status::new(Code::InvalidArgument, format!("{what}_media_not_found"))),
            Some(visibility) if *visibility != public => {
                return Err(Status::new(Code::InvalidArgument, format!("{what}_media_must_be_global_public")));
            }
            Some(_) => {}
        }
    }
    Ok(())
}

/// A logo must be a raster picture. Every stored copy of the media (the original and its conversions -- the favicon serves
/// whichever it prefers, and the original may have been deleted to save space) must have an `image/*` content type, none
/// may be an SVG (it can carry script: `subdomain_logo_media_must_not_be_svg`), and there must be at least one copy of
/// known type; anything else is `subdomain_logo_media_must_be_image`.
fn check_media_is_image(media_ids: &[&str], conn: &mut PgPooledConnection) -> Result<(), Status> {
    let wanted: Vec<i64> = media_ids
        .iter()
        .map(|id| id.to_string().to_db_id_or_err("media_id"))
        .collect::<Result<_, _>>()?;
    let sizes: Vec<serde_json::Value> =
        crate::schema::media::table.filter(crate::schema::media::id.eq_any(wanted)).select(crate::schema::media::sizes).load(conn).map_err(lookup_failed)?;
    for sizes in &sizes {
        check_copies_are_raster(&copy_content_types(sizes))?;
    }
    Ok(())
}

/// The content types of the copies listed in a media's `sizes` (`[{"conversion": 0, "content_type": "image/png", ...}, ...]`).
fn copy_content_types(sizes: &serde_json::Value) -> Vec<String> {
    sizes
        .as_array()
        .map(|copies| copies.iter().filter_map(|copy| copy.get("content_type")?.as_str().map(|t| t.trim().to_ascii_lowercase())).collect())
        .unwrap_or_default()
}

fn check_copies_are_raster(content_types: &[String]) -> Result<(), Status> {
    if content_types.is_empty() || content_types.iter().any(|t| !t.starts_with("image/")) {
        return Err(Status::new(Code::InvalidArgument, "subdomain_logo_media_must_be_image"));
    }
    if content_types.iter().any(|t| t.starts_with("image/svg")) {
        return Err(Status::new(Code::InvalidArgument, "subdomain_logo_media_must_not_be_svg"));
    }
    Ok(())
}

/// The navigation a subdomain shows: the owner's stored set where they made one, with the default tabs standing in
/// when it names none (a `home` or `tab_style` can be customized on its own).
pub fn effective_tabs(stored: Option<&CustomNavigationTabSet>, default_tabs: CustomNavigationTabSet) -> CustomNavigationTabSet {
    match stored {
        None => default_tabs,
        Some(stored) => CustomNavigationTabSet {
            home: stored.home.clone(),
            tabs: if stored.tabs.is_empty() { default_tabs.tabs } else { stored.tabs.clone() },
            tab_style: stored.tab_style,
        },
    }
}

#[cfg(test)]
mod unit_tests {
    use super::*;

    #[test]
    fn a_logo_is_judged_by_every_stored_copy_not_just_the_original() {
        let sizes = |json: serde_json::Value| copy_content_types(&json);
        let code = |types: Vec<String>| check_copies_are_raster(&types).map_err(|e| e.message().to_string());
        // An original that was deleted to save space leaves its conversions, which are still a fine logo.
        let converted = serde_json::json!([{"conversion": 1, "content_type": "image/webp"}, {"conversion": 2, "content_type": "image/webp"}]);
        assert_eq!(code(sizes(converted)), Ok(()));
        let original = serde_json::json!([{"conversion": 0, "content_type": "image/png"}]);
        assert_eq!(code(sizes(original)), Ok(()));
        // Nothing stored, a non-image copy, or an SVG copy (even beside a raster one) is refused.
        assert_eq!(code(sizes(serde_json::json!([]))), Err("subdomain_logo_media_must_be_image".to_string()));
        assert_eq!(
            code(sizes(serde_json::json!([{"conversion": 0, "content_type": "video/mp4"}]))),
            Err("subdomain_logo_media_must_be_image".to_string())
        );
        assert_eq!(
            code(sizes(serde_json::json!([{"conversion": 0, "content_type": "image/png"}, {"conversion": 1, "content_type": "Image/SVG+xml"}]))),
            Err("subdomain_logo_media_must_not_be_svg".to_string())
        );
    }

    #[test]
    fn unset_keeps_blank_clears_and_text_is_trimmed() {
        let name = |s| site_name_change(s);
        assert_eq!(name(None).unwrap(), TextChange::Keep);
        assert_eq!(name(Some("")).unwrap(), TextChange::Clear);
        assert_eq!(name(Some("  \n ")).unwrap(), TextChange::Clear);
        assert_eq!(name(Some("  Jon's Site ")).unwrap(), TextChange::Set("Jon's Site".to_string()));
    }

    #[test]
    fn length_is_counted_in_characters_not_bytes() {
        let hundred_emoji = "🎪".repeat(MAX_SITE_NAME_CHARS);
        assert!(site_name_change(Some(&hundred_emoji)).is_ok());
        let too_many = "🎪".repeat(MAX_SITE_NAME_CHARS + 1);
        assert_eq!(site_name_change(Some(&too_many)).unwrap_err().message(), "site_name_too_long");
        assert_eq!(
            site_short_name_change(Some(&"x".repeat(31))).unwrap_err().message(),
            "site_short_name_too_long"
        );
    }

    #[test]
    fn names_refuse_control_characters_but_descriptions_keep_line_breaks() {
        assert_eq!(site_name_change(Some("a\nb")).unwrap_err().message(), "invalid_site_name");
        assert_eq!(site_short_name_change(Some("a\u{0}b")).unwrap_err().message(), "invalid_site_short_name");
        assert_eq!(
            site_description_change(Some("line one\n\nline two\ttabbed")).unwrap(),
            TextChange::Set("line one\n\nline two\ttabbed".to_string())
        );
        assert_eq!(site_description_change(Some("bell\u{7}")).unwrap_err().message(), "invalid_site_description");
        assert_eq!(
            site_description_change(Some(&"x".repeat(MAX_SITE_DESCRIPTION_CHARS + 1))).unwrap_err().message(),
            "site_description_too_long"
        );
    }

    #[test]
    fn a_change_applies_to_the_stored_value() {
        assert_eq!(TextChange::Keep.apply(Some("old".into())), Some("old".into()));
        assert_eq!(TextChange::Clear.apply(Some("old".into())), None);
        assert_eq!(TextChange::Set("new".into()).apply(Some("old".into())), Some("new".into()));
    }

    #[test]
    fn a_tab_set_that_customizes_nothing_is_not_stored() {
        let defaults = CustomNavigationTabSet { tabs: vec![tab("events")], ..Default::default() };
        assert!(stored_tabs(&CustomNavigationTabSet::default(), &defaults).is_none());
        let styled = CustomNavigationTabSet { tab_style: NavigationTabStyle::NavigationTabTextOnly as i32, ..Default::default() };
        assert!(stored_tabs(&styled, &defaults).is_some());
        let homed = CustomNavigationTabSet { home: Some(CustomHomePage::default()), ..Default::default() };
        assert!(stored_tabs(&homed, &defaults).is_some());
    }

    #[test]
    fn the_default_tab_list_is_not_stored_as_a_copy() {
        let defaults = CustomNavigationTabSet { tabs: vec![tab("events"), tab("posts")], ..Default::default() };
        // Exactly the defaults, nothing else customized: nothing to store -- the site keeps following the defaults.
        assert!(stored_tabs(&defaults.clone(), &defaults).is_none());
        // With a style, only the style is stored.
        let styled = CustomNavigationTabSet { tab_style: NavigationTabStyle::NavigationTabTextOnly as i32, ..defaults.clone() };
        let stored = stored_tabs(&styled, &defaults).unwrap();
        assert!(stored.tabs.is_empty());
        assert_eq!(stored.tab_style, styled.tab_style);
        // Any difference -- order included -- is the owner's own list and is kept whole.
        let reordered = CustomNavigationTabSet { tabs: vec![tab("posts"), tab("events")], ..Default::default() };
        assert_eq!(stored_tabs(&reordered, &defaults).unwrap().tabs, reordered.tabs);
    }

    #[test]
    fn a_sites_policy_follows_the_servers_under_a_rule() {
        let site = |s: &str| Some(s.to_string());
        assert_eq!(combined_policy(site("Server."), &None), site("Server."));
        assert_eq!(combined_policy(site("Server."), &site("  ")), site("Server."));
        assert_eq!(combined_policy(site("Server.\n"), &site(" Site. ")), site("Server.\n\n---\n\nSite."));
        assert_eq!(combined_policy(None, &site("Site.")), site("Site."));
        assert_eq!(combined_policy(site(" "), &site("Site.")), site("Site."));
        assert_eq!(combined_policy(None, &None), None);
    }

    #[test]
    fn a_colors_message_with_no_color_clears_them() {
        assert_eq!(colors_change(None).unwrap(), None);
        assert_eq!(colors_change(Some(&ServerColors::default())).unwrap(), Some(None));
        let colors = ServerColors { primary: Some(0xFF112233), ..Default::default() };
        assert!(colors_change(Some(&colors)).unwrap().unwrap().is_some());
    }

    fn tab(path: &str) -> CustomNavigationTab {
        CustomNavigationTab {
            target: Some(custom_navigation_tab::Target::Tab(NavigationTab::EventsTab as i32)),
            path: path.to_string(),
            ..Default::default()
        }
    }

    #[test]
    fn default_tabs_stand_in_for_an_empty_tab_list_but_not_for_a_set_one() {
        let defaults = CustomNavigationTabSet { tabs: vec![tab("events")], ..Default::default() };
        assert_eq!(effective_tabs(None, defaults.clone()), defaults);

        let style_only = CustomNavigationTabSet {
            tab_style: NavigationTabStyle::NavigationTabIconAndTextBelow as i32,
            ..Default::default()
        };
        let effective = effective_tabs(Some(&style_only), defaults.clone());
        assert_eq!(effective.tabs, defaults.tabs);
        assert_eq!(effective.tab_style, NavigationTabStyle::NavigationTabIconAndTextBelow as i32);

        let own = CustomNavigationTabSet { tabs: vec![tab("gigs")], ..Default::default() };
        assert_eq!(effective_tabs(Some(&own), defaults).tabs, own.tabs);
    }
}
