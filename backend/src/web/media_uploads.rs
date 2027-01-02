//! Uploading a file in chunks; see `logic::chunked_uploads` for why, and `protos/rellm.proto` for the protocol as clients see it:
//!
//! 1. `POST /media/uploads` (`Filename`, `Content-Type`, `Upload-Length`, `Upload-Key`) answers the upload's ID and the size of its
//!    chunks -- the same upload if asked again with the same key.
//! 2. `POST /media/uploads/<id>/chunks/<number>`, from 1, in any order; one that failed is simply sent again.
//! 3. `POST /media/uploads/<id>/finish` answers the new media's ID, as `POST /media` does -- the same one if asked again.
//!
//! `POST /media/uploads/<id>/cancel` gives up. Everything is a `POST`, which the CORS headers already allow.

use std::time::SystemTime;

use rocket::data::ToByteUnit;
use rocket::http::uri::Host;
use rocket::http::{CookieJar, Status};
use rocket::request::{FromRequest, Outcome};
use rocket::serde::json::Json;
use rocket::tokio::sync::Semaphore;
use rocket::{routes, Data, Request, Route, State};
use uuid::Uuid;

use super::headers::{AuthHeader, ContentTypeHeader, FilenameHeader};
use super::media::{get_media_user, no_message, upload_object_path};
use super::RocketState;
use crate::db_connection::PgPooledConnection;
use crate::logic::chunked_uploads::*;
use crate::logic::log_redaction::safe_error;
use crate::marshaling::ToProtoId;

lazy_static! {
    pub static ref MEDIA_UPLOAD_ENDPOINTS: Vec<Route> = routes![
        start_options,
        start,
        chunk_options,
        chunk,
        step_options,
        finish,
        cancel
    ];
}

type Refusal = (Status, String);

/// How many chunks are held in memory at once, on their way from a temporary file to object storage.
static CHUNKS_IN_MEMORY: Semaphore = Semaphore::const_new(4);

/// The whole file's size in bytes, said before any of it is sent.
pub struct UploadLength(i64);

#[rocket::async_trait]
impl<'r> FromRequest<'r> for UploadLength {
    type Error = ();

    async fn from_request(req: &'r Request<'_>) -> Outcome<Self, Self::Error> {
        match req.headers().get_one("Upload-Length").and_then(|length| length.parse().ok()) {
            Some(length) => Outcome::Success(UploadLength(length)),
            None => Outcome::Error((Status::BadRequest, ())),
        }
    }
}

/// The client's own name for the upload, which makes asking again (its answer was lost) safe.
pub struct UploadKey<'r>(Option<&'r str>);

#[rocket::async_trait]
impl<'r> FromRequest<'r> for UploadKey<'r> {
    type Error = ();

    async fn from_request(req: &'r Request<'_>) -> Outcome<Self, Self::Error> {
        match req.headers().get_one("Upload-Key") {
            Some(key) if key.is_empty() || key.len() > 100 => Outcome::Error((Status::BadRequest, ())),
            key => Outcome::Success(UploadKey(key)),
        }
    }
}

#[derive(serde::Serialize)]
pub struct StartedUpload {
    upload_id: String,
    chunk_bytes: i64,
    chunk_count: i32,
}

/// What a client is told of an upload it started under a key before, if it did.
fn started_before(
    key: &UploadKey<'_>,
    user_id: i64,
    total_bytes: i64,
    conn: &mut PgPooledConnection,
) -> Result<Option<Json<StartedUpload>>, Refusal> {
    let Some(key) = key.0 else { return Ok(None) };
    match find_started_upload(key, user_id, conn).map_err(internal)? {
        Some(upload) if upload.total_bytes != total_bytes => {
            Err((Status::BadRequest, "This upload was started with another file.".into()))
        }
        upload => Ok(upload.map(told)),
    }
}

fn told(upload: MediaUpload) -> Json<StartedUpload> {
    Json(StartedUpload { chunk_count: upload.chunk_count(), chunk_bytes: upload.chunk_bytes, upload_id: upload.id })
}

#[rocket::options("/media/uploads")]
pub async fn start_options() -> &'static str {
    ""
}

#[rocket::options("/media/uploads/<_id>/chunks/<_number>")]
pub async fn chunk_options(_id: &str, _number: &str) -> &'static str {
    ""
}

#[rocket::options("/media/uploads/<_id>/<_step>")]
pub async fn step_options(_id: &str, _step: &str) -> &'static str {
    ""
}

#[rocket::post("/media/uploads")]
pub async fn start(
    cookies: &CookieJar<'_>,
    state: &State<RocketState>,
    auth_header: Option<AuthHeader<'_>>,
    content_type: ContentTypeHeader<'_>,
    file_name: FilenameHeader<'_>,
    length: UploadLength,
    key: UploadKey<'_>,
    host: &Host<'_>,
) -> Result<Json<StartedUpload>, Refusal> {
    let user = get_media_user(None, auth_header, cookies, state).map_err(no_message)?;
    if !is_possible_size(length.0) {
        return Err((Status::BadRequest, "A file of that size can't be uploaded.".into()));
    }
    // Said now, rather than after the whole file was sent. Checked again at the end, when other uploads may have come in between.
    let room = {
        let mut conn = connection(state)?;
        if let Some(started) = started_before(&key, user.id, length.0, &mut conn)? {
            return Ok(started);
        }
        if let Some(refusal) = storage_refusal(&user, length.0, &mut conn) {
            return Err((Status::PayloadTooLarge, refusal));
        }
        room_for_upload(user.id, &mut conn).map_err(internal)?
    };
    match room {
        Room::Free => {}
        Room::Replacing(stalled) => discard(&stalled, state).await?,
        Room::None => return Err((Status::TooManyRequests, "Too many uploads at once. Let one finish first.".into())),
    }

    let object_storage_path = upload_object_path(&user, host, file_name.0);
    let started =
        state.bucket.initiate_multipart_upload(&object_storage_path, content_type.0).await.map_err(storage_failed)?;
    let now = SystemTime::now();
    let upload = MediaUpload {
        id: Uuid::new_v4().to_string(),
        user_id: Some(user.id),
        object_storage_path,
        object_storage_upload_id: started.upload_id,
        file_name: file_name.0.to_string(),
        content_type: content_type.0.to_string(),
        total_bytes: length.0,
        chunk_bytes: CHUNK_BYTES,
        claimed_at: None,
        media_id: None,
        start_key: key.0.map(str::to_string),
        created_at: now,
        updated_at: now,
    };
    let inserted = connection(state).and_then(|mut conn| insert_upload(&upload, &mut conn).map_err(internal));
    if !matches!(inserted, Ok(true)) {
        state.bucket.abort_upload(&upload.object_storage_path, &upload.object_storage_upload_id).await.ok();
        inserted?;
        // The client asked twice at once, and the other request was first.
        return started_before(&key, user.id, length.0, &mut connection(state)?)?.ok_or_else(unknown_upload);
    }
    log::info!("Started an upload of {} bytes in chunks", upload.total_bytes);
    Ok(told(upload))
}

#[rocket::post("/media/uploads/<id>/chunks/<number>", data = "<body>")]
pub async fn chunk(
    id: &str,
    number: i32,
    body: Data<'_>,
    cookies: &CookieJar<'_>,
    state: &State<RocketState>,
    auth_header: Option<AuthHeader<'_>>,
) -> Result<&'static str, Refusal> {
    let checked = own_upload(id, auth_header, cookies, state).and_then(|upload| {
        if upload.media_id.is_some() || upload.claimed_at.is_some() {
            return Err((Status::Conflict, "This upload is being finished.".into()));
        }
        match upload.expected_bytes(number) {
            Some(expected) => Ok((upload, expected)),
            None => Err((Status::BadRequest, "This upload has no such chunk.".into())),
        }
    });
    let (upload, expected) = match checked {
        Ok(checked) => checked,
        Err(refusal) => {
            // Read to its end all the same: a client still sending when the connection closes never sees the answer.
            body.open(CHUNK_BYTES.bytes()).stream_to(rocket::tokio::io::sink()).await.ok();
            return Err(refusal);
        }
    };

    // To a file first: a slow connection then holds neither the chunk's memory nor a turn at it.
    let file = tempfile::NamedTempFile::new_in(state.tempdir.path()).map_err(internal)?;
    let mut writer = rocket::tokio::fs::File::from_std(file.reopen().map_err(internal)?);
    let received = body
        .open((expected + 1).bytes())
        .stream_to(&mut writer)
        .await
        .map_err(|_| (Status::RequestTimeout, "The chunk didn't arrive whole.".to_string()))?;
    rocket::tokio::io::AsyncWriteExt::flush(&mut writer).await.map_err(internal)?;
    if received.written != expected as u64 {
        return Err((Status::BadRequest, "The chunk isn't the size it should be.".into()));
    }

    let part = {
        let _turn = CHUNKS_IN_MEMORY.acquire().await.map_err(internal)?;
        let bytes = rocket::tokio::fs::read(file.path()).await.map_err(internal)?;
        state
            .bucket
            .put_multipart_chunk(
                bytes,
                &upload.object_storage_path,
                number as u32,
                &upload.object_storage_upload_id,
                &upload.content_type,
            )
            .await
            .map_err(storage_failed)?
    };
    match record_chunk(&upload.id, number, &part.etag, &mut *connection(state)?).map_err(internal)? {
        true => Ok(""),
        false => Err(unknown_upload()),
    }
}

#[rocket::post("/media/uploads/<id>/finish")]
pub async fn finish(
    id: &str,
    cookies: &CookieJar<'_>,
    state: &State<RocketState>,
    auth_header: Option<AuthHeader<'_>>,
) -> Result<String, Refusal> {
    let user = get_media_user(None, auth_header, cookies, state).map_err(no_message)?;
    let (upload, parts) = {
        let mut conn = connection(state)?;
        let upload = find_upload(id, user.id, &mut conn).map_err(internal)?.ok_or_else(unknown_upload)?;
        if let Some(media_id) = upload.media_id {
            return Ok(media_id.to_proto_id());
        }
        let Some(parts) = received_parts(&upload, &mut conn).map_err(internal)? else {
            return Err((Status::BadRequest, "Some chunks of this upload are missing.".into()));
        };
        if !claim_upload(&upload.id, &mut conn).map_err(internal)? {
            return Err((Status::Conflict, "This upload is being finished.".into()));
        }
        (upload, parts)
    };

    // In a task of its own, which goes on if the client's connection drops: it asks again, and is told the media's ID.
    let (bucket, pool) = (state.bucket.clone(), state.pool.clone());
    let finishing = crate::failures::spawn(async move {
        let assembled = assemble(&upload, parts, &bucket).await;
        let refusal = {
            let mut conn = pool.get().map_err(internal)?;
            let completed = assembled
                .map_err(internal)
                .and_then(|()| complete_upload(&upload, user.id, &mut conn).map_err(internal));
            match completed {
                Ok(Stored::Media(media)) => {
                    log::info!("Finished an upload of {} bytes in chunks", upload.total_bytes);
                    return Ok(media.id.to_proto_id());
                }
                Ok(Stored::Refused(refusal)) => refusal,
                Err(failure) => {
                    release_upload(&upload.id, &mut conn).map_err(internal)?;
                    return Err(failure);
                }
            }
        };
        // Other uploads took the room meanwhile. (What can't be cleared out now, the sweep takes.)
        if discard_upload(&upload, &bucket).await.is_ok() {
            forget_upload(&upload.id, &mut *pool.get().map_err(internal)?).map_err(internal)?;
        }
        Err((Status::PayloadTooLarge, refusal))
    });
    finishing.await.map_err(internal)?
}

#[rocket::post("/media/uploads/<id>/cancel")]
pub async fn cancel(
    id: &str,
    cookies: &CookieJar<'_>,
    state: &State<RocketState>,
    auth_header: Option<AuthHeader<'_>>,
) -> Result<&'static str, Refusal> {
    let upload = own_upload(id, auth_header, cookies, state)?;
    discard(&upload, state).await.map(|()| "")
}

/// Clears out an unfinished upload, unless something else already is finishing it or clearing it out.
async fn discard(upload: &MediaUpload, state: &State<RocketState>) -> Result<(), Refusal> {
    if !claim_upload(&upload.id, &mut *connection(state)?).map_err(internal)? {
        return Err((Status::Conflict, "This upload is being finished.".into()));
    }
    discard_upload(upload, &state.bucket).await.map_err(internal)?;
    forget_upload(&upload.id, &mut *connection(state)?).map_err(internal)
}

fn own_upload(
    id: &str,
    auth_header: Option<AuthHeader<'_>>,
    cookies: &CookieJar<'_>,
    state: &State<RocketState>,
) -> Result<MediaUpload, Refusal> {
    let user = get_media_user(None, auth_header, cookies, state).map_err(no_message)?;
    find_upload(id, user.id, &mut *connection(state)?).map_err(internal)?.ok_or_else(unknown_upload)
}

fn unknown_upload() -> Refusal {
    (Status::NotFound, "This upload was canceled or has expired.".into())
}

fn connection(state: &State<RocketState>) -> Result<PgPooledConnection, Refusal> {
    state.pool.get().map_err(|_| no_message(Status::ServiceUnavailable))
}

/// A failure of ours: logged, and nothing of it told to the client, which tries again.
fn internal(e: impl std::fmt::Debug) -> Refusal {
    log::error!("An upload in chunks failed: {:?}", safe_error(&e));
    no_message(Status::InternalServerError)
}

fn storage_failed(e: s3::error::S3Error) -> Refusal {
    internal(safe_storage_error(e))
}
