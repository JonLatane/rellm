//! Media files over HTTP (`web::media`, `web::media_hls`): who may upload, what is stored, who may see what, and how much of it.

use diesel::*;
use rocket::http::{Header, Status};
use rocket::local::blocking::LocalResponse;
use serde_json::json;

use crate::db_connection::PgPooledConnection;
use crate::logic::FFmpeg;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::{media, media_licenses, users};
use crate::tests::factories::*;
use crate::tests::server::{TestSite, access_token, configure};

fn someone(site: &TestSite, name: &str) -> (models::User, String) {
    let conn = &mut site.conn();
    let user = create_user(conn, name);
    let token = access_token(conn, &user);
    (user, token)
}

fn upload<'a>(site: &'a TestSite, token: Option<&str>, name: &str, kind: &str, bytes: &[u8]) -> LocalResponse<'a> {
    let mut request = site.client.post("/media").header(Header::new("Content-Type", kind.to_string())).body(bytes);
    request.add_header(Header::new("Filename", name.to_string()));
    request.set_host(rocket::http::uri::Host::parse("site.test").unwrap());
    if let Some(token) = token {
        request.add_header(Header::new("Authorization", token.to_string()));
    }
    request.dispatch()
}

/// `user`'s item with a file of its own for every `(conversion, content type, bytes)`.
fn store(conn: &mut PgPooledConnection, user: &models::User, visibility: Visibility, name: &'static str, files: &[(MediaConversion, &str, &[u8])]) -> models::Media {
    let bucket = test_bucket();
    let item = create_media_with_opts(conn, Some(user), MediaOpts { visibility, name: Some(name), ..Default::default() });
    let sizes = files
        .iter()
        .map(|(conversion, content_type, bytes)| {
            let path = format!("test/web_media/{}", uuid::Uuid::new_v4());
            bucket.block_on(bucket.bucket.put_object(&path, bytes)).unwrap();
            models::MediaSize {
                conversion: *conversion as i32,
                object_storage_path: path,
                content_type: content_type.to_string(),
                size_bytes: bytes.len() as i64,
                aspect_ratio: None,
            }
        })
        .collect();
    set_media_sizes(conn, &item, sizes)
}

fn get<'a>(site: &'a TestSite, path: &str, token: Option<&str>, range: Option<&str>) -> LocalResponse<'a> {
    let mut request = site.client.get(path.to_string());
    request.set_host(rocket::http::uri::Host::parse("site.test").unwrap());
    if let Some(token) = token {
        request.add_header(Header::new("Authorization", token.to_string()));
    }
    if let Some(range) = range {
        request.add_header(Header::new("Range", range.to_string()));
    }
    request.dispatch()
}

#[test]
fn an_upload_is_stored_counted_and_served_back() {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    let (user, token) = someone(&site, "media_uploader");
    let response = upload(&site, Some(&token), "cat.txt", "text/plain", b"meow");
    assert_eq!(response.status(), Status::Ok);
    let id = response.into_string().unwrap();
    {
        let conn = &mut site.conn();
        let item: models::Media = media::table.find(id.to_db_id().unwrap()).first(conn).unwrap();
        assert_eq!((item.user_id, item.name.as_deref()), (Some(user.id), Some("cat.txt")));
        assert_eq!((item.sizes()[0].content_type.as_str(), item.sizes()[0].size_bytes), ("text/plain", 4));
        let used: i64 = users::table.find(user.id).select(users::media_storage_bytes_used).first(conn).unwrap();
        assert_eq!(used, 4);
    }
    let served = get(&site, &format!("/media/{id}"), None, None);
    assert_eq!(served.headers().get_one("Access-Control-Allow-Origin"), Some("*"));
    assert_eq!(served.into_string().unwrap(), "meow");
    // A video's preview frame starts a second in.
    let video = upload(&site, Some(&token), "cat.mp4", "video/mp4", b"film").into_string().unwrap();
    let metadata: serde_json::Value = media::table.find(video.to_db_id().unwrap()).select(media::metadata).first(&mut site.conn()).unwrap();
    assert_eq!(metadata["video_preview_time_ms"], json!(1000));
}

#[test]
fn nobody_uploads_without_signing_in() {
    let site = TestSite::new();
    for token in [None, Some("not-a-token")] {
        assert_eq!(upload(&site, token, "cat.txt", "text/plain", b"meow").status(), Status::Unauthorized);
    }
    assert_eq!(site.client.options("/media").dispatch().status(), Status::Ok);
    assert_eq!(site.client.options("/media/abc").dispatch().status(), Status::Ok);
}

#[test]
fn an_upload_over_a_limit_is_refused_and_not_kept() {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    let (user, token) = someone(&site, "media_limited");
    let count = |site: &TestSite| media::table.filter(media::user_id.eq(user.id)).count().get_result::<i64>(&mut site.conn()).unwrap();
    update(users::table.find(user.id)).set(users::media_storage_limit_bytes.eq(3_i64)).execute(&mut site.conn()).unwrap();
    let refused = upload(&site, Some(&token), "cat.txt", "text/plain", b"meow");
    assert_eq!(refused.status(), Status::PayloadTooLarge);
    assert_eq!(count(&site), 0);

    update(users::table.find(user.id)).set(users::media_storage_limit_bytes.eq(None::<i64>)).execute(&mut site.conn()).unwrap();
    configure(&mut site.conn(), |c| {
        let settings = MediaSettings { server_media_allocation_bytes: 3, ..normalized_media_settings(None) };
        c.media_settings = Some(serde_json::to_value(settings).unwrap())
    });
    assert_eq!(upload(&site, Some(&token), "cat.txt", "text/plain", b"meow").status(), Status::PayloadTooLarge);
    assert_eq!(count(&site), 0);
}

#[test]
fn a_file_is_only_for_those_who_may_see_it() {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    let (owner, owners) = someone(&site, "media_owner");
    let (follower, followers) = someone(&site, "media_follower");
    let (_, strangers) = someone(&site, "media_stranger");
    create_follow(&mut site.conn(), &follower, &owner);
    let (ok, hidden) = (Status::Ok, Status::NotFound);
    for (visibility, expected) in [
        (Visibility::GlobalPublic, [ok, ok, ok, ok]),
        (Visibility::ServerPublic, [ok, ok, ok, hidden]),
        (Visibility::Limited, [ok, ok, hidden, hidden]),
        (Visibility::Private, [ok, hidden, hidden, hidden]),
    ] {
        let item = store(&mut site.conn(), &owner, visibility, "file", &[(MediaConversion::Original, "text/plain", b"hello")]);
        let path = format!("/media/{}", item.id.to_proto_id());
        let statuses = [Some(owners.as_str()), Some(&followers), Some(&strangers), None].map(|token| get(&site, &path, token, None).status());
        assert_eq!(statuses, expected, "{visibility:?}");
        // The token may also be in the address, or a cookie: what an <img> can send.
        assert_eq!(get(&site, &format!("{path}?authorization={owners}"), None, None).status(), Status::Ok);
        let cookie = rocket::http::Cookie::new("rellm_access_token", owners.clone());
        let mut request = site.client.get(path.clone()).cookie(cookie);
        request.set_host(rocket::http::uri::Host::parse("site.test").unwrap());
        assert_eq!(request.dispatch().status(), Status::Ok);
    }
    assert_eq!(get(&site, "/media/no!", None, None).status(), Status::BadRequest);
    assert_eq!(get(&site, &format!("/media/{}", 999_999_999_i64.to_proto_id()), None, None).status(), Status::NotFound);
}

#[test]
fn licensed_media_is_a_preview_until_it_is_licensed() {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    let (owner, owners) = someone(&site, "media_licensor");
    let (buyer, buyers) = someone(&site, "media_licensee");
    let song = store(
        &mut site.conn(),
        &owner,
        Visibility::Licensed,
        "My/song",
        &[
            (MediaConversion::Original, "audio/wav", b"whole song"),
            (MediaConversion::Medium, "audio/mp4", b"whole medium song"),
            (MediaConversion::UnlicensedPreviewMedium, "audio/mp4", b"thirty seconds"),
        ],
    );
    let path = format!("/media/{}", song.id.to_proto_id());
    for size in ["", "?size=original", "?size=medium"] {
        let response = get(&site, &format!("{path}{size}"), Some(&buyers), None);
        assert!(response.headers().get_one("Cache-Control").unwrap().contains("private"));
        assert_eq!(response.into_string().unwrap(), "thirty seconds", "{size}");
    }
    assert_eq!(get(&site, &format!("{path}?size=original"), Some(&owners), None).into_string().unwrap(), "whole song");
    insert_into(media_licenses::table)
        .values((media_licenses::media_id.eq(song.id), media_licenses::user_id.eq(buyer.id)))
        .execute(&mut site.conn())
        .unwrap();
    let response = get(&site, &format!("{path}?size=original&download=true"), Some(&buyers), None);
    assert_eq!(
        response.headers().get_one("Content-Disposition"),
        Some("attachment; filename=\"My_song (original).wav\"; filename*=UTF-8''My_song%20%28original%29.wav")
    );
    assert_eq!(response.into_string().unwrap(), "whole song");
    update(media_licenses::table.filter(media_licenses::user_id.eq(buyer.id)))
        .set(media_licenses::revoked_at.eq(std::time::SystemTime::now()))
        .execute(&mut site.conn())
        .unwrap();
    assert_eq!(get(&site, &path, Some(&buyers), None).into_string().unwrap(), "thirty seconds");
    // With nothing harmless to show, it is refused.
    let bare = store(&mut site.conn(), &owner, Visibility::Licensed, "bare", &[(MediaConversion::Original, "audio/wav", b"whole song")]);
    assert_eq!(get(&site, &format!("/media/{}", bare.id.to_proto_id()), Some(&buyers), None).status(), Status::Forbidden);
}

#[test]
fn a_player_can_ask_for_part_of_a_file() {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    let (owner, _) = someone(&site, "media_ranged");
    let item = store(&mut site.conn(), &owner, Visibility::GlobalPublic, "clip", &[(MediaConversion::Original, "video/mp4", b"0123456789")]);
    let path = format!("/media/{}", item.id.to_proto_id());
    for (range, content_range, body) in [
        ("bytes=2-4", "bytes 2-4/10", "234"),
        ("bytes=7-", "bytes 7-9/10", "789"),
        ("bytes=-2", "bytes 8-9/10", "89"),
    ] {
        let response = get(&site, &path, None, Some(range));
        assert_eq!(response.status(), Status::PartialContent, "{range}");
        assert_eq!(response.headers().get_one("Content-Range"), Some(content_range));
        assert_eq!(response.into_string().unwrap(), body);
    }
    let beyond = get(&site, &path, None, Some("bytes=10-"));
    assert_eq!((beyond.status(), beyond.headers().get_one("Content-Range")), (Status::RangeNotSatisfiable, Some("bytes */10")));
    let whole = get(&site, &path, None, None);
    assert_eq!((whole.status(), whole.headers().get_one("Accept-Ranges")), (Status::Ok, Some("bytes")));
}

#[test]
fn a_server_can_keep_other_sites_from_reading_its_media_anonymously() {
    let site = TestSite::new();
    configure(&mut site.conn(), |c| {
        let settings = MediaSettings { block_cors_anonymous_media_access: true, ..normalized_media_settings(None) };
        c.media_settings = Some(serde_json::to_value(settings).unwrap())
    });
    let (owner, token) = someone(&site, "media_cors");
    let item = store(&mut site.conn(), &owner, Visibility::GlobalPublic, "file", &[(MediaConversion::Original, "text/plain", b"hello")]);
    let path = format!("/media/{}", item.id.to_proto_id());
    let anonymous = get(&site, &path, None, None);
    assert_eq!(anonymous.status(), Status::Ok);
    assert_eq!(anonymous.headers().get_one("Access-Control-Allow-Origin"), None);
    assert_eq!(anonymous.headers().get_one("X-Rellm-Block-CORS"), None, "only a note to ourselves");
    assert_eq!(get(&site, &path, Some(&token), None).headers().get_one("Access-Control-Allow-Origin"), Some("*"));
}

/// A two-second H.264 clip, or nothing without `ffmpeg`.
fn clip() -> Option<Vec<u8>> {
    FFmpeg::detect()?;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("clip.mp4");
    let made = std::process::Command::new("ffmpeg")
        .args(["-v", "error", "-f", "lavfi", "-i", "testsrc=size=64x48:rate=10:duration=2", "-c:v", "libx264", "-pix_fmt", "yuv420p"])
        .arg(&path)
        .status()
        .ok()?;
    made.success().then(|| std::fs::read(path).unwrap())
}

#[test]
fn a_video_is_streamed_where_the_admin_turned_streaming_on() {
    let Some(clip) = clip() else { return };
    let site = TestSite::new();
    let streaming = |on: bool| {
        let settings = MediaSettings { hls_streaming_enabled: on, ..normalized_media_settings(None) };
        configure(&mut site.conn(), |c| c.media_settings = Some(serde_json::to_value(settings).unwrap()))
    };
    let (owner, token) = someone(&site, "media_streamer");
    let video = store(
        &mut site.conn(),
        &owner,
        Visibility::ServerPublic,
        "film",
        &[(MediaConversion::Original, "video/mp4", &clip), (MediaConversion::Small, "video/mp4", &clip), (MediaConversion::Medium, "video/mp4", &clip)],
    );
    let base = format!("/media/hls/{}", video.id.to_proto_id());
    streaming(false);
    assert_eq!(get(&site, &format!("{base}/master.m3u8"), Some(&token), None).status(), Status::NotFound);
    assert_eq!(get(&site, &format!("{base}/small/playlist.m3u8"), Some(&token), None).status(), Status::NotFound);
    streaming(true);
    assert_eq!(get(&site, &format!("{base}/master.m3u8"), None, None).status(), Status::NotFound, "not for everyone");

    let master = get(&site, &format!("{base}/master.m3u8?authorization={token}"), None, None);
    assert!(master.headers().get_one("Cache-Control").unwrap().contains("private"), "it has the viewer's token in it");
    let master = master.into_string().unwrap();
    let variants: Vec<_> = master.lines().filter(|line| !line.starts_with('#') && !line.is_empty()).collect();
    assert_eq!(variants.len(), 2, "{master}");
    assert!(variants[0].contains(&format!("authorization={token}")));

    let playlist = get(&site, &format!("{base}/{}", variants[0]), None, None).into_string().unwrap();
    let segment = playlist.lines().find(|line| line.contains(".ts")).expect("a segment");
    let folder = variants[0].split_once('/').unwrap().0;
    let response = get(&site, &format!("{base}/{folder}/{segment}"), None, None);
    assert_eq!(response.status(), Status::Ok);
    assert_eq!(response.content_type().unwrap().to_string(), "video/mp2t");
    assert!(response.into_bytes().unwrap().starts_with(b"\x47"), "an MPEG transport stream");

    for path in ["small/99.ts", "small/playlist.m3u8?v=older", "huge/playlist.m3u8"] {
        assert_eq!(get(&site, &format!("{base}/{path}"), Some(&token), None).status(), Status::NotFound, "{path}");
    }
    let picture = store(&mut site.conn(), &owner, Visibility::GlobalPublic, "photo", &[(MediaConversion::Original, "image/png", b"x")]);
    assert_eq!(get(&site, &format!("/media/hls/{}/master.m3u8", picture.id.to_proto_id()), None, None).status(), Status::NotFound);
}
