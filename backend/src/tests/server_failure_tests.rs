//! Specs for `GetServerFailures`. What is recorded, and how, is specified in `failures.rs` itself.

use std::time::{Duration, SystemTime};

use diesel::*;
use tonic::Code;

use crate::failures;
use crate::protos::*;
use crate::rpcs::get_server_failures;
use crate::schema::server_failures::dsl as table;
use crate::tests::factories::*;

fn failed(component: &str, days_ago: u64, conn: &mut crate::db_connection::PgPooledConnection) {
    let at = SystemTime::now() - Duration::from_secs(days_ago * 24 * 60 * 60);
    insert_into(table::server_failures)
        .values((
            table::kind.eq(ServerFailureKind::ServerFailurePanic.as_str_name()),
            table::source.eq(ServerFailureSource::ServerFailureWeb.as_str_name()),
            table::component.eq(component),
            table::location.eq("src/web/a.rs:1"),
            table::message.eq("it broke"),
            table::server_version.eq("1"),
            table::occurrences.eq(3),
            table::first_at.eq(at),
            table::last_at.eq(at),
        ))
        .execute(conn)
        .unwrap();
}

#[test]
fn admins_see_the_latest_failures_first() {
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        delete(table::server_failures).execute(conn)?;
        let admin = create_user(conn, "failure_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        failed("older", 2, conn);
        failed("newer", 1, conn);
        failed("forgotten", failures::RETENTION.as_secs() / (24 * 60 * 60) + 1, conn);

        let all = get_server_failures(GetServerFailuresRequest { limit: None }, &admin, conn).unwrap();
        assert_eq!(all.failures.iter().map(|f| f.component.as_str()).collect::<Vec<_>>(), ["newer", "older"]);
        assert!(!all.has_more);
        assert_eq!(all.failures[0].kind(), ServerFailureKind::ServerFailurePanic);
        assert_eq!(all.failures[0].source(), ServerFailureSource::ServerFailureWeb);
        assert_eq!(all.failures[0].occurrences, 3);

        let one = get_server_failures(GetServerFailuresRequest { limit: Some(1) }, &admin, conn).unwrap();
        assert_eq!((one.failures.len(), one.has_more), (1, true));
        Ok(())
    });
}

#[test]
fn nobody_else_sees_them() {
    test_conn().test_transaction::<_, diesel::result::Error, _>(|conn| {
        let user = create_user(conn, "failure_reader");
        let refused = get_server_failures(GetServerFailuresRequest { limit: None }, &user, conn).unwrap_err();
        assert_ne!(refused.code(), Code::Ok);
        assert_eq!(refused.message(), "permission_ADMIN_required");
        Ok(())
    });
}
