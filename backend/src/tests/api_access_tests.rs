//! Who the gRPC API answers at all: each call as nobody, with a token that isn't one, and (for what only admins may do) as an ordinary user.

use tonic::{Code, Request};

use crate::tests::factories::*;
use crate::tests::server::{TestApi, access_token, configure, refusal, with_token};

/// What each call, with an empty message sent as `$token`, was refused with.
macro_rules! refusals {
    ($api:expr, $token:expr, [$($rpc:ident),* $(,)?]) => {{
        let token: Option<&str> = $token;
        vec![$((stringify!($rpc), {
            let request = match token {
                Some(token) => with_token(token, Default::default()),
                None => Request::new(Default::default()),
            };
            $api.client.$rpc(request).await.map(|_| ()).map_err(|status| (status.code(), status.message().to_string()))
        })),*]
    }};
}

/// Every call that needs an account.
macro_rules! signed_in_calls {
    ($api:expr, $token:expr) => {
        refusals!($api, $token, [
            configure_server, get_server_failures, get_contact_integrations_status, configure_custom_css, delete_link_preview_images,
            delete_unowned_media, reset_data, reset_password, get_current_user_refresh_tokens, delete_refresh_tokens,
            get_account_sessions, update_refresh_token, get_current_user, accept_policies, update_user, save_subdomain_settings,
            set_user_subdomain, start_contact_method_verification, verify_contact_method, delete_user, send_message,
            mark_messages_read, get_inbox, stream_inbox, register_push_subscription, unregister_push_subscription,
            register_apns_device, unregister_apns_device, register_fcm_device, unregister_fcm_device, get_push_subscription_status,
            create_follow, update_follow, delete_follow, delete_media, update_media, delete_media_sizes, star_media, unstar_media,
            save_media, unsave_media, get_starred_media, get_saved_media, create_group, update_group, delete_group,
            create_membership, update_membership, delete_membership, create_post, update_post, delete_post, set_post_tags, get_tags,
            update_tag, sync_post, delete_post_sync_destination, save_post, unsave_post, star_federated_post, unstar_federated_post,
            save_federated_post, unsave_federated_post, get_starred_posts, get_saved_posts, create_group_post, update_group_post,
            delete_group_post, create_event, update_event, delete_event, update_event_details, create_new_occasions,
            update_occasions, delete_removed_occasions, delete_occasion, get_sync_sources, create_sync_source, update_sync_source,
            delete_sync_source, get_sync_destinations, create_sync_destination, update_sync_destination, delete_sync_destination,
            sync_occasion, delete_occasion_sync_destination, get_ai_providers, create_ai_provider, update_ai_provider,
            delete_ai_provider, grant_ai_provider, revoke_ai_provider, generate_media, create_market_product, update_market_product,
            get_market_subscriptions, cancel_market_subscription, update_market_subscription, mark_fulfillment_notes_read,
            make_market_purchase, redeem_apple_transaction, sync_apple_price, set_up_app_store, create_apple_product,
            get_apple_product_statuses, federate_profile, defederate_profile
        ])
    };
}

/// Every call that an account only changes the answer of.
macro_rules! public_calls {
    ($api:expr, $token:expr) => {
        refusals!($api, $token, [
            get_server_configuration, get_custom_css, get_users, get_messages, get_media, get_media_stars, get_groups, get_members,
            star_post, unstar_post, get_federated_stars, get_group_posts, get_posts, get_events, get_market_products, upsert_rsvp,
            delete_rsvp, get_rsvps
        ])
    };
}

#[tokio::test(flavor = "multi_thread")]
async fn nobody_gets_past_the_calls_that_need_an_account() {
    let mut api = TestApi::new();
    for (rpc, result) in signed_in_calls!(api, None) {
        // (A message may come from nobody, if the server allows it, but not go to nobody.)
        let expected = if rpc == "send_message" { "to_user_ids_required" } else { "authentication_required" };
        assert_eq!(result.expect_err(rpc).1, expected, "{rpc}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_token_that_is_not_one_is_told_so_by_every_call() {
    let mut api = TestApi::new();
    let mut results = signed_in_calls!(api, Some("made-up"));
    results.extend(public_calls!(api, Some("made-up")));
    for (rpc, result) in results {
        assert_eq!(result, Err((Code::Unauthenticated, "invalid_auth_token".to_string())), "{rpc}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn running_the_server_takes_an_admin() {
    let mut api = TestApi::new();
    let token = {
        let conn = &mut api.conn();
        let user = create_user(conn, "api_ordinary");
        access_token(conn, &user)
    };
    let results = refusals!(api, Some(&token), [
        configure_server, get_server_failures, get_contact_integrations_status, configure_custom_css, delete_link_preview_images,
        delete_unowned_media, reset_data, get_account_sessions, create_market_product, update_market_product,
        sync_apple_price, set_up_app_store, create_apple_product, get_apple_product_statuses, set_user_subdomain,
    ]);
    for (rpc, result) in results {
        assert_eq!(result.expect_err(rpc).1, "permission_ADMIN_required", "{rpc}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn what_the_server_says_of_itself() {
    let mut api = TestApi::new();
    configure(&mut api.conn(), |_| {});
    let version = api.client.get_service_version(()).await.unwrap().into_inner();
    assert_eq!(version.version, crate::rpcs::get_service_version().unwrap().version);
    let configuration = api.client.get_server_configuration(()).await.unwrap().into_inner();
    assert_eq!(configuration.server_info.unwrap().name.as_deref(), Some("Test Town"));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_server_without_its_database_says_so() {
    let pool = diesel::r2d2::Pool::builder()
        .connection_timeout(std::time::Duration::from_millis(100))
        .build_unchecked(diesel::r2d2::ConnectionManager::new("postgres://127.0.0.1:1/nothing"));
    let mut api = TestApi::with(std::sync::Arc::new(pool));
    let refused = refusal(api.client.get_posts(crate::protos::GetPostsRequest::default()).await);
    assert_eq!(refused, (Code::DataLoss, "database_connection_failure".to_string()));
}

/// A number that names nothing (a newer client's, or a made-up one) used to be taken for a value all the same, which could end the
/// whole server.
#[tokio::test(flavor = "multi_thread")]
async fn a_listing_or_answer_this_server_does_not_know_harms_nothing() {
    use crate::marshaling::*;
    use crate::protos::*;

    for unknown in [-1, 123456] {
        assert_eq!(unknown.to_proto_visibility(), None);
        assert_eq!(unknown.to_proto_moderation(), None);
        assert_eq!(unknown.to_proto_permission(), None);
        assert_eq!(unknown.to_proto_post_context(), None);
        assert_eq!(unknown.to_proto_rsvp_status(), None);
        assert_eq!(unknown.to_proto_user_listing_type(), None);
        assert_eq!(unknown.to_proto_group_listing_type(), None);
        assert_eq!(unknown.to_proto_post_listing_type(), None);
        assert_eq!(unknown.to_proto_purchase_type(), None);
        assert_eq!(unknown.to_proto_purchase_period(), None);
        assert_eq!(unknown.to_proto_private_user_strategy(), None);
        assert_eq!(unknown.to_proto_authentication_feature(), None);
    }

    let mut api = TestApi::new();
    let token = {
        let conn = &mut api.conn();
        let user = create_user(conn, "api_unknown_enums");
        access_token(conn, &user)
    };
    // (Listed as if nothing in particular had been asked for.)
    let users = |listing_type| GetUsersRequest { listing_type, ..Default::default() };
    let expected = api.client.get_users(with_token(&token, users(0))).await.unwrap().into_inner();
    assert_eq!(api.client.get_users(with_token(&token, users(123456))).await.unwrap().into_inner().users.len(), expected.users.len());
    let groups = |listing_type| GetGroupsRequest { listing_type, ..Default::default() };
    let expected = api.client.get_groups(with_token(&token, groups(0))).await.unwrap().into_inner();
    assert_eq!(api.client.get_groups(with_token(&token, groups(123456))).await.unwrap().into_inner(), expected);
}
