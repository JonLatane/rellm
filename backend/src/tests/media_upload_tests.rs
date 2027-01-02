//! `logic::chunked_uploads` against the test database and object storage. Its HTTP side (`web::media_uploads`) is covered by
//! `web_upload_tests` and `e2e/media_upload.cjs`.

use std::time::{Duration, SystemTime};

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::logic::chunked_uploads::*;
use crate::models;
use crate::schema::{media, media_uploads, users};
use crate::tests::factories::*;

/// Object storage's smallest part (but for the last).
const CHUNK: i64 = 5 * 1024 * 1024;
const HOUR: Duration = Duration::from_secs(60 * 60);

fn begin(user: &models::User, total_bytes: i64, conn: &mut PgPooledConnection) -> MediaUpload {
    let tb = test_bucket();
    let id = uuid::Uuid::new_v4().to_string();
    let path = format!("test-uploads/{id}.mp4");
    let started = tb.block_on(tb.bucket.initiate_multipart_upload(&path, "video/mp4")).unwrap();
    let now = SystemTime::now();
    let upload = MediaUpload {
        id,
        user_id: Some(user.id),
        object_storage_path: path,
        object_storage_upload_id: started.upload_id,
        file_name: "trip.mp4".into(),
        content_type: "video/mp4".into(),
        total_bytes,
        chunk_bytes: CHUNK,
        claimed_at: None,
        media_id: None,
        start_key: None,
        created_at: now,
        updated_at: now,
    };
    assert!(insert_upload(&upload, conn).unwrap());
    upload
}

fn send(upload: &MediaUpload, number: i32, conn: &mut PgPooledConnection) -> bool {
    let tb = test_bucket();
    let bytes = vec![number as u8; upload.expected_bytes(number).unwrap() as usize];
    let sent = tb.block_on(tb.bucket.put_multipart_chunk(
        bytes,
        &upload.object_storage_path,
        number as u32,
        &upload.object_storage_upload_id,
        "video/mp4",
    ));
    sent.is_ok_and(|part| record_chunk(&upload.id, number, &part.etag, conn).unwrap())
}

fn age(upload: &MediaUpload, by: Duration, conn: &mut PgPooledConnection) {
    update(media_uploads::table.find(&upload.id))
        .set(media_uploads::updated_at.eq(SystemTime::now() - by))
        .execute(conn)
        .unwrap();
}

#[test]
fn chunks_in_any_order_become_one_media_item() {
    let tb = test_bucket();
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let user = create_user(conn, "chunk_sender");
        let upload = begin(&user, CHUNK + 1000, conn);
        assert_eq!(upload.chunk_count(), 2);
        assert_eq!((upload.expected_bytes(0), upload.expected_bytes(3)), (None, None));
        assert_eq!(upload.expected_bytes(2), Some(1000));

        assert!(send(&upload, 2, conn));
        assert!(received_parts(&upload, conn)?.is_none(), "the first chunk is still missing");
        assert!(send(&upload, 1, conn));
        assert!(send(&upload, 1, conn), "a chunk may be sent again");
        let parts = received_parts(&upload, conn)?.expect("every chunk is there");
        assert_eq!(parts.iter().map(|part| part.part_number).collect::<Vec<_>>(), [1, 2]);

        assert!(claim_upload(&upload.id, conn)?);
        assert!(!claim_upload(&upload.id, conn)?, "one request finishes it");
        tb.block_on(assemble(&upload, parts.clone(), tb.bucket)).unwrap();
        tb.block_on(assemble(&upload, parts, tb.bucket)).expect("a second try finds it done");
        let Stored::Media(made) = complete_upload(&upload, user.id, conn)? else { panic!("there is room") };
        assert!(!claim_upload(&upload.id, conn)?, "a finished upload can't be taken again");

        let item = media::table.find(made.id).first::<models::Media>(conn)?;
        assert_eq!(item.name.as_deref(), Some("trip.mp4"));
        assert_eq!(item.sizes()[0].size_bytes, CHUNK + 1000);
        assert_eq!(find_upload(&upload.id, user.id, conn)?.unwrap().media_id, Some(made.id));
        let stored = tb.block_on(tb.bucket.get_object(&upload.object_storage_path)).unwrap();
        assert_eq!((stored.as_slice()[0], *stored.as_slice().last().unwrap()), (1, 2));
        tb.block_on(tb.bucket.delete_object(&upload.object_storage_path)).unwrap();
        Ok(())
    });
}

#[test]
fn an_upload_is_its_users_alone() {
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let (ann, bob) = (create_user(conn, "upload_ann"), create_user(conn, "upload_bob"));
        let upload = begin(&ann, 10, conn);
        assert!(find_upload(&upload.id, ann.id, conn)?.is_some());
        assert!(find_upload(&upload.id, bob.id, conn)?.is_none());
        test_bucket().block_on(discard_upload(&upload, test_bucket().bucket)).unwrap();
        Ok(())
    });
}

#[test]
fn the_sweep_takes_abandoned_and_ownerless_uploads_only() {
    let tb = test_bucket();
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let (stays, goes) = (create_user(conn, "upload_stays"), create_user(conn, "upload_goes"));
        let current = begin(&stays, CHUNK * 2, conn);
        let abandoned = begin(&stays, CHUNK * 2, conn);
        let ownerless = begin(&goes, CHUNK * 2, conn);
        for upload in [&current, &abandoned, &ownerless] {
            assert!(send(upload, 1, conn));
        }
        age(&abandoned, HOUR * 7, conn);
        delete(users::table.find(goes.id)).execute(conn)?;

        tb.block_on(delete_abandoned_uploads(conn, tb.bucket))?;

        let ids = [&current, &abandoned, &ownerless].map(|upload| upload.id.clone());
        let left = media_uploads::table
            .filter(media_uploads::id.eq_any(ids))
            .select(media_uploads::id)
            .load::<String>(conn)?;
        assert_eq!(left, [current.id.clone()]);
        assert!(!send(&abandoned, 2, conn), "object storage has let go of it too");
        assert!(send(&current, 2, conn));
        tb.block_on(discard_upload(&current, tb.bucket)).unwrap();
        Ok(())
    });
}

#[test]
fn a_user_has_few_uploads_under_way_but_a_stalled_one_gives_way() {
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let user = create_user(conn, "upload_many");
        let uploads = [0, 1, 2].map(|_| {
            assert!(matches!(room_for_upload(user.id, conn).unwrap(), Room::Free));
            begin(&user, 10, conn)
        });
        assert!(matches!(room_for_upload(user.id, conn)?, Room::None));
        age(&uploads[1], Duration::from_secs(11 * 60), conn);
        match room_for_upload(user.id, conn)? {
            Room::Replacing(stalled) => assert_eq!(stalled.id, uploads[1].id),
            _ => panic!("the stalled upload should give way"),
        }
        for upload in &uploads {
            test_bucket().block_on(discard_upload(upload, test_bucket().bucket)).unwrap();
        }
        Ok(())
    });
}

#[test]
fn a_full_storage_says_so_before_anything_is_sent() {
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let mut user = create_user(conn, "upload_full");
        user.media_storage_limit_bytes = Some(1 << 30);
        user.media_storage_bytes_used = 512 << 20;
        assert_eq!(storage_refusal(&user, 512 << 20, conn), None);
        assert_eq!(
            storage_refusal(&user, 750 << 20, conn).as_deref(),
            Some("This upload (750 MB) would exceed your storage limit (512 MB of 1 GB used).")
        );
        Ok(())
    });
}

#[test]
fn starting_again_under_the_same_key_finds_the_first_upload() {
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let (ann, bob) = (create_user(conn, "upload_key_ann"), create_user(conn, "upload_key_bob"));
        let upload = |user: &models::User, id: &str, key: Option<&str>| MediaUpload {
            id: id.into(),
            user_id: Some(user.id),
            object_storage_path: "test-uploads/none".into(),
            object_storage_upload_id: "none".into(),
            file_name: "trip.mp4".into(),
            content_type: "video/mp4".into(),
            total_bytes: 10,
            chunk_bytes: CHUNK,
            claimed_at: None,
            media_id: None,
            start_key: key.map(str::to_string),
            created_at: SystemTime::now(),
            updated_at: SystemTime::now(),
        };
        assert!(insert_upload(&upload(&ann, "first", Some("k")), conn)?);
        assert!(!insert_upload(&upload(&ann, "second", Some("k")), conn)?);
        assert_eq!(find_started_upload("k", ann.id, conn)?.unwrap().id, "first");
        assert!(find_started_upload("k", bob.id, conn)?.is_none(), "a key is its user's own");
        assert!(insert_upload(&upload(&bob, "bobs", Some("k")), conn)?);
        assert!(insert_upload(&upload(&ann, "third", None), conn)? && insert_upload(&upload(&ann, "fourth", None), conn)?);
        Ok(())
    });
}

/// Each fits alone; the second is measured against what the first took, not against what its request read when it began.
#[test]
fn two_uploads_cannot_take_the_same_room() {
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let user = create_user(conn, "upload_room");
        update(users::table.find(user.id)).set(users::media_storage_limit_bytes.eq(100)).execute(conn)?;
        let mut store = |bytes| store_uploaded_media(user.id, "a.mp4", "video/mp4", "test-uploads/none", bytes, conn);
        assert!(matches!(store(60)?, Stored::Media(_)));
        match store(60)? {
            Stored::Refused(why) => assert_eq!(why, "This upload (60 bytes) would exceed your storage limit (60 bytes of 100 bytes used)."),
            Stored::Media(_) => panic!("there is no room left"),
        }
        assert!(matches!(store(40)?, Stored::Media(_)));
        Ok(())
    });
}
