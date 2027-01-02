//! Large files served straight from object storage (`web::media_streaming`), through a route of its own: what is sent, in which
//! pieces, and what a client is told when a range or the object isn't there.

use std::sync::Arc;

use rocket::http::{ContentType, Header, Status};
use rocket::local::asynchronous::Client;
use rocket::State;

use crate::tests::factories::test_bucket;
use crate::web::headers::RangeHeader;
use crate::web::media_streaming::{is_streamed, StoredObject};

const TOTAL: usize = 9 * 1024 * 1024 + 7;
const MIB: usize = 1024 * 1024;

#[rocket::get("/<path>")]
async fn stored(path: &str, bucket: &State<Arc<s3::Bucket>>, range: RangeHeader<'_>) -> Result<StoredObject, Status> {
    StoredObject::open(bucket.inner().clone(), path.to_string(), TOTAL as u64, range.0).await
}

#[test]
fn only_large_media_is_streamed() {
    assert!(is_streamed(&ContentType::MP4, 17 * MIB as u64));
    assert!(!is_streamed(&ContentType::MP4, 16 * MIB as u64));
    assert!(!is_streamed(&ContentType::PDF, 17 * MIB as u64), "compressed on its way out");
}

#[test]
fn an_object_is_sent_whole_or_in_ranges() {
    let storage = test_bucket();
    let bytes: Vec<u8> = (0..TOTAL).map(|i| (i / 1000 + i) as u8).collect();
    let path = format!("streaming-test-{}", uuid::Uuid::new_v4());
    storage.block_on(async {
        storage.bucket.put_object(&path, &bytes).await.unwrap();
        let client = Client::untracked(rocket::build().manage(Arc::new(storage.bucket.clone())).mount("/", rocket::routes![stored])).await.unwrap();
        let get = |range: Option<&'static str>| {
            let mut request = client.get(format!("/{path}"));
            if let Some(range) = range {
                request.add_header(Header::new("Range", range));
            }
            async {
                let response = request.dispatch().await;
                let header = |name| response.headers().get_one(name).unwrap_or_default().to_string();
                let (status, length, range) = (response.status(), header("Content-Length"), header("Content-Range"));
                assert_eq!(header("Accept-Ranges"), "bytes");
                (status, length, range, response.into_bytes().await.unwrap_or_default())
            }
        };

        let (status, length, range, body) = get(None).await;
        assert_eq!((status, length, range), (Status::Ok, TOTAL.to_string(), String::new()));
        assert!(body == bytes);

        // An open-ended range gets a few megabytes, and the client asks again.
        let (status, length, range, body) = get(Some("bytes=5-")).await;
        assert_eq!((status, length), (Status::PartialContent, (4 * MIB).to_string()));
        assert_eq!(range, format!("bytes 5-{}/{TOTAL}", 4 * MIB + 4));
        assert!(body == bytes[5..4 * MIB + 5]);

        let (status, _, range, body) = get(Some("bytes=-3")).await;
        assert_eq!((status, range), (Status::PartialContent, format!("bytes {}-{}/{TOTAL}", TOTAL - 3, TOTAL - 1)));
        assert!(body == bytes[TOTAL - 3..]);

        let (status, _, range, _) = get(Some("bytes=99999999-")).await;
        assert_eq!((status, range), (Status::RangeNotSatisfiable, format!("bytes */{TOTAL}")));

        storage.bucket.delete_object(&path).await.unwrap();
        assert_eq!(client.get(format!("/{path}")).dispatch().await.status(), Status::InternalServerError);
    });
}
