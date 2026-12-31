//! Specs for stars and saves on media: `StarMedia`, `SaveMedia`, `GetMediaStars`, `GetStarredMedia`, `GetSavedMedia`. What they share with posts'
//! is in `star_tests`.

use std::time::{Duration, SystemTime};

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::*;
use crate::schema::{user_saved_federated_media, user_saved_media, users};
use crate::tests::factories::{create_media_with_opts, create_user, grant_permissions, test_conn, MediaOpts};

fn media(conn: &mut PgPooledConnection, owner: &models::User, visibility: Visibility) -> models::Media {
    create_media_with_opts(conn, Some(owner), MediaOpts { visibility, ..Default::default() })
}

fn named(id: &str) -> MediaStarRequest {
    MediaStarRequest { media_id: id.to_string() }
}

fn ask(ids: &[&str], viewer: Option<&models::User>, own: &[String], conn: &mut PgPooledConnection) -> Result<GetMediaStarsResponse, Status> {
    get_media_stars(GetMediaStarsRequest { media_ids: ids.iter().map(|id| id.to_string()).collect(), page: 0 }, &viewer, own, conn)
}

#[test]
fn stars_count_once_per_account_and_saves_stay_private() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let owner = create_user(conn, "mstar_owner1");
        let fan = create_user(conn, "mstar_fan1");
        let id = media(conn, &owner, Visibility::GlobalPublic).id.to_proto_id();

        let starred = star_media(named(&id), &fan, &[], conn)?;
        assert_eq!((starred.media_id.as_str(), starred.star_count), (id.as_str(), 1));
        assert!(starred.current_user_starred_at.is_some() && starred.current_user_saved_at.is_none());
        assert_eq!(star_media(named(&id), &fan, &[], conn)?, starred);
        assert!(save_media(named(&id), &fan, &[], conn)?.current_user_saved_at.is_some());

        for viewer in [None, Some(&owner)] {
            let seen = ask(&[&id], viewer, &[], conn)?.stars.remove(0);
            assert_eq!(seen.star_count, 1);
            assert!(seen.current_user_starred_at.is_none() && seen.current_user_saved_at.is_none());
        }
        for _ in 0..2 {
            assert_eq!(unstar_media(named(&id), &fan, &[], conn)?.star_count, 0);
            assert!(unsave_media(named(&id), &fan, &[], conn)?.current_user_saved_at.is_none());
        }
        Ok(())
    });
}

#[test]
fn media_the_user_cannot_see_cannot_be_marked_or_counted_but_can_be_unmarked() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let owner = create_user(conn, "mstar_owner2");
        let fan = create_user(conn, "mstar_fan2");
        let admin = create_user(conn, "mstar_admin2");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let item = media(conn, &owner, Visibility::GlobalPublic);
        let id = item.id.to_proto_id();
        save_media(named(&id), &fan, &[], conn)?;
        update(crate::schema::media::table.find(item.id))
            .set(crate::schema::media::visibility.eq(Visibility::Private.to_string_visibility()))
            .execute(conn)
            .unwrap();

        assert_eq!(star_media(named(&id), &fan, &[], conn).unwrap_err().code(), Code::NotFound);
        assert!(ask(&[&id], Some(&fan), &[], conn)?.stars.is_empty());
        assert!(ask(&[&id], None, &[], conn)?.stars.is_empty());
        assert_eq!(star_media(named(&id), &admin, &[], conn)?.star_count, 1);

        // Still in the list, without the item, so that it can be taken off.
        let saved = get_saved_media(GetSavedMediaRequest::default(), &fan, conn)?.media;
        assert_eq!((saved.len(), saved[0].media_id.as_str(), saved[0].media.is_none()), (1, id.as_str(), true));
        let unsaved = unsave_media(named(&id), &fan, &[], conn)?;
        assert_eq!((unsaved.star_count, unsaved.current_user_saved_at), (0, None), "its star is not the fan's to know of");
        assert_eq!(unstar_media(named(&id), &fan, &[], conn)?.star_count, 0);
        assert_eq!(save_media(named(&id), &admin, &[], conn)?.star_count, 1);
        assert!(get_saved_media(GetSavedMediaRequest::default(), &fan, conn)?.media.is_empty());
        Ok(())
    });
}

#[test]
fn other_servers_media_is_counted_by_its_federated_id() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let owner = create_user(conn, "mstar_owner3");
        let own = vec!["bullcity.social".to_string()];
        let plain = media(conn, &owner, Visibility::GlobalPublic).id.to_proto_id();
        let here = format!("{plain}@BullCity.social");
        let there = format!("{plain}@rellm.org");

        assert_eq!(star_media(named(&here), &owner, &own, conn)?.media_id, plain);
        assert_eq!(star_media(named(&format!("{plain}@Rellm.org")), &owner, &own, conn)?.media_id, there);
        let response = ask(&[&there, &here, &plain], None, &own, conn)?;
        let counts: Vec<(&str, i64)> = response.stars.iter().map(|s| (s.media_id.as_str(), s.star_count)).collect();
        assert_eq!(counts, vec![(there.as_str(), 1), (plain.as_str(), 1)]);
        assert!(response.starred_by.is_empty());

        for bad in ["", "nonsense", "12@mastodon:mastodon.social", "did:plc:abc~3lbq@bluesky"] {
            assert_eq!(star_media(named(bad), &owner, &own, conn).unwrap_err().message(), "invalid_federated_media_id");
            // Asked about with others, it is left out, and still nobody is named.
            let response = ask(&[bad, &there], None, &own, conn)?;
            assert_eq!(response.stars.iter().map(|s| (s.media_id.as_str(), s.star_count)).collect::<Vec<_>>(), vec![(there.as_str(), 1)]);
            assert!(response.starred_by.is_empty());
            assert!(ask(&[bad], None, &own, conn)?.stars.is_empty());
        }
        assert_eq!(ask(&vec![there.as_str(); 501], None, &own, conn).unwrap_err().message(), "too_many_media_ids");
        Ok(())
    });
}

#[test]
fn who_starred_an_item_names_only_people_the_viewer_may_see() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let owner = create_user(conn, "mstar_owner4");
        let id = media(conn, &owner, Visibility::GlobalPublic).id.to_proto_id();
        let there = format!("{id}@rellm.org");
        for (name, visibility) in [("mstar_global4", Visibility::GlobalPublic), ("mstar_private4", Visibility::Private)] {
            let fan = create_user(conn, name);
            update(users::table.find(fan.id)).set(users::visibility.eq(visibility.to_string_visibility())).execute(conn).unwrap();
            star_media(named(&id), &fan, &[], conn)?;
            star_media(named(&there), &fan, &[], conn)?;
        }
        for id in [&id, &there] {
            let response = ask(&[id], None, &[], conn)?;
            assert_eq!(response.stars[0].star_count, 2);
            let names: Vec<_> = response.starred_by.into_iter().filter_map(|s| s.user?.username).collect();
            assert_eq!(names, vec!["mstar_global4"]);
        }
        Ok(())
    });
}

#[test]
fn lists_mix_servers_newest_first_and_page() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let owner = create_user(conn, "mstar_owner5");
        let reader = create_user(conn, "mstar_reader5");
        let start = SystemTime::now() - Duration::from_secs(10_000);
        let mut expected = vec![];
        for i in 0..102u64 {
            let at = start + Duration::from_millis(i * 300);
            if i % 2 == 0 {
                let item = media(conn, &owner, Visibility::ServerPublic);
                save_media(named(&item.id.to_proto_id()), &reader, &[], conn)?;
                update(user_saved_media::table.find((reader.id, item.id))).set(user_saved_media::created_at.eq(at)).execute(conn).unwrap();
                expected.push(item.id.to_proto_id());
            } else {
                let id = format!("{}@rellm.org", (i as i64 + 1).to_proto_id());
                save_media(named(&id), &reader, &[], conn)?;
                update(user_saved_federated_media::table.find((reader.id, &id))).set(user_saved_federated_media::created_at.eq(at)).execute(conn).unwrap();
                expected.push(id);
            }
        }
        expected.reverse();
        let first = get_saved_media(GetSavedMediaRequest { page: 0 }, &reader, conn)?;
        let second = get_saved_media(GetSavedMediaRequest { page: 1 }, &reader, conn)?;
        assert_eq!((first.media.len(), first.has_next_page), (100, true));
        assert_eq!((second.media.len(), second.has_next_page), (2, false));
        let all: Vec<MarkedMedia> = first.media.into_iter().chain(second.media).collect();
        assert_eq!(all.iter().map(|m| m.media_id.clone()).collect::<Vec<_>>(), expected);
        // `MarkedMedia.marked_at` keeps the fraction of a second, as `MarkedPost`'s does.
        let times: Vec<_> = all.iter().map(|m| m.marked_at.as_ref().map(|t| (t.seconds, t.nanos)).unwrap()).collect();
        assert!(times.windows(2).all(|pair| pair[0] > pair[1]), "{times:?}");
        for marked in &all {
            assert_eq!(marked.media.is_some(), !marked.media_id.contains('@'));
            assert!(marked.media.as_ref().is_none_or(|m| m.id == marked.media_id && m.author.is_some()));
        }
        assert!(get_starred_media(GetStarredMediaRequest::default(), &reader, conn)?.media.is_empty());
        Ok(())
    });
}
