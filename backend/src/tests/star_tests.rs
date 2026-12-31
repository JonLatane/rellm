//! Specs for stars and saves: `StarPost`/`SavePost` and their `*FederatedPost` twins, `GetFederatedStars`, `GetStarredPosts`,
//! `GetSavedPosts`, and `PostSettings.unauthenticated_star_counts_enabled`. (`FederatedPostId`'s own are beside it, in `marshaling`.)

use std::time::{Duration, SystemTime};

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::*;
use crate::schema::{posts, user_saved_federated_posts, user_saved_posts, user_starred_posts, users};
use crate::tests::factories::{create_event, create_occasion, create_post, create_user, create_user_with, grant_permissions, test_conn, EventOpts, OccasionOpts, PostOpts};

const MASTODON: &str = "113700000000000000@mastodon:mastodon.social";
const BLUESKY: &str = "did:plc:z72i7hdynmk6r22z27h6tvur~3lbqexample2x@bluesky";

fn public_post(conn: &mut PgPooledConnection, author: &models::User) -> models::Post {
    create_post(conn, Some(author), PostOpts { visibility: Visibility::GlobalPublic, ..Default::default() })
}

fn request(post: &models::Post) -> Post {
    Post { id: post.id.to_proto_id(), ..Default::default() }
}

fn federated(id: &str) -> FederatedPostRequest {
    FederatedPostRequest { post_id: id.to_string() }
}

fn stars_request(ids: &[&str]) -> GetFederatedStarsRequest {
    GetFederatedStarsRequest { post_ids: ids.iter().map(|id| id.to_string()).collect(), page: 0 }
}

fn read(conn: &mut PgPooledConnection, post: &models::Post, viewer: Option<&models::User>) -> Post {
    get_posts(GetPostsRequest { post_id: Some(post.id.to_proto_id()), ..Default::default() }, &viewer, conn).unwrap().posts.remove(0)
}

fn set_unauthenticated_counts(conn: &mut PgPooledConnection, enabled: bool) {
    let admin = create_user(conn, if enabled { "star_admin_on" } else { "star_admin_off" });
    let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
    let mut config = get_server_configuration_proto(conn).unwrap();
    config.post_settings.as_mut().unwrap().unauthenticated_star_counts_enabled = Some(enabled);
    let saved = configure_server(config, &admin, conn).unwrap();
    assert_eq!(saved.post_settings.unwrap().unauthenticated_star_counts_enabled, Some(enabled));
}

#[test]
fn an_accounts_star_counts_once_and_only_they_see_it_as_theirs() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author1");
        let fan = create_user(conn, "star_fan1");
        let post = public_post(conn, &author);

        let starred = star_post(request(&post), &Some(&fan), conn)?;
        assert_eq!((starred.authenticated_star_count, starred.unauthenticated_star_count), (1, 0));
        assert!(starred.current_user_starred_at.is_some());
        let again = star_post(request(&post), &Some(&fan), conn)?;
        assert_eq!(again.authenticated_star_count, 1);
        assert_eq!(again.current_user_starred_at, starred.current_user_starred_at);

        assert!(read(conn, &post, Some(&fan)).current_user_starred_at.is_some());
        for other in [Some(&author), None] {
            let seen = read(conn, &post, other);
            assert_eq!(seen.authenticated_star_count, 1);
            assert!(seen.current_user_starred_at.is_none());
        }

        for _ in 0..2 {
            let unstarred = unstar_post(request(&post), &Some(&fan), conn)?;
            assert_eq!(unstarred.authenticated_star_count, 0);
            assert!(unstarred.current_user_starred_at.is_none());
        }
        Ok(())
    });
}

#[test]
fn unauthenticated_stars_are_a_number_of_their_own() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author2");
        let post = public_post(conn, &author);

        star_post(request(&post), &None, conn)?;
        let starred = star_post(request(&post), &None, conn)?;
        assert_eq!((starred.authenticated_star_count, starred.unauthenticated_star_count), (0, 2));
        assert!(starred.current_user_starred_at.is_none());

        // An account taking back a star it never gave doesn't take back someone else's.
        assert_eq!(unstar_post(request(&post), &Some(&author), conn)?.unauthenticated_star_count, 2);
        for expected in [1, 0, 0] {
            assert_eq!(unstar_post(request(&post), &None, conn)?.unauthenticated_star_count, expected);
        }
        Ok(())
    });
}

#[test]
fn turning_unauthenticated_counts_off_hides_and_freezes_them() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author3");
        let post = public_post(conn, &author);
        star_post(request(&post), &None, conn)?;
        star_post(request(&post), &Some(&author), conn)?;

        set_unauthenticated_counts(conn, false);
        for seen in [star_post(request(&post), &None, conn)?, read(conn, &post, None)] {
            assert_eq!((seen.authenticated_star_count, seen.unauthenticated_star_count), (1, 0));
        }
        assert_eq!(unstar_post(request(&post), &None, conn)?.unauthenticated_star_count, 0);

        set_unauthenticated_counts(conn, true);
        assert_eq!(read(conn, &post, None).unauthenticated_star_count, 1);
        Ok(())
    });
}

#[test]
fn popularity_counts_account_stars_and_drops_unauthenticated_ones_when_off() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author4");
        let anonymous_favorite = public_post(conn, &author);
        let account_favorite = public_post(conn, &author);
        for _ in 0..5 {
            star_post(request(&anonymous_favorite), &None, conn)?;
        }
        for name in ["star_pop1", "star_pop2"] {
            let fan = create_user(conn, name);
            star_post(request(&account_favorite), &Some(&fan), conn)?;
        }
        let ranking = |conn: &mut PgPooledConnection| -> Vec<String> {
            let request = GetPostsRequest {
                listing_type: PostListingType::RecentlyPopularPosts as i32,
                author_user_id: Some(author.id.to_proto_id()),
                ..Default::default()
            };
            get_posts(request, &None, conn).unwrap().posts.into_iter().map(|p| p.id).collect()
        };
        let (a, b) = (anonymous_favorite.id.to_proto_id(), account_favorite.id.to_proto_id());
        assert_eq!(ranking(conn), vec![a.clone(), b.clone()]);
        set_unauthenticated_counts(conn, false);
        assert_eq!(ranking(conn), vec![b, a]);
        Ok(())
    });
}

#[test]
fn a_post_the_user_cannot_see_cannot_be_marked_but_can_be_unmarked() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author5");
        let fan = create_user(conn, "star_fan5");
        let hidden = create_post(conn, Some(&author), PostOpts { visibility: Visibility::Private, ..Default::default() });
        for result in [star_post(request(&hidden), &Some(&fan), conn), save_post(request(&hidden), &fan, conn)] {
            assert_eq!(result.unwrap_err().code(), Code::NotFound);
        }

        let post = public_post(conn, &author);
        save_post(request(&post), &fan, conn)?;
        star_post(request(&post), &Some(&author), conn)?;
        for _ in 0..3 {
            star_post(request(&post), &None, conn)?;
        }
        update(posts::table.find(post.id)).set(posts::visibility.eq(Visibility::Private.to_string_visibility())).execute(conn).unwrap();

        // Still listed, so it can be taken off, but without saying anything about the post any more.
        let saved = get_saved_posts(GetSavedPostsRequest::default(), &fan, conn)?.posts;
        assert_eq!(saved.len(), 1);
        assert_eq!(saved[0].post_id, post.id.to_proto_id());
        assert!(saved[0].post.is_none());
        assert!(get_federated_stars(stars_request(&[&post.id.to_proto_id()]), &Some(&fan), &[], conn)?.stars.is_empty());
        let counts = |p: Post| (p.authenticated_star_count, p.unauthenticated_star_count);
        assert_eq!(counts(unsave_post(request(&post), &fan, conn)?), (0, 0), "how many stars it has is not theirs to know");
        assert_eq!(counts(unstar_post(request(&post), &Some(&fan), conn)?), (0, 0));
        assert_eq!(counts(unstar_post(request(&post), &None, conn)?), (0, 0));
        let unstarred = unstar_federated_post(federated(&post.id.to_proto_id()), &fan, &[], conn)?;
        assert_eq!((unstarred.star_count, unstarred.unauthenticated_star_count), (0, 0));
        assert_eq!(counts(save_post(request(&post), &author, conn)?), (1, 2));
        assert!(get_saved_posts(GetSavedPostsRequest::default(), &fan, conn)?.posts.is_empty());
        Ok(())
    });
}

#[test]
fn saves_are_private_and_apart_from_stars() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author6");
        let reader = create_user(conn, "star_reader6");
        let post = public_post(conn, &author);
        let saved = save_post(request(&post), &reader, conn)?;
        assert!(saved.current_user_saved_at.is_some() && saved.current_user_starred_at.is_none());
        assert_eq!(saved.authenticated_star_count, 0);
        assert!(read(conn, &post, Some(&reader)).current_user_saved_at.is_some());
        assert!(read(conn, &post, Some(&author)).current_user_saved_at.is_none());

        save_federated_post(federated(MASTODON), &reader, &[], conn)?;
        let seen_by = |viewer, conn: &mut PgPooledConnection| {
            get_federated_stars(stars_request(&[MASTODON]), &viewer, &[], conn).unwrap()
        };
        assert!(seen_by(Some(&reader), conn).stars[0].current_user_saved_at.is_some());
        let others = seen_by(Some(&author), conn);
        assert!(others.stars[0].current_user_saved_at.is_none() && others.starred_by.is_empty());
        assert_eq!(others.stars[0].star_count, 0);
        assert!(get_starred_posts(GetStarredPostsRequest::default(), &reader, conn)?.posts.is_empty());
        Ok(())
    });
}

#[test]
fn federated_posts_are_counted_per_canonical_id() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let a = create_user(conn, "star_fed_a");
        let b = create_user(conn, "star_fed_b");
        star_federated_post(federated(BLUESKY), &a, &[], conn)?;
        let other_spelling = "at://did:plc:z72i7hdynmk6r22z27h6tvur/app.bsky.feed.post/3lbqexample2x@bluesky:jon.bsky.social";
        let stars = star_federated_post(federated(other_spelling), &b, &[], conn)?;
        assert_eq!((stars.post_id.as_str(), stars.star_count), (BLUESKY, 2));

        let response = get_federated_stars(stars_request(&[MASTODON, BLUESKY, other_spelling]), &Some(&a), &[], conn)?;
        let counts: Vec<(&str, i64)> = response.stars.iter().map(|s| (s.post_id.as_str(), s.star_count)).collect();
        assert_eq!(counts, vec![(MASTODON, 0), (BLUESKY, 2)]);
        assert!(response.stars[1].current_user_starred_at.is_some());
        // More than one post was asked about, so nobody is named.
        assert!(response.starred_by.is_empty());

        assert_eq!(unstar_federated_post(federated(BLUESKY), &a, &[], conn)?.star_count, 1);
        assert_eq!(unstar_federated_post(federated(BLUESKY), &a, &[], conn)?.star_count, 1);

        for bad in ["", "nonsense", "12@mastodon:localhost"] {
            assert_eq!(star_federated_post(federated(bad), &a, &[], conn).unwrap_err().message(), "invalid_federated_post_id");
            // Asked about with others, it is left out, and still nobody is named.
            let response = get_federated_stars(stars_request(&[bad, BLUESKY]), &None, &[], conn)?;
            assert_eq!(response.stars.iter().map(|s| (s.post_id.as_str(), s.star_count)).collect::<Vec<_>>(), vec![(BLUESKY, 1)]);
            assert!(response.starred_by.is_empty());
            assert!(get_federated_stars(stars_request(&[bad]), &None, &[], conn)?.stars.is_empty());
        }
        let too_many = vec![MASTODON; 501];
        assert_eq!(get_federated_stars(stars_request(&too_many), &None, &[], conn).unwrap_err().message(), "too_many_post_ids");
        Ok(())
    });
}

#[test]
fn a_federated_id_naming_this_server_is_the_post_itself() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author7");
        let post = public_post(conn, &author);
        let own = vec!["bullcity.social".to_string()];
        let plain = post.id.to_proto_id();
        let named = format!("{plain}@BullCity.social");

        let stars = star_federated_post(federated(&named), &author, &own, conn)?;
        assert_eq!((stars.post_id.as_str(), stars.star_count), (plain.as_str(), 1));
        assert_eq!(read(conn, &post, None).authenticated_star_count, 1);
        star_post(request(&post), &None, conn)?;
        let response = get_federated_stars(stars_request(&[&named, &plain]), &None, &own, conn)?;
        assert_eq!(response.stars.len(), 1);
        assert_eq!((response.stars[0].star_count, response.stars[0].unauthenticated_star_count), (1, 1));

        // Anywhere else, the same ID is some other server's post.
        let elsewhere = get_federated_stars(stars_request(&[&named]), &None, &[], conn)?;
        assert_eq!((elsewhere.stars[0].post_id.clone(), elsewhere.stars[0].star_count), (format!("{plain}@bullcity.social"), 0));
        Ok(())
    });
}

#[test]
fn who_starred_a_post_names_only_people_the_viewer_may_see() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author8");
        let post = public_post(conn, &author);
        let mut fans = vec![];
        for (name, visibility) in [
            ("star_global8", Visibility::GlobalPublic),
            ("star_server8", Visibility::ServerPublic),
            ("star_private8", Visibility::Private),
        ] {
            let fan = create_user(conn, name);
            update(users::table.find(fan.id)).set(users::visibility.eq(visibility.to_string_visibility())).execute(conn).unwrap();
            star_post(request(&post), &Some(&fan), conn)?;
            star_federated_post(federated(MASTODON), &fan, &[], conn)?;
            fans.push(fan);
        }
        for id in [post.id.to_proto_id(), MASTODON.to_string()] {
            let names = |viewer: Option<&models::User>, conn: &mut PgPooledConnection| -> Vec<String> {
                let response = get_federated_stars(stars_request(&[&id]), &viewer, &[], conn).unwrap();
                assert_eq!(response.stars[0].star_count, 3);
                let mut names: Vec<String> = response.starred_by.into_iter().filter_map(|s| s.user?.username).collect();
                names.sort();
                names
            };
            assert_eq!(names(None, conn), vec!["star_global8"]);
            assert_eq!(names(Some(&author), conn), vec!["star_global8", "star_server8"]);
            assert_eq!(names(Some(&fans[2]), conn), vec!["star_global8", "star_private8", "star_server8"]);
        }
        Ok(())
    });
}

#[test]
fn starred_and_saved_lists_mix_networks_newest_first_and_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author9");
        let reader = create_user(conn, "star_reader9");
        let start = SystemTime::now() - Duration::from_secs(10_000);
        let mut expected = vec![];
        for i in 0..102u64 {
            // Several to a second, as a quick reader makes them.
            let at = start + Duration::from_millis(i * 300);
            if i % 2 == 0 {
                let post = public_post(conn, &author);
                save_post(request(&post), &reader, conn)?;
                update(user_saved_posts::table.find((reader.id, post.id))).set(user_saved_posts::created_at.eq(at)).execute(conn).unwrap();
                expected.push(post.id.to_proto_id());
            } else {
                let id = format!("{i}@mastodon:mastodon.social");
                save_federated_post(federated(&id), &reader, &[], conn)?;
                update(user_saved_federated_posts::table.find((reader.id, &id))).set(user_saved_federated_posts::created_at.eq(at)).execute(conn).unwrap();
                expected.push(id);
            }
        }
        expected.reverse();
        let first = get_saved_posts(GetSavedPostsRequest { page: 0 }, &reader, conn)?;
        let second = get_saved_posts(GetSavedPostsRequest { page: 1 }, &reader, conn)?;
        assert_eq!((first.posts.len(), first.has_next_page), (100, true));
        assert_eq!((second.posts.len(), second.has_next_page), (2, false));
        let all: Vec<MarkedPost> = first.posts.into_iter().chain(second.posts).collect();
        assert_eq!(all.iter().map(|m| m.post_id.clone()).collect::<Vec<_>>(), expected);
        // Clients merge these with the starred media by `marked_at`, so two within one second mustn't tie.
        let times: Vec<_> = all.iter().map(|m| m.marked_at.as_ref().map(|t| (t.seconds, t.nanos)).unwrap()).collect();
        assert!(times.windows(2).all(|pair| pair[0] > pair[1]), "{times:?}");
        for marked in &all {
            // Only this server's posts come along; the others are the client's to fetch.
            assert_eq!(marked.post.is_some(), !marked.post_id.contains('@'));
            if let Some(post) = &marked.post {
                assert_eq!(post.id, marked.post_id);
                assert!(post.current_user_saved_at.is_some() && post.author.is_some());
            }
        }

        star_federated_post(federated(BLUESKY), &reader, &[], conn)?;
        let starred = get_starred_posts(GetStarredPostsRequest::default(), &reader, conn)?;
        assert_eq!(starred.posts.iter().map(|m| m.post_id.as_str()).collect::<Vec<_>>(), vec![BLUESKY]);
        Ok(())
    });
}

#[test]
fn counts_survive_edits_and_follow_account_deletion() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author10");
        let author = grant_permissions(conn, &author, vec![Permission::PublishPostsGlobally]);
        let fan = create_user_with(conn, "star_fan10", Visibility::GlobalPublic, Moderation::Unmoderated);
        let post = public_post(conn, &author);
        let mut edit = read(conn, &post, Some(&author));
        star_post(request(&post), &Some(&fan), conn)?;

        // An edit made from a copy read before the star.
        edit.content = Some("edited".to_string());
        assert_eq!(update_post(edit, &author, conn)?.authenticated_star_count, 1);

        delete(users::table.find(fan.id)).execute(conn).unwrap();
        assert_eq!(user_starred_posts::table.count().filter(user_starred_posts::post_id.eq(post.id)).get_result::<i64>(conn).unwrap(), 0);
        assert_eq!(read(conn, &post, None).authenticated_star_count, 0);

        // And the other way around: a deleted row takes its stars and saves along.
        star_post(request(&post), &Some(&author), conn)?;
        save_post(request(&post), &author, conn)?;
        delete(posts::table.find(post.id)).execute(conn).unwrap();
        assert!(get_starred_posts(GetStarredPostsRequest::default(), &author, conn)?.posts.is_empty());
        Ok(())
    });
}

#[test]
fn an_event_and_its_dates_have_stars_of_their_own() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author11");
        let (event, _) = create_event(conn, &author, EventOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
        let (_, occasion_post) = create_occasion(conn, &event, Some(&author), OccasionOpts { visibility: Visibility::GlobalPublic, ..Default::default() });
        let id = occasion_post.id.to_proto_id();
        star_post(Post { id: id.clone(), ..Default::default() }, &Some(&author), conn)?;
        star_post(Post { id: id.clone(), ..Default::default() }, &None, conn)?;

        let read_event = |conn: &mut PgPooledConnection| {
            let request = GetEventsRequest { occasion_post_ids: vec![id.clone()], ..Default::default() };
            get_events(request, &Some(&author), conn).unwrap().events.remove(0)
        };
        let event = read_event(conn);
        assert_eq!(event.post.unwrap().authenticated_star_count, 0);
        let date = event.occasions[0].post.clone().unwrap();
        assert_eq!((date.authenticated_star_count, date.unauthenticated_star_count), (1, 1));
        assert!(date.current_user_starred_at.is_some());

        set_unauthenticated_counts(conn, false);
        let date = read_event(conn).occasions[0].post.clone().unwrap();
        assert_eq!((date.authenticated_star_count, date.unauthenticated_star_count), (1, 0));
        Ok(())
    });
}

#[test]
fn replies_sent_with_a_mark_get_no_stars() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let author = create_user(conn, "star_author_replies");
        let fan = create_user(conn, "star_fan_replies");
        let post = public_post(conn, &author);
        let private = create_post(conn, Some(&author), PostOpts { visibility: Visibility::Private, ..Default::default() });
        star_post(request(&private), &Some(&author), conn)?;
        star_post(request(&private), &None, conn)?;
        // Nested, too, and with the request's own idea of a count.
        let hidden = Post { authenticated_star_count: 9, replies: vec![request(&private)], ..request(&private) };
        for viewer in [Some(&fan), None] {
            let answer = star_post(Post { replies: vec![hidden.clone()], ..request(&post) }, &viewer, conn)?;
            assert!(answer.authenticated_star_count + answer.unauthenticated_star_count > 0);
            let reply = &answer.replies[0];
            assert_eq!((reply.authenticated_star_count, reply.unauthenticated_star_count), (0, 0));
            assert_eq!((reply.replies[0].authenticated_star_count, reply.replies[0].unauthenticated_star_count), (0, 0));
        }
        Ok(())
    });
}
