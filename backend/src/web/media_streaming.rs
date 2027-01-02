//! Serving a large media file straight from object storage, a piece at a time, so that its first byte doesn't wait until the whole file
//! has been copied to this server's disk (`load_media_file`): an original of hundreds of megabytes, asked for before (or without) its
//! converted copies.

use std::sync::Arc;

use futures::stream::{self, BoxStream, StreamExt};
use rocket::http::{ContentType, Status};
use rocket::response::stream::ByteStream;
use rocket::response::{Responder, Response};
use rocket::Request;

use super::media::{parse_range, RangedFile, MAX_RANGE_RESPONSE_BYTES};
use crate::logic::log_redaction::safe_error;

/// A file larger than this is served from object storage, unless it is on this server's disk already.
const STREAMED_ABOVE_BYTES: u64 = 16 * 1024 * 1024;

/// How much is asked of object storage at a time. Two pieces are on their way ahead of the one being sent, so a download holds three
/// in memory at most.
const PIECE_BYTES: u64 = 2 * 1024 * 1024;

/// Whether a file of `content_type` and `total` bytes is streamed. Only media: other types are compressed on their way out, which
/// needs a body the compression can measure.
pub fn is_streamed(content_type: &ContentType, total: u64) -> bool {
    total > STREAMED_ABOVE_BYTES && ["video", "audio", "image"].iter().any(|top| content_type.top() == *top)
}

/// The bytes `start..=end` cut into pieces, in order.
fn pieces(start: u64, end: u64) -> impl Iterator<Item = (u64, u64)> {
    (start..=end).step_by(PIECE_BYTES as usize).map(move |from| (from, end.min(from + PIECE_BYTES - 1)))
}

/// An object, or the part of it that was asked for, on its way from object storage.
pub struct StoredObject {
    total: u64,
    /// The bytes being sent and whether they answer a `Range`; `None` for a range the object doesn't have.
    span: Option<(u64, u64, bool)>,
    body: BoxStream<'static, Vec<u8>>,
}

impl StoredObject {
    /// Fetches the first piece of what `range` (the request's `Range` header) asks for of the object at `path`, `total` bytes long, so that
    /// an object that can't be read is an error and not half an answer. The rest is fetched as the client takes it.
    pub async fn open(bucket: Arc<s3::Bucket>, path: String, total: u64, range: Option<&str>) -> Result<Self, Status> {
        let (start, end, partial) = match parse_range(range, total) {
            Err(()) => return Ok(Self { total, span: None, body: stream::empty().boxed() }),
            Ok(Some((start, end))) => (start, end.min(start + MAX_RANGE_RESPONSE_BYTES - 1), true),
            Ok(None) if total == 0 => return Err(Status::InternalServerError),
            Ok(None) => (0, total - 1, false),
        };
        let mut rest = pieces(start, end);
        let (from, to) = rest.next().ok_or(Status::InternalServerError)?;
        let first = fetch(bucket.clone(), path.clone(), from, to).await.ok_or(Status::InternalServerError)?;
        // A piece that can't be had ends the body early: short of its `Content-Length`, which the client takes for the broken download it is.
        let rest = stream::iter(rest)
            .map(move |(from, to)| fetch(bucket.clone(), path.clone(), from, to))
            .buffered(2)
            .take_while(|piece| futures::future::ready(piece.is_some()))
            .filter_map(futures::future::ready);
        Ok(Self { total, span: Some((start, end, partial)), body: stream::once(futures::future::ready(first)).chain(rest).boxed() })
    }
}

async fn fetch(bucket: Arc<s3::Bucket>, path: String, from: u64, to: u64) -> Option<Vec<u8>> {
    match bucket.get_object_range(&path, from, Some(to)).await {
        Ok(piece) if piece.as_slice().len() as u64 == to - from + 1 => Some(piece.to_vec()),
        Ok(piece) => {
            log::error!("Streaming media: object storage sent {} bytes of a piece of {}", piece.as_slice().len(), to - from + 1);
            None
        }
        Err(e) => {
            log::error!("Streaming media: object storage didn't send a piece: {:?}", safe_error(&e));
            None
        }
    }
}

impl<'r> Responder<'r, 'static> for StoredObject {
    fn respond_to(self, request: &'r Request<'_>) -> rocket::response::Result<'static> {
        let mut response = match self.span {
            None => {
                let mut response = Response::new();
                response.set_status(Status::RangeNotSatisfiable);
                response.set_raw_header("Content-Range", format!("bytes */{}", self.total));
                response
            }
            Some((start, end, partial)) => {
                let mut response = ByteStream(self.body).respond_to(request)?;
                response.set_max_chunk_size(64 * 1024);
                response.set_raw_header("Content-Length", (end - start + 1).to_string());
                if partial {
                    response.set_status(Status::PartialContent);
                    response.set_raw_header("Content-Range", format!("bytes {start}-{end}/{}", self.total));
                }
                response
            }
        };
        response.set_raw_header("Accept-Ranges", "bytes");
        Ok(response)
    }
}

/// What `GET /media/{id}` sends: the file from this server's disk, or the object from storage.
pub enum MediaBytes {
    File(RangedFile),
    Stored(StoredObject),
}

impl<'r> Responder<'r, 'static> for MediaBytes {
    fn respond_to(self, request: &'r Request<'_>) -> rocket::response::Result<'static> {
        match self {
            Self::File(file) => file.respond_to(request),
            Self::Stored(object) => object.respond_to(request),
        }
    }
}
