//! Linking one's accounts on other servers to one's profile.

use diesel::Connection;
use tonic::Status;

use crate::marshaling::ToProtoId;
use crate::protos::*;
use crate::rpcs::{defederate_profile, federate_profile, get_users};
use crate::tests::factories::*;

#[test]
fn a_linked_account_is_on_the_profile_once_until_it_is_taken_off() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "federated_owner");
        let other = create_user(conn, "federated_other");
        let linked = |conn: &mut _, id: i64| {
            let request = GetUsersRequest { user_id: Some(id.to_proto_id()), ..Default::default() };
            get_users(request, &Some(&user), conn).unwrap().users[0].federated_profiles.clone()
        };
        let account = |id: &str| FederatedAccount { host: "elsewhere.example".to_string(), user_id: id.to_string() };
        for _ in 0..2 {
            assert_eq!(federate_profile(account("abc"), &user, conn)?, account("abc"));
        }
        federate_profile(account("def"), &user, conn)?;
        federate_profile(account("abc"), &other, conn)?;
        assert_eq!(linked(conn, user.id).len(), 2);

        defederate_profile(account("abc"), &user, conn)?;
        assert_eq!(linked(conn, user.id), vec![account("def")]);
        // Someone else's link to the same account is theirs.
        assert_eq!(linked(conn, other.id), vec![account("abc")]);
        // One that was never linked is already gone.
        defederate_profile(account("unknown"), &user, conn)?;
        Ok(())
    });
}
