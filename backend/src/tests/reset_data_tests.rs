//! Emptying a server.

use diesel::*;
use tonic::Status;

use crate::models;
use crate::protos::*;
use crate::rpcs::reset_data;
use crate::schema::*;
use crate::tests::factories::*;

#[test]
fn everything_goes_but_the_admin_who_asked() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let admin = create_user(conn, "reset_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let other = create_user(conn, "reset_other");
        create_follow(conn, &other, &admin);
        update(users::table.find(admin.id)).set(users::follower_count.eq(1)).execute(conn).unwrap();
        create_group(conn, "reset_group", GroupOpts::default());
        create_post(conn, Some(&admin), PostOpts::default());
        let mine = create_media(conn, Some(&admin), "image/png");
        let theirs = create_media(conn, Some(&other), "image/png");

        assert_eq!(reset_data((), &other, conn).unwrap_err().message(), "permission_ADMIN_required");
        assert!(models::get_user(other.id, conn).is_ok());

        reset_data((), &admin, conn)?;
        assert_eq!(users::table.select(users::id).load::<i64>(conn).unwrap(), vec![admin.id]);
        assert_eq!(models::get_user(admin.id, conn)?.follower_count, 0);
        for left in [
            posts::table.count().get_result::<i64>(conn).unwrap(),
            groups::table.count().get_result(conn).unwrap(),
            follows::table.count().get_result(conn).unwrap(),
        ] {
            assert_eq!(left, 0);
        }
        // Their files stay until a job finds them without an owner.
        let owner = |conn: &mut _, id: i64| media::table.find(id).select(media::user_id).first::<Option<i64>>(conn).unwrap();
        assert_eq!(owner(conn, mine.id), Some(admin.id));
        assert_eq!(owner(conn, theirs.id), None);
        Ok(())
    });
}
