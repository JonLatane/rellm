//! Creating events, and answering them: what is refused, what is stored, and who sees whose answer.

use std::time::{Duration, SystemTime};

use diesel::*;
use serde_json::json;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::{create_new_occasions, delete_occasion, delete_removed_occasions, get_rsvps, update_event_details, update_occasions, upsert_rsvp};
use crate::schema::{events, rsvps, users};
use crate::tests::factories::{EventOpts, OccasionOpts, create_media, create_occasion, create_user, grant_permissions, nobody_id, test_conn};
use crate::tests::server::configure;

fn in_hours(hours: u64) -> Option<prost_wkt_types::Timestamp> {
    Some((SystemTime::now() + Duration::from_secs(hours * 3600)).to_proto())
}

fn occasion() -> Occasion {
    Occasion { starts_at: in_hours(1), ends_at: in_hours(2), ..Default::default() }
}

fn event(title: &str, visibility: Visibility) -> Event {
    Event {
        post: Some(Post { title: Some(title.to_string()), visibility: visibility as i32, ..Default::default() }),
        occasions: vec![occasion()],
        ..Default::default()
    }
}

fn host(conn: &mut PgPooledConnection, name: &str) -> models::User {
    let host = create_user(conn, name);
    grant_permissions(conn, &host, vec![Permission::CreateEvents, Permission::PublishEventsLocally, Permission::PublishEventsGlobally])
}

fn message<T>(result: Result<T, Status>) -> String {
    result.err().expect("should be refused").message().to_string()
}

#[test]
fn an_event_is_stored_with_its_dates_their_own_words_and_their_media() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        configure(conn, |_| {});
        let host = host(conn, "event_rpc_host");
        let friend = create_user(conn, "event_rpc_friend");
        let photo = create_media(conn, Some(&host), "image/png");
        let reference = MediaReference { id: photo.id.to_proto_id(), ..Default::default() };
        let mut request = event("Picnic", Visibility::GlobalPublic);
        let post = request.post.as_mut().unwrap();
        post.media = vec![reference.clone()];
        post.tags = vec![Tag { tagged_user: Some(Author { user_id: friend.id.to_proto_id(), ..Default::default() }), ..Default::default() }];
        request.info = Some(EventInfo { allows_rsvps: Some(true), ..Default::default() });
        request.occasions.push(Occasion {
            post: Some(Post {
                title: Some("The rainy one".to_string()),
                content: Some("Bring a coat".to_string()),
                visibility: Visibility::ServerPublic as i32,
                media: vec![reference.clone()],
                ..Default::default()
            }),
            location: Some(Location { uniformly_formatted_address: "The park".to_string(), ..Default::default() }),
            timezone: Some("America/New_York".to_string()),
            ..occasion()
        });

        let created = crate::rpcs::create_event(request, &host, conn)?;
        let post = created.post.clone().unwrap();
        assert_eq!((post.title.as_deref(), post.context()), (Some("Picnic"), PostContext::Event));
        assert_eq!(post.media[0].id, reference.id);
        assert_eq!(post.tags.len(), 1);
        assert_eq!(created.info.unwrap().allows_rsvps, Some(true));

        let id = post.id.to_db_id().unwrap();
        let mut dates = models::get_occasions(id, &Some(&host), conn)?;
        dates.sort_by_key(|(occasion, _, _)| occasion.post_id);
        assert_eq!(dates.len(), 2);
        // A date with nothing of its own is as public as its event.
        assert_eq!(dates[0].1.visibility, "GLOBAL_PUBLIC");
        let (rainy, post, _) = &dates[1];
        assert_eq!((post.title.as_deref(), post.content.as_deref()), (Some("The rainy one"), Some("Bring a coat")));
        assert_eq!((post.visibility.as_str(), post.context.as_str()), ("SERVER_PUBLIC", "OCCASION"));
        assert_eq!(post.media, vec![Some(photo.id)]);
        assert_eq!(rainy.timezone.as_deref(), Some("America/New_York"));
        assert_eq!(rainy.location.as_ref().unwrap()["uniformly_formatted_address"], "The park");
        assert_eq!(models::get_user(host.id, conn)?.event_count, 1);
        Ok(())
    });
}

#[test]
fn an_event_that_is_not_whole_or_not_allowed_is_refused() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        configure(conn, |_| {});
        let host = create_user(conn, "event_rpc_refused");
        let public = || event("Gig", Visibility::GlobalPublic);

        assert_eq!(message(crate::rpcs::create_event(public(), &host, conn)), "permission_CREATE_EVENTS_required");
        let host = grant_permissions(conn, &host, vec![Permission::CreateEvents]);
        let mut refused = |host: &models::User, request: Event| message(crate::rpcs::create_event(request, host, conn));
        assert_eq!(refused(&host, public()), "permission_PUBLISH_EVENTS_GLOBALLY_required");
        assert_eq!(refused(&host, event("Gig", Visibility::ServerPublic)), "permission_PUBLISH_EVENTS_LOCALLY_required");
        // A private event whose date would be public is refused all the same.
        for (visibility, needed) in [
            (Visibility::Unknown, "permission_PUBLISH_EVENTS_GLOBALLY_required"),
            (Visibility::ServerPublic, "permission_PUBLISH_EVENTS_LOCALLY_required"),
        ] {
            let mut request = event("Gig", Visibility::Private);
            request.occasions[0].post = Some(Post { visibility: visibility as i32, ..Default::default() });
            assert_eq!(refused(&host, request), needed);
        }
        let private = || event("Gig", Visibility::Private);
        assert_eq!(refused(&host, Event { post: None, ..private() }), "post_required");
        assert_eq!(refused(&host, Event { occasions: vec![], ..private() }), "at_least_one_occasion_required");
        let no_end = Event { occasions: vec![Occasion { ends_at: None, ..occasion() }], ..private() };
        assert_eq!(refused(&host, no_end), "start_and_end_times_required");
        let mut long = private();
        long.post.as_mut().unwrap().content = Some("x".repeat(10001));
        assert!(refused(&host, long).starts_with("post.content"));
        Ok(())
    });
}

#[test]
fn a_server_that_moderates_events_holds_new_ones_back() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        configure(conn, |c| {
            let mut settings: EventSettings = serde_json::from_value(c.event_settings.clone()).unwrap();
            settings.default_moderation = Moderation::Pending as i32;
            c.event_settings = serde_json::to_value(settings).unwrap();
        });
        let host = host(conn, "event_rpc_pending");
        let created = crate::rpcs::create_event(event("Gig", Visibility::GlobalPublic), &host, conn)?;
        assert_eq!(created.post.unwrap().moderation(), Moderation::Pending);
        Ok(())
    });
}

#[test]
fn someone_elses_event_keeps_its_settings_dates_and_times() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = create_user(conn, "event_rpc_owner");
        let other = create_user(conn, "event_rpc_meddler");
        let (row, post) = crate::tests::factories::create_event(conn, &host, EventOpts { info: json!({ "allows_rsvps": true }), ..Default::default() });
        let (date, _, _) = models::get_occasions(row.post_id, &None, conn)?.remove(0);
        let request = || Event {
            post: Some(Post { id: post.id.to_proto_id(), visibility: Visibility::GlobalPublic as i32, ..Default::default() }),
            info: Some(EventInfo { allows_rsvps: Some(false), ..Default::default() }),
            occasions: vec![Occasion {
                post: Some(Post { id: date.post_id.to_proto_id(), ..Default::default() }),
                ..occasion()
            }],
            ..Default::default()
        };
        assert!(update_event_details(request(), &other, conn).is_err());
        assert!(crate::rpcs::update_event(request(), &other, conn).is_err());
        assert!(update_occasions(request(), &other, conn).is_err());
        assert!(create_new_occasions(Event { occasions: vec![occasion()], ..request() }, &other, conn).is_err());
        assert!(delete_removed_occasions(Event { occasions: vec![], ..request() }, &other, conn).is_err());

        let info: serde_json::Value = events::table.find(row.post_id).select(events::info).first(conn).unwrap();
        assert_eq!(info["allows_rsvps"], true);
        let dates = models::get_occasions(row.post_id, &None, conn)?;
        assert_eq!(dates.len(), 1);
        assert_eq!(dates[0].0.starts_at, date.starts_at);
        Ok(())
    });
}

#[test]
fn a_date_needs_its_times_in_order_and_names_its_own_event() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = create_user(conn, "event_rpc_dates");
        let (row, post) = crate::tests::factories::create_event(conn, &host, EventOpts::default());
        let (date, _, _) = models::get_occasions(row.post_id, &None, conn)?.remove(0);
        let with = |occasion: Occasion| Event {
            post: Some(Post { id: post.id.to_proto_id(), ..Default::default() }),
            occasions: vec![occasion],
            ..Default::default()
        };
        let known = Some(Post { id: date.post_id.to_proto_id(), ..Default::default() });
        let refused = create_new_occasions(with(Occasion { starts_at: None, ..occasion() }), &host, conn).unwrap_err();
        assert_eq!(refused.code(), Code::InvalidArgument);
        let backwards = Occasion { post: known.clone(), starts_at: in_hours(2), ends_at: in_hours(1), ..Default::default() };
        assert!(message(update_occasions(with(backwards), &host, conn)).ends_with("starts_at must be before ends_at"));

        assert_eq!(message(update_event_details(Event { post: None, ..Default::default() }, &host, conn)), "post_required");
        assert_eq!(message(delete_occasion(Occasion::default(), &host, conn)), "post_required");
        let unknown = Occasion { post: Some(Post { id: nobody_id(), ..Default::default() }), ..Default::default() };
        assert_eq!(message(delete_occasion(unknown, &host, conn)), "occasion_not_found");
        let elsewhere = Occasion { post: known, event_id: nobody_id(), ..Default::default() };
        assert_eq!(message(delete_occasion(elsewhere, &host, conn)), "occasion_not_in_event");
        assert_eq!(models::get_occasions(row.post_id, &None, conn)?.len(), 1);
        Ok(())
    });
}

/// An event people can answer, and its date's ID.
fn open_event(conn: &mut PgPooledConnection, host: &models::User, visibility: Visibility, info: serde_json::Value) -> String {
    let (row, _) = crate::tests::factories::create_event(conn, host, EventOpts { visibility, info, ..Default::default() });
    models::get_occasions(row.post_id, &None, conn).unwrap()[0].0.post_id.to_proto_id()
}

fn answer(date: &str, attendee: Option<rsvp::Attendee>, status: RsvpStatus) -> Rsvp {
    Rsvp { occasion_id: date.to_string(), attendee, status: status as i32, number_of_guests: 1, ..Default::default() }
}

fn user(user: &models::User) -> Option<rsvp::Attendee> {
    Some(rsvp::Attendee::UserAttendee(UserAttendee { user_id: user.id.to_proto_id(), ..Default::default() }))
}

fn guest(name: &str, token: Option<String>) -> Option<rsvp::Attendee> {
    Some(rsvp::Attendee::AnonymousAttendee(AnonymousAttendee { name: name.to_string(), contact_methods: vec![], auth_token: token }))
}

fn token_of(rsvp: &Rsvp) -> String {
    match &rsvp.attendee {
        Some(rsvp::Attendee::AnonymousAttendee(guest)) => guest.auth_token.clone().unwrap(),
        other => panic!("not a guest: {other:?}"),
    }
}

#[test]
fn nobody_answers_in_someone_elses_name() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = create_user(conn, "rsvp_rpc_host");
        let victim = create_user(conn, "rsvp_rpc_victim");
        let other = create_user(conn, "rsvp_rpc_other");
        let date = open_event(conn, &host, Visibility::GlobalPublic, json!({ "allows_rsvps": true, "allows_anonymous_rsvps": true }));

        for asker in [None, Some(&other)] {
            let refused = upsert_rsvp(answer(&date, user(&victim), RsvpStatus::Going), &asker, conn).unwrap_err();
            assert_eq!((refused.code(), refused.message()), (Code::PermissionDenied, "cannot_create_rsvp"));
        }
        upsert_rsvp(answer(&date, user(&victim), RsvpStatus::Going), &Some(&victim), conn)?;
        for asker in [None, Some(&other)] {
            let refused = upsert_rsvp(answer(&date, user(&victim), RsvpStatus::NotGoing), &asker, conn).unwrap_err();
            assert_eq!((refused.code(), refused.message()), (Code::PermissionDenied, "cannot_update_rsvp"));
        }
        let stored: Vec<String> = rsvps::table.filter(rsvps::user_id.eq(victim.id)).select(rsvps::status).load(conn).unwrap();
        assert_eq!(stored, ["GOING"]);
        Ok(())
    });
}

#[test]
fn answers_are_taken_only_where_they_are_asked_for() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = create_user(conn, "rsvp_rpc_closed");
        let reader = create_user(conn, "rsvp_rpc_reader");
        let closed = open_event(conn, &host, Visibility::GlobalPublic, json!({}));
        let members = open_event(conn, &host, Visibility::GlobalPublic, json!({ "allows_rsvps": true }));
        let mut refused = |request| message(upsert_rsvp(request, &Some(&reader), conn));
        assert_eq!(refused(answer(&closed, user(&reader), RsvpStatus::Going)), "rsvps_not_allowed");
        assert_eq!(refused(answer(&members, guest("Ann", None), RsvpStatus::Going)), "anonymous_rsvps_not_allowed");
        assert_eq!(refused(answer(&members, None, RsvpStatus::Going)), "attendee_required");
        assert_eq!(refused(Rsvp { number_of_guests: 0, ..answer(&members, user(&reader), RsvpStatus::Going) }), "invalid_number_of_guests");
        assert_eq!(refused(Rsvp { number_of_guests: u32::MAX, ..answer(&members, user(&reader), RsvpStatus::Interested) }), "invalid_number_of_guests");
        assert_eq!(refused(answer(&nobody_id(), user(&reader), RsvpStatus::Going)), "invalid_occasion_id");
        Ok(())
    });
}

#[test]
fn a_guest_changes_their_answer_with_its_token_and_a_new_name_is_looked_at_again() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = create_user(conn, "rsvp_rpc_guests");
        let date = open_event(conn, &host, Visibility::GlobalPublic, json!({ "allows_rsvps": true, "allows_anonymous_rsvps": true }));
        let made = upsert_rsvp(answer(&date, guest("Ann", None), RsvpStatus::Going), &None, conn)?;
        assert_eq!(made.moderation(), Moderation::Pending);
        let token = token_of(&made);

        // The host lets them in.
        let approved = Rsvp { moderation: Moderation::Approved as i32, ..answer(&date, guest("Ann", Some(token.clone())), RsvpStatus::Going) };
        assert_eq!(upsert_rsvp(approved, &Some(&host), conn)?.moderation(), Moderation::Approved);

        // Another status needs no new look; another name does.
        let changed = upsert_rsvp(answer(&date, guest("Ann", Some(token.clone())), RsvpStatus::NotGoing), &None, conn)?;
        assert_eq!((changed.status(), changed.moderation()), (RsvpStatus::NotGoing, Moderation::Approved));
        let renamed = upsert_rsvp(answer(&date, guest("Bob", Some(token.clone())), RsvpStatus::Going), &None, conn)?;
        assert_eq!((renamed.moderation(), token_of(&renamed)), (Moderation::Pending, token.clone()));
        assert_eq!(renamed.id, made.id);

        // What an app this server doesn't know the words of sends reads as the mildest answer.
        let odd = Rsvp { status: 77, ..answer(&date, guest("Bob", Some(token)), RsvpStatus::Going) };
        assert_eq!(upsert_rsvp(odd, &None, conn)?.status(), RsvpStatus::Interested);
        Ok(())
    });
}

#[test]
fn the_host_decides_over_an_answer_without_changing_it() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = create_user(conn, "rsvp_rpc_decider");
        let reader = create_user(conn, "rsvp_rpc_decided");
        let photo = create_media(conn, Some(&reader), "image/png");
        update(users::table.find(reader.id)).set(users::avatar_media_id.eq(Some(photo.id))).execute(conn).unwrap();
        let info = json!({ "allows_rsvps": true, "default_rsvp_moderation": Moderation::Pending as i32 });
        let date = open_event(conn, &host, Visibility::GlobalPublic, info);
        let made = upsert_rsvp(Rsvp { public_note: "Yay".to_string(), ..answer(&date, user(&reader), RsvpStatus::Going) }, &Some(&reader), conn)?;
        assert_eq!(made.moderation(), Moderation::Pending);
        for (asked, got) in [
            (Moderation::Rejected, Moderation::Rejected),
            (Moderation::Pending, Moderation::Pending),
            (Moderation::Unmoderated, Moderation::Approved),
            (Moderation::Unknown, Moderation::Approved),
        ] {
            let request = Rsvp { moderation: asked as i32, public_note: "Nay".to_string(), ..answer(&date, user(&reader), RsvpStatus::NotGoing) };
            let decided = upsert_rsvp(request, &Some(&host), conn)?;
            assert_eq!((decided.moderation(), decided.status(), decided.public_note.as_str()), (got, RsvpStatus::Going, "Yay"));
        }
        Ok(())
    });
}

#[test]
fn whoever_may_see_an_event_sees_its_answers_and_notes_stay_between_guest_and_host() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        configure(conn, |_| {});
        let host = create_user(conn, "rsvp_rpc_seen");
        let host = grant_permissions(conn, &host, vec![Permission::ViewEvents]);
        let reader = create_user(conn, "rsvp_rpc_seer");
        let reader = grant_permissions(conn, &reader, vec![Permission::ViewEvents]);
        let info = json!({ "allows_rsvps": true, "allows_anonymous_rsvps": true, "hide_location_until_rsvp_approved": true });
        let date = open_event(conn, &host, Visibility::ServerPublic, info.clone());
        let noted = Rsvp { private_note: "Allergic to nuts".to_string(), ..answer(&date, guest("Ann", None), RsvpStatus::Going) };
        let token = token_of(&upsert_rsvp(noted, &None, conn)?);

        let ask = |token: Option<String>| GetRsvpsRequest { occasion_id: date.clone(), anonymous_attendee_auth_token: token };
        assert_eq!(message(get_rsvps(ask(None), &None, conn)), "permission_VIEW_EVENTS_required");
        // Waiting for the host, it is there only for the two of them.
        assert!(get_rsvps(ask(None), &Some(&reader), conn)?.rsvps.is_empty());
        let host_sees = get_rsvps(ask(None), &Some(&host), conn)?;
        assert_eq!(host_sees.rsvps[0].private_note, "Allergic to nuts");
        assert_eq!(host_sees.pending_count, 1);
        let reader_sees = get_rsvps(ask(Some(token)), &Some(&reader), conn)?;
        assert_eq!(reader_sees.rsvps[0].private_note, "Allergic to nuts");

        update(rsvps::table.filter(rsvps::occasion_id.eq(date.to_db_id().unwrap()))).set(rsvps::moderation.eq("APPROVED")).execute(conn).unwrap();
        let seen = get_rsvps(ask(None), &Some(&reader), conn)?;
        assert_eq!((seen.rsvps.len(), seen.rsvps[0].private_note.as_str()), (1, ""));

        for hidden in [Visibility::Private, Visibility::Limited] {
            let date = open_event(conn, &host, hidden, info.clone());
            let ask = || GetRsvpsRequest { occasion_id: date.clone(), ..Default::default() };
            assert!(get_rsvps(ask(), &Some(&host), conn).is_ok());
            assert_eq!(get_rsvps(ask(), &Some(&reader), conn).unwrap_err().code(), Code::PermissionDenied);
        }
        Ok(())
    });
}

#[test]
fn a_hidden_location_is_told_to_those_let_in() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let host = create_user(conn, "rsvp_rpc_secret");
        let reader = create_user(conn, "rsvp_rpc_let_in");
        let info = json!({ "allows_rsvps": true, "hide_location_until_rsvp_approved": true });
        let (row, _) = crate::tests::factories::create_event(
            conn,
            &host,
            EventOpts { info, visibility: Visibility::GlobalPublic, default_occasion: None, ..Default::default() },
        );
        let location = Location { uniformly_formatted_address: "The cellar".to_string(), ..Default::default() };
        let (date, _) = create_occasion(
            conn,
            &row,
            Some(&host),
            OccasionOpts { location: Some(serde_json::to_value(&location).unwrap()), ..Default::default() },
        );
        let date = date.post_id.to_proto_id();
        upsert_rsvp(answer(&date, user(&reader), RsvpStatus::Going), &Some(&reader), conn)?;
        let told = |conn: &mut PgPooledConnection, who: &models::User| {
            let request = GetRsvpsRequest { occasion_id: date.clone(), ..Default::default() };
            get_rsvps(request, &Some(who), conn).unwrap().hidden_location
        };
        assert_eq!(told(conn, &reader), None);
        assert_eq!(told(conn, &host), Some(location.clone()));
        let approve = Rsvp { moderation: Moderation::Approved as i32, ..answer(&date, user(&reader), RsvpStatus::Going) };
        upsert_rsvp(approve, &Some(&host), conn)?;
        assert_eq!(told(conn, &reader), Some(location));
        Ok(())
    });
}
