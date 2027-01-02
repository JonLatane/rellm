//! What the website serves besides its pages: the feeds, calendar, sitemap and manifest, the server's own stylesheet and icon, the web
//! app's files, the badge, and which backend it names.

use std::time::SystemTime;

use diesel::*;
use rocket::http::{ContentType, Header, Status};
use serde_json::json;

use crate::db_connection::PgPooledConnection;
use crate::logic::ImageMagick;
use crate::marshaling::*;
use crate::protos::*;
use crate::schema::{media, posts};
use crate::tests::factories::*;
use crate::tests::server::{TestSite, configure};

fn public(title: &str) -> PostOpts {
    PostOpts { visibility: Visibility::GlobalPublic, title: Some(title.to_string()), ..Default::default() }
}

/// An ID nothing has.
fn nobody() -> String {
    999_999_999_i64.to_proto_id()
}

/// A site with someone's public posts (one with a link), a private one, and a public event with a date in Durham.
struct Town {
    site: TestSite,
    author: String,
    post: String,
    linked: String,
    occasion: String,
}

fn town(username: &str) -> Town {
    let site = TestSite::new();
    let (author, post, linked, occasion) = {
        let conn = &mut site.conn();
        configure(conn, |_| ());
        let author = create_user_with_profile(conn, username, "Pat Person", "");
        let post = create_post(conn, Some(&author), public("Lost <cat>"));
        let linked = create_post(conn, Some(&author), public("A link"));
        update(posts::table.find(linked.id)).set(posts::link.eq("https://example.test/a")).execute(conn).unwrap();
        create_post(conn, Some(&author), PostOpts { title: Some("Hush-hush".to_string()), ..Default::default() });
        let (event, _) = create_event(
            conn,
            &author,
            EventOpts { visibility: Visibility::GlobalPublic, title: Some("Street party".to_string()), default_occasion: None, ..Default::default() },
        );
        let location = Location { uniformly_formatted_address: "1 Main St, Durham".to_string(), ..Default::default() };
        let (_, occasion) = create_occasion(
            conn,
            &event,
            Some(&author),
            OccasionOpts { visibility: Visibility::GlobalPublic, location: Some(serde_json::to_value(location).unwrap()), ..Default::default() },
        );
        (author.id.to_proto_id(), post.id.to_proto_id(), linked.id.to_proto_id(), occasion.id.to_proto_id())
    };
    Town { site, author, post, linked, occasion }
}

#[test]
fn the_rss_feed_lists_the_posts_anyone_may_read() {
    let Town { site, author, post, linked, occasion } = town("files_rss");
    let feed = rss::Channel::read_from(site.page(&format!("/rss.xml?user_id={author}")).as_bytes()).unwrap();
    assert_eq!(feed.title(), "Pat Person | Posts | Test Town");
    assert_eq!(feed.link(), "https://site.test/");
    let mut items: Vec<_> = feed.items().iter().map(|i| (i.title().unwrap(), i.link().unwrap(), i.guid().unwrap().value())).collect();
    items.sort();
    let linked_page = format!("https://site.test/post/{linked}");
    let post_page = format!("https://site.test/post/{post}");
    assert_eq!(items, [("A link", "https://example.test/a", linked_page.as_str()), ("Lost <cat>", &post_page, &post_page)]);

    let whole_server = rss::Channel::read_from(site.page("/rss.xml").as_bytes()).unwrap();
    assert_eq!(whole_server.title(), "Test Town | Posts");
    let links: Vec<_> = whole_server.items().iter().map(|i| i.guid().unwrap().value()).collect();
    assert!(links.contains(&post_page.as_str()));
    assert!(!links.iter().any(|link| link.ends_with(&occasion)), "events aren't posts");
    // Nobody: an empty feed.
    let empty = rss::Channel::read_from(site.page(&format!("/rss.xml?user_id={}", nobody())).as_bytes()).unwrap();
    assert_eq!((empty.title(), empty.items().len()), (format!("User {} | Posts | Test Town", nobody()).as_str(), 0));
    assert!(site.page("/rss.xml?user_id=no!").starts_with("Error fetching posts"));
}

#[test]
fn the_atom_feed_lists_the_posts_anyone_may_read() {
    let Town { site, author, post, linked, .. } = town("files_atom");
    let feed = atom_syndication::Feed::read_from(site.page(&format!("/atom.xml?user_id={author}")).as_bytes()).unwrap();
    assert_eq!(feed.title().as_str(), "Pat Person | Posts | Test Town");
    let mut entries: Vec<_> = feed.entries().iter().map(|e| (e.title().to_string(), e.id().to_string(), e.links()[0].href().to_string())).collect();
    entries.sort();
    let page = |id: &str| format!("https://site.test/post/{id}");
    assert_eq!(
        entries,
        [
            ("A link".to_string(), page(&linked), "https://example.test/a".to_string()),
            ("Lost <cat>".to_string(), page(&post), page(&post)),
        ]
    );
    assert_eq!(feed.entries()[0].content().unwrap().value(), Some("Test content"));
    let whole_server = atom_syndication::Feed::read_from(site.page("/atom.xml").as_bytes()).unwrap();
    assert_eq!(whole_server.title().as_str(), "Test Town | Posts");
    let empty = atom_syndication::Feed::read_from(site.page(&format!("/atom.xml?user_id={}", nobody())).as_bytes()).unwrap();
    assert_eq!((empty.title().as_str(), empty.entries().len()), (format!("User {} | Posts | Test Town", nobody()).as_str(), 0));
    assert!(site.page("/atom.xml?user_id=no!").starts_with("Error fetching posts"));
}

/// The calendar's lines, unfolded.
fn calendar(site: &TestSite, query: &str) -> String {
    site.page(&format!("/calendar.ics{query}")).replace("\r\n ", "").replace("\r\n", "\n")
}

#[test]
fn the_calendar_lists_events_by_date_with_their_place() {
    let Town { site, author, occasion, .. } = town("files_ical");
    let listed = calendar(&site, &format!("?user_id={author}"));
    assert!(listed.contains("X-WR-CALNAME:Pat Person | Event Calendar | Test Town"), "{listed}");
    for line in [
        "SUMMARY:Street party".to_string(),
        format!("UID:{occasion}@site.test"),
        format!("https://site.test/event/{occasion}"),
        "LOCATION:1 Main St\\, Durham".to_string(),
    ] {
        assert!(listed.contains(&line), "{line} in {listed}");
    }
    assert!(calendar(&site, "").contains("X-WR-CALNAME:Test Town | Event Calendar"));
    let nobodys = calendar(&site, &format!("?user_id={}", nobody()));
    assert!(nobodys.contains(&format!("X-WR-CALNAME:User {} | Event Calendar | Test Town", nobody())) && !nobodys.contains("SUMMARY"));
    assert!(calendar(&site, "?user_id=no!").starts_with("Error fetching events"));
}

#[test]
fn one_event_or_one_of_its_dates_can_be_added_to_a_calendar() {
    let site = TestSite::new();
    let (event, first, second) = {
        let conn = &mut site.conn();
        configure(conn, |_| ());
        let author = create_user(conn, "files_ical_dates");
        let (event, post) = create_event(
            conn,
            &author,
            EventOpts { visibility: Visibility::GlobalPublic, title: Some("Band practice".to_string()), default_occasion: None, ..Default::default() },
        );
        let mut date = || create_occasion(conn, &event, Some(&author), OccasionOpts { visibility: Visibility::GlobalPublic, ..Default::default() }).1.id;
        (post.id.to_proto_id(), date().to_proto_id(), date().to_proto_id())
    };
    let whole = calendar(&site, &format!("?post_id={event}"));
    assert!(whole.contains("X-WR-CALNAME:Band practice | Test Town"));
    assert!(whole.contains(&format!("UID:{first}@")) && whole.contains(&format!("UID:{second}@")));
    let one = calendar(&site, &format!("?post_id={second}"));
    assert!(!one.contains(&format!("UID:{first}@")) && one.contains(&format!("UID:{second}@")));
    assert!(calendar(&site, &format!("?post_id={}", nobody())).starts_with("Error fetching events"));
}

#[test]
fn an_attendee_without_an_account_gets_their_own_rsvp_link_in_the_calendar() {
    let site = TestSite::new();
    let occasion = {
        let conn = &mut site.conn();
        configure(conn, |_| ());
        let author = create_user(conn, "files_ical_rsvp");
        let (event, _) = create_event(conn, &author, EventOpts { visibility: Visibility::GlobalPublic, default_occasion: None, ..Default::default() });
        let (occasion, post) = create_occasion(conn, &event, Some(&author), OccasionOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
        let attendee = json!({"name": "Ann", "contact_methods": [], "auth_token": "annstoken"});
        create_rsvp(conn, &occasion, RsvpOpts { anonymous_attendee: Some(attendee), moderation: Moderation::Approved, ..Default::default() });
        post.id.to_proto_id()
    };
    let link = format!("https://site.test/event/{occasion}?anonymousAuthToken=annstoken");
    assert!(calendar(&site, &format!("?post_id={occasion}&anonymous_auth_token=annstoken")).contains(&link));
    for other in ["", "&anonymous_auth_token=someone-elses"] {
        assert!(!calendar(&site, &format!("?post_id={occasion}{other}")).contains("annstoken"));
    }
}

#[test]
fn search_engines_are_told_of_the_public_pages() {
    let Town { site, post, occasion, .. } = town("files_sitemap");
    assert!(site.page("/robots.txt").contains("Sitemap: https://site.test/sitemap.xml"));
    let sitemap = site.page("/sitemap.xml");
    for path in ["".to_string(), "people".to_string(), format!("post/{post}"), format!("event/{occasion}")] {
        assert_eq!(sitemap.matches(&format!("<loc>https://site.test/{path}</loc>")).count(), 1, "{path}");
    }
    let manifest: serde_json::Value = serde_json::from_str(&site.page("/manifest.json")).unwrap();
    assert_eq!((&manifest["name"], &manifest["short_name"]), (&json!("Test Town"), &json!("Town")));
}

#[test]
fn the_servers_stylesheet_is_sent_once_and_then_only_when_it_changes() {
    let site = TestSite::new();
    let colors = |primary: u32| json!({"name": "Town", "colors": {"primary": primary, "navigation": 0x112233}});
    configure(&mut site.conn(), |c| c.server_info = colors(0xFF2E86AB));
    let first = site.get("/custom_css.css");
    assert_eq!(first.content_type(), Some(ContentType::CSS));
    let etag = first.headers().get_one("ETag").unwrap().to_string();
    assert!(first.into_string().unwrap().to_lowercase().contains("2e86ab"));
    let ask = || site.client.get("/custom_css.css").header(Header::new("If-None-Match", etag.clone())).dispatch().status();
    assert_eq!(ask(), Status::NotModified);
    configure(&mut site.conn(), |c| c.server_info = colors(0xFF000001));
    assert_eq!(ask(), Status::Ok);
}

#[test]
fn the_web_apps_files_are_served_as_themselves() {
    let site = TestSite::new();
    for (path, kind) in [
        ("/style/main.css", ContentType::CSS),
        ("/markdown.js", ContentType::JavaScript),
        ("/rellm-media.js", ContentType::JavaScript),
        ("/rellm-video.js", ContentType::JavaScript),
        ("/rellm-inbox-stream.js", ContentType::JavaScript),
        ("/service-worker.js", ContentType::JavaScript),
        ("/oauth-callback.html", ContentType::HTML),
    ] {
        let response = site.get(path);
        assert_eq!((response.status(), response.content_type()), (Status::Ok, Some(kind)), "{path}");
        assert!(response.headers().get_one("ETag").is_some(), "{path}");
    }
    for path in ["/style/none.css", "/dist/none.js", "/vendor/none.js"] {
        assert_eq!(site.get(path).status(), Status::NotFound, "{path}");
    }
    let missing = site.get("/vendor/none.js").into_string().unwrap();
    assert!(missing.contains("/vendor/none.js"), "{missing}");
}

#[test]
fn old_addresses_lead_to_their_pages() {
    let site = TestSite::new();
    for (path, to) in [
        ("/documentation", "/docs"),
        ("/docs", "/docs/protocol"),
        ("/flutter", "/"),
        ("/flutter/person/1", "/"),
        ("/tamagui", "/"),
        ("/tamagui/post/a?x=1", "/post/a?x=1"),
        ("/elm", "/"),
        ("/elm/auth/from/KEY", "/auth/from/KEY"),
    ] {
        let response = site.get(path);
        assert_eq!(response.status(), Status::SeeOther, "{path}");
        assert_eq!(response.headers().get_one("Location"), Some(to), "{path}");
    }
    assert!(site.page("/docs/protocol").contains("rellm.proto"));
}

#[test]
fn a_page_asked_for_without_tls_is_sent_to_its_secure_address() {
    let site = TestSite::redirecting();
    let page = site.get_from("files-insecure.test", "/posts?search_text=cats");
    assert_eq!(page.status(), Status::SeeOther);
    assert_eq!(page.headers().get_one("Location"), Some("https://files-insecure.test/posts?search_text=cats"));
    // A call keeps its method and body.
    let mut call = site.client.post("/rellm.Rellm/GetPosts");
    call.set_host(rocket::http::uri::Host::parse("files-insecure.test").unwrap());
    let call = call.dispatch();
    assert_eq!(call.status(), Status::PermanentRedirect);
    assert_eq!(call.headers().get_one("Location"), Some("https://files-insecure.test/rellm.Rellm/GetPosts"));
}

#[test]
fn a_page_names_the_backend_its_calls_go_to() {
    let site = TestSite::new();
    let backend = |from: &str| site.get_from(from, "/backend_host").into_string().unwrap();
    configure(&mut site.conn(), |_| ());
    assert_eq!(backend("files-own.test"), "files-own.test");
    let cdn = |cdn_grpc: bool| {
        configure(&mut site.conn(), |c| {
            let config = ExternalCdnConfig {
                frontend_host: "files-town.test".to_string(),
                backend_host: "backend.files-town.test".to_string(),
                cdn_grpc,
                ..Default::default()
            };
            c.external_cdn_config = Some(serde_json::to_value(config).unwrap())
        })
    };
    cdn(false);
    assert_eq!(backend("files-town.test"), "backend.files-town.test");
    assert_eq!(site.get_from("files-town.test", "/frontend_host").into_string().unwrap(), "backend.files-town.test");
    // Links in the feeds lead to the frontend, whichever host served them.
    assert!(site.get_from("backend.files-town.test", "/rss.xml").into_string().unwrap().contains("<link>https://files-town.test/</link>"));
    cdn(true);
    assert_eq!(backend("files-town.test"), "files-town.test");
    assert!(site.get_from("files-direct.test", "/rss.xml").into_string().unwrap().contains("<link>https://files-direct.test/</link>"));
}

#[test]
fn the_badge_shows_the_servers_name_version_and_colors() {
    let site = TestSite::new();
    let badge = || {
        let response = site.get("/info_shield");
        assert_eq!(response.status(), Status::TemporaryRedirect);
        response.headers().get_one("Location").unwrap().to_string()
    };
    configure(&mut site.conn(), |c| {
        c.server_info = json!({"name": "Long Name", "short_name": "A-B C", "colors": {"primary": 0xFF2E86ABu32, "navigation": 0x22}})
    });
    let location = badge();
    assert!(location.starts_with("https://img.shields.io/badge/A--B%20C-v"), "{location}");
    assert!(location.ends_with("-information?labelColor=2e86ab&color=000022"), "{location}");
    // A server that chose no colors has the web app's own.
    configure(&mut site.conn(), |c| c.server_info = json!({"name": "Plain"}));
    assert!(badge().ends_with("?labelColor=424242&color=424242"));
}

/// Stores `bytes` as a public image and returns its ID.
fn store_image(conn: &mut PgPooledConnection, name: &str, content_type: &'static str, bytes: &[u8]) -> String {
    let bucket = test_bucket();
    let owner = create_user(conn, name);
    let image = create_media_with_opts(conn, Some(&owner), MediaOpts { content_type, visibility: Visibility::GlobalPublic, ..Default::default() });
    let path = image.sizes()[0].object_storage_path.clone();
    bucket.block_on(bucket.bucket.put_object(&path, bytes)).unwrap();
    update(media::table.find(image.id)).set(media::created_at.eq(SystemTime::now())).execute(conn).unwrap();
    image.id.to_proto_id()
}

/// A red square, `side` pixels wide.
fn png(side: u32) -> Vec<u8> {
    let mut bytes = Vec::new();
    ico::IconImage::from_rgba_data(side, side, [200u8, 30, 30, 255].repeat((side * side) as usize)).write_png(&mut bytes).unwrap();
    bytes
}

fn with_logo(site: &TestSite, logo: &str) {
    configure(&mut site.conn(), |c| {
        c.server_info = json!({"name": "Town", "logo": {"square_media_id": logo}, "colors": {"primary": 1, "navigation": 2}})
    });
}

#[test]
fn the_icon_is_the_apps_until_the_server_has_a_logo() {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    let icon = site.get("/favicon.ico").into_bytes().unwrap();
    assert!(ico::IconDir::read(std::io::Cursor::new(&icon)).is_ok());
    let as_png = site.get("/favicon.png");
    assert_eq!(as_png.content_type(), Some(ContentType::PNG));
    assert!(as_png.into_bytes().unwrap().starts_with(b"\x89PNG"));

    let logo = store_image(&mut site.conn(), "files_png_logo", "image/png", &png(256));
    with_logo(&site, &logo);
    assert_eq!(site.get("/favicon.png").into_bytes().unwrap(), png(256), "a PNG is served as it is");
    let response = site.get("/favicon.ico");
    assert_eq!(response.content_type(), Some(ContentType::Icon));
    let icon = ico::IconDir::read(std::io::Cursor::new(response.into_bytes().unwrap())).unwrap();
    let image = icon.entries()[0].decode().unwrap();
    assert_eq!(&image.rgba_data()[..4], &[200, 30, 30, 255]);
    if ImageMagick::detect().is_some() {
        assert_eq!(icon.entries().iter().map(|entry| entry.width()).collect::<Vec<_>>(), [16, 32, 48, 64, 128, 256]);
    }
    // A logo whose file is gone is an error, not another server's picture.
    with_logo(&site, &nobody());
    assert_eq!(site.get("/favicon.ico").status(), Status::NotFound);
}

#[test]
fn an_ico_logo_is_served_as_a_png_too() {
    let site = TestSite::new();
    let mut icon = ico::IconDir::new(ico::ResourceType::Icon);
    icon.add_entry(ico::IconDirEntry::encode(&ico::IconImage::from_rgba_data(4, 4, [9u8, 9, 9, 255].repeat(16))).unwrap());
    let mut bytes = Vec::new();
    icon.write(&mut bytes).unwrap();
    let logo = store_image(&mut site.conn(), "files_ico_logo", "image/x-icon", &bytes);
    with_logo(&site, &logo);
    assert_eq!(site.get("/favicon.ico").into_bytes().unwrap(), bytes);
    let response = site.get("/favicon.png");
    assert_eq!(response.content_type(), Some(ContentType::PNG));
    assert!(response.into_bytes().unwrap().starts_with(b"\x89PNG"));
}

#[test]
fn the_badge_carries_an_svg_logo() {
    let site = TestSite::new();
    let svg = store_image(&mut site.conn(), "files_svg_logo", "image/svg+xml", b"<svg/>");
    with_logo(&site, &svg);
    let response = site.get("/info_shield");
    assert!(response.headers().get_one("Location").unwrap().ends_with("&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2Zy8%2B"));
    let png = store_image(&mut site.conn(), "files_badge_png_logo", "image/png", &png(256));
    with_logo(&site, &png);
    assert!(!site.get("/info_shield").headers().get_one("Location").unwrap().contains("logo="), "shields.io takes only SVG here");
}
