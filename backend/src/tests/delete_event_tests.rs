//! Specs for `delete_event`: ownership/permission checks, and what it actually removes.
//! `delete_event_clears_event_and_occasion_counts` in `user_counts_tests` already covers
//! the author's own counts; this file covers permissions plus the actual row-level effect: the
//! `events` row (and its `occasions`, via `ON DELETE CASCADE`) are removed outright, but
//! the container `Post`(s) are soft-deleted exactly as `DeletePost` does it (anonymous, no
//! title/content/link/media, no tags), so nothing a deleted event said stays in the database.

use diesel::prelude::*;
use tonic::Code;

use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::delete_event;
use crate::schema::{occasions, events};
use crate::tests::factories::*;

#[test]
fn self_delete_removes_the_event_and_occasions_and_soft_deletes_their_posts() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let author = create_user(conn, "det_self");
        let (event, event_post) = create_event(
            conn,
            &author,
            EventOpts {
                default_occasion: None,
                ..Default::default()
            },
        );
        let (occasion, occasion_post) =
            create_occasion(conn, &event, Some(&author), OccasionOpts::default());

        delete_event(
            Event {
                post: Some(Post {
                    id: event.post_id.to_proto_id(),
                    ..Default::default()
                }),
                ..Default::default()
            },
            &author,
            conn,
        )
        .expect("self delete should succeed");

        let remaining_events: i64 = events::table
            .filter(events::post_id.eq(event.post_id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_events, 0);
        let remaining_occasions: i64 = occasions::table
            .filter(occasions::post_id.eq(occasion.post_id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_occasions, 0, "occasions cascade with their event");

        // The container Posts stay as rows, soft-deleted like `DeletePost` leaves a post: no author, no text.
        let event_post_after = models::get_post(event_post.id, conn).unwrap();
        assert_eq!(event_post_after.user_id, None);
        assert!(event_post_after.title.is_none() && event_post_after.content.is_none() && event_post_after.link.is_none());
        assert!(event_post_after.media.is_empty());
        let occasion_post_after = models::get_post(occasion_post.id, conn).unwrap();
        assert_eq!(occasion_post_after.user_id, None);

        Ok(())
    });
}

#[test]
fn delete_rejects_non_owner_non_admin() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let author = create_user(conn, "det_owner");
        let (event, _post) = create_event(conn, &author, EventOpts::default());
        let other = create_user(conn, "det_other");

        let err = delete_event(
            Event {
                post: Some(Post {
                    id: event.post_id.to_proto_id(),
                    ..Default::default()
                }),
                ..Default::default()
            },
            &other,
            conn,
        )
        .unwrap_err();
        assert_eq!(err.code(), Code::PermissionDenied);
        assert_eq!(err.message(), "permission_denied");

        let remaining: i64 = events::table
            .filter(events::post_id.eq(event.post_id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining, 1, "event should survive a rejected delete");

        Ok(())
    });
}

#[test]
fn admin_can_delete_another_users_event() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let author = create_user(conn, "det_admin_author");
        let (event, _post) = create_event(conn, &author, EventOpts::default());
        let admin = create_user(conn, "det_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);

        delete_event(
            Event {
                post: Some(Post {
                    id: event.post_id.to_proto_id(),
                    ..Default::default()
                }),
                ..Default::default()
            },
            &admin,
            conn,
        )
        .expect("admin delete should succeed");

        let remaining: i64 = events::table
            .filter(events::post_id.eq(event.post_id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining, 0);

        Ok(())
    });
}
