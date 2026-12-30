//! Specs for `delete_user`: who's allowed to call it, and that it actually cleans up everything
//! the user owned -- Events (via `delete_event`), Posts/Replies (via `delete_post`), Media
//! (via `delete_media`, including its object storage objects), and SyncSources/SyncDestinations --
//! before removing the `users` row itself. Needs a real object storage connection for the Media leg -- see
//! `factories::test_bucket`.

use diesel::prelude::*;
use tonic::Code;

use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::delete_user;
use crate::schema::{
    ai_providers, occasions, events, media, post_sync_destinations, sync_destinations, sync_sources, users,
};
use crate::tests::factories::*;

fn unique_path(name: &str) -> String {
    format!("test/delete_user_spec/{}-{}", name, uuid::Uuid::new_v4())
}

#[test]
fn self_delete_removes_the_user() {
    let tb = test_bucket();
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "dut_self");

        tb.block_on(delete_user(
            user.to_proto(&None, &None, None, &None, None),
            &user,
            conn,
            &tb.bucket,
        ))
        .expect("self delete should succeed");

        let remaining: i64 = users::table
            .filter(users::id.eq(user.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining, 0);

        Ok(())
    });
}

#[test]
fn delete_rejects_non_admin_non_self() {
    let tb = test_bucket();
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let target = create_user(conn, "dut_target");
        let other = create_user(conn, "dut_other");

        let err = tb
            .block_on(delete_user(
                target.to_proto(&None, &None, None, &None, None),
                &other,
                conn,
                &tb.bucket,
            ))
            .unwrap_err();
        assert_eq!(err.code(), Code::InvalidArgument);
        assert_eq!(err.message(), "permission_ADMIN_required");

        let remaining: i64 = users::table
            .filter(users::id.eq(target.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining, 1, "target should survive a rejected delete");

        Ok(())
    });
}

#[test]
fn admin_can_delete_another_user() {
    let tb = test_bucket();
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let target = create_user(conn, "dut_admin_target");
        let admin = create_user(conn, "dut_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);

        tb.block_on(delete_user(
            target.to_proto(&None, &None, None, &None, None),
            &admin,
            conn,
            &tb.bucket,
        ))
        .expect("admin delete should succeed");

        let remaining: i64 = users::table
            .filter(users::id.eq(target.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining, 0);

        Ok(())
    });
}

#[test]
fn delete_cascades_events_posts_media_and_sync_config() {
    let tb = test_bucket();
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "dut_cascade");

        // A top-level Post and a Reply to it -- both PostContext::Post/Reply, so DeletePost
        // should soft-delete (scrub content, null user_id) rather than remove the row.
        let post = create_post(conn, Some(&user), PostOpts::default());
        let reply = create_post(
            conn,
            Some(&user),
            PostOpts {
                context: PostContext::Reply,
                parent_post_id: Some(post.id),
                title: None,
                content: Some("A reply".to_string()),
                ..Default::default()
            },
        );

        // An Event (with one Occasion) -- DeleteEvent removes the `events`/
        // `occasions` rows and soft-deletes their container Posts (PostContext::Event/Occasion).
        let (event, event_post) = create_event(
            conn,
            &user,
            EventOpts {
                default_occasion: None,
                ..Default::default()
            },
        );
        let (occasion, occasion_post) =
            create_occasion(conn, &event, Some(&user), OccasionOpts::default());

        // Media -- DeleteMedia should hard-delete the row and the backing object storage object.
        let media_path = unique_path("cascade");
        tb.block_on(tb.bucket.put_object(&media_path, b"test-bytes"))
            .expect("failed to seed test object storage object");
        let user_media = create_media(conn, Some(&user), &media_path);

        // A SyncSource/SyncDestination the user configured.
        let sync_source = create_sync_source_row(conn, &user, "http://example.invalid/cal.ics");
        let sync_destination = create_sync_destination_row(conn, &user, "test-page-id");

        // A post of `user`'s own synced to *another* user's destination -- proves delete_user's
        // cascade only touches destinations `user` themselves owns (via `delete_sync_destination`
        // on each of `get_sync_destinations_for_user(user)`), not every destination anything of
        // `user`'s was ever synced to. The other user's destination -- and this join row -- should
        // both survive `user`'s deletion untouched.
        let other_owner = create_user(conn, "dut_cascade_other_owner");
        let other_owner_destination =
            create_sync_destination_row(conn, &other_owner, "other-owner-page-id");
        create_post_sync_destination_row(conn, &post, &other_owner_destination);

        tb.block_on(delete_user(
            user.to_proto(&None, &None, None, &None, None),
            &user,
            conn,
            &tb.bucket,
        ))
        .expect("self delete should succeed");

        // The user itself is gone.
        let remaining_users: i64 = users::table
            .filter(users::id.eq(user.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_users, 0);

        // Post/Reply were soft-deleted via DeletePost, not removed outright.
        let post_after = models::get_post(post.id, conn).unwrap();
        assert_eq!(post_after.user_id, None);
        assert_eq!(post_after.title, None);
        assert_eq!(post_after.content, None);
        let reply_after = models::get_post(reply.id, conn).unwrap();
        assert_eq!(reply_after.user_id, None);
        assert_eq!(reply_after.content, None);

        // The Event (and its Occasion) were removed via DeleteEvent.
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
        assert_eq!(remaining_occasions, 0);

        // DeleteEvent soft-deletes the Event/Occasion's own container Posts the same way DeletePost
        // does: the rows survive, anonymous and without any text.
        let event_post_after = models::get_post(event_post.id, conn).unwrap();
        assert_eq!(event_post_after.user_id, None);
        assert!(event_post_after.title.is_none() && event_post_after.content.is_none());
        let occasion_post_after = models::get_post(occasion_post.id, conn).unwrap();
        assert_eq!(occasion_post_after.user_id, None);

        // Media was hard-deleted, and its object storage object cleaned up.
        let remaining_media: i64 = media::table
            .filter(media::id.eq(user_media.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_media, 0);
        assert!(!tb.object_exists(&media_path));

        // SyncSource/SyncDestination were removed.
        let remaining_sources: i64 = sync_sources::table
            .filter(sync_sources::id.eq(sync_source.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_sources, 0);
        let remaining_destinations: i64 = sync_destinations::table
            .filter(sync_destinations::id.eq(sync_destination.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_destinations, 0);

        // The *other* user's destination -- and the join row syncing `user`'s post to it -- are
        // untouched: delete_user only cascades through destinations `user` themselves owned.
        let remaining_other_destinations: i64 = sync_destinations::table
            .filter(sync_destinations::id.eq(other_owner_destination.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_other_destinations, 1);
        let remaining_other_joins: i64 = post_sync_destinations::table
            .filter(post_sync_destinations::post_id.eq(post.id))
            .filter(post_sync_destinations::sync_destination_id.eq(other_owner_destination.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(remaining_other_joins, 1);

        Ok(())
    });
}

/// The native apps send only the ID (which used to be refused for its blank username).
#[test]
fn only_the_id_of_the_request_is_needed() {
    let tb = test_bucket();
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "dut_id_only");
        let request = User { id: user.id.to_proto_id(), ..Default::default() };
        tb.block_on(delete_user(request, &user, conn, &tb.bucket)).expect("an ID alone should do");
        assert_eq!(remaining(user.id, conn), 0);
        Ok(())
    });
}

/// Rows that refer to a user without `ON DELETE CASCADE` must not stop the deletion: a profile picture, a browser's push
/// subscription, a linked profile, and AI providers with the access given to and by the user.
#[test]
fn delete_clears_everything_that_refers_to_the_user() {
    let tb = test_bucket();
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "dut_refs");
        let other = create_user(conn, "dut_refs_other");
        let picture = create_media(conn, Some(&user), &unique_path("avatar"));
        diesel::update(users::table.find(user.id))
            .set(users::avatar_media_id.eq(Some(picture.id)))
            .execute(conn)
            .unwrap();
        diesel::sql_query(format!(
            "INSERT INTO push_subscriptions (user_id, endpoint, p256dh_key, auth_key) VALUES ({}, 'https://push.example/1', 'k', 'a')",
            user.id
        ))
        .execute(conn)
        .unwrap();
        diesel::sql_query(format!(
            "WITH f AS (INSERT INTO federated_users (remote_user_id, server_host) VALUES ('dut1', 'dut.example') RETURNING id)
             INSERT INTO federated_profiles (user_id, federated_user_id) SELECT {}, id FROM f",
            user.id
        ))
        .execute(conn)
        .unwrap();
        for (owner, grantee) in [(user.id, other.id), (other.id, user.id)] {
            diesel::sql_query(format!(
                "WITH p AS (INSERT INTO ai_providers (user_id, name, configuration) VALUES ({owner}, 'p', '{{}}') RETURNING id)
                 INSERT INTO ai_provider_grants (ai_provider_id, grantee_id, model_names, tokens_remaining) SELECT id, {grantee}, '{{}}', 1 FROM p"
            ))
            .execute(conn)
            .unwrap();
        }

        let request = User { id: user.id.to_proto_id(), ..Default::default() };
        tb.block_on(delete_user(request, &user, conn, &tb.bucket)).expect("delete should succeed");

        assert_eq!(remaining(user.id, conn), 0);
        let providers: Vec<i64> = ai_providers::table
            .filter(ai_providers::user_id.eq_any([user.id, other.id]))
            .select(ai_providers::user_id)
            .load(conn)
            .unwrap();
        assert_eq!(providers, vec![other.id], "another user's provider stays");
        Ok(())
    });
}

/// Purchases are billing records that keep their buyer: such an account is refused before anything of it is deleted.
#[test]
fn an_account_with_purchases_is_refused_untouched() {
    let tb = test_bucket();
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "dut_buyer");
        let post = create_post(conn, Some(&user), PostOpts::default());
        diesel::sql_query(format!(
            "WITH p AS (INSERT INTO market_products (product_type, period, amount, currency, details) VALUES ('MEDIA_STORAGE', 'MONTHLY', 500, 840, '{{}}') RETURNING id)
             INSERT INTO market_subscriptions (buyer_id, product_id, product_type, period, amount, currency, details)
             SELECT {}, id, 'MEDIA_STORAGE', 'MONTHLY', 500, 840, '{{}}' FROM p",
            user.id
        ))
        .execute(conn)
        .unwrap();

        let request = User { id: user.id.to_proto_id(), ..Default::default() };
        let err = tb.block_on(delete_user(request, &user, conn, &tb.bucket)).unwrap_err();
        assert_eq!((err.code(), err.message()), (Code::FailedPrecondition, "account_has_purchases"));
        assert_eq!(remaining(user.id, conn), 1);
        assert_eq!(models::get_post(post.id, conn).unwrap().user_id, Some(user.id), "their posts are untouched");
        Ok(())
    });
}

fn remaining(user_id: i64, conn: &mut crate::db_connection::PgPooledConnection) -> i64 {
    users::table.filter(users::id.eq(user_id)).count().get_result(conn).unwrap()
}
