//! Specs for making a post's preview image: what is refused, and, where there is a browser, a whole run against pages served here.

use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::{Arc, Mutex};

use diesel::prelude::*;
use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::jobs;
use crate::logic::{find_browser_executable, start_browser};
use crate::marshaling::*;
use crate::models::{get_media, Media};
use crate::schema::{link_preview_attempts, posts};
use crate::tests::factories::*;
use crate::tests::server::configure;

fn link(conn: &mut PgPooledConnection, post_id: i64, link: &str) {
    diesel::update(posts::table.find(post_id)).set(posts::link.eq(link)).execute(conn).unwrap();
}

/// The media of `post_id`, and whether it counts as having its previews.
fn previews(conn: &mut PgPooledConnection, post_id: i64) -> (Vec<Media>, bool) {
    let (ids, generated): (Vec<Option<i64>>, bool) = posts::table.find(post_id).select((posts::media, posts::media_generated)).first(conn).unwrap();
    (ids.into_iter().flatten().map(|id| get_media(id, conn).unwrap()).collect(), generated)
}

fn attempts(conn: &mut PgPooledConnection, post_id: i64) -> Option<i32> {
    link_preview_attempts::table.filter(link_preview_attempts::post_id.eq(post_id)).select(link_preview_attempts::attempts).first(conn).optional().unwrap()
}

#[test]
fn nothing_is_made_when_an_admin_turned_previews_off() {
    let (mut conn, bucket) = (test_conn(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "lpg_off");
        let post = create_post(conn, Some(&user), PostOpts::default());
        link(conn, post.id, "http://127.0.0.1:1/");
        configure(conn, |c| {
            let settings = crate::protos::MediaSettings { disable_link_preview_images: true, ..normalized_media_settings(None) };
            c.media_settings = serde_json::to_value(settings).ok();
        });
        bucket.block_on(jobs::generate_link_preview_images::run(conn));
        assert!(previews(conn, post.id).0.is_empty() && attempts(conn, post.id).is_none());
        Ok(())
    });
}

#[test]
fn a_post_that_can_have_no_preview_is_tried_again_only_so_often() {
    let (mut conn, bucket) = (test_conn(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        configure(conn, |_| {});
        bucket.block_on(jobs::generate_link_preview_images::run(conn));
        let ownerless = create_post(conn, None, PostOpts::default());
        link(conn, ownerless.id, "http://127.0.0.1:1/");
        for tries in 1..=3 {
            bucket.block_on(jobs::generate_link_preview_images::run(conn));
            assert_eq!(attempts(conn, ownerless.id), Some(tries));
        }
        assert!(!previews(conn, ownerless.id).1);
        Ok(())
    });
}

/// A site of two pages, one with a picture and a cookie banner, and the paths it is asked for.
fn serve_pages() -> (String, Arc<Mutex<Vec<String>>>) {
    serve_pages_pointing_at("")
}

/// As `serve_pages`, with two more that send whoever loads them to `elsewhere`.
fn serve_pages_pointing_at(elsewhere: &str) -> (String, Arc<Mutex<Vec<String>>>) {
    let elsewhere = elsewhere.to_string();
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let base_url = format!("http://{address}");
    // The browser is let reach this server, and no other of our network.
    crate::logic::preview_proxy::ALLOWED_IN_TESTS.lock().unwrap().push(address);
    let requested = Arc::new(Mutex::new(vec![]));
    let record = requested.clone();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(mut stream) = stream else { continue };
            let record = record.clone();
            let elsewhere = elsewhere.clone();
            // (Each on its own: a browser opens connections it says nothing on.)
            std::thread::spawn(move || {
                let mut request = [0u8; 4096];
                let read = stream.read(&mut request).unwrap_or(0);
                let request = String::from_utf8_lossy(&request[..read]).to_string();
                let Some(path) = request.split(' ').nth(1) else { return };
                if path == "/redirect" {
                    record.lock().unwrap().push(path.to_string());
                    let _ = write!(stream, "HTTP/1.1 302 Found\r\nLocation: {elsewhere}/redirected\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                    return;
                }
                let reaching = format!("<!DOCTYPE html><img src='{elsewhere}/image'><iframe src='{elsewhere}/frame'></iframe>\
                    <script>fetch('{elsewhere}/fetch', {{mode: 'no-cors'}}); new WebSocket('{elsewhere}/socket'.replace('http', 'ws'))</script>");
                let (content_type, body) = match path {
                    "/reaching" => ("text/html", reaching.as_str()),
                    "/plain" => ("text/html", "<!DOCTYPE html><title>Plain</title><h1>Plain</h1>"),
                    "/pictured" => ("text/html", "<!DOCTYPE html><title>Pictured</title><img src='/photo.svg' width=600 height=400>\
                        <div class='cookie-banner' role='dialog' style='position: fixed'>We use cookies here<button>Reject</button></div>"),
                    "/photo.svg" => ("image/svg+xml", "<svg xmlns='http://www.w3.org/2000/svg' width='600' height='400'><rect width='600' height='400' fill='red'/></svg>"),
                    _ => ("text/plain", ""),
                };
                record.lock().unwrap().push(path.to_string());
                let _ = write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len());
            });
        }
    });
    (base_url, requested)
}

#[test]
fn a_page_can_t_send_the_browser_inside_the_network() {
    if find_browser_executable().is_none() || start_browser().is_err() {
        return;
    }
    // A server that is not let through, and pages that point the browser at it.
    let inside = TcpListener::bind("127.0.0.1:0").unwrap();
    inside.set_nonblocking(true).unwrap();
    let secret = format!("http://{}", inside.local_addr().unwrap());
    let (base_url, requested) = serve_pages_pointing_at(&secret);
    let browser = start_browser().unwrap();
    for page in [format!("{base_url}/reaching"), format!("{base_url}/redirect"), format!("{secret}/direct")] {
        let tab = browser.new_tab().unwrap();
        // (A refused page is an error to the browser, and nothing else.)
        tab.set_default_timeout(std::time::Duration::from_secs(5));
        let _ = tab.navigate_to(&page).and_then(|tab| tab.wait_until_navigated().map(|_| ()));
    }
    std::thread::sleep(std::time::Duration::from_secs(2));
    assert!(inside.accept().is_err(), "the browser connected to it");
    let requested = requested.lock().unwrap();
    assert!(requested.iter().any(|path| path == "/reaching") && requested.iter().any(|path| path == "/redirect"), "{requested:?}");
}

#[test]
fn a_linked_page_is_pictured_by_a_browser() {
    // (A machine may have one that can't be started, in a container say.)
    if find_browser_executable().is_none() || start_browser().is_err() {
        return;
    }
    let (base_url, requested) = serve_pages();
    let (mut conn, bucket) = (test_conn(), test_bucket());
    conn.test_transaction::<_, Status, _>(|conn| {
        configure(conn, |_| {});
        let user = create_user(conn, "lpg_browser");
        let mine = create_media(conn, Some(&user), "lpg/mine").id;
        let post = create_post(conn, Some(&user), PostOpts::default());
        diesel::update(posts::table.find(post.id)).set(posts::media.eq(vec![mine])).execute(conn).unwrap();
        link(conn, post.id, &format!("{base_url}/plain"));
        bucket.block_on(jobs::generate_link_preview_images::run(conn));

        let (media, generated) = previews(conn, post.id);
        assert!(generated);
        assert_eq!((media.len(), media[0].id), (2, mine), "one's own pictures stay first");
        let made = &media[1];
        assert!(made.generated && made.user_id == Some(user.id));
        let original = made.original().unwrap();
        assert_eq!(original.content_type, "image/png");
        let picture = bucket.block_on(bucket.bucket.get_object(&original.object_storage_path)).unwrap();
        assert!(picture.as_slice().starts_with(b"\x89PNG"));
        assert_eq!(picture.as_slice().len() as i64, original.size_bytes);

        // By hand, a post gets another although it has one. This page has a picture, but at an address of our own network:
        // it isn't fetched, and the page is photographed instead.
        link(conn, post.id, &format!("{base_url}/pictured"));
        bucket.block_on(jobs::regenerate_link_preview_images_for_post::run(&post.id.to_proto_id(), conn));
        let (media, _) = previews(conn, post.id);
        assert_eq!(media.len(), 3);
        assert!(media[2].name.as_ref().unwrap().contains("generated_preview"), "{:?}", media[2].name);
        let requested = requested.lock().unwrap();
        let times = |path: &str| requested.iter().filter(|r| *r == path).count();
        assert_eq!((times("/plain"), times("/pictured")), (1, 2));
        Ok(())
    });
}
