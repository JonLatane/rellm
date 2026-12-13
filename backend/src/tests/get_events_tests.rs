//! Specs for `rpcs::events::get_events`, covering every branch of the `match` in `get_events()`
//! plus the visibility/moderation rules baked into `query_visible_events!` (see the macro in
//! `get_events.rs`). The one rule that's easy to miss reading the RPC in isolation: an event's
//! overall visibility is the *intersection* of its container `Event` post's
//! visibility/moderation and each individual `Occasion`'s own post's - `query_visible_events!`
//! filters on both independently (see `requires_both_container_and_occasion_post_to_pass`, below).
//!
//! Each test opens its own connection to `TEST_DATABASE_URL` and runs entirely inside a
//! `test_transaction`, so nothing here is ever committed - tests are free to create users,
//! events, groups, etc. via `crate::tests::factories` without any cleanup step.

use std::time::{Duration, SystemTime};

use diesel::prelude::*;
use tonic::{Code, Status};

use crate::marshaling::*;
use crate::protos::*;
use crate::rpcs::get_events;
use crate::schema::posts;
use crate::tests::factories::*;

fn ids(response: &GetEventsResponse) -> Vec<String> {
    response
        .events
        .iter()
        .map(|e| e.post.as_ref().unwrap().id.clone())
        .collect()
}

fn ago(seconds: u64) -> SystemTime {
    SystemTime::now() - Duration::from_secs(seconds)
}

fn from_now(seconds: u64) -> SystemTime {
    SystemTime::now() + Duration::from_secs(seconds)
}

/// Creates a single-occasion event: a `PostContext::Event` container post/`Event`, plus one
/// `PostContext::Occasion` post/`Occasion`. `event_opts`/`occasion_opts` each default
/// to `ServerPublic`/`Unmoderated` (see `EventOpts`/`OccasionOpts`) - tests override
/// whichever side (container vs. occasion) they're actually exercising.
fn create_simple_event(
    conn: &mut crate::db_connection::PgPooledConnection,
    author: &crate::models::User,
    event_opts: EventOpts,
    occasion_opts: OccasionOpts,
) -> (crate::models::Event, crate::models::Occasion) {
    let (event, _event_post) = create_event(
        conn,
        author,
        EventOpts {
            default_occasion: None,
            ..event_opts
        },
    );
    let (occasion, _occasion_post) =
        create_occasion(conn, &event, Some(author), occasion_opts);
    (event, occasion)
}

mod get_by_event_id {
    use super::*;

    #[test]
    fn found_returns_public_event() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbei_author1");
            let (event, _occasion) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    post_id: Some(event.post_id.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            assert_eq!(response.events[0].occasions.len(), 1);
            Ok(())
        });
    }

    #[test]
    fn not_found_for_nonexistent_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let result = get_events(
                GetEventsRequest {
                    post_id: Some(999_999_999i64.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            );

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::NotFound);
            assert_eq!(err.message(), "event_not_found");
            Ok(())
        });
    }

    #[test]
    fn invalid_id_format() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let result = get_events(
                GetEventsRequest {
                    post_id: Some("not-valid-base58!!".to_string()),
                    ..Default::default()
                },
                &None,
                conn,
            );

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            // `post_id` now covers what the old, separate `event_id` field used to (see
            // `not_found_for_nonexistent_id`'s own comment) -- it decodes via the standard
            // `to_db_id_or_err("post_id")` convention (`"invalid_id:{field}"`), not the bespoke
            // `"post_id_invalid"` message `get_event_by_id`'s direct `event_id` path used to emit.
            assert_eq!(err.message(), "invalid_id:post_id");
            Ok(())
        });
    }

    /// `query_visible_events!` filters on the container `Event` post's visibility *and* the
    /// `Occasion`'s own post's visibility as two independent `.filter(...)` calls (i.e.
    /// ANDed) - so a `Private` container post hides the event even when its occasion post is
    /// `GlobalPublic`, and vice versa. Only when both sides pass (or the requester is the author)
    /// is the event visible.
    #[test]
    fn requires_both_container_and_occasion_post_to_pass() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbei_author2");
            let stranger = create_user(conn, "gbei_stranger2");

            let (private_container_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::Private,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (private_occasion_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::Private,
                    ..Default::default()
                },
            );

            for event in [&private_container_event, &private_occasion_event] {
                let hidden = get_events(
                    GetEventsRequest {
                        post_id: Some(event.post_id.to_proto_id()),
                        ..Default::default()
                    },
                    &Some(&stranger),
                    conn,
                );
                assert_eq!(hidden.unwrap_err().code(), Code::NotFound);

                let visible_to_author = get_events(
                    GetEventsRequest {
                        post_id: Some(event.post_id.to_proto_id()),
                        ..Default::default()
                    },
                    &Some(&author),
                    conn,
                )?;
                assert_eq!(ids(&visible_to_author), vec![event.post_id.to_proto_id()]);
            }
            Ok(())
        });
    }
}

/// A date's own post is moderated apart from its series: a rejected date drops out of the
/// event for everyone but its author and the series' owner, and the approved ones stay.
mod rejected_occasions {
    use super::*;

    #[test]
    fn a_rejected_date_is_hidden_from_other_readers() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let owner = create_user(conn, "gbei_ro_owner");
            let stranger = create_user(conn, "gbei_ro_stranger");
            let (event, _approved) = create_simple_event(
                conn,
                &owner,
                EventOpts::default(),
                OccasionOpts::default(),
            );
            let (rejected, _) = create_occasion(
                conn,
                &event,
                Some(&owner),
                OccasionOpts {
                    moderation: Moderation::Rejected,
                    ..Default::default()
                },
            );
            let ask = |user: &crate::models::User, conn: &mut _| {
                get_events(
                    GetEventsRequest {
                        post_id: Some(event.post_id.to_proto_id()),
                        ..Default::default()
                    },
                    &Some(user),
                    conn,
                )
            };
            let seen = ask(&stranger, conn)?;
            assert_eq!(seen.events[0].occasions.len(), 1);
            assert!(seen.events[0]
                .occasions
                .iter()
                .all(|o| o.post.as_ref().unwrap().id != rejected.post_id.to_proto_id()));
            let owners = ask(&owner, conn)?;
            assert_eq!(owners.events[0].occasions.len(), 2);
            Ok(())
        });
    }
}

mod get_by_occasion_id {
    use super::*;

    #[test]
    fn resolves_to_the_parent_event() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbii_author1");
            let (event, occasion) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    post_id: Some(occasion.post_id.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn not_found_for_nonexistent_occasion_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let result = get_events(
                GetEventsRequest {
                    post_id: Some(999_999_999i64.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            );

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::NotFound);
            // Same message as `get_by_event_id::not_found_for_nonexistent_id` -- `post_id` no
            // longer distinguishes an Event's own post from one of its Occasions' posts, so
            // there's no way (or need) to tell the two "not found" cases apart in the response.
            assert_eq!(err.message(), "event_not_found");
            Ok(())
        });
    }
}

mod get_by_post_id {
    use super::*;

    #[test]
    fn resolves_via_container_post_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbpi_author1");
            let (event, event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    post_id: Some(event_post.id.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn resolves_via_occasion_post_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbpi_author2");
            let (event, _event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (_occasion, occasion_post) = create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    post_id: Some(occasion_post.id.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn not_found_for_nonexistent_post_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let result = get_events(
                GetEventsRequest {
                    post_id: Some(999_999_999i64.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            );

            assert_eq!(result.unwrap_err().code(), Code::NotFound);
            Ok(())
        });
    }
}

/// Specs for `GetEventsRequest.occasion_post_ids` (`get_events_by_occasion_post_ids` in
/// `get_events.rs`) -- the Starred panel's batch lookup, keyed on `Occasion` Post ids
/// specifically (unlike `post_id`/`get_by_post_id`, above, which also accepts the container
/// `Event`'s own post id). Unlike every other branch of `get_events`, this one is a *batch*
/// lookup -- an id that doesn't resolve (nonexistent or invisible) is silently dropped from the
/// response rather than erroring the whole request, and a request with no ids at all doesn't
/// enter this branch (see `get_events`'s own `if !request.occasion_post_ids.is_empty()`
/// guard) -- both mirror how a caller (e.g. `Shared.StarredPanel`) would resolve a mixed batch of
/// starred post ids, some of which may not be `Occasion` posts at all.
mod get_by_occasion_post_ids {
    use super::*;

    #[test]
    fn resolves_via_occasion_post_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbipi_author1");
            let (event, _event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (_occasion, occasion_post) = create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![occasion_post.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            assert_eq!(response.events[0].occasions.len(), 1);
            Ok(())
        });
    }

    /// `post_id`/`get_by_post_id` resolves either the container `Event`'s own post id or an
    /// `Occasion`'s -- `occasion_post_ids` only ever resolves the latter (see the
    /// field's own doc comment in `events.proto`), so a container post id here should resolve to
    /// nothing at all rather than falling back to it.
    #[test]
    fn ignores_container_post_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbipi_author2");
            let (event, event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![event_post.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert!(response.events.is_empty());
            Ok(())
        });
    }

    /// A recurring `Event` (several `Occasion`s) requested by just one of its occasions'
    /// post ids should come back scoped to that one occasion -- not every sibling occasion of the
    /// same `Event`, unlike `get_by_event_id`/`get_by_occasion_id` (which intentionally return the
    /// whole parent `Event` for the single-event detail page's date-picker strip; see this
    /// module's own doc comment and `get_events_by_occasion_post_ids`'s doc in `get_events.rs`).
    #[test]
    fn scopes_to_only_the_requested_occasion() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbipi_author3");
            let (event, _event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (_occasion1, occasion1_post) = create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: from_now(3600),
                    ends_at: from_now(7200),
                    ..Default::default()
                },
            );
            create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: from_now(10_800),
                    ends_at: from_now(14_400),
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![occasion1_post.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            assert_eq!(response.events[0].occasions.len(), 1);
            assert_eq!(
                response.events[0].occasions[0]
                    .post
                    .as_ref()
                    .map(|p| p.id.clone()),
                Some(occasion1_post.id.to_proto_id())
            );
            Ok(())
        });
    }

    #[test]
    fn resolves_multiple_ids_across_different_events() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbipi_author4");
            let (event1, _event1_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (_occasion1, occasion1_post) = create_occasion(
                conn,
                &event1,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (event2, _event2_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (_occasion2, occasion2_post) = create_occasion(
                conn,
                &event2,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![
                        occasion1_post.id.to_proto_id(),
                        occasion2_post.id.to_proto_id(),
                    ],
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            let mut returned_ids = ids(&response);
            returned_ids.sort();
            let mut expected_ids = vec![event1.post_id.to_proto_id(), event2.post_id.to_proto_id()];
            expected_ids.sort();
            assert_eq!(returned_ids, expected_ids);
            Ok(())
        });
    }

    /// A batch lookup shouldn't error out just because one of the requested ids doesn't resolve
    /// (nonexistent, or malformed/non-numeric) -- it's silently dropped from the response, unlike
    /// every other single-id `get_events` branch (`get_by_event_id`/`get_by_occasion_id`/
    /// `get_by_post_id`, above), which each return `NotFound`/`InvalidArgument` for exactly that
    /// case. A caller resolving a batch of starred post ids (some maybe already deleted server-side)
    /// just wants back whichever of them still exist.
    #[test]
    fn silently_skips_ids_that_do_not_resolve() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let response = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![
                        999_999_999i64.to_proto_id(),
                        "not-valid-base58!!".to_string(),
                    ],
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert!(response.events.is_empty());
            Ok(())
        });
    }

    /// Mirrors `get_by_event_id`'s own `requires_both_container_and_occasion_post_to_pass`:
    /// `query_visible_events!` (which this branch reuses unmodified, just with an extra
    /// `occasions::post_id` filter -- see `get_events_by_occasion_post_ids`'s doc) ANDs the
    /// container `Event` post's visibility with the requested `Occasion`'s own post
    /// visibility, so either one being `Private` hides the event from a stranger even though the
    /// other side is `GlobalPublic`.
    #[test]
    fn respects_visibility_of_both_container_and_occasion_post() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gbipi_author5");
            let stranger = create_user(conn, "gbipi_stranger5");

            let (_private_container_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::Private,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (public_event, _public_event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (_private_occasion, private_occasion_post) = create_occasion(
                conn,
                &public_event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::Private,
                    ..Default::default()
                },
            );

            let hidden = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![private_occasion_post.id.to_proto_id()],
                    ..Default::default()
                },
                &Some(&stranger),
                conn,
            )?;
            assert!(hidden.events.is_empty());

            let visible_to_author = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![private_occasion_post.id.to_proto_id()],
                    ..Default::default()
                },
                &Some(&author),
                conn,
            )?;
            assert_eq!(ids(&visible_to_author), vec![public_event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn empty_ids_do_not_enter_this_branch() {
        // An empty `occasion_post_ids` falls through to the default listing branch (see
        // `get_events`'s own `if !request.occasion_post_ids.is_empty()` guard) rather than
        // this one -- asserted indirectly here: requesting with an explicit empty vec must not
        // error, same as the default "list accessible events" behavior would for an
        // unauthenticated caller with nothing to see.
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let response = get_events(
                GetEventsRequest {
                    occasion_post_ids: vec![],
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert!(response.events.is_empty());
            Ok(())
        });
    }
}

mod get_user_events {
    use super::*;

    #[test]
    fn scopes_to_that_authors_events() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author1 = create_user(conn, "gue_author1");
            let author2 = create_user(conn, "gue_author2");
            let (event1, _) = create_simple_event(
                conn,
                &author1,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_simple_event(
                conn,
                &author2,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    author_user_id: Some(author1.id.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![event1.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn respects_visibility_of_other_users_events() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "gue_author3");
            let (public_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            let (private_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::Private,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::Private,
                    ..Default::default()
                },
            );

            let anon_response = get_events(
                GetEventsRequest {
                    author_user_id: Some(author.id.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )?;
            assert_eq!(ids(&anon_response), vec![public_event.post_id.to_proto_id()]);

            let self_response = get_events(
                GetEventsRequest {
                    author_user_id: Some(author.id.to_proto_id()),
                    ..Default::default()
                },
                &Some(&author),
                conn,
            )?;
            let mut self_ids = ids(&self_response);
            self_ids.sort();
            let mut expected = vec![
                public_event.post_id.to_proto_id(),
                private_event.post_id.to_proto_id(),
            ];
            expected.sort();
            assert_eq!(self_ids, expected);
            Ok(())
        });
    }
}

mod get_group_events {
    use super::*;

    #[test]
    fn missing_group_id_is_invalid_argument() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let err = get_events(
                GetEventsRequest {
                    listing_type: EventListingType::GroupEvents as i32,
                    ..Default::default()
                },
                &None,
                conn,
            )
            .unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            Ok(())
        });
    }

    #[test]
    fn nonexistent_group_is_not_found() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let err = get_events(
                GetEventsRequest {
                    listing_type: EventListingType::GroupEvents as i32,
                    group_id: Some(999_999_999i64.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )
            .unwrap_err();
            assert_eq!(err.code(), Code::NotFound);
            assert_eq!(err.message(), "group_not_found");
            Ok(())
        });
    }

    #[test]
    fn permission_denied_for_private_group_non_member() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let group = create_group(conn, "ge-private1", GroupOpts::default());
            let stranger = create_user(conn, "ge_stranger1");

            let err = get_events(
                GetEventsRequest {
                    listing_type: EventListingType::GroupEvents as i32,
                    group_id: Some(group.id.to_proto_id()),
                    ..Default::default()
                },
                &Some(&stranger),
                conn,
            )
            .unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            Ok(())
        });
    }

    #[test]
    fn returns_events_shared_to_the_group_with_passing_moderation() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "ge_author2");
            let group = create_group(
                conn,
                "ge-public2",
                GroupOpts {
                    non_member_permissions: vec![Permission::ViewPosts],
                },
            );
            let (approved_event, approved_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_occasion(
                conn,
                &approved_event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_group_post(conn, &approved_post, &group, &author, Moderation::Approved);

            let (pending_event, pending_post) = create_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_occasion(
                conn,
                &pending_event,
                Some(&author),
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_group_post(conn, &pending_post, &group, &author, Moderation::Pending);

            let response = get_events(
                GetEventsRequest {
                    listing_type: EventListingType::GroupEvents as i32,
                    group_id: Some(group.id.to_proto_id()),
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            assert_eq!(ids(&response), vec![approved_event.post_id.to_proto_id()]);
            Ok(())
        });
    }
}

mod default_listing {
    use super::*;

    #[test]
    fn orders_by_starts_at() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dl_author1");
            let (later_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: from_now(7200),
                    ends_at: from_now(10800),

                    ..Default::default()
                },
            );
            let (sooner_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: from_now(60),
                    ends_at: from_now(120),

                    ..Default::default()
                },
            );

            let response = get_events(GetEventsRequest::default(), &None, conn)?;

            assert_eq!(
                ids(&response),
                vec![sooner_event.post_id.to_proto_id(), later_event.post_id.to_proto_id()]
            );
            Ok(())
        });
    }

    /// `time_filter.ends_after` filters on `occasions.ends_at` directly (see
    /// `query_visible_events!`'s `.filter(occasions::ends_at.gt(ends_after))`) - an
    /// occasion that already ended before the given cutoff is excluded even though its `Event`
    /// itself is otherwise fully visible.
    #[test]
    fn excludes_occasions_ending_before_the_time_filters_ends_after() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dl_author2");
            let (past_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: ago(7200),
                    ends_at: ago(3600),

                    ..Default::default()
                },
            );
            let (future_event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: from_now(3600),
                    ends_at: from_now(7200),

                    ..Default::default()
                },
            );

            let response = get_events(
                GetEventsRequest {
                    time_filter: Some(TimeFilter {
                        ends_after: Some(SystemTime::now().to_proto()),
                        ..Default::default()
                    }),
                    ..Default::default()
                },
                &None,
                conn,
            )?;

            let response_ids = ids(&response);
            assert!(response_ids.contains(&future_event.post_id.to_proto_id()));
            assert!(!response_ids.contains(&past_event.post_id.to_proto_id()));
            Ok(())
        });
    }

    #[test]
    fn limited_event_visible_to_follower_only() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let follower = create_user(conn, "dl_follower3");
            let followed = create_user(conn, "dl_followed3");
            let stranger = create_user(conn, "dl_stranger3");
            create_follow(conn, &follower, &followed);

            let (limited_event, _) = create_simple_event(
                conn,
                &followed,
                EventOpts {
                    visibility: Visibility::Limited,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::Limited,
                    ..Default::default()
                },
            );

            let visible = get_events(GetEventsRequest::default(), &Some(&follower), conn)?;
            assert_eq!(ids(&visible), vec![limited_event.post_id.to_proto_id()]);

            let hidden = get_events(GetEventsRequest::default(), &Some(&stranger), conn)?;
            assert!(ids(&hidden).is_empty());
            Ok(())
        });
    }
}

/// Specs for `EVENT_TEXT_SEARCH` (`get_search_events` in `get_events.rs`) - mirrors
/// `get_posts_tests::text_search` closely, but additionally covers matching via the parent
/// `Event`'s own Post (not just the `Occasion`'s own Post) and still respecting the request's
/// `time_filter` alongside `search_text`.
mod text_search {
    use super::*;

    fn search(
        conn: &mut crate::db_connection::PgPooledConnection,
        search_text: Option<&str>,
        author_user_id: Option<String>,
        time_filter: Option<TimeFilter>,
        user: &Option<&crate::models::User>,
    ) -> Result<GetEventsResponse, Status> {
        get_events(
            GetEventsRequest {
                listing_type: EventListingType::EventTextSearch as i32,
                search_text: search_text.map(str::to_string),
                author_user_id,
                time_filter,
                ..Default::default()
            },
            user,
            conn,
        )
    }

    #[test]
    fn missing_search_text_is_invalid_argument() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let err = search(conn, None, None, None, &None).unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            assert_eq!(err.message(), "search_text_required");
            Ok(())
        });
    }

    #[test]
    fn blank_search_text_is_invalid_argument() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let err = search(conn, Some("   "), None, None, &None).unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            assert_eq!(err.message(), "search_text_required");
            Ok(())
        });
    }

    #[test]
    fn matches_occasion_post_title() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "search_occasion_title_author");
            let (event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("Recurring Meetup".to_string()),
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("A one-off about xylophones".to_string()),
                    ..Default::default()
                },
            );

            let response = search(conn, Some("xylophones"), None, None, &None)?;
            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    /// The occasion's own Post rarely overrides its parent Event's title/content (see
    /// `Components.Events.meaningfulPost`) - searching the *Event's* title must still find it.
    #[test]
    fn matches_parent_event_post_title() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "search_event_title_author");
            let (event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("Farmers Market".to_string()),
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = search(conn, Some("farmers"), None, None, &None)?;
            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn matches_author_username() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "zzyzxevtauthor");
            let (event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = search(conn, Some("zzyzxevtauthor"), None, None, &None)?;
            assert_eq!(ids(&response), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn scoped_by_author_user_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author1 = create_user(conn, "search_evt_scope_author1");
            let author2 = create_user(conn, "search_evt_scope_author2");
            let (event1, _) = create_simple_event(
                conn,
                &author1,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("wobblefest from author1".to_string()),
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            create_simple_event(
                conn,
                &author2,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("wobblefest from author2".to_string()),
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );

            let response = search(
                conn,
                Some("wobblefest"),
                Some(author1.id.to_proto_id()),
                None,
                &None,
            )?;
            assert_eq!(ids(&response), vec![event1.post_id.to_proto_id()]);
            Ok(())
        });
    }

    // `query_visible_events!`'s default `ends_after` (used when `time_filter` is omitted
    // entirely) is a near-epoch fallback, not "now" - see that macro's own doc - so this drives
    // both windows via an explicit `time_filter` rather than relying on the default to exclude an
    // already-ended occasion.
    #[test]
    fn respects_time_filter() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "search_evt_time_author");
            let (event, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("wigglecon".to_string()),
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: ago(7200),
                    ends_at: ago(3600),
                    ..Default::default()
                },
            );

            // "Ends after now" excludes an occasion that already ended an hour ago.
            let excluded = search(
                conn,
                Some("wigglecon"),
                None,
                Some(TimeFilter {
                    ends_after: Some(SystemTime::now().to_proto()),
                    ..Default::default()
                }),
                &None,
            )?;
            assert!(ids(&excluded).is_empty());

            // "Ends after 2 hours ago" (before the occasion's own ends_at) includes it.
            let included = search(
                conn,
                Some("wigglecon"),
                None,
                Some(TimeFilter {
                    ends_after: Some(ago(7200).to_proto()),
                    ..Default::default()
                }),
                &None,
            )?;
            assert_eq!(ids(&included), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    /// Results are ordered by match quality first (title, weight 'A', outranks a mere content
    /// mention, weight 'B'), falling back to recency - mirrors
    /// `get_posts_tests::text_search::orders_by_relevance_before_recency`.
    #[test]
    fn orders_by_relevance_before_recency() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "search_evt_relevance_author");
            let (title_match, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("gerbilmongoose special".to_string()),
                    starts_at: from_now(600),
                    ends_at: from_now(1200),
                    ..Default::default()
                },
            );
            let (content_match, _) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    starts_at: from_now(10),
                    ends_at: from_now(20),
                    ..Default::default()
                },
            );
            diesel::update(posts::table.filter(posts::id.eq(content_match.post_id)))
                .set(posts::content.eq("an event that mentions gerbilmongoose in passing"))
                .execute(conn)
                .expect("failed to update test post content");

            let response = search(conn, Some("gerbilmongoose"), None, None, &None)?;

            assert_eq!(
                ids(&response),
                vec![title_match.post_id.to_proto_id(), content_match.post_id.to_proto_id()]
            );
            Ok(())
        });
    }

    /// `occasions.search_text` is a denormalized column kept in sync by triggers (see
    /// `backend/migrations/2026-07-30-170000_add_search_text_to_occasions`) - editing
    /// either the occasion's own Post or its parent Event's Post *after* creation must still be
    /// searchable, not just the text present at insert time.
    #[test]
    fn editing_a_posts_title_after_creation_updates_search_text() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "search_evt_edit_author");
            let (event, occasion) = create_simple_event(
                conn,
                &author,
                EventOpts {
                    visibility: Visibility::GlobalPublic,
                    title: Some("Book Club".to_string()),
                    ..Default::default()
                },
                OccasionOpts {
                    visibility: Visibility::GlobalPublic,
                    ..Default::default()
                },
            );
            assert!(search(conn, Some("wobbledoo"), None, None, &None)?
                .events
                .is_empty());

            // Editing the occasion's own Post.
            diesel::update(posts::table.filter(posts::id.eq(occasion.post_id)))
                .set(posts::title.eq("Wobbledoo Chapter"))
                .execute(conn)
                .expect("failed to update test occasion post title");
            let via_occasion_edit = search(conn, Some("wobbledoo"), None, None, &None)?;
            assert_eq!(ids(&via_occasion_edit), vec![event.post_id.to_proto_id()]);

            // Editing the parent Event's own Post.
            diesel::update(posts::table.filter(posts::id.eq(event.post_id)))
                .set(posts::title.eq("Fizzbuzz Society"))
                .execute(conn)
                .expect("failed to update test event post title");
            let via_event_edit = search(conn, Some("fizzbuzz"), None, None, &None)?;
            assert_eq!(ids(&via_event_edit), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }
}

mod excluded_author_user_ids {
    use super::*;

    fn public_event(
        conn: &mut crate::db_connection::PgPooledConnection,
        author: &crate::models::User,
        title: &str,
    ) -> crate::models::Event {
        create_simple_event(
            conn,
            author,
            EventOpts {
                visibility: Visibility::GlobalPublic,
                title: Some(title.to_string()),
                ..Default::default()
            },
            OccasionOpts {
                visibility: Visibility::GlobalPublic,
                ..Default::default()
            },
        )
        .0
    }

    #[test]
    fn default_listing_omits_excluded_authors() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let kept = create_user(conn, "excl_events_kept");
            let dropped = create_user(conn, "excl_events_dropped");
            let kept_event = public_event(conn, &kept, "kept excl event");
            let dropped_event = public_event(conn, &dropped, "dropped excl event");

            let all = get_events(GetEventsRequest::default(), &None, conn)?;
            assert!(ids(&all).contains(&dropped_event.post_id.to_proto_id()));

            let response = get_events(
                GetEventsRequest {
                    excluded_author_user_ids: vec![dropped.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;
            assert!(ids(&response).contains(&kept_event.post_id.to_proto_id()));
            assert!(!ids(&response).contains(&dropped_event.post_id.to_proto_id()));
            Ok(())
        });
    }

    #[test]
    fn several_authors_can_be_excluded_at_once() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let kept = create_user(conn, "excl_events_multi_kept");
            let dropped1 = create_user(conn, "excl_events_multi_dropped1");
            let dropped2 = create_user(conn, "excl_events_multi_dropped2");
            let kept_event = public_event(conn, &kept, "kept multi event");
            let dropped_event1 = public_event(conn, &dropped1, "dropped multi event 1");
            let dropped_event2 = public_event(conn, &dropped2, "dropped multi event 2");

            let response = get_events(
                GetEventsRequest {
                    excluded_author_user_ids: vec![
                        dropped1.id.to_proto_id(),
                        dropped2.id.to_proto_id(),
                    ],
                    ..Default::default()
                },
                &None,
                conn,
            )?;
            let result_ids = ids(&response);
            assert!(result_ids.contains(&kept_event.post_id.to_proto_id()));
            assert!(!result_ids.contains(&dropped_event1.post_id.to_proto_id()));
            assert!(!result_ids.contains(&dropped_event2.post_id.to_proto_id()));
            Ok(())
        });
    }

    #[test]
    fn text_search_omits_excluded_authors() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let kept = create_user(conn, "excl_evt_search_kept");
            let dropped = create_user(conn, "excl_evt_search_dropped");
            let kept_event = public_event(conn, &kept, "quuxevtexcl from kept");
            let dropped_event = public_event(conn, &dropped, "quuxevtexcl from dropped");

            let response = get_events(
                GetEventsRequest {
                    listing_type: EventListingType::EventTextSearch as i32,
                    search_text: Some("quuxevtexcl".to_string()),
                    excluded_author_user_ids: vec![dropped.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;
            assert_eq!(ids(&response), vec![kept_event.post_id.to_proto_id()]);
            assert!(!ids(&response).contains(&dropped_event.post_id.to_proto_id()));
            Ok(())
        });
    }

    #[test]
    fn author_listing_omits_excluded_authors() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "excl_evt_author_listing");
            let other = create_user(conn, "excl_evt_author_listing_other");
            let event = public_event(conn, &author, "author listing event");

            let excluded = get_events(
                GetEventsRequest {
                    author_user_id: Some(author.id.to_proto_id()),
                    excluded_author_user_ids: vec![author.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;
            assert!(excluded.events.is_empty());

            let kept = get_events(
                GetEventsRequest {
                    author_user_id: Some(author.id.to_proto_id()),
                    excluded_author_user_ids: vec![other.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;
            assert_eq!(ids(&kept), vec![event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn group_listing_omits_excluded_authors() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let kept = create_user(conn, "excl_evt_group_kept");
            let dropped = create_user(conn, "excl_evt_group_dropped");
            let group = create_group(
                conn,
                "excl-evt-group",
                GroupOpts {
                    non_member_permissions: vec![Permission::ViewPosts],
                },
            );
            let mut group_event = |author: &crate::models::User| {
                let (event, post) = create_event(
                    conn,
                    author,
                    EventOpts {
                        visibility: Visibility::GlobalPublic,
                        ..Default::default()
                    },
                );
                create_occasion(
                    conn,
                    &event,
                    Some(author),
                    OccasionOpts {
                        visibility: Visibility::GlobalPublic,
                        ..Default::default()
                    },
                );
                create_group_post(conn, &post, &group, author, Moderation::Approved);
                event
            };
            let kept_event = group_event(&kept);
            group_event(&dropped);

            let response = get_events(
                GetEventsRequest {
                    listing_type: EventListingType::GroupEvents as i32,
                    group_id: Some(group.id.to_proto_id()),
                    excluded_author_user_ids: vec![dropped.id.to_proto_id()],
                    ..Default::default()
                },
                &None,
                conn,
            )?;
            assert_eq!(ids(&response), vec![kept_event.post_id.to_proto_id()]);
            Ok(())
        });
    }

    #[test]
    fn malformed_id_is_invalid_argument() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let result = get_events(
                GetEventsRequest {
                    excluded_author_user_ids: vec!["not a real id!".to_string()],
                    ..Default::default()
                },
                &None,
                conn,
            );
            assert_eq!(result.unwrap_err().code(), Code::InvalidArgument);
            Ok(())
        });
    }
}
