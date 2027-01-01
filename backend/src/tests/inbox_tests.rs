//! Specs for the Inbox (`GetInbox`/`StreamInbox`, `inbox.proto`): which changes the database triggers announce to whom
//! (`inbox_events`), what a snapshot and a single-entity event carry for each kind of user, how a stream starts or resumes
//! (`rpcs::inbox::begin`), and the dispatcher that hands announced changes to open streams (`logic::inbox_dispatcher`).
//! The stream itself -- real connections, tokens, frames on the wire -- is covered by `e2e/inbox_stream.cjs`.
//!
//! Like every DB spec, each test runs inside a `test_transaction`, so the triggers' rows are visible to the test (they share its
//! transaction) and nothing is committed.

use std::collections::BTreeSet;
use std::sync::Arc;
use std::time::{Duration, SystemTime};

use diesel::*;
use tonic::{Code, Status};

use crate::logic::inbox;
use crate::logic::inbox_dispatcher::{InboxDispatcher, MAX_STREAMS_PER_USER, OVERLAP, RESUME_WINDOW};
use crate::marshaling::*;
use crate::models::{self, InboxKind};
use crate::protos::*;
use crate::rpcs::{
    begin, create_market_product, get_inbox, get_market_subscriptions, mark_fulfillment_notes_read, mark_messages_read,
    set_post_tags, update_market_subscription, update_tag, Start,
};
use crate::schema::{inbox_events, message_recipients, users};
use crate::tests::factories::*;

type Conn = crate::db_connection::PgPooledConnection;

/// `(kind, entity)` of every event a user has, oldest first.
fn events_of(conn: &mut Conn, user: &models::User) -> Vec<(String, i64)> {
    inbox_events::table
        .filter(inbox_events::user_id.eq(user.id))
        .order(inbox_events::id.asc())
        .select((inbox_events::kind, inbox_events::entity_id))
        .load(conn)
        .unwrap()
}

fn has_event(conn: &mut Conn, user: &models::User, kind: InboxKind, entity_id: i64) -> bool {
    events_of(conn, user).contains(&(kind.as_str().to_string(), entity_id))
}

fn clear_events(conn: &mut Conn) {
    diesel::delete(inbox_events::table).execute(conn).unwrap();
}

fn admin(conn: &mut Conn, name: &str) -> models::User {
    let user = create_user(conn, name);
    grant_permissions(conn, &user, vec![Permission::Admin])
}

fn text_message(conn: &mut Conn, sender: Option<&models::User>, to: &[&models::User]) -> models::Message {
    create_message(
        conn,
        sender,
        to,
        MessageOpts {
            subject: Some("hello".to_string()),
            body_text: Some("body".to_string()),
            ..Default::default()
        },
    )
}

fn tag_request(post_id: i64, user_ids: &[i64]) -> SetPostTagsRequest {
    SetPostTagsRequest {
        post_id: post_id.to_proto_id(),
        tagged_user_ids: user_ids.iter().map(|id| id.to_proto_id()).collect(),
    }
}

fn hosting_subscription(conn: &mut Conn, admin: &models::User, buyer: &models::User) -> models::MarketSubscription {
    let product = create_market_product(
        MarketProduct {
            r#type: PurchaseType::RellmHosting as i32,
            period: PurchasePeriod::Annual as i32,
            amount: 12000,
            currency: 840,
            ..Default::default()
        },
        admin,
        conn,
    )
    .expect("create should succeed");
    models::insert_market_subscription(
        &models::NewMarketSubscription {
            buyer_id: buyer.id,
            product_id: product.id.to_db_id().unwrap(),
            product_type: PurchaseType::RellmHosting.to_string_purchase_type(),
            period: PurchasePeriod::Annual.to_string_purchase_period(),
            amount: 12000,
            currency: 840,
            details: serde_json::to_value(RellmHostingSubscriptionDetails {
                domain: "band.rellm.org".to_string(),
                contact_email: "band@example.com".to_string(),
                ..Default::default()
            })
            .unwrap(),
            renews_at: None,
            stripe_customer_id: None,
            stripe_payment_method_id: None,
        },
        conn,
    )
    .expect("failed to insert test subscription")
}

fn note_from(author: &models::User, text: &str) -> FulfillmentNote {
    FulfillmentNote {
        user_id: author.id.to_proto_id(),
        note: text.to_string(),
        fulfillment_status: FulfillmentStatus::AwaitingHostAdmin as i32,
        created_at: None,
    }
}

/// Appends `text` as `author` (an Admin) to a hosting subscription's chat.
fn write_note(conn: &mut Conn, author: &models::User, subscription: &models::MarketSubscription, text: &str) {
    let mut proto = crate::marshaling::build_subscription(subscription.id, conn).unwrap();
    let Some(market_subscription::Details::RellmHostingSubscriptionDetails(details)) = proto.details.as_mut() else {
        panic!("a hosting subscription has hosting details");
    };
    details.fulfillment_notes.push(note_from(author, text));
    update_market_subscription(proto, author, conn).expect("appending a note should succeed");
}

mod triggers {
    use super::*;

    #[test]
    fn a_new_message_is_announced_to_its_sender_and_every_group_member_only() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_trig_sender");
            let to = create_user(conn, "inbox_trig_to");
            let cc = create_user(conn, "inbox_trig_cc");
            let outsider = create_user(conn, "inbox_trig_outsider");
            clear_events(conn);

            let message = text_message(conn, Some(&sender), &[&to, &cc]);

            for member in [&sender, &to, &cc] {
                assert_eq!(
                    events_of(conn, member),
                    vec![("MESSAGE".to_string(), message.id)],
                    "one MESSAGE event for each of the sender and the group's members"
                );
            }
            assert!(events_of(conn, &outsider).is_empty());
            Ok(())
        });
    }

    #[test]
    fn an_anonymous_message_is_announced_to_its_recipients() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let to = create_user(conn, "inbox_trig_anon_to");
            clear_events(conn);

            let message = text_message(conn, None, &[&to]);

            assert!(has_event(conn, &to, InboxKind::Message, message.id));
            Ok(())
        });
    }

    #[test]
    fn a_bcc_recipient_is_announced_when_their_row_is_added() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_trig_bcc_sender");
            let to = create_user(conn, "inbox_trig_bcc_to");
            let bcc = create_user(conn, "inbox_trig_bcc");
            let message = text_message(conn, Some(&sender), &[&to]);
            assert!(!has_event(conn, &bcc, InboxKind::Message, message.id));

            insert_into(message_recipients::table)
                .values(&models::NewMessageRecipient {
                    message_id: message.id,
                    user_id: bcc.id,
                    recipient_type: models::RecipientType::Bcc,
                })
                .execute(conn)
                .unwrap();

            assert!(has_event(conn, &bcc, InboxKind::Message, message.id));
            Ok(())
        });
    }

    #[test]
    fn a_user_who_may_read_every_message_hears_of_each_one() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_trig_sys_sender");
            let to = create_user(conn, "inbox_trig_sys_to");
            let reader = create_user(conn, "inbox_trig_sys_reader");
            let reader = grant_permissions(conn, &reader, vec![Permission::ReadAllSystemMessages]);
            clear_events(conn);

            let message = text_message(conn, Some(&sender), &[&to]);

            assert!(has_event(conn, &reader, InboxKind::Message, message.id));
            Ok(())
        });
    }

    #[test]
    fn marking_read_or_unread_is_announced_to_that_user_alone() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_trig_read_sender");
            let reader = create_user(conn, "inbox_trig_reader");
            let message = text_message(conn, Some(&sender), &[&reader]);
            clear_events(conn);

            mark_messages_read(
                MarkMessagesReadRequest {
                    message_ids: vec![message.id.to_proto_id()],
                    unread: false,
                },
                &reader,
                conn,
            )?;
            assert_eq!(events_of(conn, &reader), vec![("MESSAGE".to_string(), message.id)]);
            assert!(events_of(conn, &sender).is_empty(), "someone else's read state is none of the sender's business");

            clear_events(conn);
            mark_messages_read(
                MarkMessagesReadRequest {
                    message_ids: vec![message.id.to_proto_id()],
                    unread: true,
                },
                &reader,
                conn,
            )?;
            assert_eq!(events_of(conn, &reader), vec![("MESSAGE".to_string(), message.id)]);
            Ok(())
        });
    }

    #[test]
    fn tagging_moderating_and_untagging_are_announced_to_the_tagged_user() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "inbox_trig_tag_author");
            let tagged = create_user(conn, "inbox_trig_tagged");
            let bystander = create_user(conn, "inbox_trig_tag_bystander");
            let post = create_post(conn, Some(&author), PostOpts::default());
            clear_events(conn);

            set_post_tags(tag_request(post.id, &[tagged.id]), &author, conn)?;
            assert_eq!(events_of(conn, &tagged), vec![("TAG".to_string(), post.id)]);
            assert!(events_of(conn, &author).is_empty());
            assert!(events_of(conn, &bystander).is_empty());

            clear_events(conn);
            update_tag(
                Tag {
                    post_id: post.id.to_proto_id(),
                    tagged_user: Some(Author {
                        user_id: tagged.id.to_proto_id(),
                        ..Default::default()
                    }),
                    moderation: Moderation::Approved as i32,
                    ..Default::default()
                },
                &tagged,
                conn,
            )?;
            assert_eq!(events_of(conn, &tagged), vec![("TAG".to_string(), post.id)]);

            clear_events(conn);
            set_post_tags(tag_request(post.id, &[]), &author, conn)?;
            // The approved tag is kept? An approved tag for a user no longer listed is removed, and that is announced too.
            assert!(has_event(conn, &tagged, InboxKind::Tag, post.id));
            Ok(())
        });
    }

    #[test]
    fn a_subscription_is_announced_to_its_buyer_and_every_admin() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_trig_sub_admin");
            let second_admin = self::admin(conn, "inbox_trig_sub_admin2");
            let buyer = create_user(conn, "inbox_trig_sub_buyer");
            let bystander = create_user(conn, "inbox_trig_sub_bystander");
            clear_events(conn);

            let subscription = hosting_subscription(conn, &admin, &buyer);

            assert!(has_event(conn, &buyer, InboxKind::Subscription, subscription.id));
            assert!(!has_event(conn, &buyer, InboxKind::Fulfillment, subscription.id));
            for admin in [&admin, &second_admin] {
                assert!(has_event(conn, admin, InboxKind::Fulfillment, subscription.id));
                assert!(!has_event(conn, admin, InboxKind::Subscription, subscription.id));
            }
            assert!(events_of(conn, &bystander).is_empty());
            Ok(())
        });
    }

    #[test]
    fn a_fulfillment_note_is_announced_like_any_other_change_to_the_subscription() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_trig_note_admin");
            let buyer = create_user(conn, "inbox_trig_note_buyer");
            let subscription = hosting_subscription(conn, &admin, &buyer);
            clear_events(conn);

            write_note(conn, &admin, &subscription, "Setting it up now.");

            assert!(has_event(conn, &buyer, InboxKind::Subscription, subscription.id));
            assert!(has_event(conn, &admin, InboxKind::Fulfillment, subscription.id));
            Ok(())
        });
    }

    #[test]
    fn deleting_a_user_with_messages_and_tags_leaves_no_event_behind_and_does_not_fail() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let doomed = create_user(conn, "inbox_trig_doomed");
            let friend = create_user(conn, "inbox_trig_del_friend");
            let post = create_post(conn, Some(&friend), PostOpts::default());
            set_post_tags(tag_request(post.id, &[doomed.id]), &friend, conn)?;
            text_message(conn, Some(&friend), &[&doomed]);

            // The cascades this starts (their messages' read marks, recipient rows, tags) fire the triggers for rows that are going away
            // with the user. (A user with a subscription can't be deleted at all: `market_subscriptions.buyer_id` doesn't cascade.)
            delete(users::table.filter(users::id.eq(doomed.id))).execute(conn).unwrap();

            let left: i64 = inbox_events::table
                .filter(inbox_events::user_id.eq(doomed.id))
                .count()
                .get_result(conn)
                .unwrap();
            assert_eq!(left, 0);
            Ok(())
        });
    }
}

mod admin_read_markers {
    use super::*;

    fn all_admin_listing(conn: &mut Conn, admin: &models::User) -> Vec<MarketSubscription> {
        get_market_subscriptions(
            GetMarketSubscriptionsRequest {
                request_type: GetMarketSubscriptionsRequestType::GetMarketSubscriptionsRequestForAllAdmin as i32,
            },
            admin,
            conn,
        )
        .unwrap()
        .market_subscriptions
    }

    fn mark(conn: &mut Conn, user: &models::User, subscription: &models::MarketSubscription, as_host_admin: bool) -> Result<MarketSubscription, Status> {
        mark_fulfillment_notes_read(
            MarkFulfillmentNotesReadRequest {
                market_subscription_id: subscription.id.to_proto_id(),
                as_host_admin,
            },
            user,
            conn,
        )
    }

    #[test]
    fn each_admin_has_a_marker_of_their_own_that_only_the_admin_listing_shows() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_marker_admin");
            let second_admin = self::admin(conn, "inbox_marker_admin2");
            let buyer = create_user(conn, "inbox_marker_buyer");
            let subscription = hosting_subscription(conn, &admin, &buyer);

            assert_eq!(all_admin_listing(conn, &admin)[0].admin_notes_last_read, None);

            let marked = mark(conn, &admin, &subscription, true)?;
            assert!(marked.admin_notes_last_read.is_some(), "the response carries the caller's marker");
            assert!(all_admin_listing(conn, &admin)[0].admin_notes_last_read.is_some());
            assert_eq!(
                all_admin_listing(conn, &second_admin)[0].admin_notes_last_read,
                None,
                "another admin's marker is their own"
            );

            // The buyer's own listing never carries an admin marker, and the buyer's marker (in `details`) was not touched.
            let own = get_market_subscriptions(GetMarketSubscriptionsRequest::default(), &buyer, conn)?.market_subscriptions;
            assert_eq!(own[0].admin_notes_last_read, None);
            Ok(())
        });
    }

    #[test]
    fn changing_a_users_permissions_announces_a_reset_to_that_user_alone() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_reset_user");
            let other = create_user(conn, "inbox_reset_other");
            clear_events(conn);

            // Touching anything but the permissions announces nothing.
            diesel::update(users::table.find(user.id)).set(users::bio.eq("a new bio")).execute(conn).unwrap();
            assert!(events_of(conn, &user).is_empty());

            diesel::update(users::table.find(user.id))
                .set(users::permissions.eq(serde_json::json!(["ADMIN"])))
                .execute(conn)
                .unwrap();
            assert!(has_event(conn, &user, InboxKind::Reset, user.id));
            assert!(events_of(conn, &other).is_empty());

            // So does the one setting the snapshot carries, which is how a saved change reaches the user's other tabs.
            clear_events(conn);
            diesel::update(users::table.find(user.id)).set(users::friend_tag_moderation.eq("UNMODERATED")).execute(conn).unwrap();
            assert!(has_event(conn, &user, InboxKind::Reset, user.id));
            Ok(())
        });
    }

    #[test]
    fn a_replay_that_includes_a_reset_becomes_a_fresh_snapshot() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_reset_replay_user");
            let from = crate::models::database_now(conn)?;
            // Promoted while away.
            diesel::update(users::table.find(user.id))
                .set(users::permissions.eq(serde_json::json!(["ADMIN"])))
                .execute(conn)
                .unwrap();

            let (_, start) = crate::rpcs::inbox::begin(&user, Some(from), conn)?;
            assert!(matches!(start, crate::rpcs::inbox::Start::Snapshot(_)));
            Ok(())
        });
    }

    #[test]
    fn moving_an_admins_marker_is_announced_to_that_admin_alone() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_marker_ann_admin");
            let second_admin = self::admin(conn, "inbox_marker_ann_admin2");
            let buyer = create_user(conn, "inbox_marker_ann_buyer");
            let subscription = hosting_subscription(conn, &admin, &buyer);
            clear_events(conn);

            mark(conn, &admin, &subscription, true)?;

            assert_eq!(events_of(conn, &admin), vec![("FULFILLMENT".to_string(), subscription.id)]);
            assert!(events_of(conn, &second_admin).is_empty());
            assert!(events_of(conn, &buyer).is_empty());
            Ok(())
        });
    }

    #[test]
    fn only_an_admin_may_mark_as_host_admin_and_only_the_buyer_otherwise() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_marker_perm_admin");
            let buyer = create_user(conn, "inbox_marker_perm_buyer");
            let stranger = create_user(conn, "inbox_marker_perm_stranger");
            let subscription = hosting_subscription(conn, &admin, &buyer);

            assert_eq!(mark(conn, &buyer, &subscription, true).unwrap_err().code(), Code::InvalidArgument);
            assert_eq!(mark(conn, &stranger, &subscription, false).unwrap_err().code(), Code::PermissionDenied);
            // An admin marking *as the buyer* is still refused: that marker is the buyer's.
            assert_eq!(mark(conn, &admin, &subscription, false).unwrap_err().code(), Code::PermissionDenied);
            assert!(mark(conn, &buyer, &subscription, false).is_ok());
            Ok(())
        });
    }

    #[test]
    fn an_admin_who_is_also_the_buyer_has_both_markers() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_marker_both_admin");
            let subscription = hosting_subscription(conn, &admin, &admin);

            let as_buyer = mark(conn, &admin, &subscription, false)?;
            assert_eq!(as_buyer.admin_notes_last_read, None, "marking as the buyer leaves the admin marker alone");

            let as_admin = mark(conn, &admin, &subscription, true)?;
            assert!(as_admin.admin_notes_last_read.is_some());
            Ok(())
        });
    }
}

mod snapshot_and_events {
    use super::*;

    #[test]
    fn a_user_with_no_permissions_gets_only_what_is_theirs_and_no_error() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_snap_none_sender");
            let user = create_user(conn, "inbox_snap_none");
            text_message(conn, Some(&sender), &[&user]);

            let inbox = get_inbox(GetInboxRequest {}, &user, conn)?;

            assert!(inbox.messages.is_empty(), "no READ_PERSONAL_MESSAGES");
            assert!(inbox.tags.is_empty());
            assert!(inbox.subscriptions.is_empty());
            assert!(inbox.fulfillment_subscriptions.is_empty());
            assert_eq!(inbox.friend_tag_moderation(), Moderation::Pending);
            Ok(())
        });
    }

    #[test]
    fn the_snapshot_holds_messages_tags_and_subscriptions_but_fulfillment_only_for_admins() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_snap_admin");
            let user = create_user(conn, "inbox_snap_user");
            let user = grant_permissions(conn, &user, vec![Permission::ReadPersonalMessages]);
            let author = create_user(conn, "inbox_snap_author");
            let message = text_message(conn, Some(&author), &[&user]);
            let post = create_post(conn, Some(&author), PostOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
            set_post_tags(tag_request(post.id, &[user.id]), &author, conn)?;
            let subscription = hosting_subscription(conn, &admin, &user);

            let inbox = get_inbox(GetInboxRequest {}, &user, conn)?;

            assert_eq!(inbox.messages.iter().map(|m| m.id.clone()).collect::<Vec<_>>(), vec![message.id.to_proto_id()]);
            assert_eq!(inbox.tags.len(), 1);
            assert_eq!(inbox.tags[0].post_id, post.id.to_proto_id());
            assert!(inbox.tags[0].post.is_some(), "the tagged post comes with it");
            assert_eq!(inbox.subscriptions.len(), 1);
            assert_eq!(inbox.subscriptions[0].id, subscription.id.to_proto_id());
            assert!(inbox.fulfillment_subscriptions.is_empty(), "not an admin");

            let admin_inbox = get_inbox(GetInboxRequest {}, &admin, conn)?;
            assert!(admin_inbox.fulfillment_subscriptions.iter().any(|s| s.id == subscription.id.to_proto_id()));
            Ok(())
        });
    }

    #[test]
    fn editing_a_tagged_post_is_announced_to_the_tagged_user_but_counters_are_not() {
        use crate::schema::posts;
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "inbox_postedit_author");
            let tagged = create_user(conn, "inbox_postedit_tagged");
            let bystander = create_user(conn, "inbox_postedit_bystander");
            let post = create_post(conn, Some(&author), PostOpts::default());
            set_post_tags(tag_request(post.id, &[tagged.id]), &author, conn)?;
            clear_events(conn);

            diesel::update(posts::table.find(post.id)).set(posts::reply_count.eq(5)).execute(conn).unwrap();
            assert!(events_of(conn, &tagged).is_empty(), "a counter is nothing a tag shows");

            diesel::update(posts::table.find(post.id)).set(posts::title.eq("A new title")).execute(conn).unwrap();
            assert_eq!(events_of(conn, &tagged), vec![("TAG".to_string(), post.id)]);
            assert!(events_of(conn, &bystander).is_empty());
            assert!(events_of(conn, &author).is_empty());
            Ok(())
        });
    }

    #[test]
    fn a_replay_with_more_changes_than_a_batch_is_answered_with_a_snapshot() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_bigreplay_user");
            let other = create_user(conn, "inbox_bigreplay_other");
            let from = crate::models::database_now(conn)?;
            for _ in 0..(crate::rpcs::inbox::MAX_REPLAY_EVENTS + 1) {
                text_message(conn, Some(&other), &[&user]);
            }
            let (_, start) = crate::rpcs::inbox::begin(&user, Some(from), conn)?;
            assert!(matches!(start, Start::Snapshot(_)));
            Ok(())
        });
    }

    #[test]
    fn a_replay_cut_short_by_the_read_limit_is_a_snapshot_even_if_the_rows_fold_into_few_changes() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_repeats_user");
            let from = crate::models::database_now(conn)?;
            // Many rows about one message (read marks, edits): one distinct change, but more rows than a replay reads.
            for _ in 0..(crate::rpcs::inbox::MAX_REPLAY_EVENTS + 1) {
                insert_into(inbox_events::table)
                    .values((inbox_events::user_id.eq(user.id), inbox_events::kind.eq("MESSAGE"), inbox_events::entity_id.eq(1_i64)))
                    .execute(conn)
                    .unwrap();
            }
            let (_, start) = crate::rpcs::inbox::begin(&user, Some(from), conn)?;
            assert!(matches!(start, Start::Snapshot(_)), "the read stopped at its limit, so the rest were never seen");
            Ok(())
        });
    }

    #[test]
    fn a_replay_with_tag_changes_is_a_snapshot_only_when_pending_tags_may_have_overflowed() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "inbox_tagfill_author");
            let user = create_user(conn, "inbox_tagfill_user");
            let post = create_post(conn, Some(&author), PostOpts::default());
            let from = crate::models::database_now(conn)?;
            set_post_tags(tag_request(post.id, &[user.id]), &author, conn)?;

            let (_, start) = crate::rpcs::inbox::begin(&user, Some(from), conn)?;
            assert!(matches!(start, Start::Replay(_)), "one pending tag: just replay it");

            for i in 1..crate::logic::INBOX_PENDING_TAGS {
                let more = create_post(conn, Some(&author), PostOpts { title: Some(format!("p{i}")), ..Default::default() });
                set_post_tags(tag_request(more.id, &[user.id]), &author, conn)?;
            }
            let (_, start) = crate::rpcs::inbox::begin(&user, Some(from), conn)?;
            assert!(matches!(start, Start::Snapshot(_)), "a full inbox of pending tags: the oldest may be missing, so start over");
            Ok(())
        });
    }

    #[test]
    fn deciding_tags_near_the_cap_counts_what_the_decisions_freed() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "inbox_overflow_author");
            let user = create_user(conn, "inbox_overflow_user");
            let cap = crate::logic::INBOX_PENDING_TAGS;
            for i in 0..cap - 1 {
                let post = create_post(conn, Some(&author), PostOpts { title: Some(format!("o{i}")), ..Default::default() });
                set_post_tags(tag_request(post.id, &[user.id]), &author, conn)?;
            }
            // 99 pending now. One decision since the snapshot: there were 100, all shown. Two: there were 101, one was out.
            assert!(!crate::logic::pending_tags_may_have_overflowed(&user, 1, conn)?);
            assert!(crate::logic::pending_tags_may_have_overflowed(&user, 2, conn)?, "two decided together: 101 -> 99");
            // 100 pending now: even one change may have left an older one out (101 -> 100).
            let post = create_post(conn, Some(&author), PostOpts { title: Some("o_last".to_string()), ..Default::default() });
            set_post_tags(tag_request(post.id, &[user.id]), &author, conn)?;
            assert!(crate::logic::pending_tags_may_have_overflowed(&user, 1, conn)?);
            Ok(())
        });
    }

    #[test]
    fn a_pending_tag_is_always_in_the_snapshot_however_many_other_tags_there_are() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "inbox_snap_tags_author");
            let user = create_user(conn, "inbox_snap_tags_user");
            // `INBOX_OTHER_TAGS` + 1 approved tags, all newer than the pending one added first.
            let pending_post = create_post(conn, Some(&author), PostOpts::default());
            set_post_tags(tag_request(pending_post.id, &[user.id]), &author, conn)?;
            let other = crate::logic::INBOX_OTHER_TAGS as usize + 1;
            for i in 0..other {
                let post = create_post(conn, Some(&author), PostOpts { title: Some(format!("t{i}")), ..Default::default() });
                set_post_tags(tag_request(post.id, &[user.id]), &author, conn)?;
                update_tag(
                    Tag {
                        post_id: post.id.to_proto_id(),
                        tagged_user: Some(Author { user_id: user.id.to_proto_id(), ..Default::default() }),
                        moderation: Moderation::Approved as i32,
                        ..Default::default()
                    },
                    &user,
                    conn,
                )?;
            }

            let tags = get_inbox(GetInboxRequest {}, &user, conn)?.tags;

            assert!(tags.iter().any(|t| t.post_id == pending_post.id.to_proto_id()), "the pending tag is there");
            assert_eq!(tags.len(), 1 + crate::logic::INBOX_OTHER_TAGS as usize, "and only the newest others");
            Ok(())
        });
    }

    #[test]
    fn a_system_reader_gets_every_message_and_an_admin_their_own() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let a = create_user(conn, "inbox_snap_sys_a");
            let b = create_user(conn, "inbox_snap_sys_b");
            let message = text_message(conn, Some(&a), &[&b]);
            let reader = create_user(conn, "inbox_snap_sys_reader");
            let reader = grant_permissions(conn, &reader, vec![Permission::ReadAllSystemMessages]);

            let inbox = get_inbox(GetInboxRequest {}, &reader, conn)?;
            assert_eq!(inbox.messages.iter().map(|m| m.id.clone()).collect::<Vec<_>>(), vec![message.id.to_proto_id()]);

            let event = inbox::event_for(&reader, InboxKind::Message, message.id, conn)?;
            assert!(event.message.is_some());
            Ok(())
        });
    }

    #[test]
    fn a_message_event_carries_the_message_with_the_users_own_read_state() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_event_msg_sender");
            let user = create_user(conn, "inbox_event_msg_user");
            let user = grant_permissions(conn, &user, vec![Permission::ReadPersonalMessages]);
            let message = text_message(conn, Some(&sender), &[&user]);

            let unread = inbox::event_for(&user, InboxKind::Message, message.id, conn)?;
            assert_eq!(unread.kind(), InboxEventKind::Message);
            assert_eq!(unread.entity_id, message.id.to_proto_id());
            assert!(unread.message.as_ref().unwrap().current_user_read.is_none());

            mark_messages_read(
                MarkMessagesReadRequest { message_ids: vec![message.id.to_proto_id()], unread: false },
                &user,
                conn,
            )?;
            let read = inbox::event_for(&user, InboxKind::Message, message.id, conn)?;
            assert!(read.message.unwrap().current_user_read.is_some());
            Ok(())
        });
    }

    #[test]
    fn an_event_for_something_gone_or_not_theirs_carries_nothing() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_event_gone_admin");
            let buyer = create_user(conn, "inbox_event_gone_buyer");
            let stranger = create_user(conn, "inbox_event_gone_stranger");
            let stranger = grant_permissions(conn, &stranger, vec![Permission::ReadPersonalMessages]);
            let sender = create_user(conn, "inbox_event_gone_sender");
            let to = create_user(conn, "inbox_event_gone_to");
            let message = text_message(conn, Some(&sender), &[&to]);
            let subscription = hosting_subscription(conn, &admin, &buyer);
            let post = create_post(conn, Some(&sender), PostOpts::default());

            // A message the user is not part of.
            assert!(inbox::event_for(&stranger, InboxKind::Message, message.id, conn)?.message.is_none());
            // A message that does not exist.
            assert!(inbox::event_for(&stranger, InboxKind::Message, 999_999_999, conn)?.message.is_none());
            // Someone else's subscription, and one that does not exist.
            assert!(inbox::event_for(&stranger, InboxKind::Subscription, subscription.id, conn)?.subscription.is_none());
            assert!(inbox::event_for(&buyer, InboxKind::Subscription, 999_999_999, conn)?.subscription.is_none());
            // The Fulfillment listing is for admins.
            assert!(inbox::event_for(&buyer, InboxKind::Fulfillment, subscription.id, conn)?.fulfillment_subscription.is_none());
            assert!(inbox::event_for(&admin, InboxKind::Fulfillment, subscription.id, conn)?.fulfillment_subscription.is_some());
            // A tag the user does not have.
            assert!(inbox::event_for(&stranger, InboxKind::Tag, post.id, conn)?.tag.is_none());
            Ok(())
        });
    }

    #[test]
    fn a_subscription_event_carries_the_buyers_subscription_and_an_admins_event_their_marker() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = admin(conn, "inbox_event_sub_admin");
            let buyer = create_user(conn, "inbox_event_sub_buyer");
            let subscription = hosting_subscription(conn, &admin, &buyer);

            let own = inbox::event_for(&buyer, InboxKind::Subscription, subscription.id, conn)?;
            assert_eq!(own.subscription.unwrap().id, subscription.id.to_proto_id());

            let before = inbox::event_for(&admin, InboxKind::Fulfillment, subscription.id, conn)?;
            assert_eq!(before.fulfillment_subscription.unwrap().admin_notes_last_read, None);
            mark_fulfillment_notes_read(
                MarkFulfillmentNotesReadRequest {
                    market_subscription_id: subscription.id.to_proto_id(),
                    as_host_admin: true,
                },
                &admin,
                conn,
            )?;
            let after = inbox::event_for(&admin, InboxKind::Fulfillment, subscription.id, conn)?;
            assert!(after.fulfillment_subscription.unwrap().admin_notes_last_read.is_some());
            Ok(())
        });
    }
}

mod starting_a_stream {
    use super::*;

    fn clock(conn: &mut Conn) -> SystemTime {
        models::database_now(conn).unwrap()
    }

    #[test]
    fn with_nothing_to_resume_from_it_begins_with_a_snapshot_stamped_with_the_database_clock() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_begin_snapshot");
            let (cursor, start) = begin(&user, None, conn)?;
            assert!(matches!(start, Start::Snapshot(_)));
            assert_eq!(cursor, clock(conn));
            Ok(())
        });
    }

    #[test]
    fn a_recent_cursor_resumes_with_only_what_changed_since_for_that_user() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_begin_resume_sender");
            let user = create_user(conn, "inbox_begin_resume_user");
            let other = create_user(conn, "inbox_begin_resume_other");
            clear_events(conn);
            let message = text_message(conn, Some(&sender), &[&user]);
            text_message(conn, Some(&sender), &[&other]);

            let from = clock(conn) - Duration::from_secs(60);
            let (_, start) = begin(&user, Some(from), conn)?;

            let Start::Replay(changes) = start else { panic!("a recent cursor should resume") };
            assert_eq!(changes, BTreeSet::from([(InboxKind::Message, message.id)]));
            Ok(())
        });
    }

    #[test]
    fn the_replay_reaches_back_over_the_overlap_so_a_late_committing_row_is_not_missed() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_begin_overlap_sender");
            let user = create_user(conn, "inbox_begin_overlap_user");
            clear_events(conn);
            let message = text_message(conn, Some(&sender), &[&user]);
            // The event's transaction started a few seconds *before* the client's cursor (it committed after).
            diesel::update(inbox_events::table)
                .set(inbox_events::created_at.eq(clock(conn) - Duration::from_secs(4)))
                .execute(conn)
                .unwrap();

            let (_, start) = begin(&user, Some(clock(conn)), conn)?;

            let Start::Replay(changes) = start else { panic!("should resume") };
            assert!(changes.contains(&(InboxKind::Message, message.id)));
            assert!(Duration::from_secs(4) < OVERLAP);
            Ok(())
        });
    }

    #[test]
    fn a_cursor_too_old_or_from_the_future_gets_a_fresh_snapshot_instead() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_begin_stale");
            let now = clock(conn);

            let (_, too_old) = begin(&user, Some(now - RESUME_WINDOW - Duration::from_secs(60)), conn)?;
            assert!(matches!(too_old, Start::Snapshot(_)));

            let (_, future) = begin(&user, Some(now + Duration::from_secs(3600)), conn)?;
            assert!(matches!(future, Start::Snapshot(_)));
            Ok(())
        });
    }
}

mod dispatcher {
    use super::*;

    fn dispatcher() -> Arc<InboxDispatcher> {
        Arc::new(InboxDispatcher::new(test_pool()))
    }

    #[test]
    fn a_poll_hands_each_stream_the_changes_of_its_own_user_only() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_disp_sender");
            let listener = create_user(conn, "inbox_disp_listener");
            let other = create_user(conn, "inbox_disp_other");
            let dispatcher = dispatcher();
            let stream = dispatcher.register(listener.id).unwrap();
            let other_stream = dispatcher.register(other.id).unwrap();
            let unwatched = create_user(conn, "inbox_disp_unwatched");
            clear_events(conn);

            let message = text_message(conn, Some(&sender), &[&listener]);
            text_message(conn, Some(&sender), &[&unwatched]);
            dispatcher.poll(conn)?;

            assert_eq!(stream.state.drain(), vec![(InboxKind::Message, message.id)]);
            assert!(other_stream.state.drain().is_empty());
            Ok(())
        });
    }

    #[test]
    fn a_change_is_dispatched_once_however_many_polls_re_read_it() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_disp_once_sender");
            let listener = create_user(conn, "inbox_disp_once_listener");
            let dispatcher = dispatcher();
            let stream = dispatcher.register(listener.id).unwrap();
            clear_events(conn);
            let message = text_message(conn, Some(&sender), &[&listener]);

            dispatcher.poll(conn)?;
            assert_eq!(stream.state.drain(), vec![(InboxKind::Message, message.id)]);
            // The overlap window still contains the row; the de-duplication keeps it from going out again.
            dispatcher.poll(conn)?;
            dispatcher.poll(conn)?;
            assert!(stream.state.drain().is_empty());
            // After a poll that panicked, what was noted as dispatched may not have been: it is announced again.
            dispatcher.forget_dispatched();
            dispatcher.poll(conn)?;
            assert_eq!(stream.state.drain(), vec![(InboxKind::Message, message.id)]);

            // But a *new* change to the same entity is a new event.
            mark_messages_read(
                MarkMessagesReadRequest { message_ids: vec![message.id.to_proto_id()], unread: false },
                &listener,
                conn,
            )?;
            dispatcher.poll(conn)?;
            assert_eq!(stream.state.drain(), vec![(InboxKind::Message, message.id)]);
            Ok(())
        });
    }

    #[test]
    fn a_burst_of_changes_to_one_entity_is_one_pending_change() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_disp_burst_sender");
            let listener = create_user(conn, "inbox_disp_burst_listener");
            let dispatcher = dispatcher();
            let stream = dispatcher.register(listener.id).unwrap();
            let message = text_message(conn, Some(&sender), &[&listener]);
            for unread in [false, true, false, true] {
                mark_messages_read(
                    MarkMessagesReadRequest { message_ids: vec![message.id.to_proto_id()], unread },
                    &listener,
                    conn,
                )?;
            }

            dispatcher.poll(conn)?;

            assert_eq!(stream.state.drain(), vec![(InboxKind::Message, message.id)]);
            Ok(())
        });
    }

    #[test]
    fn several_streams_of_one_user_each_hear_of_it() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_disp_multi_sender");
            let listener = create_user(conn, "inbox_disp_multi_listener");
            let dispatcher = dispatcher();
            let first = dispatcher.register(listener.id).unwrap();
            let second = dispatcher.register(listener.id).unwrap();
            clear_events(conn);
            let message = text_message(conn, Some(&sender), &[&listener]);

            dispatcher.poll(conn)?;

            assert_eq!(first.state.drain(), vec![(InboxKind::Message, message.id)]);
            assert_eq!(second.state.drain(), vec![(InboxKind::Message, message.id)]);
            Ok(())
        });
    }

    #[test]
    fn dropping_a_registration_deregisters_the_stream() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_disp_drop");
            let dispatcher = dispatcher();
            assert_eq!(dispatcher.stream_count(), 0);
            let first = dispatcher.register(user.id).unwrap();
            let second = dispatcher.register(user.id).unwrap();
            assert_eq!(dispatcher.stream_count(), 2);
            drop(first);
            assert_eq!(dispatcher.stream_count(), 1);
            drop(second);
            assert_eq!(dispatcher.stream_count(), 0);
            Ok(())
        });
    }

    #[test]
    fn one_user_may_hold_only_so_many_streams() {
        let dispatcher = dispatcher();
        let held: Vec<_> = (0..MAX_STREAMS_PER_USER).map(|_| dispatcher.register(42).unwrap()).collect();
        assert!(dispatcher.register(42).is_none(), "one more than the limit is refused");
        assert!(dispatcher.register(43).is_some(), "another user is unaffected");
        drop(held);
        assert!(dispatcher.register(42).is_some(), "room again once they close");
    }

    #[test]
    fn with_no_streams_a_poll_reads_nothing_and_remembers_nothing() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let sender = create_user(conn, "inbox_disp_idle_sender");
            let listener = create_user(conn, "inbox_disp_idle_listener");
            let dispatcher = dispatcher();
            text_message(conn, Some(&sender), &[&listener]);

            dispatcher.poll(conn)?;
            assert_eq!(dispatcher.watermark(), None);

            // A stream that opens later is not handed history: it begins with a snapshot (or a replay), not the poller.
            let stream = dispatcher.register(listener.id).unwrap();
            dispatcher.poll(conn)?;
            assert!(dispatcher.watermark().is_some());
            // (Rows inside the overlap window are redelivered to a newly registered stream: harmless repeats.)
            drop(stream);
            Ok(())
        });
    }
}

mod pruning {
    use super::*;

    #[test]
    fn old_events_are_deleted_and_recent_ones_kept() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_prune");
            clear_events(conn);
            let now = models::database_now(conn).unwrap();
            for (entity, age) in [(1_i64, 3 * 24 * 3600), (2, 25 * 3600), (3, 23 * 3600), (4, 10)] {
                insert_into(inbox_events::table)
                    .values((
                        inbox_events::user_id.eq(user.id),
                        inbox_events::kind.eq("MESSAGE"),
                        inbox_events::entity_id.eq(entity),
                        inbox_events::created_at.eq(now - Duration::from_secs(age)),
                    ))
                    .execute(conn)
                    .unwrap();
            }

            let deleted = models::prune_inbox_events(crate::logic::inbox_dispatcher::RETENTION, 100, conn).unwrap();

            assert_eq!(deleted, 2);
            let left: Vec<i64> = events_of(conn, &user).into_iter().map(|(_, entity)| entity).collect();
            assert_eq!(left, vec![3, 4]);
            Ok(())
        });
    }

    #[test]
    fn pruning_stops_at_the_batch_size() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "inbox_prune_batch");
            clear_events(conn);
            let old = models::database_now(conn).unwrap() - Duration::from_secs(3 * 24 * 3600);
            for entity in 0..5_i64 {
                insert_into(inbox_events::table)
                    .values((
                        inbox_events::user_id.eq(user.id),
                        inbox_events::kind.eq("TAG"),
                        inbox_events::entity_id.eq(entity),
                        inbox_events::created_at.eq(old),
                    ))
                    .execute(conn)
                    .unwrap();
            }
            assert_eq!(models::prune_inbox_events(crate::logic::inbox_dispatcher::RETENTION, 3, conn).unwrap(), 3);
            assert_eq!(events_of(conn, &user).len(), 2);
            Ok(())
        });
    }
}
