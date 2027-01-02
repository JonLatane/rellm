//! Specs for `rpcs::messages::get_messages`, covering every branch of the `match` in
//! `get_messages()` plus the personal-vs-system-listing access rules baked into its query helpers.
//!
//! Each test opens its own connection to `TEST_DATABASE_URL` and runs entirely inside a
//! `test_transaction`, so nothing here is ever committed - tests are free to create users,
//! messages, etc. via `crate::tests::factories` without any cleanup step.

use std::time::{Duration, SystemTime};

use diesel::{Connection, QueryDsl, RunQueryDsl};
use tonic::{Code, Status};

use crate::marshaling::*;
use crate::protos::*;
use crate::rpcs::get_messages;
use crate::tests::factories::*;

fn ids(response: &GetMessagesResponse) -> Vec<String> {
    response.messages.iter().map(|m| m.id.clone()).collect()
}

fn ago(seconds: u64) -> SystemTime {
    SystemTime::now() - Duration::from_secs(seconds)
}

mod personal_messages {
    use super::*;

    #[test]
    fn requires_login() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let result = get_messages(GetMessagesRequest::default(), &None, conn);

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            assert_eq!(err.message(), "permission_READ_PERSONAL_MESSAGES_required");
            Ok(())
        });
    }

    #[test]
    fn requires_read_personal_messages_permission() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let user = create_user(conn, "gmpm_no_perm");

            let result = get_messages(GetMessagesRequest::default(), &Some(&user), conn);

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            assert_eq!(err.message(), "permission_READ_PERSONAL_MESSAGES_required");
            Ok(())
        });
    }

    #[test]
    fn returns_sent_and_received_messages_only() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmpm_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmpm_other");
            let stranger = create_user(conn, "gmpm_stranger");

            let sent_to_me = create_message(
                conn,
                Some(&other),
                &[&me],
                MessageOpts {
                    created_at: Some(ago(1)),
                    ..Default::default()
                },
            );
            let sent_by_me = create_message(
                conn,
                Some(&me),
                &[&other],
                MessageOpts {
                    created_at: Some(ago(2)),
                    ..Default::default()
                },
            );
            let unrelated =
                create_message(conn, Some(&other), &[&stranger], MessageOpts::default());

            let response = get_messages(GetMessagesRequest::default(), &Some(&me), conn)?;

            let response_ids = ids(&response);
            assert_eq!(
                response_ids,
                vec![sent_to_me.id.to_proto_id(), sent_by_me.id.to_proto_id()]
            );
            assert!(!response_ids.contains(&unrelated.id.to_proto_id()));
            Ok(())
        });
    }

    #[test]
    fn text_search_matches_subject_and_body() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmpm_search_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmpm_search_other");

            let matching = create_message(
                conn,
                Some(&other),
                &[&me],
                MessageOpts {
                    subject: Some("Weekend Plans".to_string()),
                    body_text: Some("Are we still on for hiking?".to_string()),
                    ..Default::default()
                },
            );
            let non_matching = create_message(
                conn,
                Some(&other),
                &[&me],
                MessageOpts {
                    subject: Some("Invoice".to_string()),
                    body_text: Some("Please find attached.".to_string()),
                    ..Default::default()
                },
            );

            let response = get_messages(
                GetMessagesRequest {
                    listing_type: MessageListingType::PersonalMessagesTextSearch as i32,
                    search_text: Some("hiking".to_string()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            )?;

            let response_ids = ids(&response);
            assert_eq!(response_ids, vec![matching.id.to_proto_id()]);
            assert!(!response_ids.contains(&non_matching.id.to_proto_id()));
            Ok(())
        });
    }

    /// `email_headers`' 'from'/'to'/'cc'/'bcc' *values* (the actual addresses) should be
    /// searchable, but the JSONB's own key names should not be -- see
    /// 2026-08-18-160000_index_email_header_addresses_in_messages_search_text, which replaced a
    /// blunt `email_headers::text` cast (indexing the whole JSON blob, key names included) with
    /// one that extracts just the address values.
    #[test]
    fn text_search_matches_email_header_addresses_but_not_field_names() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmpm_addr_search_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmpm_addr_search_other");

            let from_alice = create_message(
                conn,
                Some(&other),
                &[&me],
                MessageOpts {
                    from_email: Some("alice@example.com".to_string()),
                    ..Default::default()
                },
            );
            let from_bob = create_message(
                conn,
                Some(&other),
                &[&me],
                MessageOpts {
                    from_email: Some("bob@example.com".to_string()),
                    ..Default::default()
                },
            );

            let search = |search_text: &str, conn: &mut _| {
                ids(&get_messages(
                    GetMessagesRequest {
                        listing_type: MessageListingType::PersonalMessagesTextSearch as i32,
                        search_text: Some(search_text.to_string()),
                        ..Default::default()
                    },
                    &Some(&me),
                    conn,
                )
                .unwrap())
            };

            // Not the full address: `prefix_tsquery_text` (shared by every text search in this
            // app) strips non-alphanumeric characters from the query before building a `:*`
            // prefix match, so "alice@example.com" as *input* becomes the query "aliceexamplecom"
            // -- not a prefix of the indexed "alice@example.com" lexeme, which keeps its '@'/'.'.
            // The alphanumeric local part alone still matches it as a prefix, same as a username
            // search does for e.g. "bob" against "bobothy".
            assert_eq!(
                search("alice", conn),
                vec![from_alice.id.to_proto_id()]
            );
            assert_eq!(search("bob", conn), vec![from_bob.id.to_proto_id()]);

            // "from" only ever appears in email_headers as a JSON key, on every message here
            // (both have `email_headers.from` set) -- if it matched, both would come back.
            assert!(search("from", conn).is_empty());
            Ok(())
        });
    }
}

mod by_message_id {
    use super::*;

    #[test]
    fn found_for_participant() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmid_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmid_other");
            let message = create_message(conn, Some(&other), &[&me], MessageOpts::default());

            let response = get_messages(
                GetMessagesRequest {
                    message_id: Some(message.id.to_proto_id()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            )?;

            assert_eq!(ids(&response), vec![message.id.to_proto_id()]);
            let proto_message = &response.messages[0];
            assert_eq!(proto_message.subject, message.subject);
            assert!(proto_message.messaging_group.is_some());
            Ok(())
        });
    }

    // A `MessagingGroup.sorted_user_ids` entry can outlive the `users` row it points to (deleting
    // an account hard-deletes it with no FK to scrub `sorted_user_ids` after -- see
    // 2026-08-07-115738_create_messaging_groups's own doc comment). `to_proto` should still show a
    // placeholder for that member rather than just omitting them, so a 2-person conversation
    // doesn't collapse into looking like a solo self-note once the other side deletes their account.
    #[test]
    fn shows_placeholder_for_deleted_group_member() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmid_survivor");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmid_deleted");
            let other_proto_id = other.id.to_proto_id();
            let message = create_message(conn, Some(&other), &[&me], MessageOpts::default());

            diesel::delete(crate::schema::users::table.find(other.id))
                .execute(conn)
                .expect("failed to delete test user");

            let response = get_messages(
                GetMessagesRequest {
                    message_id: Some(message.id.to_proto_id()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            )?;

            let group = response.messages[0]
                .messaging_group
                .as_ref()
                .expect("messaging_group");
            let placeholder = group
                .members
                .iter()
                .find(|member| member.user_id == other_proto_id)
                .expect("deleted member still listed");
            assert_eq!(placeholder.username, Some("Deleted user".to_string()));
            assert_eq!(placeholder.real_name, None);
            assert!(placeholder.avatar.is_none());
            assert!(placeholder.permissions.is_empty());
            Ok(())
        });
    }

    #[test]
    fn not_found_for_non_participant() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmid_outsider");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let sender = create_user(conn, "gmid_sender");
            let recipient = create_user(conn, "gmid_recipient");
            let message =
                create_message(conn, Some(&sender), &[&recipient], MessageOpts::default());

            let result = get_messages(
                GetMessagesRequest {
                    message_id: Some(message.id.to_proto_id()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            );

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::NotFound);
            assert_eq!(err.message(), "message_not_found");
            Ok(())
        });
    }

    #[test]
    fn not_found_for_nonexistent_id() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmid_none");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);

            let result = get_messages(
                GetMessagesRequest {
                    message_id: Some(999_999_999i64.to_proto_id()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            );

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::NotFound);
            assert_eq!(err.message(), "message_not_found");
            Ok(())
        });
    }
}

mod by_message_group_id {
    use super::*;

    /// A page boundary inside a run of messages sharing one `created_at` (what a `sent_before`,
    /// which travels as whole seconds, cannot step through): the `next_page_cursor` continues
    /// exactly, with nothing repeated or skipped.
    #[test]
    fn pages_exactly_through_more_than_a_page_of_messages_sharing_one_instant() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmgid_page_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmgid_page_other");
            let busy_second = SystemTime::UNIX_EPOCH + Duration::from_secs(1_700_000_000);
            let mut expected = vec![];
            // 205 in the same instant, then 3 older ones.
            for _ in 0..205 {
                expected.push(create_message(
                    conn,
                    Some(&other),
                    &[&me],
                    MessageOpts {
                        created_at: Some(busy_second),
                        ..Default::default()
                    },
                ));
            }
            for older in 0..3u64 {
                expected.push(create_message(
                    conn,
                    Some(&other),
                    &[&me],
                    MessageOpts {
                        created_at: Some(busy_second - Duration::from_secs(10 + older)),
                        ..Default::default()
                    },
                ));
            }
            let group_id = expected[0].messaging_group_id.to_proto_id();
            let request = |page_cursor: Option<String>| GetMessagesRequest {
                message_group_id: Some(group_id.clone()),
                page_cursor,
                ..Default::default()
            };

            let first = get_messages(request(None), &Some(&me), conn)?;
            assert_eq!(first.messages.len(), 200);
            assert_eq!(first.has_next_page, Some(true));
            let cursor = first.next_page_cursor.clone().expect("a cursor for the next page");

            let second = get_messages(request(Some(cursor)), &Some(&me), conn)?;
            assert_eq!(second.messages.len(), 8);
            assert_eq!(second.has_next_page, Some(false));
            assert_eq!(second.next_page_cursor, None);

            let mut seen: Vec<String> = ids(&first);
            seen.extend(ids(&second));
            let unique: std::collections::HashSet<_> = seen.iter().collect();
            assert_eq!(unique.len(), 208, "no message repeated across the pages");
            let mut wanted: Vec<String> = expected.iter().map(|m| m.id.to_proto_id()).collect();
            wanted.sort();
            seen.sort();
            assert_eq!(seen, wanted, "no message skipped either");
            Ok(())
        });
    }

    #[test]
    fn rejects_a_malformed_page_cursor() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmgid_badcursor_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            for cursor in [
                "",
                "nope",
                "12",
                "a.b",
                "1.x",
                "1.-5",
                // Past what the database can hold.
                "18446744073709551615.1",
                "253402300800000000.1",
            ] {
                let result = get_messages(
                    GetMessagesRequest {
                        page_cursor: Some(cursor.to_string()),
                        ..Default::default()
                    },
                    &Some(&me),
                    conn,
                );
                assert_eq!(
                    result.err().map(|status| status.message().to_string()),
                    Some("invalid_page_cursor".to_string()),
                    "cursor {cursor:?}"
                );
            }
            Ok(())
        });
    }

    #[test]
    fn returns_group_messages_for_member() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmgid_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmgid_other");
            let first = create_message(
                conn,
                Some(&other),
                &[&me],
                MessageOpts {
                    created_at: Some(ago(2)),
                    ..Default::default()
                },
            );
            let second = create_message(
                conn,
                Some(&me),
                &[&other],
                MessageOpts {
                    created_at: Some(ago(1)),
                    ..Default::default()
                },
            );

            let response = get_messages(
                GetMessagesRequest {
                    message_group_id: Some(first.messaging_group_id.to_proto_id()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            )?;

            assert_eq!(
                ids(&response),
                vec![second.id.to_proto_id(), first.id.to_proto_id()]
            );
            Ok(())
        });
    }

    #[test]
    fn not_found_for_non_member() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmgid_outsider");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let sender = create_user(conn, "gmgid_sender");
            let recipient = create_user(conn, "gmgid_recipient");
            let message =
                create_message(conn, Some(&sender), &[&recipient], MessageOpts::default());

            let result = get_messages(
                GetMessagesRequest {
                    message_group_id: Some(message.messaging_group_id.to_proto_id()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            );

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::NotFound);
            assert_eq!(err.message(), "messaging_group_not_found");
            Ok(())
        });
    }
}

mod by_from_email {
    use super::*;

    #[test]
    fn returns_matching_messages_for_recipient() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmfe_me");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);

            let older = create_message(
                conn,
                None,
                &[&me],
                MessageOpts {
                    created_at: Some(ago(2)),
                    from_email: Some("Alice <alice@example.com>".to_string()),
                    ..Default::default()
                },
            );
            let newer = create_message(
                conn,
                None,
                &[&me],
                MessageOpts {
                    created_at: Some(ago(1)),
                    from_email: Some("Alice <alice@example.com>".to_string()),
                    ..Default::default()
                },
            );
            let different_sender = create_message(
                conn,
                None,
                &[&me],
                MessageOpts {
                    from_email: Some("Bob <bob@example.com>".to_string()),
                    ..Default::default()
                },
            );

            let response = get_messages(
                GetMessagesRequest {
                    from_email: Some("Alice <alice@example.com>".to_string()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            )?;

            let response_ids = ids(&response);
            assert_eq!(
                response_ids,
                vec![newer.id.to_proto_id(), older.id.to_proto_id()]
            );
            assert!(!response_ids.contains(&different_sender.id.to_proto_id()));
            Ok(())
        });
    }

    #[test]
    fn excludes_messages_the_caller_cannot_access() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let me = create_user(conn, "gmfe_outsider");
            let me = grant_permissions(conn, &me, vec![Permission::ReadPersonalMessages]);
            let other = create_user(conn, "gmfe_other");

            let not_mine = create_message(
                conn,
                None,
                &[&other],
                MessageOpts {
                    from_email: Some("Alice <alice@example.com>".to_string()),
                    ..Default::default()
                },
            );

            let response = get_messages(
                GetMessagesRequest {
                    from_email: Some("Alice <alice@example.com>".to_string()),
                    ..Default::default()
                },
                &Some(&me),
                conn,
            )?;

            assert!(!ids(&response).contains(&not_mine.id.to_proto_id()));
            Ok(())
        });
    }
}

mod all_system_messages {
    use super::*;

    #[test]
    fn requires_read_all_system_messages_permission() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            // Has personal-message access, but not system-wide access.
            let admin = create_user(conn, "gasm_no_perm");
            let admin = grant_permissions(conn, &admin, vec![Permission::ReadPersonalMessages]);

            let result = get_messages(
                GetMessagesRequest {
                    listing_type: MessageListingType::AllSystemMessages as i32,
                    ..Default::default()
                },
                &Some(&admin),
                conn,
            );

            let err = result.unwrap_err();
            assert_eq!(err.code(), Code::InvalidArgument);
            assert_eq!(
                err.message(),
                "permission_READ_ALL_SYSTEM_MESSAGES_required"
            );
            Ok(())
        });
    }

    #[test]
    fn returns_every_message_on_the_server() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = create_user(conn, "gasm_admin");
            let admin = grant_permissions(conn, &admin, vec![Permission::ReadAllSystemMessages]);
            let sender = create_user(conn, "gasm_sender");
            let recipient = create_user(conn, "gasm_recipient");
            let message =
                create_message(conn, Some(&sender), &[&recipient], MessageOpts::default());

            let response = get_messages(
                GetMessagesRequest {
                    listing_type: MessageListingType::AllSystemMessages as i32,
                    ..Default::default()
                },
                &Some(&admin),
                conn,
            )?;

            let response_ids = ids(&response);
            assert!(response_ids.contains(&message.id.to_proto_id()));
            // An admin (not a participant) still sees the full messaging group.
            let proto_message = response
                .messages
                .iter()
                .find(|m| m.id == message.id.to_proto_id())
                .unwrap();
            assert!(proto_message.messaging_group.is_some());
            Ok(())
        });
    }

    #[test]
    fn text_search_finds_a_message_by_its_words_or_who_is_in_it() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let admin = create_user(conn, "gasm_searcher");
            let admin = grant_permissions(conn, &admin, vec![Permission::ReadAllSystemMessages]);
            let sender = create_user(conn, "gasmquillfeather");
            let other = create_user(conn, "gasm_other");
            let about = |subject: &str| MessageOpts { subject: Some(subject.to_string()), ..Default::default() };
            let by_word = create_message(conn, Some(&other), &[&sender], about("Gasmxylophone lessons"));
            let reply = create_message(conn, Some(&sender), &[&other], about("Hello"));
            create_message(conn, Some(&other), &[&admin], about("Something else"));

            let mut search = |text: Option<&str>| {
                let request = GetMessagesRequest {
                    listing_type: MessageListingType::AllSystemMessagesTextSearch as i32,
                    search_text: text.map(str::to_string),
                    ..Default::default()
                };
                get_messages(request, &Some(&admin), conn)
            };
            assert_eq!(ids(&search(Some("gasmxylo"))?), [by_word.id.to_proto_id()]);
            assert_eq!(ids(&search(Some("gasmquill"))?), [reply.id.to_proto_id(), by_word.id.to_proto_id()]);
            assert!(ids(&search(Some("gasmnothing"))?).is_empty());
            for blank in [None, Some("  ")] {
                let refused = search(blank).unwrap_err();
                assert_eq!((refused.code(), refused.message()), (Code::InvalidArgument, "search_text_required"));
            }
            Ok(())
        });
    }
}

mod marking_read {
    use super::*;
    use crate::rpcs::mark_messages_read;

    #[test]
    fn is_all_or_nothing_and_only_for_messages_one_has() {
        let mut conn = test_conn();
        conn.test_transaction::<_, Status, _>(|conn| {
            let reader = create_user(conn, "gmr_reader");
            let sender = create_user(conn, "gmr_sender");
            let third = create_user(conn, "gmr_third");
            let mine = create_message(conn, Some(&sender), &[&reader], MessageOpts::default());
            let others = create_message(conn, Some(&sender), &[&third], MessageOpts::default());
            let reads = |conn: &mut crate::db_connection::PgPooledConnection| {
                use crate::schema::message_reads;
                use diesel::ExpressionMethods;
                message_reads::table.filter(message_reads::user_id.eq(reader.id)).count().get_result::<i64>(conn).unwrap()
            };
            let mark = |ids: Vec<String>, conn: &mut crate::db_connection::PgPooledConnection| {
                mark_messages_read(MarkMessagesReadRequest { message_ids: ids, ..Default::default() }, &reader, conn)
                    .map_err(|e| (e.code(), e.message().to_string()))
            };
            let not_found = (Code::NotFound, "message_not_found".to_string());
            assert_eq!(mark(vec![], conn).unwrap_err(), (Code::InvalidArgument, "message_ids_required".to_string()));
            assert_eq!(mark(vec![mine.id.to_proto_id(), nobody_id()], conn).unwrap_err(), not_found);
            assert_eq!(mark(vec![mine.id.to_proto_id(), others.id.to_proto_id()], conn).unwrap_err(), not_found, "the same answer");
            assert_eq!(reads(conn), 0, "nothing was marked along the way");
            mark(vec![mine.id.to_proto_id()], conn).unwrap();
            assert_eq!(reads(conn), 1);
            Ok(())
        });
    }
}
