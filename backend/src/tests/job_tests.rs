//! Specs for the background jobs and maintenance tools (`jobs`): what each leaves in the database.

use std::time::{Duration, SystemTime};

use diesel::*;
use serde_json::json;
use tonic::Status;

use crate::jobs;
use crate::jobs::set_permission::Change;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::*;
use crate::tests::factories::*;
use crate::tests::server::{access_token, configure};

const HOUR: Duration = Duration::from_secs(60 * 60);

#[test]
fn what_has_expired_is_deleted_and_nothing_else() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let now = SystemTime::now();
        let (old, recent) = (now - 24 * 3 * HOUR, now);
        let (lapsed, active) = (create_user(conn, "job_lapsed"), create_user(conn, "job_active"));
        access_token(conn, &lapsed);
        access_token(conn, &active);
        update(user_refresh_tokens::table.filter(user_refresh_tokens::user_id.eq(lapsed.id)))
            .set(user_refresh_tokens::expires_at.eq(now - HOUR))
            .execute(conn)
            .unwrap();
        let again = access_token(conn, &active);
        update(user_access_tokens::table.filter(user_access_tokens::token.eq(&again)))
            .set(user_access_tokens::expires_at.eq(now - HOUR))
            .execute(conn)
            .unwrap();
        for (contact, at) in [("old", old), ("recent", recent)] {
            insert_into(contact_verification_sends::table)
                .values((contact_verification_sends::contact_value.eq(contact), contact_verification_sends::sent_at.eq(at)))
                .execute(conn)
                .unwrap();
            insert_into(pending_contact_verifications::table)
                .values((
                    pending_contact_verifications::contact_value.eq(contact),
                    pending_contact_verifications::code_hash.eq("hash"),
                    pending_contact_verifications::sent_at.eq(at),
                ))
                .execute(conn)
                .unwrap();
            insert_into(auth_attempts::table)
                .values((
                    auth_attempts::kind.eq("password"),
                    auth_attempts::subject_key.eq(contact),
                    auth_attempts::succeeded.eq(false),
                    auth_attempts::attempted_at.eq(at),
                ))
                .execute(conn)
                .unwrap();
            insert_into(sign_in_codes::table)
                .values((
                    sign_in_codes::user_id.eq(active.id),
                    sign_in_codes::code_hash.eq(contact),
                    sign_in_codes::challenge.eq("challenge"),
                    sign_in_codes::expires_at.eq(at + HOUR),
                ))
                .execute(conn)
                .unwrap();
        }

        jobs::delete_expired_tokens::run(conn);

        let sessions = |conn: &mut PgConnection, user: &models::User| {
            user_refresh_tokens::table.filter(user_refresh_tokens::user_id.eq(user.id)).count().get_result::<i64>(conn).unwrap()
        };
        assert_eq!((sessions(conn, &lapsed), sessions(conn, &active)), (0, 2));
        let tokens: Vec<String> = user_access_tokens::table.select(user_access_tokens::token).load(conn).unwrap();
        assert!(tokens.len() == 1 && !tokens.contains(&again), "one session's token has expired, the session hasn't");
        let only_recent = vec!["recent".to_string()];
        assert_eq!(contact_verification_sends::table.select(contact_verification_sends::contact_value).load::<String>(conn).unwrap(), only_recent);
        assert_eq!(pending_contact_verifications::table.select(pending_contact_verifications::contact_value).load::<String>(conn).unwrap(), only_recent);
        assert_eq!(auth_attempts::table.select(auth_attempts::subject_key).load::<String>(conn).unwrap(), only_recent);
        assert_eq!(sign_in_codes::table.select(sign_in_codes::code_hash).load::<String>(conn).unwrap(), only_recent);
        Ok(())
    });
}

#[test]
fn ci_users_are_deleted_unless_it_is_a_dry_run() {
    let (bucket, mut conn) = (test_bucket(), test_conn());
    conn.test_transaction::<_, Status, _>(|conn| {
        let hash = bcrypt::hash(crate::logic::ci_cleanup::CI_PASSWORD, 4).unwrap();
        let (leftover, person) = (create_user(conn, "ci_author_job00001"), create_user(conn, "job_person"));
        update(users::table.find(leftover.id))
            .set((users::password_salted_hash.eq(hash), users::created_at.eq(SystemTime::now() - 2 * HOUR)))
            .execute(conn)
            .unwrap();
        create_post(conn, Some(&leftover), PostOpts::default());
        let exists = |conn: &mut PgConnection, user: &models::User| {
            users::table.find(user.id).count().get_result::<i64>(conn).unwrap() == 1
        };
        assert_eq!(bucket.block_on(jobs::ci_cleanup::run(HOUR, true, conn)), 0);
        assert!(exists(conn, &leftover), "a dry run only says what it would do");
        assert_eq!(bucket.block_on(jobs::ci_cleanup::run(3 * HOUR, false, conn)), 0);
        assert!(exists(conn, &leftover), "too young");
        assert_eq!(bucket.block_on(jobs::ci_cleanup::run(HOUR, false, conn)), 0);
        assert!(!exists(conn, &leftover) && exists(conn, &person));
        Ok(())
    });
}

fn external_cdn(conn: &mut PgConnection) -> Vec<(bool, Option<serde_json::Value>)> {
    server_configurations::table
        .order(server_configurations::id.desc())
        .select((server_configurations::active, server_configurations::external_cdn_config))
        .limit(2)
        .load(conn)
        .unwrap()
}

#[test]
fn grpc_through_the_cdn_is_turned_off_in_the_configuration_in_use() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        configure(conn, |_| {});
        jobs::disable_cdn_grpc::run(conn);
        assert_eq!(external_cdn(conn)[0], (true, None), "without a CDN there is nothing to do");

        let cdn = |cdn_grpc| {
            serde_json::to_value(ExternalCdnConfig { frontend_host: "town.test".to_string(), backend_host: "be.town.test".to_string(), cdn_grpc, ..Default::default() })
                .ok()
        };
        configure(conn, |c| c.external_cdn_config = cdn(true));
        jobs::disable_cdn_grpc::run(conn);
        let expected = vec![(true, cdn(false)), (false, None)];
        assert_eq!(external_cdn(conn), expected, "and the configurations before it are left as they were");
        jobs::disable_cdn_grpc::run(conn);
        assert_eq!(external_cdn(conn), expected);
        Ok(())
    });
}

#[test]
fn stuck_cluster_locks_can_be_freed_by_hand() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let stored = |conn: &mut PgConnection| -> Option<ClusterResources> {
            let value: Option<serde_json::Value> = server_configurations::table
                .filter(server_configurations::active.eq(true))
                .select(server_configurations::cluster_resources)
                .first(conn)
                .unwrap();
            value.map(|v| serde_json::from_value(v).unwrap())
        };
        configure(conn, |_| {});
        jobs::free_all_cluster_resources::run(conn);
        assert_eq!(stored(conn), None);

        let limits = vec![ClusterResourceLimit { resource: vec![ClusterResource::Browser as i32], limit: vec![3] }];
        let free = ClusterResources {
            namespace_id: "one".to_string(),
            conductor_host: "town.test".to_string(),
            cluster_shared_secret: "secret".to_string(),
            conductor_state: Some(ClusterConductorState { locks: vec![], limits }),
            ..Default::default()
        };
        let mut held = free.clone();
        held.conductor_state.as_mut().unwrap().locks = vec![ClusterResourceLock {
            lock_holder_namespace_id: "two".to_string(),
            resources: vec![ClusterResource::Browser as i32],
            acquired_at: None,
        }];
        configure(conn, |c| c.cluster_resources = serde_json::to_value(&held).ok());
        for _ in 0..2 {
            jobs::free_all_cluster_resources::run(conn);
            assert_eq!(stored(conn), Some(free.clone()));
        }
        Ok(())
    });
}

#[test]
fn a_permission_is_given_and_taken_away() {
    let args = |args: &[&str]| args.iter().map(|a| a.to_string()).collect::<Vec<_>>();
    for (wrong, why) in [
        (args(&["jon", "admin"]), "Invalid number of arguments."),
        (args(&["jon", "king", "on"]), "Invalid permission: king."),
        (args(&["jon", "admin", "maybe"]), "Invalid status: maybe."),
    ] {
        assert_eq!(Change::parse(&wrong), Err(why.to_string()));
    }
    assert!(jobs::set_permission::help().contains("\n * admin"));

    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "job_permitted");
        grant_permissions(conn, &user, vec![Permission::ViewPosts]);
        let mut set = |permission: &str, status: &str| {
            assert!(jobs::set_permission::run(&Change::parse(&args(&["job_permitted", permission, status])).unwrap(), conn));
            models::get_user(user.id, conn).unwrap().permissions.to_proto_permissions()
        };
        let both = vec![Permission::ViewPosts, Permission::Admin];
        assert_eq!(set("ADMIN", "on"), both);
        assert_eq!(set("admin", "true"), both, "only once");
        assert_eq!(set("view_posts", "off"), vec![Permission::Admin]);
        assert_eq!(set("view_posts", "false"), vec![Permission::Admin]);
        let nobody = Change::parse(&args(&["job_nobody", "admin", "on"])).unwrap();
        assert!(!jobs::set_permission::run(&nobody, conn));
        Ok(())
    });
}

#[test]
fn only_sources_whose_time_has_come_are_synced() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "job_syncer");
        let feed = serve_feed(
            "<rss version=\"2.0\"><channel><title>T</title><link>https://a.test</link><description>d</description>\
             <item><guid>1</guid><title>News</title><link>https://a.test/1</link><description>x</description></item></channel></rss>",
        );
        let now = SystemTime::now();
        let mut source = |address: &str, last: Option<SystemTime>| {
            let source = create_feed_sync_source_row(conn, &user, address);
            update(sync_sources::table.find(source.id)).set(sync_sources::last_synced_at.eq(last)).execute(conn).unwrap();
            source.id
        };
        // (Each syncs every hour.)
        let broken = source("http://127.0.0.1:1/feed", None);
        let (new, due, done) = (source(&feed, None), source(&feed, Some(now - 2 * HOUR)), source(&feed, Some(now - HOUR / 2)));
        jobs::sync_sources::run(conn);
        let posts = |conn: &mut PgConnection, id: i64| posts::table.filter(posts::sync_source_id.eq(id)).count().get_result::<i64>(conn).unwrap();
        assert_eq!([broken, new, due, done].map(|id| posts(conn, id)), [0, 1, 1, 0], "one that fails doesn't hold up the rest");
        let synced: Option<SystemTime> = sync_sources::table.find(new).select(sync_sources::last_synced_at).first(conn).unwrap();
        assert!(synced.unwrap() >= now - HOUR / 60);
        Ok(())
    });
}

#[test]
fn counts_that_have_drifted_are_put_right() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, fan) = (create_user(conn, "job_counted"), create_user(conn, "job_fan"));
        create_follow(conn, &fan, &user);
        create_post(conn, Some(&user), PostOpts::default());
        update(users::table.find(user.id)).set((users::follower_count.eq(99), users::post_count.eq(-4))).execute(conn).unwrap();
        jobs::update_user_counts::run(conn);
        let counts: (i32, i32) = users::table.find(user.id).select((users::follower_count, users::post_count)).first(conn).unwrap();
        assert_eq!(counts, (1, 1));
        Ok(())
    });
}

/// An event synced from `uid`, with one occasion for each of `anchors` (hours from the epoch).
fn synced_event(
    conn: &mut crate::db_connection::PgPooledConnection,
    user: &models::User,
    source: &models::SyncSource,
    info: serde_json::Value,
    anchors: &[u64],
    media: Vec<Option<i64>>,
) -> (i64, Vec<i64>) {
    let (event, post) = create_event(conn, user, EventOpts { info, default_occasion: None, ..Default::default() });
    update(posts::table.find(post.id))
        .set((posts::sync_source_id.eq(source.id), posts::media.eq(media)))
        .execute(conn)
        .unwrap();
    let occasions = anchors
        .iter()
        .map(|hours| {
            let (_, post) = create_occasion(conn, &event, Some(user), OccasionOpts::default());
            update(posts::table.find(post.id))
                .set(posts::sync_source_recurrence_anchor.eq(SystemTime::UNIX_EPOCH + *hours as u32 * HOUR))
                .execute(conn)
                .unwrap();
            post.id
        })
        .collect();
    (post.id, occasions)
}

#[test]
fn events_synced_twice_become_one_with_everything_people_added() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, guest) = (create_user(conn, "job_calendar"), create_user(conn, "job_guest"));
        let source = create_sync_source_row(conn, &user, "http://127.0.0.1:1/a.ics");
        let [one, two, three] = [1, 2, 3].map(|n| create_media(conn, Some(&user), &format!("job/{n}")).id);
        let uid = |key: &str| json!({ key: "uid-1" });
        let (keeper, kept) = synced_event(conn, &user, &source, uid("event_sync_source_uid"), &[1], vec![Some(one), Some(two)]);
        let (duplicate, again) = synced_event(conn, &user, &source, uid("sync_source_uid"), &[1, 2], vec![Some(two), Some(three)]);
        let (other, _) = synced_event(conn, &user, &source, json!({"sync_source_uid": "uid-2"}), &[1], vec![]);

        // What people did with the second copy; the group had been shown the first as well.
        let load = |conn: &mut PgConnection, id: i64| models::Occasion::from(occasions::table.find(id).select(models::OCCASION_COLUMNS).first(conn).unwrap());
        let occasion = load(conn, again[0]);
        create_rsvp(conn, &occasion, RsvpOpts { user_id: Some(guest.id), ..Default::default() });
        let reply = create_post(conn, Some(&guest), PostOpts { context: PostContext::Reply, ..Default::default() });
        update(posts::table.find(reply.id)).set(posts::parent_post_id.eq(duplicate)).execute(conn).unwrap();
        let (shown, unshown) = (create_group(conn, "job_shown", GroupOpts::default()), create_group(conn, "job_unshown", GroupOpts::default()));
        let post = |conn: &mut PgConnection, id: i64| posts::table.find(id).select(models::POST_COLUMNS).first::<models::Post>(conn).unwrap();
        for (post_id, group) in [(keeper, &shown), (duplicate, &shown)] {
            let post = post(conn, post_id);
            create_group_post(conn, &post, group, &user, Moderation::Unmoderated);
        }
        let occasion_post = post(conn, again[0]);
        create_group_post(conn, &occasion_post, &unshown, &user, Moderation::Unmoderated);

        let stats = jobs::fix_duplicate_synced_events::run(conn);

        assert_eq!((stats.groups_collapsed, stats.events_deleted, stats.occasions_deleted, stats.media_merged), (1, 1, 1, 1));
        assert_eq!(stats.relations_dropped_as_duplicate, 1, "it is in that group already");
        let events: Vec<(i64, serde_json::Value)> = events::table.order(events::post_id).select((events::post_id, events::info)).load(conn).unwrap();
        assert_eq!(events.iter().map(|e| e.0).collect::<Vec<_>>(), [keeper, other]);
        assert_eq!(events[0].1, uid("sync_source_uid"), "the next sync finds it");
        let occasions: Vec<i64> =
            occasions::table.filter(occasions::event_id.eq(keeper)).order(occasions::post_id).select(occasions::post_id).load(conn).unwrap();
        assert_eq!(occasions, [kept[0], again[1]], "a date only the second copy had is kept");
        assert_eq!(rsvps::table.select(rsvps::occasion_id).first::<i64>(conn).unwrap(), kept[0]);
        assert_eq!(post(conn, reply.id).parent_post_id, Some(keeper));
        assert_eq!(post(conn, keeper).media, [Some(one), Some(two), Some(three)]);

        assert_eq!(jobs::fix_duplicate_synced_events::run(conn), Default::default(), "once is enough");
        Ok(())
    });
}

#[test]
fn emails_saved_with_a_broken_header_block_are_read_again() {
    let (bucket, mut conn) = (test_bucket(), test_conn());
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "job_mail");
        let broken = |id: &str| {
            format!(
                "From: Ann <ann@a.test>\r\n\r\nTo: job_mail@b.test\r\n\r\n{id}Subject: Hello\r\n\r\nX-Mailer: Pen\r\n\r\n\r\nFirst.\r\n\r\nSecond.\r\n"
            )
        };
        let mut save = |contents: Option<String>, headers: Option<models::EmailHeaders>| {
            let message = create_message(conn, None, &[&user], MessageOpts { body_text: Some("raw".to_string()), ..Default::default() });
            let path = format!("job/{}.eml", uuid::Uuid::new_v4());
            if let Some(contents) = contents {
                bucket.block_on(bucket.bucket.put_object(&path, contents.as_bytes())).unwrap();
            }
            update(messages::table.find(message.id))
                .set((
                    messages::email_object_storage_path.eq(&path),
                    messages::email_headers.eq(headers.map(|h| serde_json::to_value(h).unwrap())),
                    messages::email_message_id.eq(format!("<generated-{path}@rellm.internal>")),
                ))
                .execute(conn)
                .unwrap();
            message.id
        };
        let id = "Message-ID: <1@a.test>\r\n\r\n";
        let first = save(Some(broken(id)), None);
        let retry = save(Some(broken(id)), None);
        let no_id = save(Some(broken("")), None);
        let missing = save(None, None);
        let fine = save(None, Some(models::EmailHeaders { from: Some("x@a.test".to_string()), ..Default::default() }));

        let counts = bucket.block_on(jobs::repair_email_messages::run(conn, bucket.bucket));

        assert_eq!((counts.repaired, counts.deduped, counts.skipped), (1, 1, 2));
        let load = |conn: &mut PgConnection, id: i64| messages::table.find(id).select(models::MESSAGE_COLUMNS).first::<models::Message>(conn).optional().unwrap();
        let repaired = load(conn, first).unwrap();
        assert_eq!(repaired.subject.as_deref(), Some("Hello"));
        assert_eq!(repaired.body_text.as_deref(), Some("First.\r\n\r\nSecond.\r\n"));
        let headers = repaired.email_headers();
        assert!(headers.from.unwrap().contains("ann@a.test"));
        assert_eq!((headers.message_id.as_deref(), headers.x_mailer.as_deref()), (Some("1@a.test"), Some("Pen")));
        assert!(load(conn, retry).is_none(), "the same email delivered twice");
        for untouched in [no_id, missing, fine] {
            assert_eq!(load(conn, untouched).unwrap().body_text.as_deref(), Some("raw"));
        }
        Ok(())
    });
}
