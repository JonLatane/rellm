//! A Rellm Subdomain's own site identity -- name, short name, description -- and navigation tabs
//! (`SubdomainSettings.site_name`/`site_short_name`/`site_description`/`custom_tabs`, see `server_configuration.proto`):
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
use crate::schema::{media, posts};

pub const MAX_SITE_NAME_CHARS: usize = 100;
pub const MAX_SITE_SHORT_NAME_CHARS: usize = 30;
pub const MAX_SITE_DESCRIPTION_CHARS: usize = 10_000;
pub const MAX_TABS: usize = 12;
pub const MAX_TAB_TITLE_CHARS: usize = 40;
pub const MAX_TAB_EMOJI_CHARS: usize = 16;
pub const MAX_PINNED_POSTS: usize = 10;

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
/// nothing -- no `home`, no `tabs`, the default style.
pub fn stored_tabs(tabs: &CustomNavigationTabSet) -> Option<&CustomNavigationTabSet> {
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
    check_media_is_public(&media_ids, conn)
}

fn lookup_failed(e: diesel::result::Error) -> Status {
    log::error!("Failed to validate subdomain tabs: {:?}", crate::logic::log_redaction::safe_error(&e));
    Status::new(Code::Internal, "failed_to_validate_subdomain_tabs")
}

/// Every post id must exist and be written by `owner_id`: a tab linking to someone else's post would show nothing
/// (the site's feeds are scoped to its owner and what they share), and must not be a way to feature other people's words
/// under the owner's name.
fn check_posts_are_owners(post_ids: &[&str], owner_id: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    if post_ids.is_empty() {
        return Ok(());
    }
    let wanted: HashSet<i64> = post_ids
        .iter()
        .map(|id| id.to_string().to_db_id_or_err("post_id"))
        .collect::<Result<_, _>>()?;
    let found: HashMap<i64, Option<i64>> = posts::table
        .filter(posts::id.eq_any(wanted.iter().copied().collect::<Vec<_>>()))
        .select((posts::id, posts::user_id))
        .load::<(i64, Option<i64>)>(conn)
        .map_err(lookup_failed)?
        .into_iter()
        .collect();
    for id in &wanted {
        match found.get(id) {
            None => return Err(Status::new(Code::InvalidArgument, "subdomain_tab_post_not_found")),
            Some(author) if *author != Some(owner_id) => {
                return Err(Status::new(Code::InvalidArgument, "subdomain_tab_post_not_owned"));
            }
            Some(_) => {}
        }
    }
    Ok(())
}

/// Every media id must exist and be `GLOBAL_PUBLIC` -- anything less would not load for the site's anonymous visitors
/// (or, for `PRIVATE`, would leak), exactly like a stylesheet's `media_ids`.
fn check_media_is_public(media_ids: &[&str], conn: &mut PgPooledConnection) -> Result<(), Status> {
    if media_ids.is_empty() {
        return Ok(());
    }
    let wanted: HashSet<i64> = media_ids
        .iter()
        .map(|id| id.to_string().to_db_id_or_err("icon_media_id"))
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
            None => return Err(Status::new(Code::InvalidArgument, "subdomain_tab_media_not_found")),
            Some(visibility) if *visibility != public => {
                return Err(Status::new(Code::InvalidArgument, "subdomain_tab_media_must_be_global_public"));
            }
            Some(_) => {}
        }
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
        assert!(stored_tabs(&CustomNavigationTabSet::default()).is_none());
        let styled = CustomNavigationTabSet { tab_style: NavigationTabStyle::NavigationTabTextOnly as i32, ..Default::default() };
        assert!(stored_tabs(&styled).is_some());
        let homed = CustomNavigationTabSet { home: Some(CustomHomePage::default()), ..Default::default() };
        assert!(stored_tabs(&homed).is_some());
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
