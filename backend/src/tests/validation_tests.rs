//! What `rpcs::validations` refuses, and in which words: the clients show or branch on them.

use tonic::Status;

use crate::protos::*;
use crate::rpcs::validations::*;
use crate::tests::factories::nobody_id;

fn message<T>(result: Result<T, Status>) -> String {
    result.err().map(|refusal| refusal.message().to_string()).unwrap_or_else(|| "accepted".to_string())
}

fn configuration() -> ServerConfiguration {
    ServerConfiguration {
        people_settings: Some(FeatureSettings { default_visibility: Visibility::ServerPublic as i32, ..Default::default() }),
        ..Default::default()
    }
}

#[test]
fn a_configuration_says_which_setting_is_wrong() {
    let check = |change: &dyn Fn(&mut ServerConfiguration)| {
        let mut config = configuration();
        change(&mut config);
        message(validate_configuration(&config))
    };
    assert_eq!(check(&|_| ()), "accepted");

    let everyone_sees_people = |c: &mut ServerConfiguration| {
        c.people_settings.as_mut().unwrap().default_visibility = Visibility::GlobalPublic as i32;
    };
    assert_eq!(check(&everyone_sees_people), "global_public_users_require_PUBLISH_USERS_GLOBALLY_permission");
    assert_eq!(
        check(&|c| {
            everyone_sees_people(c);
            c.default_user_permissions = vec![Permission::PublishUsersGlobally as i32];
        }),
        "accepted"
    );

    let hosts = |backend: &str, frontend: &str| {
        check(&|c| {
            c.external_cdn_config = Some(ExternalCdnConfig {
                backend_host: backend.to_string(),
                frontend_host: frontend.to_string(),
                ..Default::default()
            })
        })
    };
    assert_eq!(hosts("backend.town.test", "town.test"), "accepted");
    assert_eq!(hosts("backend.town.test", ""), "default_client_domain_cannot_be_empty");
    assert_eq!(hosts("backend.town.test", &"a".repeat(254)), "client_domain_too_long");

    let apple = |enabled: bool, bundle_id: &str| {
        check(&|c| {
            c.market_settings = Some(MarketSettings {
                apple_config: Some(AppleConfig { apple_enabled: enabled, apple_bundle_id: bundle_id.to_string(), ..Default::default() }),
                ..Default::default()
            })
        })
    };
    assert_eq!(apple(true, "org.rellm.app"), "accepted");
    assert_eq!(apple(false, ""), "accepted");
    assert_eq!(apple(true, "  "), "apple_bundle_id_required");
    assert_eq!(apple(false, "org rellm"), "invalid_apple_bundle_id");

    // Well-formed base64, but 64 bytes, or not an uncompressed point.
    let public_key = |bytes: Vec<u8>| {
        use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD};
        check(&|c| {
            c.web_push_config = Some(WebPushConfig { public_vapid_key: BASE64_URL_SAFE_NO_PAD.encode(&bytes), ..Default::default() })
        })
    };
    assert_eq!(public_key(vec![4; 65]), "accepted");
    for wrong in [vec![4; 64], vec![2; 65]] {
        assert_eq!(public_key(wrong), "public_vapid_key_must_be_a_65_byte_uncompressed_p256_point");
    }
    assert_eq!(
        check(&|c| c.mailgun_config = Some(MailgunConfig { mailgun_domain: "mg.town.test/x".to_string(), ..Default::default() })),
        "mailgun_domain_invalid"
    );
    assert_eq!(
        check(&|c| c.stalwart_config = Some(StalwartConfig { stalwart_smtp_host: "me@mail.test".to_string(), ..Default::default() })),
        "stalwart_smtp_host_invalid"
    );
}

#[test]
fn a_navigation_has_one_tab_per_page_and_a_home_that_can_be_one() {
    let home = |target| {
        let home = Some(CustomHomePage { target, ..Default::default() });
        message(validate_custom_tab_set(&CustomNavigationTabSet { home, ..Default::default() }))
    };
    use custom_home_page::Target;
    let refused = "home_target_must_be_home_events_posts_tab_or_post_id";
    for (target, expected) in [
        (None, "accepted"),
        (Some(Target::PostId("abc".to_string())), "accepted"),
        (Some(Target::Tab(NavigationTab::EventsTab as i32)), "accepted"),
        (Some(Target::Tab(NavigationTab::PeopleTab as i32)), refused),
    ] {
        assert_eq!(home(target.clone()), expected, "{target:?}");
    }

    let tabs = |tabs: &[(&str, NavigationTab)]| {
        let tabs = tabs
            .iter()
            .map(|(path, tab)| CustomNavigationTab {
                path: path.to_string(),
                target: Some(custom_navigation_tab::Target::Tab(*tab as i32)),
                ..Default::default()
            })
            .collect();
        message(validate_custom_tab_set(&CustomNavigationTabSet { tabs, ..Default::default() }))
    };
    use NavigationTab::*;
    assert_eq!(tabs(&[("gigs", EventsTab), ("news", PostsTab)]), "accepted");
    assert_eq!(tabs(&[("gigs", EventsTab), ("shows", EventsTab)]), "custom_tab_targets_must_be_distinct");
    assert_eq!(tabs(&[("gigs", EventsTab), ("gigs", PostsTab)]), "custom_tab_paths_must_be_distinct");
    assert_eq!(tabs(&[("events", PostsTab)]), "events_path_must_point_to_events_tab");
}

#[test]
fn groups_and_memberships_hold_only_what_a_group_can_give() {
    let group = Group {
        name: "Chess Club".to_string(),
        visibility: Visibility::ServerPublic as i32,
        default_membership_permissions: vec![Permission::ViewPosts as i32],
        default_membership_moderation: Moderation::Unmoderated as i32,
        default_post_moderation: Moderation::Unmoderated as i32,
        default_event_moderation: Moderation::Pending as i32,
        ..Default::default()
    };
    let rejected = Moderation::Rejected as i32;
    for (group, expected) in [
        (group.clone(), "accepted"),
        (Group { visibility: 0, ..group.clone() }, "invalid_visibility"),
        (Group { name: "!!!".to_string(), ..group.clone() }, "blank_shortname"),
        (Group { default_membership_permissions: vec![Permission::CreateMedia as i32], ..group.clone() }, "invalid_permission_CREATE_MEDIA"),
        (Group { default_membership_moderation: rejected, ..group.clone() }, "invalid_default_membership_moderation"),
        (Group { default_post_moderation: rejected, ..group.clone() }, "invalid_default_post_moderation"),
        (Group { default_event_moderation: rejected, ..group }, "invalid_default_event_moderation"),
    ] {
        assert_eq!(message(validate_group(&group)), expected);
    }

    let membership = Membership {
        user_id: nobody_id(),
        group_id: nobody_id(),
        permissions: vec![Permission::Admin as i32],
        group_moderation: Moderation::Pending as i32,
        user_moderation: Moderation::Unmoderated as i32,
        ..Default::default()
    };
    let wide = Membership { permissions: vec![Permission::CreateMedia as i32], ..membership.clone() };
    for (membership, expected) in [
        (membership.clone(), "accepted"),
        (wide.clone(), "invalid_permission_CREATE_MEDIA"),
        (Membership { group_moderation: rejected, ..membership.clone() }, "invalid_group_moderation"),
        (Membership { user_moderation: 0, ..membership }, "invalid_user_moderation"),
    ] {
        assert_eq!(message(validate_membership(&membership, OperationType::Update)), expected);
    }
    // Joining takes the group's own defaults, whatever was sent.
    assert_eq!(message(validate_membership(&wide, OperationType::Create)), "accepted");
}

#[test]
fn a_user_has_a_visibility_and_decides_about_followers_and_tags() {
    let user = User {
        username: "validated".to_string(),
        visibility: Visibility::ServerPublic as i32,
        default_follow_moderation: Moderation::Pending as i32,
        ..Default::default()
    };
    let rejected = Moderation::Rejected as i32;
    for (user, expected) in [
        (user.clone(), "accepted"),
        (User { visibility: 0, ..user.clone() }, "invalid_visibility"),
        (User { default_follow_moderation: 0, ..user.clone() }, "invalid_default_follow_moderation"),
        (User { friend_tag_moderation: rejected, ..user.clone() }, "invalid_friend_tag_moderation"),
        (User { permissions: vec![Permission::Unknown as i32], ..user }, "invalid_permission_PERMISSION_UNKNOWN"),
    ] {
        assert_eq!(message(validate_user(&user)), expected);
    }
}
