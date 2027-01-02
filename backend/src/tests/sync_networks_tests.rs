//! Connecting an account on each network, and posting to it, against one server that plays all of them.

use diesel::*;
use serde_json::json;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::{MediaAttachment, SyncApis, SyncMessage};
use crate::marshaling::*;
use crate::models;
use crate::protos::sync_destination::Configuration;
use crate::protos::*;
use crate::rpcs::{
    create_sync_destination_at, delete_occasion_sync_destination, delete_post_sync_destination, sync_occasion_at, sync_post_at,
    update_sync_destination_at,
};
use crate::schema::{posts, sync_destinations};
use crate::tests::factories::*;
use crate::tests::server::{configure, refusal};

/// What every network answers, once asked the right way.
fn answer(request: &str) -> serde_json::Value {
    let line = request.lines().next().unwrap();
    let to = |part: &str| line.contains(part);
    match () {
        _ if to("grant_type=fb_exchange_token") => json!({"access_token": "fb-long"}),
        _ if to("/me/accounts") => json!({"data": [{"id": "page-1", "name": "My Page", "access_token": "page-token"}]}),
        _ if to("instagram_business_account") => json!({"instagram_business_account": {"id": "ig-1", "username": "on_insta"}}),
        _ if to("verify_credentials") => json!({"username": "on_mastodon"}),
        _ if to("createSession") => json!({"did": "did:plc:me", "accessJwt": "jwt"}),
        _ if to("/2/oauth2/token") => json!({"access_token": "x-token", "refresh_token": "x-refresh", "expires_in": 7200}),
        _ if to("/2/users/me") => json!({"data": {"id": "x-1", "username": "on_x"}}),
        _ if to("grant_type=th_exchange_token") => json!({"access_token": "threads-long"}),
        _ if to("/oauth/access_token") => json!({"access_token": "threads-short", "user_id": "th-1"}),
        _ if to("fields=username") => json!({"username": "on_threads"}),
        _ if to("fields=permalink") => json!({"permalink": "https://network.test/p/1"}),
        _ if to("createRecord") => json!({"uri": "at://did:plc:me/app.bsky.feed.post/rkey1"}),
        _ if to("/2/tweets") => json!({"data": {"id": "tweet-1"}}),
        _ => json!({"id": "new-1", "url": "https://network.test/@me/1"}),
    }
}

/// One network: an account of it to connect, who may, what is kept of it, and where a post ends up.
struct Network {
    name: &'static str,
    account: fn(secret: Option<String>) -> Configuration,
    events: Permission,
    posts: Permission,
    kept: serde_json::Value,
    url: &'static str,
}

fn networks() -> Vec<Network> {
    vec![
        Network {
            name: "facebook",
            account: |secret| Configuration::FacebookPage(FacebookPage { page_id: "page-1".to_string(), short_lived_user_access_token: secret, ..Default::default() }),
            events: Permission::SyncEventsToFacebook,
            posts: Permission::SyncPostsToFacebook,
            kept: json!({"facebook_page": {"page_id": "page-1", "page_name": "My Page", "access_token": "page-token"}}),
            url: "https://www.facebook.com/new-1",
        },
        Network {
            name: "instagram",
            account: |secret| Configuration::InstagramAccount(InstagramAccount { page_id: "page-1".to_string(), short_lived_user_access_token: secret, ..Default::default() }),
            events: Permission::SyncEventsToInstagram,
            posts: Permission::SyncPostsToInstagram,
            kept: json!({"instagram_account": {"instagram_business_account_id": "ig-1", "username": "on_insta", "page_id": "page-1", "access_token": "page-token"}}),
            url: "https://network.test/p/1",
        },
        Network {
            name: "mastodon",
            account: |secret| Configuration::MastodonAccount(MastodonAccount { instance_host: "mastodon.test".to_string(), access_token: secret, ..Default::default() }),
            events: Permission::SyncEventsToMastodon,
            posts: Permission::SyncPostsToMastodon,
            kept: json!({"mastodon_account": {"instance_host": "mastodon.test", "username": "on_mastodon", "access_token": "secret"}}),
            url: "https://network.test/@me/1",
        },
        Network {
            name: "bluesky",
            account: |secret| Configuration::BlueskyAccount(BlueskyAccount { handle: "me.test".to_string(), app_password: secret, ..Default::default() }),
            events: Permission::SyncEventsToBluesky,
            posts: Permission::SyncPostsToBluesky,
            kept: json!({"bluesky_account": {"handle": "me.test", "did": "did:plc:me", "app_password": "secret"}}),
            url: "https://bsky.app/profile/did:plc:me/post/rkey1",
        },
        Network {
            name: "x",
            account: |secret| Configuration::XTwitterAccount(XTwitterAccount { authorization_code: secret, code_verifier: Some("verifier".to_string()), ..Default::default() }),
            events: Permission::SyncEventsToXTwitter,
            posts: Permission::SyncPostsToXTwitter,
            kept: json!({"x_twitter_account": {"x_user_id": "x-1", "username": "on_x", "access_token": "x-token", "refresh_token": "x-refresh"}}),
            url: "https://x.com/on_x/status/tweet-1",
        },
        Network {
            name: "threads",
            account: |secret| Configuration::ThreadsAccount(ThreadsAccount { authorization_code: secret, ..Default::default() }),
            events: Permission::SyncEventsToThreads,
            posts: Permission::SyncPostsToThreads,
            kept: json!({"threads_account": {"threads_user_id": "th-1", "username": "on_threads", "access_token": "threads-long"}}),
            url: "https://network.test/p/1",
        },
    ]
}

fn configure_town(conn: &mut PgPooledConnection) {
    configure(conn, |c| {
        c.external_cdn_config = Some(serde_json::to_value(ExternalCdnConfig { frontend_host: "town.test".to_string(), backend_host: "127.0.0.1:1".to_string(), ..Default::default() }).unwrap());
        c.federation_info = serde_json::to_value(FederationInfo {
            facebook_auth_config: Some(FacebookAuthConfig { app_id: "app".to_string(), app_secret: "app-secret".to_string() }),
            x_twitter_auth_config: Some(XTwitterAuthConfig { client_id: "client".to_string(), client_secret: "client-secret".to_string() }),
            ..Default::default()
        })
        .unwrap();
    });
}

fn kept(conn: &mut PgPooledConnection, destination: &SyncDestination) -> serde_json::Value {
    let mut kept: serde_json::Value =
        sync_destinations::table.find(destination.id.to_db_id().unwrap()).select(sync_destinations::configuration).first(conn).unwrap();
    if let Some(x) = kept.get_mut("x_twitter_account").and_then(|x| x.as_object_mut()) {
        let expires = x.remove("expires_at").unwrap().as_i64().unwrap() - chrono::Utc::now().timestamp();
        assert!((7000..=7200).contains(&expires), "{expires}");
    }
    kept
}

/// The user's row with that account already connected.
fn connected(conn: &mut PgPooledConnection, user: &models::User, network: &Network) -> models::SyncDestination {
    let mut configuration = network.kept.clone();
    if let Some(x) = configuration.get_mut("x_twitter_account") {
        x["expires_at"] = json!(chrono::Utc::now().timestamp() + 7200);
    }
    insert_into(sync_destinations::table).values(&models::NewSyncDestination { user_id: user.id, configuration }).get_result(conn).unwrap()
}

fn nobody_answers() -> SyncApis {
    sync_apis("http://127.0.0.1:1")
}

#[test]
fn an_account_is_connected_on_each_network_and_its_secret_stays_here() {
    let mut conn = test_conn();
    let (url, _) = serve_capturing(|request, _| ("HTTP/1.1 200 OK", answer(request)));
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        for network in networks() {
            let name = network.name;
            let user = create_user(conn, &format!("net_connect_{name}"));
            let request = |secret: Option<&str>| SyncDestination { configuration: Some((network.account)(secret.map(str::to_string))), ..Default::default() };
            let needs = format!("permission_{}_required", network.events.as_str_name());
            assert_eq!(refusal(create_sync_destination_at(&nobody_answers(), request(Some("secret")), &user, conn)).1, needs);

            let user = grant_permissions(conn, &user, vec![network.posts]);
            for incomplete in [None, Some(" ")] {
                let (code, error) = refusal(create_sync_destination_at(&nobody_answers(), request(incomplete), &user, conn));
                assert!(code == Code::InvalidArgument && error.ends_with("_required"), "{name}: {error}");
            }
            let made = create_sync_destination_at(&sync_apis(&url), request(Some("secret")), &user, conn)?;
            assert_eq!(kept(conn, &made), network.kept);
            let shown = format!("{:?}", made.configuration);
            assert!(!shown.contains("secret") && !shown.contains("-token") && !shown.contains("-long"), "{shown}");
        }
        Ok(())
    });
}

#[test]
fn an_account_is_connected_again_with_a_new_secret() {
    let mut conn = test_conn();
    let (url, _) = serve_capturing(|request, _| ("HTTP/1.1 200 OK", answer(request)));
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        for network in networks() {
            let name = network.name;
            let user = create_user(conn, &format!("net_again_{name}"));
            let row = connected(conn, &user, &network);
            let mut stale = row.configuration.clone();
            let secret = if name == "bluesky" { "app_password" } else { "access_token" };
            for account in stale.as_object_mut().unwrap().values_mut() {
                account[secret] = json!("worn out");
            }
            update(sync_destinations::table.find(row.id)).set(sync_destinations::configuration.eq(&stale)).execute(conn).unwrap();

            let request = |secret: Option<&str>| SyncDestination { id: row.id.to_proto_id(), configuration: Some((network.account)(secret.map(str::to_string))), ..Default::default() };
            let needs = format!("permission_{}_required", network.events.as_str_name());
            assert_eq!(refusal(update_sync_destination_at(&nobody_answers(), request(Some("secret")), &user, conn)).1, needs);
            let user = grant_permissions(conn, &user, vec![network.events]);
            let made = update_sync_destination_at(&nobody_answers(), request(None), &user, conn)?;
            assert!(kept(conn, &made).to_string().contains("worn out"), "{name}: no new secret, nothing changes");
            let (code, _) = refusal(update_sync_destination_at(&nobody_answers(), request(Some("secret")), &user, conn));
            assert_eq!(code, Code::FailedPrecondition, "{name}");
            let made = update_sync_destination_at(&sync_apis(&url), request(Some("secret")), &user, conn)?;
            assert_eq!(kept(conn, &made), network.kept);
            assert!(made.updated_at.is_some());
        }
        Ok(())
    });
}

#[test]
fn a_page_cannot_be_reconnected_as_another_kind_of_account() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let all = networks();
        let user = create_user(conn, "net_swapper");
        let user = grant_permissions(conn, &user, vec![Permission::Admin]);
        let mastodon = connected(conn, &user, &all[2]);
        for facebook in &all[..2] {
            let request = SyncDestination { id: mastodon.id.to_proto_id(), configuration: Some((facebook.account)(Some("secret".to_string()))), ..Default::default() };
            assert_eq!(refusal(update_sync_destination_at(&nobody_answers(), request, &user, conn)).1, "sync_destination_not_configured");
        }
        Ok(())
    });
}

#[test]
fn a_post_goes_to_each_network() {
    let mut conn = test_conn();
    let (url, requests) = serve_capturing(|request, _| ("HTTP/1.1 200 OK", answer(request)));
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        for network in networks() {
            let name = network.name;
            let user = create_user(conn, &format!("net_post_{name}"));
            let row = connected(conn, &user, &network);
            let post = create_post(conn, Some(&user), PostOpts { title: Some("Hello".to_string()), content: Some("World".to_string()), ..Default::default() });
            let request = || SyncPostRequest { post_id: post.id.to_proto_id(), sync_destination_id: row.id.to_proto_id() };
            let needs = format!("permission_{}_required", network.posts.as_str_name());
            assert_eq!(refusal(sync_post_at(&nobody_answers(), request(), &user, conn)).1, needs);
            let user = grant_permissions(conn, &user, vec![network.posts]);
            if name == "instagram" {
                assert_eq!(refusal(sync_post_at(&nobody_answers(), request(), &user, conn)).1, "instagram_requires_media");
                let picture = create_media(conn, Some(&user), "test/net/picture");
                update(posts::table.find(post.id)).set(posts::media.eq(vec![Some(picture.id)])).execute(conn).unwrap();
            }
            requests.lock().unwrap().clear();
            let posted = sync_post_at(&sync_apis(&url), request(), &user, conn)?;
            assert_eq!(posted.sync_destinations.len(), 1, "{name}");
            assert_eq!(posted.sync_destinations[0].destination_url.as_deref(), Some(network.url));
            let sent = requests.lock().unwrap().join("\n");
            assert!(sent.contains("World") && sent.contains("town.test"), "{name}: {sent}");

            let gone = DeletePostSyncDestinationRequest { post_id: post.id.to_proto_id(), sync_destination_id: row.id.to_proto_id() };
            delete_post_sync_destination(gone, &user, conn)?;
        }
        Ok(())
    });
}

#[test]
fn an_event_goes_to_each_network_with_its_place_and_time() {
    let mut conn = test_conn();
    let (url, requests) = serve_capturing(|request, _| ("HTTP/1.1 200 OK", answer(request)));
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        for network in networks() {
            let name = network.name;
            let user = create_user(conn, &format!("net_event_{name}"));
            let row = connected(conn, &user, &network);
            let (event, event_post) = create_event(conn, &user, EventOpts { title: Some("Fest".to_string()), default_occasion: None, ..Default::default() });
            let (occasion, _) = create_occasion(conn, &event, Some(&user), OccasionOpts {
                title: Some("Night Two".to_string()),
                location: Some(serde_json::to_value(Location { uniformly_formatted_address: "1 Main St".to_string(), ..Default::default() }).unwrap()),
                timezone: Some("America/New_York".to_string()),
                ..Default::default()
            });
            if name == "instagram" {
                let picture = create_media(conn, Some(&user), "test/net/poster");
                update(posts::table.find(event_post.id)).set(posts::media.eq(vec![Some(picture.id)])).execute(conn).unwrap();
            }
            let request = || SyncOccasionRequest { occasion_id: occasion.post_id.to_proto_id(), sync_destination_id: row.id.to_proto_id() };
            let needs = format!("permission_{}_required", network.events.as_str_name());
            assert_eq!(refusal(sync_occasion_at(&nobody_answers(), request(), &user, conn)).1, needs);
            let user = grant_permissions(conn, &user, vec![network.events]);
            requests.lock().unwrap().clear();
            let posted = sync_occasion_at(&sync_apis(&url), request(), &user, conn)?;
            assert_eq!(posted.sync_destinations.len(), 1, "{name}");
            assert_eq!(posted.sync_destinations[0].destination_url.as_deref(), Some(network.url));
            let sent = requests.lock().unwrap().join("\n").replace(['+'], " ").replace("%20", " ");
            assert!(sent.contains("Night Two") && sent.contains("1 Main St") && sent.contains("Fest"), "{name}: {sent}");

            let gone = DeleteOccasionSyncDestinationRequest { occasion_id: occasion.post_id.to_proto_id(), sync_destination_id: row.id.to_proto_id() };
            delete_occasion_sync_destination(gone, &user, conn)?;
        }
        Ok(())
    });
}

#[test]
fn what_cannot_be_read_back_from_an_account_is_not_configured() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        let user = create_user(conn, "net_blank");
        let user = grant_permissions(conn, &user, vec![Permission::Admin]);
        let post = create_post(conn, Some(&user), PostOpts::default());
        let (_, event_post) = create_event(conn, &user, EventOpts::default());
        let row: models::SyncDestination =
            insert_into(sync_destinations::table).values(&models::NewSyncDestination { user_id: user.id, configuration: json!({}) }).get_result(conn).unwrap();
        let id = row.id.to_proto_id();
        let request = SyncPostRequest { post_id: post.id.to_proto_id(), sync_destination_id: id.clone() };
        assert_eq!(refusal(sync_post_at(&nobody_answers(), request, &user, conn)).1, "sync_destination_not_configured");
        let occasion_id: i64 = crate::schema::occasions::table
            .filter(crate::schema::occasions::event_id.eq(event_post.id))
            .select(crate::schema::occasions::post_id)
            .first(conn)
            .unwrap();
        let request = SyncOccasionRequest { occasion_id: occasion_id.to_proto_id(), sync_destination_id: id };
        assert_eq!(refusal(sync_occasion_at(&nobody_answers(), request, &user, conn)).1, "sync_destination_not_configured");
        let text = SyncMessage { text: "x".to_string(), link: None, media: vec![] };
        assert_eq!(refusal(sync_apis("http://127.0.0.1:1").post(&row, &text, conn)).1, "sync_destination_not_configured");
        Ok(())
    });
}

/// Whatever step a network refuses, or answers without the field it is asked for, the post fails with that network's own error.
#[test]
fn a_network_that_refuses_or_answers_nonsense_is_named_in_the_error() {
    let mut conn = test_conn();
    let pictures = vec![MediaAttachment { url: "http://127.0.0.1:1/media/1".to_string(), content_type: "image/png".to_string() }];
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        let user = create_user(conn, "net_refused");
        for network in networks() {
            let (name, prefix) = (network.name, network.name.replace("x", "x_twitter"));
            let row = connected(conn, &user, &network);
            let text = SyncMessage { text: "x".to_string(), link: None, media: if name == "instagram" { pictures.clone() } else { vec![] } };
            // How many requests a post takes, when all goes well.
            let (url, requests) = serve_capturing(|request, _| ("HTTP/1.1 200 OK", answer(request)));
            sync_apis(&url).post(&row, &text, conn)?;
            let steps = requests.lock().unwrap().len();
            for bad_step in 0..steps {
                for (status, nonsense) in [("HTTP/1.1 400 Bad Request", json!({"error": {"message": "no"}})), ("HTTP/1.1 200 OK", json!({}))] {
                    let (url, _) = serve_capturing(move |request, previous| {
                        if previous.len() == bad_step { (status, nonsense.clone()) } else { ("HTTP/1.1 200 OK", answer(request)) }
                    });
                    let (_, error) = refusal(sync_apis(&url).post(&row, &text, conn));
                    assert!(error.starts_with(&prefix) || (name == "instagram" && error.starts_with("facebook")), "{name} step {bad_step}: {error}");
                }
            }
            assert!(refusal(nobody_answers().post(&row, &text, conn)).1.contains("failed"), "{name}");
            // These three are sent the picture itself, which can't be read here.
            if ["mastodon", "bluesky", "x"].contains(&name) {
                let with_picture = SyncMessage { media: pictures.clone(), ..text };
                assert_eq!(refusal(sync_apis(&url).post(&row, &with_picture, conn)).1, format!("{prefix}_media_upload_failed"));
            }
        }
        Ok(())
    });
}

#[test]
fn connecting_fails_with_the_networks_own_error_at_any_step() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        let user = create_user(conn, "net_unconnected");
        let user = grant_permissions(conn, &user, vec![Permission::Admin]);
        for network in networks() {
            let request = || SyncDestination { configuration: Some((network.account)(Some("secret".to_string()))), ..Default::default() };
            let (url, requests) = serve_capturing(|request, _| ("HTTP/1.1 200 OK", answer(request)));
            create_sync_destination_at(&sync_apis(&url), request(), &user, conn)?;
            let steps = requests.lock().unwrap().len();
            for bad_step in 0..steps {
                for (status, nonsense) in [("HTTP/1.1 400 Bad Request", json!({"error": {"message": "no"}})), ("HTTP/1.1 200 OK", json!({}))] {
                    let (url, _) = serve_capturing(move |request, previous| {
                        if previous.len() == bad_step { (status, nonsense.clone()) } else { ("HTTP/1.1 200 OK", answer(request)) }
                    });
                    let (code, error) = refusal(create_sync_destination_at(&sync_apis(&url), request(), &user, conn));
                    assert!(matches!(code, Code::FailedPrecondition | Code::Internal), "{} step {bad_step}: {error}", network.name);
                }
            }
        }
        let kept: i64 = sync_destinations::table.filter(sync_destinations::user_id.eq(user.id)).count().get_result(conn).unwrap();
        assert_eq!(kept as usize, networks().len(), "only the ones that worked");
        Ok(())
    });
}

#[test]
fn what_someone_may_not_read_is_not_copied_to_their_account() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        let author = create_user(conn, "net_keeps_it");
        let nosy = create_user(conn, "net_nosy");
        let nosy = grant_permissions(conn, &nosy, vec![Permission::SyncPostsToMastodon, Permission::SyncEventsToMastodon]);
        let row = connected(conn, &nosy, &networks()[2]);
        let to = || row.id.to_proto_id();
        let post = create_post(conn, Some(&author), PostOpts { content: Some("Secret".to_string()), ..Default::default() });
        let (_, event_post) = create_event(conn, &author, EventOpts::default());
        let occasion_id: i64 = crate::schema::occasions::table
            .filter(crate::schema::occasions::event_id.eq(event_post.id))
            .select(crate::schema::occasions::post_id)
            .first(conn)
            .unwrap();
        update(posts::table.filter(posts::id.eq_any([post.id, event_post.id, occasion_id])))
            .set(posts::visibility.eq(Visibility::Private.to_string_visibility()))
            .execute(conn)
            .unwrap();

        let (url, requests) = serve_capturing(|request, _| ("HTTP/1.1 200 OK", answer(request)));
        let request = SyncPostRequest { post_id: post.id.to_proto_id(), sync_destination_id: to() };
        assert_eq!(refusal(sync_post_at(&sync_apis(&url), request, &nosy, conn)), (Code::NotFound, "post_not_found".to_string()));
        let request = SyncOccasionRequest { occasion_id: occasion_id.to_proto_id(), sync_destination_id: to() };
        assert_eq!(refusal(sync_occasion_at(&sync_apis(&url), request, &nosy, conn)), (Code::NotFound, "event_not_found".to_string()));
        assert!(requests.lock().unwrap().is_empty(), "nothing was sent");
        Ok(())
    });
}

/// The networks that are sent a picture's bytes, and what they answer when it can't be had or isn't taken.
#[test]
fn a_picture_that_is_not_taken_is_named_in_the_error() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        configure_town(conn);
        let user = create_user(conn, "net_pictures");
        for network in networks().into_iter().filter(|n| ["mastodon", "bluesky", "x"].contains(&n.name)) {
            let prefix = network.name.replace("x", "x_twitter");
            let row = connected(conn, &user, &network);
            let uploaded = |line: &str| ["/media ", "/media/upload", "uploadBlob"].iter().any(|part| line.contains(part));
            let reply = |request: &str| {
                let line = request.lines().next().unwrap();
                if line.contains("uploadBlob") { json!({"blob": {"$type": "blob"}}) } else if line.contains("/2/media") { json!({"data": {"id": "m-1"}}) } else { answer(request) }
            };
            let with_picture = |url: &str| SyncMessage {
                text: "x".to_string(),
                link: None,
                media: vec![MediaAttachment { url: format!("{url}/picture.png"), content_type: "image/png".to_string() }],
            };
            let (url, requests) = serve_capturing(move |request, _| ("HTTP/1.1 200 OK", reply(request)));
            sync_apis(&url).post(&row, &with_picture(&url), conn)?;
            let sent = requests.lock().unwrap().clone();
            assert!(sent.iter().any(|r| r.contains("/picture.png")), "{prefix}");
            assert!(sent.iter().any(|r| uploaded(r.lines().next().unwrap())), "{prefix}: {:?}", sent.iter().map(|r| r.lines().next().unwrap().to_string()).collect::<Vec<_>>());

            for refused in ["picture", "upload"] {
                for (status, body) in [("HTTP/1.1 500 Internal Server Error", json!({})), ("HTTP/1.1 200 OK", json!({"other": 1}))] {
                    if refused == "picture" && status.contains("200") {
                        continue;
                    }
                    let (url, _) = serve_capturing(move |request, _| {
                        let line = request.lines().next().unwrap();
                        let this = if refused == "picture" { line.contains("/picture.png") } else { uploaded(line) };
                        if this { (status, body.clone()) } else { ("HTTP/1.1 200 OK", reply(request)) }
                    });
                    let (_, error) = refusal(sync_apis(&url).post(&row, &with_picture(&url), conn));
                    assert_eq!(error, format!("{prefix}_media_upload_failed"), "{refused} {status}");
                }
            }
        }
        Ok(())
    });
}
