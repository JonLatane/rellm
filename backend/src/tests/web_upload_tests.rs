//! Uploading a file in chunks over HTTP (`web::media_uploads`): the protocol as a client sees it, what it is refused, and what is left
//! behind. `media_upload_tests` has the rules underneath.

use std::time::{Duration, SystemTime};

use diesel::*;
use rocket::http::{Header, Status};

use crate::logic::chunked_uploads::{CHUNK_BYTES, claim_upload};
use crate::marshaling::*;
use crate::models;
use crate::schema::{media, media_uploads, users};
use crate::tests::factories::*;
use crate::tests::server::{TestSite, access_token, configure};

struct Client<'a> {
    site: &'a TestSite,
    user: models::User,
    token: String,
}

impl Client<'_> {
    fn new<'a>(site: &'a TestSite, name: &str) -> Client<'a> {
        let conn = &mut site.conn();
        let user = create_user(conn, name);
        let token = access_token(conn, &user);
        Client { site, user, token }
    }

    /// What a `POST` is answered: the status and the body.
    fn post(&self, path: &str, headers: &[(&'static str, &str)], body: &[u8]) -> (Status, String) {
        let mut request = self.site.client.post(format!("/media/uploads{path}")).body(body);
        request.set_host(rocket::http::uri::Host::parse("site.test").unwrap());
        request.add_header(Header::new("Authorization", self.token.clone()));
        for (name, value) in headers {
            request.add_header(Header::new(*name, value.to_string()));
        }
        let response = request.dispatch();
        (response.status(), response.into_string().unwrap_or_default())
    }

    fn start(&self, bytes: &str, key: &str) -> (Status, String) {
        let headers = [("Filename", "trip.mp4"), ("Content-Type", "video/mp4"), ("Upload-Length", bytes), ("Upload-Key", key)];
        self.post("", &headers, b"")
    }

    /// The upload's ID, which has to be given.
    fn started(&self, bytes: i64, key: &str) -> String {
        let (status, body) = self.start(&bytes.to_string(), key);
        assert_eq!(status, Status::Ok, "{body}");
        serde_json::from_str::<serde_json::Value>(&body).unwrap()["upload_id"].as_str().unwrap().to_string()
    }

    fn chunk(&self, id: &str, number: &str, body: &[u8]) -> (Status, String) {
        self.post(&format!("/{id}/chunks/{number}"), &[], body)
    }

    fn step(&self, id: &str, step: &str) -> (Status, String) {
        self.post(&format!("/{id}/{step}"), &[], b"")
    }

    fn uploads(&self) -> i64 {
        media_uploads::table.filter(media_uploads::user_id.eq(self.user.id)).count().get_result(&mut self.site.conn()).unwrap()
    }

    fn items(&self) -> i64 {
        media::table.filter(media::user_id.eq(self.user.id)).count().get_result(&mut self.site.conn()).unwrap()
    }
}

fn site() -> TestSite {
    let site = TestSite::new();
    configure(&mut site.conn(), |_| ());
    site
}

fn says(status: Status, message: &str) -> (Status, String) {
    (status, message.to_string())
}

#[test]
fn a_file_sent_in_chunks_is_served_whole() {
    let site = site();
    let client = Client::new(&site, "wu_whole");
    let (status, body) = client.start(&(CHUNK_BYTES + 3).to_string(), "trip");
    assert_eq!(status, Status::Ok);
    let told: serde_json::Value = serde_json::from_str(&body).unwrap();
    assert_eq!((told["chunk_bytes"].as_i64(), told["chunk_count"].as_i64()), (Some(CHUNK_BYTES), Some(2)));
    let id = told["upload_id"].as_str().unwrap();
    assert_eq!(client.start(&(CHUNK_BYTES + 3).to_string(), "trip"), (Status::Ok, body.clone()), "asked again, it is the same upload");

    assert_eq!(client.chunk(id, "2", b"end"), says(Status::Ok, ""));
    assert_eq!(client.step(id, "finish"), says(Status::BadRequest, "Some chunks of this upload are missing."));
    assert_eq!(client.chunk(id, "1", &vec![7; CHUNK_BYTES as usize]), says(Status::Ok, ""));
    let (status, media_id) = client.step(id, "finish");
    assert_eq!(status, Status::Ok, "{media_id}");
    assert_eq!(client.step(id, "finish"), (Status::Ok, media_id.clone()), "asked again, it is the same item");
    assert_eq!(client.chunk(id, "1", b"late"), says(Status::Conflict, "This upload is being finished."));
    assert_eq!(client.step(id, "cancel"), says(Status::Conflict, "This upload is being finished."));
    assert_eq!(client.items(), 1);

    let item: models::Media = media::table.find(media_id.to_db_id().unwrap()).first(&mut site.conn()).unwrap();
    assert_eq!(item.name.as_deref(), Some("trip.mp4"));
    assert_eq!((item.sizes()[0].content_type.as_str(), item.sizes()[0].size_bytes), ("video/mp4", CHUNK_BYTES + 3));
    let served = site.get(&format!("/media/{media_id}")).into_bytes().unwrap();
    assert_eq!(served.len() as i64, CHUNK_BYTES + 3);
    assert_eq!((served[0], &served[served.len() - 3..]), (7, &b"end"[..]));
}

#[test]
fn a_start_that_makes_no_sense_is_refused() {
    let site = site();
    let client = Client::new(&site, "wu_start");
    let impossible = says(Status::BadRequest, "A file of that size can't be uploaded.");
    assert_eq!(client.start("0", "k"), impossible);
    assert_eq!(client.start("-5", "k"), impossible);
    assert_eq!(client.start(&i64::MAX.to_string(), "k"), impossible);
    assert_eq!(client.start("many", "k").0, Status::BadRequest);
    assert_eq!(client.start("10", "").0, Status::BadRequest, "a key is not blank");
    assert_eq!(client.start("10", &"k".repeat(101)).0, Status::BadRequest, "nor endless");
    assert_eq!(client.post("", &[("Filename", "a"), ("Content-Type", "video/mp4")], b"").0, Status::BadRequest, "how long is it?");
    assert_eq!(client.uploads(), 0);

    client.started(10, "k");
    assert_eq!(client.start("11", "k"), says(Status::BadRequest, "This upload was started with another file."));
}

#[test]
fn an_upload_is_nobody_elses() {
    let site = site();
    let (owner, other) = (Client::new(&site, "wu_owner"), Client::new(&site, "wu_other"));
    let id = owner.started(3, "k");
    let unknown = says(Status::NotFound, "This upload was canceled or has expired.");
    assert_eq!(other.chunk(&id, "1", b"abc"), unknown);
    assert_eq!(other.step(&id, "finish"), unknown);
    assert_eq!(other.step(&id, "cancel"), unknown);
    assert_ne!(other.started(3, "k"), id, "a key is its user's own");

    let nobody = Client { site: &site, user: other.user.clone(), token: "not-a-token".to_string() };
    assert_eq!(nobody.start("3", "k").0, Status::Unauthorized);
    assert_eq!(nobody.chunk(&id, "1", b"abc").0, Status::Unauthorized);
    assert_eq!(nobody.step(&id, "finish").0, Status::Unauthorized);
    assert_eq!(nobody.step(&id, "cancel").0, Status::Unauthorized);

    // A browser asks first whether it may.
    for path in ["", "/x/chunks/1", "/x/finish"] {
        let response = site.client.options(format!("/media/uploads{path}")).dispatch();
        assert_eq!((response.status(), response.headers().get_one("Access-Control-Allow-Origin")), (Status::Ok, Some("*")), "{path}");
    }
}

#[test]
fn a_chunk_is_one_of_the_uploads_and_exactly_its_size() {
    let site = site();
    let client = Client::new(&site, "wu_chunk");
    let id = client.started(3, "k");
    let no_such = says(Status::BadRequest, "This upload has no such chunk.");
    assert_eq!(client.chunk(&id, "0", b"abc"), no_such);
    assert_eq!(client.chunk(&id, "2", b"abc"), no_such);
    let wrong_size = says(Status::BadRequest, "The chunk isn't the size it should be.");
    assert_eq!(client.chunk(&id, "1", b"ab"), wrong_size);
    assert_eq!(client.chunk(&id, "1", b"abcd"), wrong_size);
    assert_eq!(client.step(&id, "finish"), says(Status::BadRequest, "Some chunks of this upload are missing."));
    assert_eq!(client.chunk(&id, "1", b"abc"), says(Status::Ok, ""));

    // While one request puts it together, no other touches it.
    assert!(claim_upload(&id, &mut site.conn()).unwrap());
    let taken = says(Status::Conflict, "This upload is being finished.");
    assert_eq!(client.chunk(&id, "1", b"abc"), taken);
    assert_eq!(client.step(&id, "finish"), taken);
    assert_eq!(client.step(&id, "cancel"), taken);
    assert_eq!(client.items(), 0);
}

#[test]
fn a_canceled_upload_is_gone() {
    let site = site();
    let client = Client::new(&site, "wu_cancel");
    let id = client.started(3, "k");
    assert_eq!(client.chunk(&id, "1", b"abc"), says(Status::Ok, ""));
    assert_eq!(client.step(&id, "cancel"), says(Status::Ok, ""));
    assert_eq!(client.uploads(), 0);
    let unknown = says(Status::NotFound, "This upload was canceled or has expired.");
    assert_eq!(client.step(&id, "finish"), unknown);
    assert_eq!(client.chunk(&id, "1", b"abc"), unknown);
    assert_ne!(client.started(3, "k"), id, "its key is free again");
}

#[test]
fn what_does_not_fit_is_refused_first_and_again_at_the_end() {
    let site = site();
    let client = Client::new(&site, "wu_room");
    let limit = |bytes: i64| {
        update(users::table.find(client.user.id)).set(users::media_storage_limit_bytes.eq(bytes)).execute(&mut site.conn()).unwrap();
    };
    limit(5);
    let refusal = |used: &str| says(Status::PayloadTooLarge, used);
    assert_eq!(client.start("6", "k"), refusal("This upload (6 bytes) would exceed your storage limit (0 bytes of 5 bytes used)."));
    let id = client.started(5, "k");
    assert_eq!(client.chunk(&id, "1", b"abcde"), says(Status::Ok, ""));
    let path: String = media_uploads::table.find(&id).select(media_uploads::object_storage_path).first(&mut site.conn()).unwrap();

    limit(4); // (something else took the room meanwhile)
    assert_eq!(
        client.step(&id, "finish"),
        refusal("This upload (5 bytes) would exceed your storage limit (0 bytes of 4 bytes used).")
    );
    assert_eq!((client.items(), client.uploads()), (0, 0));
    let bucket = test_bucket();
    assert!(bucket.block_on(bucket.bucket.head_object(&path)).is_err(), "nor is the file left in storage");
}

#[test]
fn a_fourth_upload_waits_unless_one_has_stalled() {
    let site = site();
    let client = Client::new(&site, "wu_many");
    let first = client.started(3, "1");
    client.started(3, "2");
    client.started(3, "3");
    assert_eq!(client.start("3", "4"), says(Status::TooManyRequests, "Too many uploads at once. Let one finish first."));

    update(media_uploads::table.find(&first))
        .set(media_uploads::updated_at.eq(SystemTime::now() - Duration::from_secs(11 * 60)))
        .execute(&mut site.conn())
        .unwrap();
    client.started(3, "4");
    assert_eq!(client.uploads(), 3);
    assert_eq!(client.step(&first, "finish").0, Status::NotFound, "the stalled one gave way");
}

#[test]
fn a_finish_that_fails_can_be_tried_again() {
    let site = site();
    let client = Client::new(&site, "wu_again");
    let id = client.started(3, "k");
    assert_eq!(client.chunk(&id, "1", b"abc"), says(Status::Ok, ""));
    let row = media_uploads::table.find(&id);
    let storage_id: String = row.select(media_uploads::object_storage_upload_id).first(&mut site.conn()).unwrap();
    let set = |to: &str| update(row).set(media_uploads::object_storage_upload_id.eq(to)).execute(&mut site.conn()).unwrap();
    set("no-such-upload");
    assert_eq!(client.step(&id, "finish"), says(Status::InternalServerError, ""), "what went wrong is ours to read, in the log");
    assert_eq!((client.items(), client.uploads()), (0, 1));
    set(&storage_id);
    assert_eq!(client.step(&id, "finish").0, Status::Ok);
    assert_eq!(client.items(), 1);
}
