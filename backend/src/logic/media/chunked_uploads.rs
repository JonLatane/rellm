//! Uploads sent in chunks (`web::media_uploads`), so that a file of any size gets through a CDN that caps the size of one request
//! (Cloudflare: 100 MB on most plans) and a dropped connection costs one chunk, not the whole file. Each is a multipart upload in object
//! storage, with its state in the database, since any replica may receive any chunk.

use std::time::{Duration, SystemTime};

use diesel::*;
use s3::error::S3Error;
use s3::serde_types::Part;
use s3::Bucket;

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::{MediaConversion, Visibility};
use crate::marshaling::ToStringVisibility;
use crate::rpcs::get_server_configuration_proto;
use crate::schema::{media, media_upload_chunks, media_uploads, users};

use super::super::{adjust_server_media_usage_bytes, log_redaction::safe_error, update_media_storage_used};

/// The size of every chunk but the last. Well under any CDN's limit, and over object storage's minimum for a part (5 MiB).
pub const CHUNK_BYTES: i64 = 16 * 1024 * 1024;
/// Object storage's most parts in one upload.
const MAX_CHUNKS: i64 = 10_000;
/// The most uploads a user has under way at once. What they hold isn't in anyone's storage count until they are finished.
const MAX_OPEN_UPLOADS: usize = 3;
/// An upload this long without a chunk gives way when its user starts another over `MAX_OPEN_UPLOADS`.
const STALLED_AFTER: Duration = Duration::from_secs(10 * 60);
/// An upload this long without a chunk is swept away.
const ABANDONED_AFTER: Duration = Duration::from_secs(6 * 60 * 60);
/// A claim older than this belonged to a process that died with it.
const CLAIM_EXPIRES_AFTER: Duration = Duration::from_secs(5 * 60);

#[derive(Debug, Clone, Queryable, Insertable)]
#[diesel(table_name = media_uploads)]
pub struct MediaUpload {
    pub id: String,
    pub user_id: Option<i64>,
    pub object_storage_path: String,
    pub object_storage_upload_id: String,
    pub file_name: String,
    pub content_type: String,
    pub total_bytes: i64,
    pub chunk_bytes: i64,
    pub claimed_at: Option<SystemTime>,
    pub media_id: Option<i64>,
    pub start_key: Option<String>,
    pub created_at: SystemTime,
    pub updated_at: SystemTime,
}

impl MediaUpload {
    pub fn chunk_count(&self) -> i32 {
        chunk_count(self.total_bytes, self.chunk_bytes)
    }

    /// How many bytes chunk `number` (from 1) must have; `None` if the upload has no such chunk.
    pub fn expected_bytes(&self, number: i32) -> Option<i64> {
        let count = self.chunk_count();
        if number < 1 || number > count {
            return None;
        }
        Some(if number < count { self.chunk_bytes } else { self.total_bytes - self.chunk_bytes * (count as i64 - 1) })
    }
}

fn chunk_count(total_bytes: i64, chunk_bytes: i64) -> i32 {
    ((total_bytes + chunk_bytes - 1) / chunk_bytes) as i32
}

/// Whether an upload of this size can be made at all.
pub fn is_possible_size(total_bytes: i64) -> bool {
    total_bytes > 0 && total_bytes <= CHUNK_BYTES * MAX_CHUNKS
}

/// Why `bytes` more don't fit in the user's storage or the server's, in words for the user; `None` if they do.
///
/// The server's usage is a running total (see `logic::server_storage_usage`), not necessarily perfectly fresh, but close enough to gate
/// uploads on without a full recount each time.
pub fn storage_refusal(user: &models::User, bytes: i64, conn: &mut PgPooledConnection) -> Option<String> {
    let over = |used: i64, limit: i64, whose: &str| {
        (used.saturating_add(bytes) > limit).then(|| {
            format!(
                "This upload ({}) would exceed {whose} storage limit ({} of {} used).",
                readable_size(bytes),
                readable_size(used),
                readable_size(limit)
            )
        })
    };
    user.media_storage_limit_bytes
        .and_then(|limit| over(user.media_storage_bytes_used, limit, "your"))
        .or_else(|| {
            let settings = get_server_configuration_proto(conn).ok()?.media_settings?;
            over(settings.server_media_usage_bytes as i64, settings.server_media_allocation_bytes as i64, "this server's")
        })
}

/// "1.5 GB", "750 MB", "12 KB" (1024-based, as everywhere in Rellm).
fn readable_size(bytes: i64) -> String {
    let (unit, name) = match bytes {
        b if b >= 1 << 30 => (1i64 << 30, "GB"),
        b if b >= 1 << 20 => (1 << 20, "MB"),
        b if b >= 1 << 10 => (1 << 10, "KB"),
        _ => return format!("{bytes} bytes"),
    };
    let text = format!("{:.1}", bytes as f64 / unit as f64);
    format!("{} {name}", text.strip_suffix(".0").unwrap_or(&text))
}

/// What became of a whole file that is in object storage.
pub enum Stored {
    Media(models::Media),
    /// There is no room for it after all; why, in words for the user. The object is the caller's to delete.
    Refused(String),
}

/// Records a newly uploaded object as the user's media and counts its bytes, if they fit. One upload at a time does this, and each reads
/// the counts only then: two that arrive together can't both take the same room.
pub fn store_uploaded_media(
    user_id: i64,
    file_name: &str,
    content_type: &str,
    object_storage_path: &str,
    bytes: i64,
    conn: &mut PgPooledConnection,
) -> QueryResult<Stored> {
    conn.transaction(|conn| {
        sql_query("SELECT pg_advisory_xact_lock(hashtext('media_storage'))").execute(conn)?;
        let user = users::table.find(user_id).select(models::USER_COLUMNS).first::<models::User>(conn)?;
        if let Some(refusal) = storage_refusal(&user, bytes, conn) {
            return Ok(Stored::Refused(refusal));
        }
        let metadata = models::MediaMetadata {
            video_preview_time_ms: content_type.starts_with("video/").then_some(1000),
            ..Default::default()
        };
        let sizes = vec![models::MediaSize {
            conversion: MediaConversion::Original as i32,
            object_storage_path: object_storage_path.to_string(),
            content_type: content_type.to_string(),
            size_bytes: bytes,
            aspect_ratio: None,
        }];
        let media = insert_into(media::table)
            .values(&models::NewMedia {
                user_id: Some(user_id),
                name: Some(file_name.to_string()),
                description: None,
                generated: false,
                visibility: Visibility::GlobalPublic.to_string_visibility(),
                metadata: serde_json::to_value(metadata).unwrap(),
                sizes: serde_json::to_value(sizes).unwrap(),
            })
            .get_result::<models::Media>(conn)?;
        update_media_storage_used(user_id, conn)?;
        adjust_server_media_usage_bytes(conn, bytes)?;
        Ok(Stored::Media(media))
    })
}

/// What has to go before the user may start another upload, and whether they may.
pub enum Room {
    Free,
    /// Drop this stalled one first.
    Replacing(MediaUpload),
    /// Too many are really under way.
    None,
}

pub fn room_for_upload(user_id: i64, conn: &mut PgConnection) -> QueryResult<Room> {
    let open = media_uploads::table
        .filter(media_uploads::user_id.eq(user_id))
        .filter(media_uploads::media_id.is_null())
        .order(media_uploads::updated_at.asc())
        .load::<MediaUpload>(conn)?;
    if open.len() < MAX_OPEN_UPLOADS {
        return Ok(Room::Free);
    }
    Ok(match open.into_iter().next() {
        Some(oldest) if is_older_than(oldest.updated_at, STALLED_AFTER) => Room::Replacing(oldest),
        _ => Room::None,
    })
}

fn is_older_than(time: SystemTime, age: Duration) -> bool {
    SystemTime::now().duration_since(time).is_ok_and(|elapsed| elapsed > age)
}

/// `false` if the user already has an upload by its `start_key`.
pub fn insert_upload(upload: &MediaUpload, conn: &mut PgConnection) -> QueryResult<bool> {
    insert_into(media_uploads::table)
        .values(upload)
        .on_conflict((media_uploads::user_id, media_uploads::start_key))
        .do_nothing()
        .execute(conn)
        .map(|inserted| inserted == 1)
}

/// The upload the user's client started under this key, if it did.
pub fn find_started_upload(start_key: &str, user_id: i64, conn: &mut PgConnection) -> QueryResult<Option<MediaUpload>> {
    media_uploads::table
        .filter(media_uploads::user_id.eq(user_id))
        .filter(media_uploads::start_key.eq(start_key))
        .first::<MediaUpload>(conn)
        .optional()
}

/// The user's own upload; nobody else's is ever found.
pub fn find_upload(id: &str, user_id: i64, conn: &mut PgConnection) -> QueryResult<Option<MediaUpload>> {
    media_uploads::table
        .find(id)
        .filter(media_uploads::user_id.eq(user_id))
        .first::<MediaUpload>(conn)
        .optional()
}

/// Notes a chunk as received. One sent again replaces itself. `false` if the upload went meanwhile.
pub fn record_chunk(upload_id: &str, number: i32, etag: &str, conn: &mut PgConnection) -> QueryResult<bool> {
    conn.transaction(|conn| {
        let kept = update(media_uploads::table.find(upload_id))
            .set(media_uploads::updated_at.eq(SystemTime::now()))
            .execute(conn)?;
        if kept == 0 {
            return Ok(false);
        }
        insert_into(media_upload_chunks::table)
            .values((
                media_upload_chunks::upload_id.eq(upload_id),
                media_upload_chunks::chunk_number.eq(number),
                media_upload_chunks::etag.eq(etag),
            ))
            .on_conflict((media_upload_chunks::upload_id, media_upload_chunks::chunk_number))
            .do_update()
            .set(media_upload_chunks::etag.eq(etag))
            .execute(conn)?;
        Ok(true)
    })
}

/// Takes the upload for this request alone, to finish it or clear it out. `false` if another has it or it is finished.
pub fn claim_upload(upload_id: &str, conn: &mut PgConnection) -> QueryResult<bool> {
    let now = SystemTime::now();
    let claimed = update(
        media_uploads::table.find(upload_id).filter(media_uploads::media_id.is_null()).filter(
            media_uploads::claimed_at.is_null().or(media_uploads::claimed_at.lt(now - CLAIM_EXPIRES_AFTER)),
        ),
    )
    .set((media_uploads::claimed_at.eq(now), media_uploads::updated_at.eq(now)))
    .execute(conn)?;
    Ok(claimed == 1)
}

pub fn release_upload(upload_id: &str, conn: &mut PgConnection) -> QueryResult<()> {
    update(media_uploads::table.find(upload_id))
        .set(media_uploads::claimed_at.eq(None::<SystemTime>))
        .execute(conn)
        .map(|_| ())
}

/// The chunks received, as object storage wants them back; `None` while any is missing.
pub fn received_parts(upload: &MediaUpload, conn: &mut PgConnection) -> QueryResult<Option<Vec<Part>>> {
    let chunks = media_upload_chunks::table
        .filter(media_upload_chunks::upload_id.eq(&upload.id))
        .order(media_upload_chunks::chunk_number.asc())
        .select((media_upload_chunks::chunk_number, media_upload_chunks::etag))
        .load::<(i32, String)>(conn)?;
    // Only chunks the upload has are ever recorded, and each once.
    if chunks.len() as i32 != upload.chunk_count() {
        return Ok(None);
    }
    Ok(Some(chunks.into_iter().map(|(number, etag)| Part { part_number: number as u32, etag }).collect()))
}

/// An object storage failure without what its answer quotes: the object's path has the user's name and the file's in it.
pub fn safe_storage_error(error: S3Error) -> anyhow::Error {
    match error {
        S3Error::HttpFailWithBody(status, body) => {
            let code = body.split("<Code>").nth(1).and_then(|rest| rest.split("</Code>").next()).unwrap_or("no code");
            anyhow::anyhow!("object storage answered {status} ({code})")
        }
        other => anyhow::anyhow!("object storage: {}", safe_error(&other)),
    }
}

/// Puts the chunks together in object storage. Also succeeds if that was done before (by a request that died before it could say so).
pub async fn assemble(upload: &MediaUpload, parts: Vec<Part>, bucket: &Bucket) -> anyhow::Result<()> {
    let completed =
        bucket.complete_multipart_upload(&upload.object_storage_path, &upload.object_storage_upload_id, parts).await;
    let (head, _) = match bucket.head_object(&upload.object_storage_path).await {
        Ok(head) => head,
        Err(head_error) => match completed {
            Err(e) => return Err(safe_storage_error(e)),
            Ok(_) => return Err(safe_storage_error(head_error)),
        },
    };
    anyhow::ensure!(
        head.content_length == Some(upload.total_bytes),
        "the assembled object has {:?} bytes, not {}",
        head.content_length,
        upload.total_bytes
    );
    Ok(())
}

/// Makes the assembled upload the user's media, once: the media and the note of it on the upload are written together.
pub fn complete_upload(upload: &MediaUpload, user_id: i64, conn: &mut PgPooledConnection) -> QueryResult<Stored> {
    conn.transaction(|conn| {
        let stored = store_uploaded_media(
            user_id,
            &upload.file_name,
            &upload.content_type,
            &upload.object_storage_path,
            upload.total_bytes,
            conn,
        )?;
        if let Stored::Media(media) = &stored {
            let noted = update(media_uploads::table.find(&upload.id).filter(media_uploads::media_id.is_null()))
                .set((media_uploads::media_id.eq(media.id), media_uploads::updated_at.eq(SystemTime::now())))
                .execute(conn)?;
            if noted == 0 {
                return Err(diesel::result::Error::NotFound);
            }
        }
        Ok(stored)
    })
}

/// Clears an unfinished upload out of object storage and forgets it. The caller has claimed it. The row stays if object storage
/// couldn't be reached, for the next sweep.
pub async fn discard_upload(upload: &MediaUpload, bucket: &Bucket) -> anyhow::Result<()> {
    if let Err(e) = bucket.abort_upload(&upload.object_storage_path, &upload.object_storage_upload_id).await {
        // Gone already is what was wanted.
        let e = safe_storage_error(e);
        if !e.to_string().contains("NoSuchUpload") {
            return Err(e);
        }
    }
    // Assembled, but never made into media.
    if bucket.head_object(&upload.object_storage_path).await.is_ok() {
        bucket.delete_object(&upload.object_storage_path).await.map_err(safe_storage_error)?;
    }
    Ok(())
}

pub fn forget_upload(upload_id: &str, conn: &mut PgConnection) -> QueryResult<()> {
    delete(media_uploads::table.find(upload_id)).execute(conn).map(|_| ())
}

/// Sweeps uploads nobody will finish -- abandoned, or their user deleted -- and the rows of those finished a while ago. Part of the
/// `delete_unowned_media` job.
pub async fn delete_abandoned_uploads(conn: &mut PgConnection, bucket: &Bucket) -> QueryResult<()> {
    let cutoff = SystemTime::now() - ABANDONED_AFTER;
    delete(
        media_uploads::table.filter(media_uploads::media_id.is_not_null()).filter(media_uploads::updated_at.lt(cutoff)),
    )
    .execute(conn)?;
    let abandoned = media_uploads::table
        .filter(media_uploads::media_id.is_null())
        .filter(media_uploads::user_id.is_null().or(media_uploads::updated_at.lt(cutoff)))
        .load::<MediaUpload>(conn)?;
    for upload in abandoned {
        if !claim_upload(&upload.id, conn)? {
            continue;
        }
        match discard_upload(&upload, bucket).await {
            Ok(()) => {
                forget_upload(&upload.id, conn)?;
                log::info!("Deleted an abandoned upload of {} bytes", upload.total_bytes);
            }
            Err(e) => log::error!("Failed to delete an abandoned upload: {:?}", safe_error(&e)),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sizes_read_well() {
        assert_eq!(readable_size(12), "12 bytes");
        assert_eq!(readable_size(750 << 20), "750 MB");
        assert_eq!(readable_size(3 << 29), "1.5 GB");
    }

    #[test]
    fn storage_errors_are_told_without_names() {
        let body = "<Error><Code>NoSuchUpload</Code><Key>user/1@host-ann/secret.mov</Key></Error>";
        let text = format!("{:#}", safe_storage_error(S3Error::HttpFailWithBody(404, body.into())));
        assert_eq!(text, "object storage answered 404 (NoSuchUpload)");
    }

    #[test]
    fn only_possible_sizes_are_taken() {
        assert!(!is_possible_size(0));
        assert!(!is_possible_size(-1));
        assert!(is_possible_size(1));
        assert!(is_possible_size(CHUNK_BYTES * MAX_CHUNKS));
        assert!(!is_possible_size(CHUNK_BYTES * MAX_CHUNKS + 1));
    }
}
