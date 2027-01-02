//! What is said when the database can't do its part: every query has an error of its own, which names neither a table nor anything stored,
//! and is never taken for "there is no such thing" or "there is nothing".

use std::time::{Duration, SystemTime};

use diesel::*;
use serde_json::json;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs;
use crate::tests::factories::*;
use crate::tests::server::configure;

/// How a [`refused!`] database fails.
enum Trouble {
    /// Nothing can be read from or written to this table: for this transaction another one of its name, with no columns, is in the way.
    Without(&'static str),
    /// Everything can be read, nothing written.
    ReadOnly,
}

/// What `ask` answers while there is `trouble`. Nothing of either stays.
fn in_trouble<T>(
    conn: &mut PgPooledConnection,
    trouble: &Trouble,
    ask: impl FnOnce(&mut PgPooledConnection) -> Result<T, Status>,
) -> Result<(), (Code, String)> {
    let mut answer = None;
    let undone = conn.transaction::<(), result::Error, _>(|conn| {
        match trouble {
            Trouble::Without(table) => {
                sql_query("CREATE SCHEMA in_the_way").execute(conn)?;
                sql_query(format!("CREATE TABLE in_the_way.{table} ()")).execute(conn)?;
                sql_query("SET LOCAL search_path TO in_the_way, public").execute(conn)?;
            }
            Trouble::ReadOnly => {
                sql_query("SET TRANSACTION READ ONLY").execute(conn)?;
            }
        }
        answer = Some(ask(conn).map(|_| ()).map_err(|status| (status.code(), status.message().to_string())));
        Err(result::Error::RollbackTransaction)
    });
    assert_eq!(undone, Err(result::Error::RollbackTransaction));
    answer.unwrap()
}

/// Each call fails as `Internal` with just this message. All that don't are listed together.
macro_rules! refused {
    ($conn:expr, $trouble:expr, |$c:ident| { $($ask:expr => $message:literal,)* }) => {{
        let trouble = $trouble;
        let mut wrong: Vec<String> = vec![];
        $(
            let answer = in_trouble($conn, &trouble, |$c| $ask);
            if answer != Err((Code::Internal, $message.to_string())) {
                wrong.push(format!("{}: {answer:?}", stringify!($ask)));
            }
        )*
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }};
}

use Trouble::{ReadOnly, Without};

/// An admin, who may do anything.
fn admin(conn: &mut PgPooledConnection, name: &str) -> models::User {
    configure(conn, |_| {});
    let user = create_user(conn, name);
    grant_permissions(conn, &user, vec![Permission::Admin])
}

const HOUR: Duration = Duration::from_secs(3600);

#[test]
fn the_markets_tables() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        refused!(conn, Without("market_products"), |c| {
            models::get_market_products(true, c) => "failed_to_load_products",
            models::get_market_products_by_ids(&[1], c) => "failed_to_load_products",
        });
        let product = models::NewMarketSubscription {
            buyer_id: 1,
            product_id: 1,
            product_type: String::new(),
            period: String::new(),
            amount: 1,
            currency: 1,
            details: json!({}),
            renews_at: None,
            stripe_customer_id: None,
            stripe_payment_method_id: None,
        };
        refused!(conn, Without("market_subscriptions"), |c| {
            models::get_market_subscriptions_for_buyer(1, c) => "failed_to_load_subscriptions",
            models::get_market_subscriptions_for_buyers(&[1], c) => "failed_to_load_subscriptions",
            models::get_market_subscriptions_by_product_type("x", c) => "failed_to_load_subscriptions",
            models::get_all_market_subscriptions(c) => "failed_to_load_subscriptions",
            models::get_due_market_subscriptions("x", c) => "failed_to_load_subscriptions",
            models::get_terminable_market_subscriptions("x", c) => "failed_to_load_subscriptions",
            models::get_resumable_market_subscription(1, 1, c) => "failed_to_load_subscriptions",
            models::cancel_market_subscription_row(1, c) => "failed_to_cancel_subscription",
            models::resume_market_subscription_row(1, c) => "failed_to_resume_subscription",
            models::cancel_market_subscription_and_release_slot(1, 1, c) => "transaction_failed",
            models::insert_market_subscription(&product, c) => "failed_to_create_subscription",
            models::get_market_subscription_by_apple_original_transaction_id("x", c) => "db_error",
        });
        let purchase = models::NewMarketPurchase {
            buyer_id: 1,
            product_id: 1,
            subscription_id: None,
            product_type: String::new(),
            details: json!({}),
            stripe_checkout_session_id: None,
            stripe_payment_intent_id: None,
        };
        refused!(conn, Without("market_purchases"), |c| {
            models::get_market_purchases_for_subscription(1, c) => "failed_to_load_purchases",
            models::get_market_purchases_for_subscriptions(&[1], c) => "failed_to_load_purchases",
            models::insert_market_purchase(&purchase, c) => "failed_to_create_purchase",
            models::latest_apple_purchase_time(1, c) => "db_error",
            models::get_market_purchase_by_apple_transaction_id("x", c) => "db_error",
        });
        let payment = models::NewMarketPayment {
            purchase_id: 1,
            amount: 1,
            currency: 1,
            stripe_payment_intent_id: None,
            stripe_refund_id: None,
            method: None,
        };
        refused!(conn, Without("market_payments"), |c| {
            models::get_market_payments_for_purchases(&[1], c) => "failed_to_load_payments",
            models::insert_market_payment(&payment, c) => "failed_to_create_payment",
        });
        refused!(conn, Without("apple_purchase_intents"), |c| {
            models::insert_apple_intent(1, 1, "x", None, c) => "failed_to_start_purchase",
            models::count_open_apple_intents(1, 1, c) => "failed_to_start_purchase",
            models::open_apple_subdomain_buyer_usernames(1, c) => "db_error",
            models::get_apple_intent("x", c) => "db_error",
        });
        refused!(conn, ReadOnly, |c| {
            models::insert_apple_intent(1, 1, "x", None, c) => "failed_to_start_purchase",
        });
        // Nothing asked for is nothing to ask the database.
        let nothing = in_trouble(conn, &Without("market_subscriptions"), |c| {
            assert!(models::get_market_products_by_ids(&[], c)?.is_empty());
            assert!(models::get_market_subscriptions_for_buyers(&[], c)?.is_empty());
            models::get_market_purchases_for_subscriptions(&[], c)
        });
        assert_eq!(nothing, Ok(()));
        Ok(())
    });
}

#[test]
fn the_devices_and_inbox_tables() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let apple = models::NewApnsDevice {
            user_id: 1,
            device_token: "x".to_string(),
            bundle_id: "x".to_string(),
            sandbox: false,
            refresh_token_id: None,
        };
        let kept = models::ApnsDevice {
            id: 1,
            user_id: 1,
            device_token: "x".to_string(),
            bundle_id: "x".to_string(),
            sandbox: false,
            created_at: SystemTime::now(),
            refresh_token_id: None,
        };
        refused!(conn, Without("apns_devices"), |c| {
            models::upsert_apns_device(&apple, c) => "error_registering_apns_device",
            models::delete_apns_device(1, "x", c) => "error_unregistering_apns_device",
            models::get_apns_devices_for_users(&[1], c) => "error_loading_apns_devices",
            models::delete_apns_device_if_unchanged(&kept, c) => "error_pruning_apns_device",
            models::trim_apns_devices(1, "x", 1, c) => "error_trimming_apns_devices",
        });
        let google = models::NewFcmDevice {
            user_id: 1,
            registration_token: "x".to_string(),
            package_name: "x".to_string(),
            refresh_token_id: None,
        };
        let kept = models::FcmDevice {
            id: 1,
            user_id: 1,
            registration_token: "x".to_string(),
            package_name: "x".to_string(),
            created_at: SystemTime::now(),
            refresh_token_id: None,
        };
        refused!(conn, Without("fcm_devices"), |c| {
            models::upsert_fcm_device(&google, c) => "error_registering_fcm_device",
            models::delete_fcm_device(1, "x", c) => "error_unregistering_fcm_device",
            models::get_fcm_devices_for_users(&[1], c) => "error_loading_fcm_devices",
            models::delete_fcm_device_if_unchanged(&kept, c) => "error_pruning_fcm_device",
            models::trim_fcm_devices(1, "x", 1, c) => "error_trimming_fcm_devices",
        });
        let browser = models::NewPushSubscription {
            user_id: 1,
            endpoint: "x".to_string(),
            p256dh_key: "x".to_string(),
            auth_key: "x".to_string(),
            refresh_token_id: None,
        };
        refused!(conn, Without("push_subscriptions"), |c| {
            models::upsert_push_subscription(&browser, c) => "error_registering_push_subscription",
            models::delete_push_subscription(1, "x", c) => "error_unregistering_push_subscription",
            models::get_push_subscriptions_for_users(&[1], c) => "error_loading_push_subscriptions",
            models::push_subscription_exists(1, "x", c) => "error_checking_push_subscription_status",
            models::delete_push_subscription_by_id(1, c) => "error_pruning_push_subscription",
        });
        refused!(conn, Without("users"), |c| {
            models::lock_session_for_device_registration(1, Some(1), c) => "error_registering_device",
            models::get_admin_user_ids(c) => "error_loading_admin_users",
            models::get_user_by_subdomain_label("x", c) => "failed_to_load_user",
            models::get_user_by_subdomain_frontend_host("x", c) => "failed_to_load_user",
            models::get_holder_of_subdomain_frontend_host("x", c) => "failed_to_load_user",
            models::get_sync_sources_for_user(1, c) => "failed_to_load_sync_sources",
            models::get_sync_sources_for_users(&[1], c) => "failed_to_load_sync_sources",
            models::get_sync_destinations_for_user(1, c) => "failed_to_load_sync_destinations",
            models::get_ai_providers_for_users(&[1], c) => "failed_to_load_ai_providers",
            models::get_ai_provider_grants_for_providers(&[1], c) => "failed_to_load_ai_provider_grants",
            models::get_ai_provider_grants_for_grantees(&[1], c) => "failed_to_load_ai_provider_grants",
            models::get_occasions(1, &None, c) => "failed_to_load_occasions",
            models::get_rsvps(1, &None, c) => "failed_to_load_rsvps",
        });
        refused!(conn, Without("subdomain_frontend_hosts"), |c| {
            models::get_subdomain_frontend_hosts(&[1], c) => "failed_to_load_users",
        });
        refused!(conn, Without("user_subdomains"), |c| {
            models::get_subdomain_summaries(&[1], c) => "failed_to_load_users",
            models::get_subdomain_custom_css(1, c) => "failed_to_load_user",
        });
        refused!(conn, Without("inbox_events"), |c| {
            models::inbox_events_since(&[1], SystemTime::now(), c) => "internal_error",
        });
        refused!(conn, Without("fulfillment_admin_reads"), |c| {
            models::get_fulfillment_admin_reads(1, &[1], c) => "internal_error",
            models::mark_fulfillment_admin_read(1, 1, c) => "failed_to_update_subscription",
        });
        refused!(conn, Without("messaging_groups"), |c| {
            models::find_or_create_messaging_group(vec![1, 2], c) => "error_creating_messaging_group",
        });
        let grant = models::NewAIProviderGrant { ai_provider_id: 1, grantee_id: 1, model_names: vec![], tokens_remaining: 1, overage: 0 };
        refused!(conn, ReadOnly, |c| {
            models::upsert_ai_provider_grant(&grant, c) => "failed_to_grant_ai_provider",
            models::delete_ai_provider_grant(1, 1, c) => "failed_to_revoke_ai_provider",
            models::delete_ai_provider_grants(1, c) => "failed_to_delete_ai_provider_grants",
        });
        refused!(conn, Without("pending_contact_verifications"), |c| {
            models::find_pending_contact_verification("x", c) => "data_error",
            models::delete_expired_pending_contact_verifications(HOUR, c) => "data_error",
        });
        Ok(())
    });
}

#[test]
fn listings() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let admin = admin(conn, "dbf_lister");
        let group = create_group(conn, "dbf listed group", GroupOpts::default());
        let me = &Some(&admin);
        let listed = |listing: PostListingType| GetPostsRequest { listing_type: listing as i32, ..Default::default() };
        let searched = || GetPostsRequest { listing_type: PostListingType::TextSearch as i32, search_text: Some("word".to_string()), ..Default::default() };
        let media_searched = || GetMediaRequest { search_text: Some("word".to_string()), ..Default::default() };
        refused!(conn, Without("posts"), |c| {
            rpcs::get_posts(listed(PostListingType::RecentlyPopularPosts), me, c) => "error_loading_posts",
            rpcs::get_posts(listed(PostListingType::MyGroupsPosts), me, c) => "error_loading_posts",
            rpcs::get_posts(listed(PostListingType::FollowingPosts), me, c) => "error_loading_posts",
            rpcs::get_posts(GetPostsRequest { group_id: Some(group.id.to_proto_id()), ..listed(PostListingType::GroupPosts) }, me, c) => "error_loading_posts",
            rpcs::get_posts(GetPostsRequest { author_user_id: Some(nobody_id()), ..Default::default() }, me, c) => "error_loading_posts",
            rpcs::get_posts(GetPostsRequest { post_id: Some(nobody_id()), ..Default::default() }, me, c) => "error_loading_posts",
            rpcs::get_posts(searched(), me, c) => "error_loading_posts",
            rpcs::posts::visible_post_ids(me, &[1], c) => "error_loading_posts",
            rpcs::posts::get_visible_posts(me, &[1], c) => "error_loading_posts",
        });
        refused!(conn, Without("post_tags"), |c| {
            rpcs::get_tags(GetTagsRequest::default(), &admin, c) => "internal_error",
        });
        refused!(conn, Without("media"), |c| {
            rpcs::get_media(GetMediaRequest::default(), me, c) => "error_loading_media",
            rpcs::get_media(media_searched(), me, c) => "error_loading_media",
            rpcs::media::visible_media_ids(me, &[1], c) => "error_loading_media",
        });
        let to = |listing: MessageListingType| GetMessagesRequest { listing_type: listing as i32, ..Default::default() };
        refused!(conn, Without("messages"), |c| {
            rpcs::get_messages(to(MessageListingType::PersonalMessages), me, c) => "error_loading_messages",
            rpcs::get_messages(GetMessagesRequest { from_email: Some("a@b.test".to_string()), ..Default::default() }, me, c) => "error_loading_messages",
            rpcs::get_messages(GetMessagesRequest { message_id: Some(nobody_id()), ..Default::default() }, me, c) => "error_loading_messages",
            rpcs::mark_messages_read(MarkMessagesReadRequest { message_ids: vec![nobody_id()], ..Default::default() }, &admin, c) => "error_loading_messages",
        });
        refused!(conn, Without("user_refresh_tokens"), |c| {
            rpcs::get_account_sessions(GetAccountSessionsRequest::default(), &admin, None, c) => "data_error",
            rpcs::get_current_user_refresh_tokens((), &admin, None, c) => "data_error",
            rpcs::delete_refresh_tokens(DeleteRefreshTokensRequest { others: true, ..Default::default() }, &admin, Some(1), c) => "data_error",
            rpcs::update_refresh_token(UpdateRefreshTokenRequest { device_name: "x".to_string(), ..Default::default() }, &admin, Some(1), c) => "data_error",
            rpcs::access_token(AccessTokenRequest { refresh_token: "x".to_string(), ..Default::default() }, c) => "internal_error",
        });
        refused!(conn, Without("server_failures"), |c| {
            rpcs::get_server_failures(GetServerFailuresRequest::default(), &admin, c) => "data_error",
        });
        Ok(())
    });
}

/// An event of `host`'s with its one date.
fn event_of(conn: &mut PgPooledConnection, host: &models::User) -> (models::Event, models::Occasion) {
    let (event, _) = create_event(conn, host, EventOpts { visibility: Visibility::GlobalPublic, info: json!({ "allows_rsvps": true }), ..Default::default() });
    let date = models::get_occasions(event.post_id, &None, conn).unwrap().remove(0).0;
    (event, date)
}

#[test]
fn posts_groups_and_follows() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let admin = admin(conn, "dbf_writer");
        let friend = create_user(conn, "dbf_friend");
        let stranger = create_user(conn, "dbf_stranger");
        create_follow(conn, &admin, &friend);
        create_follow(conn, &friend, &admin);
        let group = create_group(conn, "dbf group", GroupOpts::default());
        let other_group = create_group(conn, "dbf other group", GroupOpts::default());
        create_membership(conn, &admin, &group, Moderation::Approved, Moderation::Approved, vec![]);
        let row = create_post(conn, Some(&admin), PostOpts { title: Some("Hi".to_string()), ..Default::default() });
        create_group_post(conn, &row, &group, &admin, Moderation::Unmoderated);
        let account = create_sync_destination_row(conn, &admin, "dbf_page");
        let post = Post { id: row.id.to_proto_id(), title: Some("Ho".to_string()), visibility: Visibility::GlobalPublic as i32, ..Default::default() };
        let in_group = |group: &models::Group| GroupPost { group_id: group.id.to_proto_id(), post_id: row.id.to_proto_id(), ..Default::default() };
        let as_member = |group: &models::Group, user: &models::User| Membership {
            group_id: group.id.to_proto_id(),
            user_id: user.id.to_proto_id(),
            ..Default::default()
        };
        let named = |group: &models::Group| Group { id: group.id.to_proto_id(), name: "Renamed".to_string(), visibility: Visibility::GlobalPublic as i32, default_membership_moderation: Moderation::Unmoderated as i32, default_post_moderation: Moderation::Unmoderated as i32, default_event_moderation: Moderation::Unmoderated as i32, ..Default::default() };
        let following = |user: &models::User| Follow { user_id: admin.id.to_proto_id(), target_user_id: user.id.to_proto_id(), ..Default::default() };
        let synced = DeletePostSyncDestinationRequest { post_id: post.id.clone(), sync_destination_id: account.id.to_proto_id() };
        let tagged = Tag { post_id: post.id.clone(), moderation: Moderation::Approved as i32, ..Default::default() };
        refused!(conn, ReadOnly, |c| {
            rpcs::create_post(Post { id: String::new(), ..post.clone() }, &admin, c) => "internal_error",
            rpcs::update_post(post.clone(), &admin, c) => "data_error",
            rpcs::delete_post(post.clone(), &admin, c) => "data_error",
            rpcs::create_group_post(in_group(&other_group), &admin, c) => "data_error",
            rpcs::update_group_post(GroupPost { group_moderation: Moderation::Approved as i32, ..in_group(&group) }, &admin, c) => "error_updating_group_post",
            rpcs::delete_group_post(in_group(&group), &admin, c) => "data_error",
            rpcs::delete_post_sync_destination(synced.clone(), &admin, c) => "failed_to_delete_post_sync_destination",
            rpcs::set_post_tags(SetPostTagsRequest { post_id: post.id.clone(), ..Default::default() }, &admin, c) => "internal_error",
            rpcs::update_tag(tagged.clone(), &admin, c) => "internal_error",
            rpcs::create_group(Group { id: String::new(), name: "New".to_string(), ..named(&group) }, &admin, c) => "internal_error",
            rpcs::update_group(named(&group), &admin, c) => "data_error",
            rpcs::delete_group(named(&group), &admin, c) => "data_error",
            rpcs::create_membership(as_member(&other_group, &admin), &admin, c) => "data_error",
            rpcs::create_membership(as_member(&group, &friend), &admin, c) => "data_error",
            rpcs::update_membership(as_member(&group, &admin), &admin, c) => "error_updating_membership",
            rpcs::delete_membership(as_member(&group, &admin), &admin, c) => "data_error",
            rpcs::create_follow(following(&stranger), &admin, c) => "data_error",
            rpcs::update_follow(Follow { target_user_moderation: Moderation::Approved as i32, user_id: friend.id.to_proto_id(), target_user_id: admin.id.to_proto_id(), ..Default::default() }, &admin, c) => "error_updating_follow",
            rpcs::delete_follow(following(&friend), &admin, c) => "data_error",
        });
        refused!(conn, Without("memberships"), |c| {
            rpcs::create_membership(as_member(&group, &friend), &admin, c) => "data_error",
            rpcs::update_membership(as_member(&group, &admin), &admin, c) => "data_error",
        });
        Ok(())
    });
}

#[test]
fn events_and_their_answers() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = admin(conn, "dbf_host");
        let (event, date) = event_of(conn, &host);
        let account = create_sync_destination_row(conn, &host, "dbf_event_page");
        let now = || Some(SystemTime::now().to_proto());
        let later = || Some((SystemTime::now() + HOUR).to_proto());
        let occasion = || Occasion { starts_at: now(), ends_at: later(), ..Default::default() };
        let known = || Occasion {
            post: Some(Post { id: date.post_id.to_proto_id(), ..Default::default() }),
            event_id: event.post_id.to_proto_id(),
            ..occasion()
        };
        let named = |occasions: Vec<Occasion>| Event {
            post: Some(Post { id: event.post_id.to_proto_id(), visibility: Visibility::GlobalPublic as i32, ..Default::default() }),
            occasions,
            ..Default::default()
        };
        let mine = || Rsvp {
            occasion_id: date.post_id.to_proto_id(),
            number_of_guests: 1,
            attendee: Some(rsvp::Attendee::UserAttendee(UserAttendee { user_id: host.id.to_proto_id(), ..Default::default() })),
            ..Default::default()
        };
        let me = &Some(&host);
        let synced = DeleteOccasionSyncDestinationRequest { occasion_id: date.post_id.to_proto_id(), sync_destination_id: account.id.to_proto_id() };
        create_occasion(conn, &event, Some(&host), OccasionOpts::default());
        refused!(conn, ReadOnly, |c| {
            rpcs::create_event(Event { post: Some(Post { title: Some("New".to_string()), ..Default::default() }), ..named(vec![occasion()]) }, &host, c) => "internal_error",
            rpcs::update_event_details(named(vec![]), &host, c) => "failed_to_update_event",
            rpcs::create_new_occasions(named(vec![occasion()]), &host, c) => "failed_to_create_occasion_post",
            rpcs::update_occasions(named(vec![known()]), &host, c) => "failed_to_update_occasion",
            rpcs::delete_removed_occasions(named(vec![]), &host, c) => "failed_to_delete_occasions",
            rpcs::delete_event(named(vec![]), &host, c) => "error_during_delete",
            rpcs::delete_occasion_sync_destination(synced.clone(), &host, c) => "failed_to_delete_occasion_sync_destination",
        });
        let searched = || GetEventsRequest { listing_type: EventListingType::EventTextSearch as i32, search_text: Some("word".to_string()), ..Default::default() };
        refused!(conn, Without("occasions"), |c| {
            rpcs::get_events(searched(), me, c) => "error_loading_events",
        });
        refused!(conn, Without("rsvps"), |c| {
            rpcs::get_rsvps(GetRsvpsRequest { occasion_id: date.post_id.to_proto_id(), ..Default::default() }, me, c) => "failed_to_load_rsvps",
            rpcs::upsert_rsvp(mine(), me, c) => "failed_to_create_rsvp",
        });
        rpcs::upsert_rsvp(mine(), me, conn)?;
        refused!(conn, ReadOnly, |c| {
            rpcs::delete_rsvp(mine(), me, c) => "failed_to_delete_rsvp",
        });
        Ok(())
    });
}

#[test]
fn accounts_the_server_and_what_is_connected() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let admin = admin(conn, "dbfowner");
        let source = create_sync_source_row(conn, &admin, "https://calendar.example/feed.ics");
        let account = create_sync_destination_row(conn, &admin, "dbf_owner_page");
        let ics = || sync_source::Configuration::IcsSubscriptionUrl("https://calendar.example/other.ics".to_string());
        let feed = |id: String| SyncSource { id, configuration: Some(ics()), sync_interval_seconds: 3600, ..Default::default() };
        let disconnected = || DeleteSyncDestinationRequest {
            destination: Some(SyncDestination { id: account.id.to_proto_id(), ..Default::default() }),
            ..Default::default()
        };
        let configuration = rpcs::get_server_configuration((), &Some(&admin), conn)?;
        let css = CustomCssConfiguration::default();
        let elsewhere = || FederatedAccount { host: "elsewhere.test".to_string(), user_id: "x".to_string(), ..Default::default() };
        refused!(conn, ReadOnly, |c| {
            rpcs::create_sync_source(feed(String::new()), &admin, c) => "failed_to_create_sync_source",
            rpcs::update_sync_source(feed(source.id.to_proto_id()), &admin, c) => "failed_to_update_sync_source",
            rpcs::delete_sync_source(DeleteSyncSourceRequest { source: Some(feed(source.id.to_proto_id())), ..Default::default() }, &admin, c) => "failed_to_detach_synced_events",
            rpcs::delete_sync_source(DeleteSyncSourceRequest { delete_synced_events: true, source: Some(feed(source.id.to_proto_id())) }, &admin, c) => "failed_to_delete_synced_events",
            rpcs::delete_sync_destination(disconnected(), &admin, c) => "failed_to_delete_sync_destination",
            rpcs::configure_server(configuration.clone(), &admin, c) => "error_updating",
            rpcs::configure_custom_css(css.clone(), &admin, c) => "error_updating",
            rpcs::delete_link_preview_images((), &admin, c) => "error_updating",
            rpcs::reset_data((), &admin, c) => "error_updating",
            rpcs::federate_profile(elsewhere(), &admin, c) => "data_error",
            rpcs::update_user(User { id: admin.id.to_proto_id(), username: "dbf_owner2".to_string(), visibility: Visibility::GlobalPublic as i32, default_follow_moderation: Moderation::Unmoderated as i32, ..Default::default() }, &admin, c) => "data_error",
        });
        refused!(conn, Without("post_sync_destinations"), |c| {
            rpcs::delete_sync_destination(disconnected(), &admin, c) => "failed_to_delete_sync_destination",
        });
        rpcs::federate_profile(elsewhere(), &admin, conn)?;
        refused!(conn, ReadOnly, |c| {
            rpcs::defederate_profile(elsewhere(), &admin, c) => "data_error",
        });
        refused!(conn, Without("sign_in_codes"), |c| {
            rpcs::redeem_sign_in_code(RedeemSignInCodeRequest { code: "x".repeat(43), code_verifier: "y".repeat(43), ..Default::default() }, c) => "internal_error",
            crate::logic::sign_in_codes::issue(admin.id, "x", None, c).map(|_| ()) => "internal_error",
        });
        let fixed = ClusterResource::Ffmpeg as i32;
        refused!(conn, Without("server_configurations"), |c| {
            rpcs::lock_cluster_resources(LockClusterResourcesRequest { resources: vec![fixed], ..Default::default() }, "secret", c) => "data_error",
            rpcs::free_cluster_resources(FreeClusterResourcesRequest { resources: vec![fixed], ..Default::default() }, &None, "secret", c) => "data_error",
        });
        let granted = SetUserSubdomainRequest { user_id: admin.id.to_proto_id(), enabled: true, ..Default::default() };
        refused!(conn, ReadOnly, |c| {
            rpcs::set_user_subdomain(granted.clone(), &admin, c) => "failed_to_lock_user",
        });
        rpcs::set_user_subdomain(granted, &admin, conn)?;
        let settings = SaveSubdomainSettingsRequest { subdomain_settings: Some(SubdomainSettings::default()), ..Default::default() };
        refused!(conn, ReadOnly, |c| {
            rpcs::save_subdomain_settings(settings.clone(), &admin, c) => "failed_to_lock_user",
        });
        Ok(())
    });
}

#[test]
fn media_and_the_account_that_owns_it() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let owner = create_user(conn, "dbf_media_owner");
        let row = create_media(conn, Some(&owner), "image/png");
        let bucket = test_bucket().bucket;
        let file = || Media { id: row.id.to_proto_id(), visibility: Visibility::GlobalPublic as i32, ..Default::default() };
        let me = || User { id: owner.id.to_proto_id(), ..Default::default() };
        let now = |call: std::pin::Pin<Box<dyn Future<Output = Result<(), Status>> + '_>>| {
            tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(call)
        };
        refused!(conn, Without("media"), |c| {
            now(Box::pin(rpcs::delete_media(file(), &owner, c, bucket))) => "media_not_found",
            now(Box::pin(async { rpcs::delete_media_sizes(file(), &owner, c, bucket).await.map(|_| ()) })) => "media_not_found",
            now(Box::pin(async { rpcs::update_media(file(), &owner, c, bucket).await.map(|_| ()) })) => "media_not_found",
            now(Box::pin(rpcs::delete_user(me(), &owner, c, bucket))) => "data_error",
        });
        refused!(conn, ReadOnly, |c| {
            now(Box::pin(rpcs::delete_media(file(), &owner, c, bucket))) => "data_error",
            now(Box::pin(async { rpcs::update_media(file(), &owner, c, bucket).await.map(|_| ()) })) => "data_error",
            now(Box::pin(rpcs::delete_user(me(), &owner, c, bucket))) => "data_error",
        });
        refused!(conn, Without("events"), |c| {
            now(Box::pin(rpcs::delete_user(me(), &owner, c, bucket))) => "data_error",
        });
        refused!(conn, Without("market_purchases"), |c| {
            now(Box::pin(rpcs::delete_user(me(), &owner, c, bucket))) => "data_error",
        });
        assert!(models::get_media(row.id, conn).is_ok());
        Ok(())
    });
}

#[test]
fn what_is_sold_and_who_paid() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let admin = admin(conn, "dbf_seller");
        let product = MarketProduct {
            r#type: PurchaseType::MediaStorage as i32,
            period: PurchasePeriod::Monthly as i32,
            amount: 500,
            currency: 840,
            details: Some(market_product::Details::MediaStorageSubscriptionDetails(MediaStorageSubscriptionDetails {
                allocation_bytes: 1 << 30,
                ..Default::default()
            })),
            ..Default::default()
        };
        let sold = rpcs::create_market_product(product.clone(), &admin, conn)?;
        let subscription = models::insert_market_subscription(
            &models::NewMarketSubscription {
                buyer_id: admin.id,
                product_id: sold.id.to_db_id().unwrap(),
                product_type: "PURCHASE_TYPE_MEDIA_STORAGE".to_string(),
                period: "PURCHASE_PERIOD_MONTHLY".to_string(),
                amount: 500,
                currency: 840,
                details: json!({}),
                renews_at: Some(SystemTime::now() + HOUR),
                stripe_customer_id: None,
                stripe_payment_method_id: None,
            },
            conn,
        )?;
        let id = subscription.id.to_proto_id();
        let noted = MarketSubscription {
            id: id.clone(),
            details: Some(market_subscription::Details::MediaStorageSubscriptionDetails(MediaStorageSubscriptionDetails {
                fulfillment_notes: vec![FulfillmentNote {
                    user_id: admin.id.to_proto_id(),
                    note: "Hi".to_string(),
                    fulfillment_status: FulfillmentStatus::Fulfilled as i32,
                    ..Default::default()
                }],
                ..Default::default()
            })),
            ..Default::default()
        };
        refused!(conn, ReadOnly, |c| {
            rpcs::create_market_product(product.clone(), &admin, c) => "failed_to_create_product",
            rpcs::update_market_product(sold.clone(), &admin, c) => "failed_to_update_product",
            rpcs::mark_fulfillment_notes_read(MarkFulfillmentNotesReadRequest { market_subscription_id: id.clone(), ..Default::default() }, &admin, c) => "failed_to_update_subscription",
            rpcs::cancel_market_subscription(noted.clone(), &admin, c) => "transaction_failed",
            rpcs::update_market_subscription(noted.clone(), &admin, c) => "failed_to_update_subscription",
        });
        // Details that were never an object are left as they are.
        update(crate::schema::market_subscriptions::table.find(subscription.id))
            .set(crate::schema::market_subscriptions::details.eq(json!([])))
            .execute(conn)
            .unwrap();
        refused!(conn, ReadOnly, |c| {
            rpcs::mark_fulfillment_notes_read(MarkFulfillmentNotesReadRequest { market_subscription_id: id.clone(), ..Default::default() }, &admin, c) => "invalid_stored_details",
        });
        Ok(())
    });
}

#[test]
fn what_the_calls_are_made_of() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let user = admin(conn, "dbf_logic");
        let friend = create_user(conn, "dbf_logic_friend");
        let post = create_post(conn, Some(&user), PostOpts::default());
        let now = || Some(SystemTime::now().to_proto());
        let info = ServerInfo {
            privacy_policy: Some("Be kind".to_string()),
            privacy_policy_updated_at: now(),
            media_policy: Some("Be brief".to_string()),
            media_policy_updated_at: now(),
            ..Default::default()
        };
        let storage = json!({ "allocation_bytes": 1024 });
        let connect = AppStoreConnectConfig {
            connect_issuer_id: "x".to_string(),
            connect_key_id: "x".to_string(),
            connect_private_key: String::new(),
            ..Default::default()
        };
        refused!(conn, ReadOnly, |c| {
            logic::set_post_tags(&post, &user, &[friend.id], c) => "internal_error",
            logic::policies::accept_policies(&info, user.id, info.privacy_policy_updated_at.as_ref(), None, c) => "data_error",
            logic::fulfill_purchase(PurchaseType::MediaStorage, user.id, &storage, c) => "failed_to_apply_entitlement",
            logic::terminate_entitlement(PurchaseType::MediaStorage, user.id, &storage, c) => "failed_to_revoke_entitlement",
        });
        refused!(conn, Without("app_store_connect_credentials"), |c| {
            logic::app_store_connect::save_connect_config(&connect, c) => "failed_to_save_app_store_connect",
        });
        refused!(conn, Without("post_tags"), |c| {
            logic::inbox_tags(&user, c) => "internal_error",
            logic::inbox_tag(post.id, &user, c) => "internal_error",
            logic::pending_tags_may_have_overflowed(&user, 200, c) => "internal_error",
        });
        refused!(conn, Without("users"), |c| {
            logic::validate_tagged_users(&[friend.id.to_proto_id()], user.id, c) => "internal_error",
            logic::revoke_sms_consent_by_phone_number("+15550100", c) => "db_error",
        });
        Ok(())
    });
}
