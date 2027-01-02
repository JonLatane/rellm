//! Answering follow requests.

use diesel::Connection;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::ToProtoId;
use crate::models;
use crate::protos::*;
use crate::rpcs::update_follow;
use crate::tests::factories::*;

fn answer(from: &models::User, to: &models::User, moderation: Moderation) -> Follow {
    Follow {
        user_id: from.id.to_proto_id(),
        target_user_id: to.id.to_proto_id(),
        target_user_moderation: moderation as i32,
        ..Default::default()
    }
}

/// How many follow `to`, and how many `from` follows.
fn counts(conn: &mut PgPooledConnection, from: &models::User, to: &models::User) -> (i32, i32) {
    (models::get_user(to.id, conn).unwrap().follower_count, models::get_user(from.id, conn).unwrap().following_count)
}

#[test]
fn only_the_one_who_was_asked_answers_a_follow_request() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let asker = create_user(conn, "follow_asker");
        let asked = create_user(conn, "follow_asked");
        create_follow_with_moderation(conn, &asker, &asked, Moderation::Pending);

        let refused = update_follow(answer(&asker, &asked, Moderation::Approved), &asker, conn).unwrap_err();
        assert_eq!((refused.code(), refused.message()), (Code::InvalidArgument, "only_target_user_can_update_follow"));
        assert_eq!(counts(conn, &asker, &asked), (0, 0));

        let approved = update_follow(answer(&asker, &asked, Moderation::Approved), &asked, conn)?;
        assert_eq!(approved.target_user_moderation(), Moderation::Approved);
        assert_eq!(counts(conn, &asker, &asked), (1, 1));

        let rejected = update_follow(answer(&asker, &asked, Moderation::Rejected), &asked, conn)?;
        assert_eq!(rejected.target_user_moderation(), Moderation::Rejected);
        assert_eq!(counts(conn, &asker, &asked), (0, 0));
        Ok(())
    });
}

#[test]
fn an_answer_is_yes_or_no_to_a_request_that_was_made() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let asker = create_user(conn, "follow_nobody_a");
        let asked = create_user(conn, "follow_nobody_b");
        let mut refused = |request| update_follow(request, &asked, conn).unwrap_err().message().to_string();
        assert_eq!(refused(answer(&asker, &asked, Moderation::Approved)), "follow_not_found");
        assert_eq!(refused(answer(&asker, &asked, Moderation::Pending)), "invalid_target_user_moderation");
        assert_eq!(refused(Follow { target_user_moderation: 99, ..answer(&asker, &asked, Moderation::Pending) }), "invalid_target_user_moderation");
        assert_eq!(refused(answer(&asked, &asked, Moderation::Approved)), "user_cannot_follow_themselves");
        Ok(())
    });
}
