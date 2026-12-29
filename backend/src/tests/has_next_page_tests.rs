//! `has_next_page` on every paged listing RPC: set exactly when another page follows (never guessed from the page size).
//! `GetPosts` and `GetMedia` have theirs in `get_posts_tests`/`get_media_tests`.
//!
//! Each test runs inside a `test_transaction`, so nothing is committed.

use std::time::{Duration, SystemTime};

use diesel::Connection;
use tonic::Status;

use crate::marshaling::*;
use crate::protos::*;
use crate::rpcs::{get_events, get_groups, get_members, get_messages, get_tags, get_users, set_post_tags};
use crate::tests::factories::*;

fn ago(seconds: u64) -> SystemTime {
    SystemTime::now() - Duration::from_secs(seconds)
}

#[test]
fn get_members_reports_the_next_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let group = create_group(conn, "hnp_members_group", GroupOpts::default());
        // A page is 100 members: 101 is one page and one more.
        for i in 0..101 {
            let user = create_user(conn, &format!("hnp_member_{i}"));
            create_membership(conn, &user, &group, Moderation::Approved, Moderation::Approved, vec![]);
        }
        let page = |conn: &mut crate::db_connection::PgPooledConnection, page: i32| {
            get_members(GetMembersRequest { group_id: group.id.to_proto_id(), page: Some(page), ..Default::default() }, &None, conn)
                .unwrap()
        };
        let (first, second, third) = (page(conn, 0), page(conn, 1), page(conn, 2));
        assert_eq!((first.members.len(), first.has_next_page), (100, Some(true)));
        assert_eq!((second.members.len(), second.has_next_page), (1, Some(false)));
        assert_eq!((third.members.len(), third.has_next_page), (0, Some(false)));
        Ok(())
    });
}

#[test]
fn get_members_with_exactly_one_page_has_no_next_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let group = create_group(conn, "hnp_exact_group", GroupOpts::default());
        for i in 0..100 {
            let user = create_user(conn, &format!("hnp_exact_{i}"));
            create_membership(conn, &user, &group, Moderation::Approved, Moderation::Approved, vec![]);
        }
        let response =
            get_members(GetMembersRequest { group_id: group.id.to_proto_id(), ..Default::default() }, &None, conn)?;
        assert_eq!((response.members.len(), response.has_next_page), (100, Some(false)));
        Ok(())
    });
}

#[test]
fn get_groups_pages_do_not_overlap_and_report_the_next_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let viewer = create_user(conn, "hnp_groups_viewer");
        // A page is 1000 groups.
        for i in 0..1001 {
            create_group(conn, &format!("hnp_group_{i}"), GroupOpts::default());
        }
        let page = |conn: &mut crate::db_connection::PgPooledConnection, page: i32| {
            get_groups(GetGroupsRequest { page: Some(page), ..Default::default() }, &Some(&viewer), conn).unwrap()
        };
        let (first, second) = (page(conn, 0), page(conn, 1));
        assert_eq!((first.groups.len(), first.has_next_page), (1000, Some(true)));
        let first_ids: std::collections::HashSet<&String> = first.groups.iter().map(|g| &g.id).collect();
        assert!(second.groups.iter().all(|g| !first_ids.contains(&g.id)), "the second page repeats the first");
        assert!(!second.groups.is_empty());
        Ok(())
    });
}

#[test]
fn get_users_lists_report_the_next_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let target = create_user(conn, "hnp_followed");
        // (Signed in: an anonymous viewer only sees `GLOBAL_PUBLIC` users.)
        let viewer = create_user(conn, "hnp_followers_viewer");
        // A page is 1000 users: 1001 followers is one page and one more.
        for i in 0..1001 {
            let follower = create_user(conn, &format!("hnp_follower_{i}"));
            create_follow(conn, &follower, &target);
        }
        let page = |conn: &mut crate::db_connection::PgPooledConnection, page: i32| {
            get_users(
                GetUsersRequest {
                    listing_type: UserListingType::Followers as i32,
                    user_id: Some(target.id.to_proto_id()),
                    page: Some(page),
                    ..Default::default()
                },
                &Some(&viewer),
                conn,
            )
            .unwrap()
        };
        let (first, second) = (page(conn, 0), page(conn, 1));
        assert_eq!((first.users.len(), first.has_next_page), (1000, Some(true)));
        assert_eq!((second.users.len(), second.has_next_page), (1, Some(false)));
        Ok(())
    });
}

#[test]
fn get_messages_reports_older_messages() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let me = create_user(conn, "hnp_msg_me");
        let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
        let other = create_user(conn, "hnp_msg_other");
        // A page is 200 messages: 201 is one page and one more (the oldest).
        for i in 0..201u64 {
            create_message(conn, Some(&other), &[&me], MessageOpts { created_at: Some(ago(1 + i * 60)), ..Default::default() });
        }
        let first = get_messages(GetMessagesRequest::default(), &Some(&me), conn)?;
        assert_eq!((first.messages.len(), first.has_next_page), (200, Some(true)));
        let oldest = first.messages.last().and_then(|m| m.created_at.clone());
        let second = get_messages(GetMessagesRequest { sent_before: oldest, ..Default::default() }, &Some(&me), conn)?;
        assert_eq!((second.messages.len(), second.has_next_page), (1, Some(false)));

        // A single message is not a listing.
        let one = get_messages(
            GetMessagesRequest { message_id: Some(first.messages[0].id.clone()), ..Default::default() },
            &Some(&me),
            conn,
        )?;
        assert_eq!((one.messages.len(), one.has_next_page), (1, Some(false)));
        Ok(())
    });
}

#[test]
fn get_tags_reports_the_next_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "hnp_tag_author");
        let tagged = create_user(conn, "hnp_tag_tagged");
        // A page is 50 tags: 51 is one page and one more.
        for i in 0..51u64 {
            let post = create_post(conn, Some(&author), PostOpts { created_at: Some(ago(1 + i * 60)), ..Default::default() });
            set_post_tags(
                SetPostTagsRequest { post_id: post.id.to_proto_id(), tagged_user_ids: vec![tagged.id.to_proto_id()] },
                &author,
                conn,
            )?;
        }
        let first = get_tags(GetTagsRequest::default(), &tagged, conn)?;
        let second = get_tags(GetTagsRequest { page: 1, ..Default::default() }, &tagged, conn)?;
        assert_eq!((first.tags.len(), first.has_next_page), (50, Some(true)));
        assert_eq!((second.tags.len(), second.has_next_page), (1, Some(false)));
        Ok(())
    });
}

#[test]
fn get_events_pages_cover_every_occasion_and_report_the_next_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "hnp_events_author");
        let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
        // A page is 1000 occasions: 1003 is one page and three more.
        let start = SystemTime::now() + Duration::from_secs(86_400);
        let mut all = vec![];
        for i in 0..1003u64 {
            let starts_at = start + Duration::from_secs(i * 60);
            let (occasion, _) = create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts { starts_at, ends_at: starts_at + Duration::from_secs(30), ..Default::default() },
            );
            all.push(occasion.post_id.to_proto_id());
        }
        // Without this the listing query can hang, if autovacuum analyzes the tables while the rows are uncommitted.
        analyze_listing_tables(conn);
        let page = |conn: &mut crate::db_connection::PgPooledConnection, page: u32| {
            get_events(GetEventsRequest { page, ..Default::default() }, &Some(&author), conn).unwrap()
        };
        let occasion_ids = |response: &GetEventsResponse| -> Vec<String> {
            response.events.iter().flat_map(|e| e.occasions.iter().map(|o| o.post.as_ref().unwrap().id.clone())).collect()
        };
        let (first, second, third) = (page(conn, 0), page(conn, 1), page(conn, 2));
        assert_eq!(
            [first.has_next_page, second.has_next_page, third.has_next_page],
            [Some(true), Some(false), Some(false)]
        );
        // In start order, page after page, with nothing repeated or skipped.
        assert_eq!([occasion_ids(&first), occasion_ids(&second)].concat(), all);
        assert!(third.events.is_empty());

        // A single event (all of its occasions) is not paged.
        let single = get_events(GetEventsRequest { post_id: Some(event.post_id.to_proto_id()), ..Default::default() }, &Some(&author), conn)?;
        assert_eq!(single.has_next_page, Some(false));
        Ok(())
    });
}
