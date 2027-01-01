//! The pages the website serves, as a link preview's crawler sees them: which title, description and picture each address is given
//! (`web::elm_pages`, `web::elm_username_or_custom_tab`, `web::main_index`), and that what isn't public never shows in one.

use diesel::*;
use rocket::http::Status;
use serde_json::json;

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::{posts, server_configurations, users};
use crate::tests::factories::*;
use crate::tests::server::TestSite;

/// The server's configuration: "Test Town" ("Town" for short), as changed by `change`.
fn configure(conn: &mut PgPooledConnection, change: impl FnOnce(&mut models::NewServerConfiguration)) {
    let mut configuration = models::default_server_configuration();
    configuration.server_info = serde_json::to_value(ServerInfo {
        name: Some("Test Town".to_string()),
        short_name: Some("Town".to_string()),
        ..Default::default()
    })
    .unwrap();
    change(&mut configuration);
    diesel::update(server_configurations::table).set(server_configurations::active.eq(false)).execute(conn).unwrap();
    insert_into(server_configurations::table).values(&configuration).execute(conn).unwrap();
}

fn named_site() -> TestSite {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    site
}

/// The `<title>` of a page, and its `og:description` and `og:image`.
fn preview(html: &str) -> (String, String, Option<String>) {
    let between = |start: &str, end: &str| {
        html.split_once(start).and_then(|(_, rest)| rest.split_once(end)).map(|(found, _)| found.to_string())
    };
    (
        between("<title>", "</title>").expect("a title"),
        between("<meta property=\"og:description\" content=\"", "\"").expect("a description"),
        between("<meta property=\"og:image\" content=\"", "\""),
    )
}

fn title_of(site: &TestSite, path: &str) -> String {
    preview(&site.page(path)).0
}

fn public_post(conn: &mut PgPooledConnection, author: &models::User, title: &str) -> models::Post {
    create_post(
        conn,
        Some(author),
        PostOpts { visibility: Visibility::GlobalPublic, title: Some(title.to_string()), ..Default::default() },
    )
}

#[test]
fn the_apps_own_pages_say_what_they_are_and_whose() {
    let site = named_site();
    for (path, title, description) in [
        ("/", "Test Town", ""),
        ("/posts", "Posts | Test Town", "Recent posts from Town"),
        ("/events", "Events | Test Town", "Upcoming events from Town -- browse, search and RSVP"),
        ("/market", "Market | Test Town", "Products and subscriptions from Town"),
        ("/media", "Media | Test Town", "Videos and audio from Town"),
        ("/video", "Videos | Test Town", "Videos from Town"),
        ("/videos", "Videos | Test Town", "Videos from Town"),
        ("/audio", "Audio | Test Town", "Audio from Town"),
        ("/images", "Images | Test Town", "Images from Town"),
        ("/people", "People | Test Town", "People on Town"),
        ("/people/follow_requests", "Follow Requests | Test Town", "Pending follow requests on Town"),
        ("/messages", "Messages | Test Town", "Your direct messages and emails on Town"),
        ("/sessions", "Sessions | Test Town", "Manage where you&#39;re signed in to Town"),
        ("/about", "About Community | Test Town", "About Town, and the Rellm software it runs on"),
        ("/about_rellm", "About Rellm", "Information about the Rellm federated social network stack"),
        ("/event_ai", "AI Event Importer | Test Town", "AI-powered bulk import of events to Town"),
    ] {
        let (page_title, page_description, _) = preview(&site.page(path));
        assert_eq!((page_title.as_str(), page_description.as_str()), (title, description), "{path}");
    }
    // These have no preview of their own, but are still the app.
    for path in ["/server/rellm.test", "/some/deep/address"] {
        assert_eq!(title_of(&site, path), "Rellm", "{path}");
    }
}

#[test]
fn a_page_is_previewed_with_the_servers_logo_at_the_address_it_was_asked_for() {
    let site = TestSite::new();
    configure(&mut site.conn(), |configuration| {
        configuration.server_info = json!({"name": "Logo Town", "logo": {"square_media_id": "abc"}});
    });
    let html = site.page("/posts");
    assert_eq!(preview(&html).2.as_deref(), Some("https://site.test/media/abc"));
    assert!(html.contains("<meta property=\"og:url\" content=\"https://site.test/posts\"/>"));
    assert!(html.contains("<meta property=\"og:site_name\" content=\"Logo Town\"/>"));
}

#[test]
fn a_page_that_has_not_changed_is_not_sent_again() {
    let site = named_site();
    let first = site.get("/posts");
    let etag = first.headers().get_one("ETag").expect("an ETag").to_string();
    assert_eq!(first.headers().get_one("Cache-Control"), Some("no-cache"));
    let again = |etag: String| {
        let mut request = site.client.get("/posts").header(rocket::http::Header::new("If-None-Match", etag));
        request.set_host(rocket::http::uri::Host::parse("site.test").unwrap());
        request.dispatch().status()
    };
    assert_eq!(again(etag), Status::NotModified);
    configure(&mut site.conn(), |configuration| configuration.server_info = json!({"name": "New Town"}));
    assert_eq!(again(first.headers().get_one("ETag").unwrap().to_string()), Status::Ok);
}

#[test]
fn a_public_post_is_previewed_by_its_title_text_and_picture() {
    let site = named_site();
    let post = {
        let conn = &mut site.conn();
        let author = create_user(conn, "pages_poster");
        let picture = create_media_with_opts(conn, Some(&author), MediaOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
        let post = public_post(conn, &author, "Lost cat");
        diesel::update(posts::table.find(post.id)).set(posts::media.eq(vec![Some(picture.id)])).execute(conn).unwrap();
        (post.id.to_proto_id(), picture.id.to_proto_id())
    };
    let expected = ("Lost cat | Post Details | Test Town".to_string(), "Test content".to_string(), Some(format!("https://site.test/media/{}", post.1)));
    assert_eq!(preview(&site.page(&format!("/post/{}", post.0))), expected);
    assert_eq!(preview(&site.page(&format!("/~{}", post.0))), expected, "its short address");
}

#[test]
fn what_is_not_public_is_not_previewed() {
    let site = named_site();
    let (private, event) = {
        let conn = &mut site.conn();
        let author = create_user(conn, "pages_private_poster");
        let private = create_post(conn, Some(&author), PostOpts { visibility: Visibility::Private, title: Some("Hush-hush".to_string()), ..Default::default() });
        let (_, event) = create_event(conn, &author, EventOpts { visibility: Visibility::ServerPublic, title: Some("Hush-hush".to_string()), ..Default::default() });
        (private.id.to_proto_id(), event.id.to_proto_id())
    };
    for (path, title) in [
        (format!("/post/{private}"), "Post Details | Test Town"),
        (format!("/~{private}"), "Post Details | Test Town"),
        (format!("/event/{event}"), "Event Details | Test Town"),
        ("/post/nonsense!".to_string(), "Post Details | Test Town"),
        (format!("/post/{private}@elsewhere.test"), "Post Details | Test Town"),
        (format!("/event/{event}@elsewhere.test"), "Event Details | Test Town"),
        (format!("/~{private}@elsewhere.test"), "Post Details | Test Town"),
    ] {
        let html = site.page(&path);
        assert_eq!(title_of(&site, &path), title, "{path}");
        assert!(!html.contains("Hush-hush"), "{path}");
    }
}

#[test]
fn a_reply_is_previewed_as_a_comment_on_what_it_answers() {
    let site = named_site();
    let (reply, orphan) = {
        let conn = &mut site.conn();
        let author = create_user(conn, "pages_replier");
        let reply_to = |conn: &mut PgPooledConnection, parent: &models::Post| {
            create_post(
                conn,
                Some(&author),
                PostOpts {
                    visibility: Visibility::GlobalPublic,
                    context: PostContext::Reply,
                    parent_post_id: Some(parent.id),
                    title: None,
                    content: Some("I saw it".to_string()),
                    ..Default::default()
                },
            )
        };
        let post = public_post(conn, &author, "Lost cat");
        let reply = reply_to(conn, &post);
        let nested = reply_to(conn, &reply);
        let private = create_post(conn, Some(&author), PostOpts { visibility: Visibility::Private, title: Some("Hush-hush".to_string()), ..Default::default() });
        let orphan = reply_to(conn, &private);
        (nested.id.to_proto_id(), orphan.id.to_proto_id())
    };
    let (title, description, _) = preview(&site.page(&format!("/post/{reply}")));
    assert_eq!((title.as_str(), description.as_str()), ("Comments | Lost cat | Post Details | Test Town", "I saw it"));
    // What the public can't see is not named, and doesn't break the page.
    assert_eq!(title_of(&site, &format!("/post/{orphan}")), "Post Details | Test Town");
}

#[test]
fn an_event_is_previewed_by_its_title_whichever_of_its_addresses_is_shared() {
    let site = named_site();
    let (event, occasion, comment) = {
        let conn = &mut site.conn();
        let author = create_user(conn, "pages_host");
        let (event, post) = create_event(
            conn,
            &author,
            EventOpts { visibility: Visibility::GlobalPublic, title: Some("Street party".to_string()), default_occasion: None, ..Default::default() },
        );
        let (_, occasion) = create_occasion(conn, &event, Some(&author), OccasionOpts { visibility: Visibility::GlobalPublic, title: None, ..Default::default() });
        let comment = create_post(
            conn,
            Some(&author),
            PostOpts { visibility: Visibility::GlobalPublic, context: PostContext::Reply, parent_post_id: Some(occasion.id), title: None, ..Default::default() },
        );
        (post.id.to_proto_id(), occasion.id.to_proto_id(), comment.id.to_proto_id())
    };
    for path in [format!("/event/{event}"), format!("/event/{occasion}"), format!("/~{occasion}"), format!("/~{event}")] {
        assert_eq!(title_of(&site, &path), "Street party | Event Details | Test Town", "{path}");
    }
    assert_eq!(title_of(&site, &format!("/post/{comment}")), "Comments | Street party | Event Details | Test Town");
}

#[test]
fn a_profile_is_previewed_by_the_persons_name_bio_and_picture() {
    let site = named_site();
    let (id, avatar) = {
        let conn = &mut site.conn();
        let user = create_user_with_profile(conn, "pages_person", "Pat Person", "I like maps");
        let avatar = create_media_with_opts(conn, Some(&user), MediaOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
        diesel::update(users::table.find(user.id)).set(users::avatar_media_id.eq(avatar.id)).execute(conn).unwrap();
        let shop = create_user_with_profile(conn, "pages_shop", "", "");
        grant_permissions(conn, &shop, vec![Permission::Business]);
        (user.id.to_proto_id(), avatar.id.to_proto_id())
    };
    assert_eq!(
        preview(&site.page("/pages_person")),
        ("Pat Person - Profile - Test Town".to_string(), "I like maps".to_string(), Some(format!("https://site.test/media/{avatar}")))
    );
    assert_eq!(title_of(&site, "/pages_shop"), "pages_shop - Business Profile - Test Town");
    assert_eq!(title_of(&site, "/pages_nobody"), "Profile - Test Town");

    for (page, title, description) in [
        ("posts", "Posts", "Posts by Pat Person on Town"),
        ("friends", "Friends", "Friends of Pat Person on Town"),
        ("followers", "Followers", "People following Pat Person on Town"),
        ("following", "Following", "People Pat Person follows on Town"),
    ] {
        for address in [format!("/pages_person/{page}"), format!("/user/{id}/{page}")] {
            let (page_title, page_description, _) = preview(&site.page(&address));
            assert_eq!(page_title, format!("Pat Person: {title} | Test Town"), "{address}");
            assert_eq!(page_description, description, "{address}");
        }
    }
    // Nobody here, and someone of another server: the name in the address is all there is.
    assert_eq!(title_of(&site, "/pages_nobody/posts"), "pages_nobody: Posts | Test Town");
    assert_eq!(title_of(&site, "/pages_person@elsewhere.test/posts"), "pages_person: Posts | Test Town");
}

#[test]
fn a_groups_pages_are_named_after_it() {
    let site = named_site();
    let (post, event, private) = {
        let conn = &mut site.conn();
        let author = create_user(conn, "pages_grouped");
        let group = create_group(conn, "pages-club", GroupOpts::default());
        diesel::update(crate::schema::groups::table.find(group.id))
            .set((crate::schema::groups::name.eq("The Club"), crate::schema::groups::visibility.eq(Visibility::GlobalPublic.to_string_visibility())))
            .execute(conn)
            .unwrap();
        let post = public_post(conn, &author, "Lost cat");
        let (event, _) = create_event(
            conn,
            &author,
            EventOpts { visibility: Visibility::GlobalPublic, title: Some("Street party".to_string()), default_occasion: None, ..Default::default() },
        );
        let (_, occasion) = create_occasion(conn, &event, Some(&author), OccasionOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
        let private = create_post(conn, Some(&author), PostOpts { visibility: Visibility::Private, ..Default::default() });
        (post.id.to_proto_id(), occasion.id.to_proto_id(), private.id.to_proto_id())
    };
    for (path, title) in [
        ("/g/pages-club".to_string(), "The Club: Test Town"),
        ("/g/pages-club/posts".to_string(), "The Club: Posts | Test Town"),
        ("/g/pages-club/events".to_string(), "The Club: Events | Test Town"),
        ("/g/pages-club/members".to_string(), "Members | The Club | Test Town"),
        ("/g/pages-club/m/someone".to_string(), "The Club | Member Details | Test Town"),
        (format!("/g/pages-club/p/{post}"), "Lost cat | Post Details | The Club | Test Town"),
        (format!("/g/pages-club/p/{private}"), "Post Details | The Club | Test Town"),
        (format!("/g/pages-club/p/{post}@elsewhere.test"), "Post Details | The Club | Test Town"),
        (format!("/g/pages-club/e/{event}"), "Street party | Event Details | The Club | Test Town"),
        (format!("/g/pages-club/e/{event}@elsewhere.test"), "Event Details | The Club | Test Town"),
        ("/g/nobodys".to_string(), "nobodys: Test Town"),
        ("/g/nobodys/events".to_string(), "Group: Events | Test Town"),
        ("/g/club@elsewhere.test".to_string(), "club: Test Town"),
    ] {
        assert_eq!(title_of(&site, &path), title, "{path}");
    }
}

#[test]
fn a_market_product_is_previewed_by_what_it_is() {
    let site = named_site();
    let product = {
        let conn = &mut site.conn();
        insert_into(crate::schema::market_products::table)
            .values(&models::NewMarketProduct {
                product_type: "MEDIA_STORAGE".to_string(),
                amount: 500,
                currency: 840,
                period: "MONTHLY".to_string(),
                details: json!({"media_storage_bytes": 1024u64 * 1024 * 1024}),
                available_count: 10,
            })
            .returning(crate::schema::market_products::id)
            .get_result::<i64>(conn)
            .unwrap()
            .to_proto_id()
    };
    let title = title_of(&site, &format!("/market/product/{product}"));
    assert!(title.ends_with(" | Market | Test Town"), "{title}");
    // No such product: the app's plain page.
    assert_eq!(title_of(&site, "/market/product/zzz"), "Rellm");
}

#[test]
fn a_custom_tabs_address_is_previewed_as_what_it_opens() {
    let site = TestSite::new();
    {
        let conn = &mut site.conn();
        let author = create_user(conn, "pages_tab_owner");
        create_user(conn, "gigs");
        let post = public_post(conn, &author, "Our story").id.to_proto_id();
        let tab = |path: &str, title: Option<&str>, target| CustomNavigationTab {
            path: path.to_string(),
            title: title.map(str::to_string),
            target: Some(target),
            ..Default::default()
        };
        use custom_navigation_tab::Target;
        let builtin = |tab: NavigationTab| Target::Tab(tab as i32);
        let tabs = CustomNavigationTabSet {
            tabs: vec![
                tab("story", None, Target::PostId(post.clone())),
                tab("story_renamed", Some("All about us"), Target::PostId(post)),
                tab("gone", None, Target::PostId("zzz".to_string())),
                tab("gigs", None, builtin(NavigationTab::EventsTab)),
                tab("t_home", None, builtin(NavigationTab::HomeTab)),
                tab("t_posts", Some("Notes"), builtin(NavigationTab::PostsTab)),
                tab("t_people", None, builtin(NavigationTab::PeopleTab)),
                tab("t_about", None, builtin(NavigationTab::AboutTab)),
                tab("t_media", None, builtin(NavigationTab::MediaTab)),
                tab("t_video", None, builtin(NavigationTab::VideoTab)),
                tab("t_audio", None, builtin(NavigationTab::AudioTab)),
                tab("t_images", None, builtin(NavigationTab::ImagesTab)),
                tab("t_market", None, builtin(NavigationTab::MarketTab)),
            ],
            ..Default::default()
        };
        configure(conn, |configuration| configuration.custom_tabs = Some(serde_json::to_value(tabs).unwrap()));
    }
    for (path, title, description) in [
        ("/story", "Our story", "Test content"),
        ("/story_renamed", "All about us", "Test content"),
        ("/gone", "Post", ""),
        // The tab wins over the person of the same name.
        ("/gigs", "Events", "Searchable, RSVPable Events from Town"),
        ("/t_home", "Home", ""),
        ("/t_posts", "Notes", "Recent posts from Town"),
        ("/t_people", "People", "User listings for Town"),
        ("/t_about", "About Community", "About Town, and the Rellm software it runs on"),
        ("/t_media", "Media", "Videos and audio from Town"),
        ("/t_video", "Videos", "Videos from Town"),
        ("/t_audio", "Audio", "Audio from Town"),
        ("/t_images", "Images", "Images from Town"),
        ("/t_market", "Market", "Products and subscriptions from Town"),
    ] {
        let (page_title, page_description, _) = preview(&site.page(path));
        assert_eq!(page_title, format!("{title} - Test Town"), "{path}");
        assert_eq!(page_description, description, "{path}");
    }
}
