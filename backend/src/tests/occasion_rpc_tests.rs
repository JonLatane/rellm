//! Specs for the standalone RPCs `update_event` was split into (see `rpcs/events/`):
//! `update_event_details`, `create_new_occasions`, `update_occasions`, and
//! `delete_removed_occasions`. `update_event_tests` already exercises the combined
//! behavior (via `update_event`, which now just drives these four in sequence); these specs
//! instead call each one directly, covering:
//! - each RPC only touches the slice of an `Event` its name promises (not, e.g., `UpdateOccasions`
//!   accidentally creating an occasion it didn't find a match for).
//! - the authorization check every occasion-mutating RPC now needs, now that they're reachable on
//!   their own instead of only as a side effect of `update_event`'s `UpdatePost` call on the
//!   event's own Post (see `event_permissions.rs`'s doc comment for why this wasn't needed before).

use diesel::prelude::*;
use tonic::Status;

use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::{
    create_new_occasions, delete_occasion, delete_removed_occasions, update_event_details,
    update_occasions,
};
use crate::schema::{occasions, posts};
use crate::tests::factories::*;

fn occasion_row(
    conn: &mut crate::db_connection::PgPooledConnection,
    id: i64,
) -> Option<models::Occasion> {
    occasions::table
        .select(models::OCCASION_COLUMNS)
        .filter(occasions::post_id.eq(id))
        .first::<models::Occasion>(conn)
        .ok()
}

fn post_row(conn: &mut crate::db_connection::PgPooledConnection, id: i64) -> models::Post {
    posts::table
        .select(models::POST_COLUMNS)
        .filter(posts::id.eq(id))
        .first::<models::Post>(conn)
        .expect("post should exist")
}

mod update_event_details_specs {
    use super::*;

    #[test]
    fn updates_event_info_and_its_own_post_without_touching_occasions() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "uedt_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, event_post) = create_event(conn, &author, EventOpts::default());
            let (occasion, _) = get_occasions(conn, event.post_id);

            let updated = update_event_details(
                Event {
                    post: Some(Post {
                        id: event_post.id.to_proto_id(),
                        title: Some("New Title".to_string()),
                        visibility: Visibility::ServerPublic as i32,
                        ..Default::default()
                    }),
                    info: Some(EventInfo {
                        allows_rsvps: Some(true),
                        ..Default::default()
                    }),
                    ..Default::default()
                },
                &author,
                conn,
            )
            .expect("update_event_details should succeed");

            assert_eq!(
                post_row(conn, event_post.id).title,
                Some("New Title".to_string())
            );
            assert_eq!(updated.occasions.len(), 1);
            assert_eq!(
                updated.occasions[0].post.as_ref().unwrap().id,
                occasion.post_id.to_proto_id(),
                "the untouched occasion should still be present"
            );

            Ok(())
        });
    }

    #[test]
    fn requires_an_associated_post() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "uedt_nopost_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (_event, _event_post) = create_event(conn, &author, EventOpts::default());

            let err = update_event_details(
                Event {
                    post: None,
                    ..Default::default()
                },
                &author,
                conn,
            )
            .unwrap_err();
            // `event_post_id` (the request's own `post`-derived identity check, called before
            // `update_event_details_impl` ever runs) now rejects a post-less request first --
            // `update_event_details_impl`'s own "event must contain associated post" check further
            // downstream is unreachable through this RPC, kept only as a defensive fallback for any
            // future direct caller of that `_impl` function.
            assert_eq!(err.message(), "post_required");

            Ok(())
        });
    }

    #[test]
    fn a_non_owner_without_moderation_permissions_cannot_update_event_details() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "uedt_owner");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let stranger = create_user(conn, "uedt_stranger");
            let (_event, event_post) = create_event(conn, &author, EventOpts::default());

            let err = update_event_details(
                Event {
                    post: Some(Post {
                        id: event_post.id.to_proto_id(),
                        title: Some("Hijacked".to_string()),
                        visibility: Visibility::ServerPublic as i32,
                        ..Default::default()
                    }),
                    ..Default::default()
                },
                &stranger,
                conn,
            )
            .unwrap_err();
            assert_ne!(err.message(), "");
            assert_eq!(
                post_row(conn, event_post.id).title,
                Some("Test Post".to_string()),
                "the post should be untouched"
            );

            Ok(())
        });
    }
}

mod create_new_occasions_specs {
    use super::*;

    #[test]
    fn creates_only_the_occasions_that_dont_already_exist_on_the_event() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "cnei_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, event_post) = create_event(conn, &author, EventOpts {
                    default_occasion: None,
                    ..Default::default()
                });
            let (existing, _) =
                create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            let new_starts_at = whole_second_instant(3600);
            let new_ends_at = whole_second_instant(7200);

            let updated = create_new_occasions(
                Event {
                    post: Some(Post {
                        id: event_post.id.to_proto_id(),
                        ..Default::default()
                    }),
                    occasions: vec![
                        // Matches `existing` -- should be ignored (not duplicated).
                        Occasion {
                            post: Some(Post {
                                id: existing.post_id.to_proto_id(),
                                ..Default::default()
                            }),
                            starts_at: Some(whole_second_instant(1).to_proto()),
                            ends_at: Some(whole_second_instant(2).to_proto()),
                            ..Default::default()
                        },
                        // No id -- should be created.
                        Occasion {
                            starts_at: Some(new_starts_at.to_proto()),
                            ends_at: Some(new_ends_at.to_proto()),
                            post: Some(Post {
                                visibility: Visibility::ServerPublic as i32,
                                ..Default::default()
                            }),
                            ..Default::default()
                        },
                    ],
                    ..Default::default()
                },
                &author,
                conn,
            )
            .expect("create_new_occasions should succeed");

            assert_eq!(updated.occasions.len(), 2, "1 pre-existing + 1 created");
            let total: i64 = occasions::table
                .filter(occasions::event_id.eq(event.post_id))
                .count()
                .get_result(conn)
                .unwrap();
            assert_eq!(total, 2);

            let existing_row = occasion_row(conn, existing.post_id).unwrap();
            assert_eq!(
                existing_row.starts_at, existing.starts_at,
                "the already-existing occasion should be untouched, not updated to the request's values"
            );

            let created_id = updated
                .occasions
                .iter()
                .map(|i| i.post.as_ref().unwrap().id.to_db_id().unwrap())
                .find(|id| *id != existing.post_id)
                .expect("the newly-created occasion should be present");
            let created_row = occasion_row(conn, created_id).unwrap();
            assert_eq!(created_row.starts_at, new_starts_at);
            assert_eq!(created_row.ends_at, new_ends_at);

            let author = models::get_user(author.id, conn)?;
            assert_eq!(author.occasion_count, 2);

            Ok(())
        });
    }

    #[test]
    fn a_non_owner_without_moderation_permissions_cannot_create_occasions() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "cnei_owner");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let stranger = create_user(conn, "cnei_stranger");
            let (event, _) = create_event(
                conn,
                &author,
                EventOpts {
                    default_occasion: None,
                    ..Default::default()
                },
            );

            let err = create_new_occasions(
                Event {
                    post: Some(Post {
                        id: event.post_id.to_proto_id(),
                        ..Default::default()
                    }),
                    occasions: vec![Occasion {
                        starts_at: Some(whole_second_instant(3600).to_proto()),
                        ends_at: Some(whole_second_instant(7200).to_proto()),
                        ..Default::default()
                    }],
                    ..Default::default()
                },
                &stranger,
                conn,
            )
            .unwrap_err();
            assert_ne!(err.message(), "");

            let total: i64 = occasions::table
                .filter(occasions::event_id.eq(event.post_id))
                .count()
                .get_result(conn)
                .unwrap();
            assert_eq!(total, 0, "no occasion should have been created");

            Ok(())
        });
    }
}

mod update_occasions_specs {
    use super::*;

    #[test]
    fn updates_matched_occasions_and_ignores_unmatched_ones() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "uei_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, _event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    default_occasion: None,
                    ..Default::default()
                },
            );
            let (occasion, _) = create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    starts_at: whole_second_instant(3600),
                    ends_at: whole_second_instant(7200),
                    ..Default::default()
                },
            );

            let new_starts_at = whole_second_instant(10_000);
            let new_ends_at = whole_second_instant(20_000);

            update_occasions(
                Event {
                    post: Some(Post {
                        id: event.post_id.to_proto_id(),
                        ..Default::default()
                    }),
                    occasions: vec![
                        Occasion {
                            starts_at: Some(new_starts_at.to_proto()),
                            ends_at: Some(new_ends_at.to_proto()),
                            post: Some(Post {
                                id: occasion.post_id.to_proto_id(),
                                visibility: Visibility::ServerPublic as i32,
                                ..Default::default()
                            }),
                            ..Default::default()
                        },
                        // No id -- can't match anything, must be ignored (not created).
                        Occasion {
                            starts_at: Some(whole_second_instant(1).to_proto()),
                            ends_at: Some(whole_second_instant(2).to_proto()),
                            ..Default::default()
                        },
                    ],
                    ..Default::default()
                },
                &author,
                conn,
            )
            .expect("update_occasions should succeed");

            let row = occasion_row(conn, occasion.post_id).unwrap();
            assert_eq!(row.starts_at, new_starts_at);
            assert_eq!(row.ends_at, new_ends_at);

            let total: i64 = occasions::table
                .filter(occasions::event_id.eq(event.post_id))
                .count()
                .get_result(conn)
                .unwrap();
            assert_eq!(
                total, 1,
                "the id-less entry should be ignored, not create a second occasion"
            );

            Ok(())
        });
    }

    #[test]
    fn persists_and_returns_rsvp_overrides_in_occasion_info() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "uei_info_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, _event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    default_occasion: None,
                    ..Default::default()
                },
            );
            let (occasion, _) = create_occasion(
                conn,
                &event,
                Some(&author),
                OccasionOpts {
                    starts_at: whole_second_instant(3600),
                    ends_at: whole_second_instant(7200),
                    ..Default::default()
                },
            );

            let request = |info: Option<OccasionInfo>| Event {
                post: Some(Post {
                    id: event.post_id.to_proto_id(),
                    ..Default::default()
                }),
                occasions: vec![Occasion {
                    starts_at: Some(whole_second_instant(3600).to_proto()),
                    ends_at: Some(whole_second_instant(7200).to_proto()),
                    post: Some(Post {
                        id: occasion.post_id.to_proto_id(),
                        visibility: Visibility::ServerPublic as i32,
                        ..Default::default()
                    }),
                    info,
                    ..Default::default()
                }],
                ..Default::default()
            };

            let updated = update_occasions(
                request(Some(OccasionInfo {
                    rsvp_info: Some(OccasionRsvpInfo {
                        max_attendees: Some(7),
                        // Counts are never stored.
                        going_rsvps: Some(99),
                        ..Default::default()
                    }),
                })),
                &author,
                conn,
            )
            .expect("update_occasions should succeed");
            let rsvp_info = updated.occasions[0]
                .info
                .clone()
                .and_then(|info| info.rsvp_info)
                .expect("rsvp_info should be returned");
            assert_eq!(rsvp_info.max_attendees, Some(7));
            assert_eq!(rsvp_info.going_rsvps, None);

            // A request without `info` leaves the stored overrides alone.
            update_occasions(request(None), &author, conn)
                .expect("update_occasions should succeed");
            let row = occasion_row(conn, occasion.post_id).unwrap();
            let stored: OccasionInfo = serde_json::from_value(row.info).unwrap();
            assert_eq!(stored.rsvp_info.unwrap().max_attendees, Some(7));

            Ok(())
        });
    }

    #[test]
    fn a_non_owner_without_moderation_permissions_cannot_update_occasions() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "uei_owner");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let stranger = create_user(conn, "uei_stranger");
            let (event, _) = create_event(conn, &author, EventOpts::default());
            let (occasion, _) = get_occasions(conn, event.post_id);

            let err = update_occasions(
                Event {
                    post: Some(Post {
                        id: event.post_id.to_proto_id(),
                        ..Default::default()
                    }),
                    occasions: vec![Occasion {
                        post: Some(Post {
                            id: occasion.post_id.to_proto_id(),
                            ..Default::default()
                        }),
                        starts_at: Some(whole_second_instant(10_000).to_proto()),
                        ends_at: Some(whole_second_instant(20_000).to_proto()),
                        ..Default::default()
                    }],
                    ..Default::default()
                },
                &stranger,
                conn,
            )
            .unwrap_err();
            assert_ne!(err.message(), "");

            let row = occasion_row(conn, occasion.post_id).unwrap();
            assert_eq!(
                row.starts_at, occasion.starts_at,
                "the occasion should be untouched"
            );

            Ok(())
        });
    }
}

mod delete_removed_occasions_specs {
    use super::*;

    #[test]
    fn deletes_occasions_absent_from_the_request_and_keeps_the_rest() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "drei_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, _event_post) = create_event(
                conn,
                &author,
                EventOpts {
                    default_occasion: None,
                    ..Default::default()
                },
            );
            let (kept, _) =
                create_occasion(conn, &event, Some(&author), OccasionOpts::default());
            let (removed, removed_post) =
                create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            delete_removed_occasions(
                Event {
                    post: Some(Post {
                        id: event.post_id.to_proto_id(),
                        ..Default::default()
                    }),
                    occasions: vec![Occasion {
                        post: Some(Post {
                            id: kept.post_id.to_proto_id(),
                            ..Default::default()
                        }),
                        ..Default::default()
                    }],
                    ..Default::default()
                },
                &author,
                conn,
            )
            .expect("delete_removed_occasions should succeed");

            assert!(occasion_row(conn, kept.post_id).is_some());
            assert!(occasion_row(conn, removed.post_id).is_none());
            let surviving_post = post_row(conn, removed_post.id);
            assert_eq!(
                surviving_post.id, removed_post.id,
                "the deleted occasion's own Post should survive"
            );

            Ok(())
        });
    }

    #[test]
    fn a_non_owner_without_moderation_permissions_cannot_delete_occasions() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "drei_owner");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let stranger = create_user(conn, "drei_stranger");
            let (event, _) = create_event(
                conn,
                &author,
                EventOpts {
                    default_occasion: None,
                    ..Default::default()
                },
            );
            let (only_occasion, _) =
                create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            let err = delete_removed_occasions(
                Event {
                    post: Some(Post {
                        id: event.post_id.to_proto_id(),
                        ..Default::default()
                    }),
                    occasions: vec![], // would delete `only_occasion`, if it were authorized
                    ..Default::default()
                },
                &stranger,
                conn,
            )
            .unwrap_err();
            assert_ne!(err.message(), "");

            assert!(
                occasion_row(conn, only_occasion.post_id).is_some(),
                "the occasion should not have been deleted"
            );

            Ok(())
        });
    }

    #[test]
    fn an_admin_can_delete_occasions_on_someone_elses_event() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "drei_admin_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let admin = create_user(conn, "drei_admin");
            let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
            let (event, _) = create_event(
                conn,
                &author,
                EventOpts {
                    default_occasion: None,
                    ..Default::default()
                },
            );
            let (only_occasion, _) =
                create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            delete_removed_occasions(
                Event {
                    post: Some(Post {
                        id: event.post_id.to_proto_id(),
                        ..Default::default()
                    }),
                    occasions: vec![],
                    ..Default::default()
                },
                &admin,
                conn,
            )
            .unwrap_err(); // event becomes unretrievable (no occasions left), same as update_event's
            // own `deleting_the_only_occasion_leaves_the_event_unretrievable_by_get_events`

            assert!(
                occasion_row(conn, only_occasion.post_id).is_none(),
                "the merge itself should still have committed"
            );

            let author = models::get_user(author.id, conn)?;
            assert_eq!(author.occasion_count, 0);

            Ok(())
        });
    }
}

mod delete_occasion_specs {
    use super::*;

    fn occasion_request(occasion_id: i64, event_id: Option<i64>) -> Occasion {
        Occasion {
            event_id: event_id.map(|id| id.to_proto_id()).unwrap_or_default(),
            post: Some(Post {
                id: occasion_id.to_proto_id(),
                ..Default::default()
            }),
            ..Default::default()
        }
    }

    #[test]
    fn deletes_only_the_named_occasion_and_returns_the_rest() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (first, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());
            let (second, second_post) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());
            let (third, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            let remaining = delete_occasion(occasion_request(second.post_id, Some(event.post_id)), &author, conn)
                .expect("delete_occasion should succeed");

            assert!(occasion_row(conn, second.post_id).is_none());
            assert!(occasion_row(conn, first.post_id).is_some());
            assert!(occasion_row(conn, third.post_id).is_some());
            assert_eq!(post_row(conn, second_post.id).id, second_post.id, "the occasion's own Post should survive");
            let mut ids: Vec<String> = remaining.occasions.iter().filter_map(|o| o.post.as_ref().map(|p| p.id.clone())).collect();
            ids.sort();
            let mut expected = vec![first.post_id.to_proto_id(), third.post_id.to_proto_id()];
            expected.sort();
            assert_eq!(ids, expected);
            Ok(())
        });
    }

    #[test]
    fn leaves_occasions_the_caller_does_not_own_or_list_alone() {
        // `DeleteRemovedOccasions` would delete every occasion missing from the list it is sent; this one never looks at one.
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_owner");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let other = create_user(conn, "dos_other");
            let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (mine, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());
            let (theirs_private, _) = create_occasion(
                conn,
                &event,
                Some(&other),
                OccasionOpts { visibility: Visibility::Private, ..Default::default() },
            );

            delete_occasion(occasion_request(mine.post_id, None), &author, conn).ok();

            assert!(occasion_row(conn, mine.post_id).is_none());
            assert!(
                occasion_row(conn, theirs_private.post_id).is_some(),
                "a private date someone else owns is not touched"
            );
            Ok(())
        });
    }

    #[test]
    fn refuses_an_occasion_that_belongs_to_a_different_event() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_mixup");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (other_event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (occasion, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            let err = delete_occasion(occasion_request(occasion.post_id, Some(other_event.post_id)), &author, conn).unwrap_err();
            assert_eq!(err.message(), "occasion_not_in_event");
            assert!(occasion_row(conn, occasion.post_id).is_some());
            Ok(())
        });
    }

    #[test]
    fn an_unknown_or_missing_occasion_is_refused() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_unknown");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let err = delete_occasion(occasion_request(9_999_999, None), &author, conn).unwrap_err();
            assert_eq!(err.code(), tonic::Code::NotFound);
            let err = delete_occasion(Occasion::default(), &author, conn).unwrap_err();
            assert_eq!(err.message(), "post_required");
            Ok(())
        });
    }

    #[test]
    fn a_non_owner_without_moderation_permissions_cannot_delete_an_occasion() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_owner2");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let stranger = create_user(conn, "dos_stranger");
            let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (occasion, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            let err = delete_occasion(occasion_request(occasion.post_id, Some(event.post_id)), &stranger, conn).unwrap_err();
            assert_ne!(err.message(), "");
            assert!(occasion_row(conn, occasion.post_id).is_some(), "the occasion should not have been deleted");
            Ok(())
        });
    }

    #[test]
    fn who_may_not_edit_is_told_nothing_about_which_event_a_date_belongs_to() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_leak_owner");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let stranger = create_user(conn, "dos_leak_stranger");
            let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (other_event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (occasion, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            let matching = delete_occasion(occasion_request(occasion.post_id, Some(event.post_id)), &stranger, conn).unwrap_err();
            let mismatched = delete_occasion(occasion_request(occasion.post_id, Some(other_event.post_id)), &stranger, conn).unwrap_err();
            assert_eq!(matching.code(), mismatched.code());
            assert_eq!(matching.message(), mismatched.message());
            assert_ne!(mismatched.message(), "occasion_not_in_event");
            Ok(())
        });
    }

    #[test]
    fn deleting_the_last_date_succeeds_even_though_the_event_then_lists_nothing() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_last");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (only, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            let reply = delete_occasion(occasion_request(only.post_id, Some(event.post_id)), &author, conn)
                .expect("the delete itself worked, so the call must say so");
            assert!(occasion_row(conn, only.post_id).is_none());
            assert!(reply.occasions.is_empty());
            Ok(())
        });
    }

    #[test]
    fn an_admin_can_delete_an_occasion_on_someone_elses_event() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let author = create_user(conn, "dos_admin_author");
            let author = grant_permissions(conn, &author, vec![Permission::PublishEventsLocally]);
            let admin = create_user(conn, "dos_admin");
            let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
            let (event, _) = create_event(conn, &author, EventOpts { default_occasion: None, ..Default::default() });
            let (gone, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());
            let (kept, _) = create_occasion(conn, &event, Some(&author), OccasionOpts::default());

            delete_occasion(occasion_request(gone.post_id, Some(event.post_id)), &admin, conn).expect("an admin may delete it");
            assert!(occasion_row(conn, gone.post_id).is_none());
            assert!(occasion_row(conn, kept.post_id).is_some());
            Ok(())
        });
    }
}

/// `EventOpts::default()` seeds exactly one occasion -- these specs need its id to build requests
/// against, but not the ceremony of `EventOpts { default_occasion: None, .. }` +
/// `create_occasion` everywhere a single default occasion is all that's needed.
fn get_occasions(
    conn: &mut crate::db_connection::PgPooledConnection,
    event_id: i64,
) -> (models::Occasion, models::Post) {
    let (occasion, post, _author) = models::get_occasions(event_id, &None, conn)
        .unwrap()
        .remove(0);
    (occasion, post)
}

fn whole_second_instant(offset_secs: u64) -> std::time::SystemTime {
    use std::time::{Duration, UNIX_EPOCH};
    let now_secs = std::time::SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    UNIX_EPOCH + Duration::from_secs(now_secs + offset_secs)
}
