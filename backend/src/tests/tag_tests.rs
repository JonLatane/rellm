//! Specs for user tags on posts and events: `SetPostTags`/`GetTags`/`UpdateTag`, how a new tag is moderated (only a friend
//! who allows it via `friend_tag_moderation` -- or oneself -- is approved on the spot), who sees which tags, and
//! `UpdateUser`'s `friend_tag_moderation`.

use diesel::Connection;
use tonic::{Code, Status};

use crate::marshaling::*;
use crate::protos::*;
use crate::rpcs::{create_post as create_post_rpc, delete_event, delete_post, get_events, get_posts, get_tags, get_users, set_post_tags, update_tag, update_user};
use crate::tests::factories::*;

fn tag_request(post_id: i64, user_ids: &[i64]) -> SetPostTagsRequest {
    SetPostTagsRequest {
        post_id: post_id.to_proto_id(),
        tagged_user_ids: user_ids.iter().map(|id| id.to_proto_id()).collect(),
    }
}

fn post_as(conn: &mut crate::db_connection::PgPooledConnection, post_id: i64, viewer: Option<&crate::models::User>) -> Post {
    get_posts(
        GetPostsRequest { post_id: Some(post_id.to_proto_id()), ..Default::default() },
        &viewer,
        conn,
    )
    .unwrap()
    .posts
    .remove(0)
}

fn tagged_ids(post: &Post) -> Vec<(String, Moderation)> {
    post.tags
        .iter()
        .map(|t| (t.tagged_user.as_ref().unwrap().user_id.clone(), t.moderation()))
        .collect()
}

fn set_friend_setting(conn: &mut crate::db_connection::PgPooledConnection, user: &crate::models::User, m: Moderation) {
    let mut proto = get_users(
        GetUsersRequest { user_id: Some(user.id.to_proto_id()), ..Default::default() },
        &Some(user),
        conn,
    )
    .unwrap()
    .users
    .remove(0);
    proto.friend_tag_moderation = m as i32;
    update_user(proto, user, conn).unwrap();
}

#[test]
fn non_friend_tags_wait_for_approval_and_are_hidden_from_the_public() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author1");
        let stranger = create_user(conn, "tag_stranger1");
        let other = create_user(conn, "tag_other1");
        let post = create_post(conn, Some(&author), PostOpts { visibility: Visibility::GlobalPublic, ..Default::default() });

        set_post_tags(tag_request(post.id, &[stranger.id]), &author, conn)?;

        let pending = vec![(stranger.id.to_proto_id(), Moderation::Pending)];
        assert_eq!(tagged_ids(&post_as(conn, post.id, Some(&author))), pending);
        assert_eq!(tagged_ids(&post_as(conn, post.id, Some(&stranger))), pending);
        assert!(post_as(conn, post.id, Some(&other)).tags.is_empty());
        assert!(post_as(conn, post.id, None).tags.is_empty());
        Ok(())
    });
}

#[test]
fn friends_are_approved_only_when_they_allow_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author2");
        let strict_friend = create_user(conn, "tag_strict_friend2");
        let relaxed_friend = create_user(conn, "tag_relaxed_friend2");
        let relaxed_follower = create_user(conn, "tag_relaxed_follower2");
        for friend in [&strict_friend, &relaxed_friend] {
            create_follow(conn, &author, friend);
            create_follow(conn, friend, &author);
        }
        // Only follows the author -- not a friend, even though they've opted in.
        create_follow(conn, &relaxed_follower, &author);
        set_friend_setting(conn, &relaxed_friend, Moderation::Unmoderated);
        set_friend_setting(conn, &relaxed_follower, Moderation::Unmoderated);
        let post = create_post(conn, Some(&author), PostOpts { visibility: Visibility::GlobalPublic, ..Default::default() });

        set_post_tags(
            tag_request(post.id, &[strict_friend.id, relaxed_friend.id, relaxed_follower.id]),
            &author,
            conn,
        )?;

        let mut tags = tagged_ids(&post_as(conn, post.id, Some(&author)));
        tags.sort_by_key(|t| t.0.clone());
        let mut expected = vec![
            (strict_friend.id.to_proto_id(), Moderation::Pending),
            (relaxed_friend.id.to_proto_id(), Moderation::Approved),
            (relaxed_follower.id.to_proto_id(), Moderation::Pending),
        ];
        expected.sort_by_key(|t| t.0.clone());
        assert_eq!(tags, expected);

        // The public sees only the approved ones.
        let public_ids: Vec<String> = post_as(conn, post.id, None)
            .tags
            .iter()
            .map(|t| t.tagged_user.as_ref().unwrap().user_id.clone())
            .collect();
        assert_eq!(public_ids, vec![relaxed_friend.id.to_proto_id()]);
        Ok(())
    });
}

#[test]
fn only_the_author_can_tag_and_only_on_posts_and_events() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author3");
        let other = create_user(conn, "tag_other3");
        let post = create_post(conn, Some(&author), PostOpts::default());
        let reply = create_post(
            conn,
            Some(&author),
            PostOpts { context: PostContext::Reply, parent_post_id: Some(post.id), ..Default::default() },
        );

        let denied = set_post_tags(tag_request(post.id, &[other.id]), &other, conn).unwrap_err();
        assert_eq!(denied.code(), Code::PermissionDenied);
        let on_reply = set_post_tags(tag_request(reply.id, &[other.id]), &author, conn).unwrap_err();
        assert_eq!(on_reply.code(), Code::InvalidArgument);
        let missing = set_post_tags(tag_request(post.id, &[i64::MAX / 4]), &author, conn).unwrap_err();
        assert_eq!(missing.code(), Code::NotFound);
        Ok(())
    });
}

#[test]
fn at_most_25_users_can_be_tagged() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author4");
        let post = create_post(conn, Some(&author), PostOpts::default());
        let ids: Vec<i64> = (0..26).map(|i| create_user(conn, &format!("tag_many4_{i}")).id).collect();

        let too_many = set_post_tags(tag_request(post.id, &ids), &author, conn).unwrap_err();
        assert_eq!(too_many.code(), Code::InvalidArgument);
        set_post_tags(tag_request(post.id, &ids[..25]), &author, conn)?;
        assert_eq!(post_as(conn, post.id, Some(&author)).tags.len(), 25);
        Ok(())
    });
}

#[test]
fn tagged_users_approve_and_reject_their_own_tags() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author5");
        let tagged = create_user(conn, "tag_tagged5");
        let other = create_user(conn, "tag_other5");
        let post = create_post(conn, Some(&author), PostOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
        set_post_tags(tag_request(post.id, &[tagged.id]), &author, conn)?;

        let as_tag = |moderation: Moderation, user_id: i64| Tag {
            post_id: post.id.to_proto_id(),
            tagged_user: Some(Author { user_id: user_id.to_proto_id(), ..Default::default() }),
            moderation: moderation as i32,
            ..Default::default()
        };
        // Someone else can't touch it, and `PENDING` isn't a decision.
        assert_eq!(
            update_tag(as_tag(Moderation::Approved, tagged.id), &other, conn).unwrap_err().code(),
            Code::PermissionDenied
        );
        assert_eq!(
            update_tag(as_tag(Moderation::Pending, tagged.id), &tagged, conn).unwrap_err().code(),
            Code::InvalidArgument
        );

        let approved = update_tag(as_tag(Moderation::Approved, tagged.id), &tagged, conn)?;
        assert_eq!(approved.moderation(), Moderation::Approved);
        assert_eq!(post_as(conn, post.id, None).tags.len(), 1);

        update_tag(as_tag(Moderation::Rejected, tagged.id), &tagged, conn)?;
        assert!(post_as(conn, post.id, None).tags.is_empty());
        assert!(post_as(conn, post.id, Some(&author)).tags.is_empty());
        assert_eq!(tagged_ids(&post_as(conn, post.id, Some(&tagged))), vec![(tagged.id.to_proto_id(), Moderation::Rejected)]);
        Ok(())
    });
}

#[test]
fn rejected_tags_stay_rejected_and_unlisted_users_are_untagged() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author6");
        let rejecter = create_user(conn, "tag_rejecter6");
        let kept = create_user(conn, "tag_kept6");
        let dropped = create_user(conn, "tag_dropped6");
        let post = create_post(conn, Some(&author), PostOpts::default());
        set_post_tags(tag_request(post.id, &[rejecter.id, kept.id, dropped.id]), &author, conn)?;
        update_tag(
            Tag {
                post_id: post.id.to_proto_id(),
                moderation: Moderation::Rejected as i32,
                ..Default::default()
            },
            &rejecter,
            conn,
        )?;
        update_tag(
            Tag { post_id: post.id.to_proto_id(), moderation: Moderation::Approved as i32, ..Default::default() },
            &kept,
            conn,
        )?;

        // The author re-submits a list that still names the rejecter (their editor can't see the rejection) but drops one.
        set_post_tags(tag_request(post.id, &[rejecter.id, kept.id]), &author, conn)?;

        assert_eq!(
            tagged_ids(&post_as(conn, post.id, Some(&author))),
            vec![(kept.id.to_proto_id(), Moderation::Approved)],
            "the approval is kept, the rejection stays hidden and re-tagging doesn't revive it, the dropped user is gone"
        );
        let dropped_tags = get_tags(GetTagsRequest::default(), &dropped, conn)?;
        assert!(dropped_tags.tags.is_empty());
        Ok(())
    });
}

#[test]
fn get_tags_lists_the_users_own_tags_with_their_posts() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author7");
        let tagged = create_user(conn, "tag_tagged7");
        let public_post = create_post(conn, Some(&author), PostOpts::default());
        let private_post =
            create_post(conn, Some(&author), PostOpts { visibility: Visibility::Private, ..Default::default() });
        set_post_tags(tag_request(public_post.id, &[tagged.id]), &author, conn)?;
        set_post_tags(tag_request(private_post.id, &[tagged.id]), &author, conn)?;
        update_tag(
            Tag { post_id: public_post.id.to_proto_id(), moderation: Moderation::Approved as i32, ..Default::default() },
            &tagged,
            conn,
        )?;

        let all = get_tags(GetTagsRequest::default(), &tagged, conn)?.tags;
        assert_eq!(all.len(), 2);
        // Newest first; the private post's can't be seen by the tagged user, so it comes without its post.
        let private = all.iter().find(|t| t.post_id == private_post.id.to_proto_id()).unwrap();
        assert!(private.post.is_none());
        let public = all.iter().find(|t| t.post_id == public_post.id.to_proto_id()).unwrap();
        assert_eq!(public.post.as_ref().unwrap().id, public_post.id.to_proto_id());
        assert_eq!(public.tagged_by.as_ref().unwrap().user_id, author.id.to_proto_id());

        let pending = get_tags(
            GetTagsRequest { moderation: Some(Moderation::Pending as i32), ..Default::default() },
            &tagged,
            conn,
        )?
        .tags;
        assert_eq!(pending.len(), 1);
        assert_eq!(pending[0].post_id, private_post.id.to_proto_id());
        // Nobody else's tags leak.
        assert!(get_tags(GetTagsRequest::default(), &author, conn)?.tags.is_empty());
        Ok(())
    });
}

#[test]
fn create_post_tags_users_and_fails_cleanly_on_a_bad_tag() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author8");
        let tagged = create_user(conn, "tag_tagged8");
        let tag_of = |user_id: String| Tag {
            tagged_user: Some(Author { user_id, ..Default::default() }),
            ..Default::default()
        };
        let request = |tags: Vec<Tag>| Post {
            title: Some("Tagged".to_string()),
            visibility: Visibility::Private as i32,
            tags,
            ..Default::default()
        };

        let created = create_post_rpc(request(vec![tag_of(tagged.id.to_proto_id())]), &author, conn)?;
        assert_eq!(tagged_ids(&created), vec![(tagged.id.to_proto_id(), Moderation::Pending)]);

        let bad = create_post_rpc(request(vec![tag_of((i64::MAX / 4).to_proto_id())]), &author, conn).unwrap_err();
        assert_eq!(bad.code(), Code::NotFound);
        Ok(())
    });
}

#[test]
fn events_are_tagged_through_their_post() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author9");
        let tagged = create_user(conn, "tag_tagged9");
        let other = create_user(conn, "tag_other9");
        let (_, event_post) = create_event(conn, &author, EventOpts::default());
        set_post_tags(tag_request(event_post.id, &[tagged.id]), &author, conn)?;

        let event_for = |conn: &mut _, viewer| {
            get_events(
                GetEventsRequest { post_id: Some(event_post.id.to_proto_id()), ..Default::default() },
                &viewer,
                conn,
            )
            .unwrap()
            .events
            .remove(0)
        };
        assert!(event_for(conn, Some(&other)).post.unwrap().tags.is_empty());
        assert_eq!(event_for(conn, Some(&tagged)).post.unwrap().tags.len(), 1);
        Ok(())
    });
}

#[test]
fn friend_tag_moderation_defaults_to_pending_and_is_changed_with_update_user() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "tag_settings10");
        let read = |conn: &mut _| {
            get_users(
                GetUsersRequest { user_id: Some(user.id.to_proto_id()), ..Default::default() },
                &Some(&user),
                conn,
            )
            .unwrap()
            .users
            .remove(0)
        };
        assert_eq!(read(conn).friend_tag_moderation(), Moderation::Pending);

        set_friend_setting(conn, &user, Moderation::Unmoderated);
        assert_eq!(read(conn).friend_tag_moderation(), Moderation::Unmoderated);

        // An older client that doesn't send the field leaves it alone; a nonsensical value is refused.
        let mut proto = read(conn);
        proto.friend_tag_moderation = Moderation::Unknown as i32;
        update_user(proto.clone(), &user, conn)?;
        assert_eq!(read(conn).friend_tag_moderation(), Moderation::Unmoderated);
        proto.friend_tag_moderation = Moderation::Rejected as i32;
        assert_eq!(update_user(proto, &user, conn).unwrap_err().code(), Code::InvalidArgument);

        set_friend_setting(conn, &user, Moderation::Pending);
        assert_eq!(read(conn).friend_tag_moderation(), Moderation::Pending);
        Ok(())
    });
}

#[test]
fn deleting_a_post_removes_its_tags() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author11");
        let tagged = create_user(conn, "tag_tagged11");
        let post = create_post(conn, Some(&author), PostOpts::default());
        set_post_tags(tag_request(post.id, &[tagged.id]), &author, conn)?;
        assert_eq!(get_tags(GetTagsRequest::default(), &tagged, conn)?.tags.len(), 1);

        delete_post(Post { id: post.id.to_proto_id(), ..Default::default() }, &author, conn)?;

        // The soft-deleted post is anonymous: nobody stays tagged on it and `tagged_by` can't leak its author.
        assert!(get_tags(GetTagsRequest::default(), &tagged, conn)?.tags.is_empty());
        Ok(())
    });
}

#[test]
fn deleting_an_event_removes_its_tags_too() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author13");
        let tagged = create_user(conn, "tag_tagged13");
        let (event, event_post) = create_event(conn, &author, EventOpts::default());
        set_post_tags(tag_request(event_post.id, &[tagged.id]), &author, conn)?;
        assert_eq!(get_tags(GetTagsRequest::default(), &tagged, conn)?.tags.len(), 1);

        delete_event(Event { post: Some(Post { id: event.post_id.to_proto_id(), ..Default::default() }), ..Default::default() }, &author, conn)?;

        // Same as a deleted post: the event's container post is anonymous now, so nobody stays tagged on it.
        assert!(get_tags(GetTagsRequest::default(), &tagged, conn)?.tags.is_empty());
        Ok(())
    });
}

#[test]
fn get_tags_rejects_a_moderation_filter_that_is_not_a_tag_state() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "tag_user12");
        for bad in [Moderation::Unknown as i32, Moderation::Unmoderated as i32, 9999, -1] {
            let err = get_tags(GetTagsRequest { moderation: Some(bad), ..Default::default() }, &user, conn).unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument, "filter {bad}");
        }
        Ok(())
    });
}

#[test]
fn a_rejection_survives_a_later_replacement_that_drops_the_user() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author13");
        let rejecter = create_user(conn, "tag_rejecter13");
        let post = create_post(conn, Some(&author), PostOpts::default());
        set_post_tags(tag_request(post.id, &[rejecter.id]), &author, conn)?;
        update_tag(
            Tag { post_id: post.id.to_proto_id(), moderation: Moderation::Rejected as i32, ..Default::default() },
            &rejecter,
            conn,
        )?;
        // The author's editor never saw the rejection, so it sends an empty list and later the user again.
        set_post_tags(tag_request(post.id, &[]), &author, conn)?;
        set_post_tags(tag_request(post.id, &[rejecter.id]), &author, conn)?;
        assert!(post_as(conn, post.id, Some(&author)).tags.is_empty());
        let mine = get_tags(GetTagsRequest::default(), &rejecter, conn)?.tags;
        assert_eq!(mine.len(), 1);
        assert_eq!(mine[0].moderation(), Moderation::Rejected);
        Ok(())
    });
}

#[test]
fn a_whole_row_user_update_never_writes_friend_tag_moderation() {
    use crate::models;
    use crate::schema::users;
    use diesel::prelude::*;
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "tag_user14");
        // What an unrelated update (a moderator's, say) read before the user changed their choice.
        let stale: models::User = users::table.select(models::USER_COLUMNS).find(user.id).first(conn).unwrap();
        assert_eq!(stale.friend_tag_moderation, "PENDING");
        set_friend_setting(conn, &user, Moderation::Unmoderated);

        // Its whole-row write goes back to the database with the stale value in the struct...
        diesel::update(users::table.find(user.id)).set(&stale).execute(conn).unwrap();

        // ...but the user's choice is still what they set.
        let stored: String = users::table.select(users::friend_tag_moderation).find(user.id).first(conn).unwrap();
        assert_eq!(stored, "UNMODERATED");
        Ok(())
    });
}

#[test]
fn an_author_cannot_tag_themself() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "tag_author15");
        let other = create_user(conn, "tag_other15");
        let post = create_post(conn, Some(&author), PostOpts::default());

        // On an existing post, alone or among others...
        for ids in [vec![author.id], vec![other.id, author.id]] {
            let err = set_post_tags(tag_request(post.id, &ids), &author, conn).unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            assert_eq!(err.message(), "cannot_tag_self");
        }
        // ...and nothing was tagged by the refused attempts.
        assert!(post_as(conn, post.id, Some(&author)).tags.is_empty());

        // An Admin editing someone else's post is not that post's author, so they can be tagged on it (like anyone else).
        let admin_user = create_user(conn, "tag_admin15");
        let admin = grant_permissions(conn, &admin_user, vec![Permission::Admin]);
        set_post_tags(tag_request(post.id, &[admin.id]), &admin, conn)?;
        assert_eq!(post_as(conn, post.id, Some(&author)).tags.len(), 1);

        // At creation, before anything is made.
        let mut create = |tags: Vec<Tag>| {
            create_post_rpc(
                Post { title: Some("Self".to_string()), visibility: Visibility::Private as i32, tags, ..Default::default() },
                &author,
                conn,
            )
        };
        let self_tag = Tag { tagged_user: Some(Author { user_id: author.id.to_proto_id(), ..Default::default() }), ..Default::default() };
        assert_eq!(create(vec![self_tag]).unwrap_err().message(), "cannot_tag_self");
        Ok(())
    });
}
