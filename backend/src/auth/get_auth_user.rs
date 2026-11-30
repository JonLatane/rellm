use diesel::*;
use tonic::{Code, Request, Status};

use crate::db_connection::*;
use crate::models;
use crate::schema;
use crate::schema::user_access_tokens::dsl as user_access_tokens;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;
use crate::schema::users::dsl as users;

/// The user an access token belongs to, if the token is still good: the access token itself
/// hasn't expired *and* the refresh token it was minted from hasn't either (a refresh token
/// that has expired takes its access tokens with it). Expiry is checked here, on every request,
/// rather than left to the `delete_expired_tokens` job, which only runs every couple of
/// minutes -- so an access token's advertised lifetime is its real lifetime.
pub fn user_id_for_access_token(
    access_token: &str,
    conn: &mut PgPooledConnection,
) -> QueryResult<i64> {
    schema::user_access_tokens::table
        .inner_join(schema::user_refresh_tokens::table)
        .select(user_refresh_tokens::user_id)
        .filter(user_access_tokens::token.eq(access_token))
        .filter(user_access_tokens::expires_at.gt(diesel::dsl::now))
        .filter(
            user_refresh_tokens::expires_at
                .is_null()
                .or(user_refresh_tokens::expires_at.gt(diesel::dsl::now.nullable())),
        )
        .first::<i64>(conn)
}

pub fn get_auth_user_id<T>(
    request: &Request<T>,
    conn: &mut PgPooledConnection,
) -> Result<Option<i64>, Status> {
    let access_token = match request.metadata().get("authorization") {
        Some(token) => match token.to_str() {
            Ok(token) => token.to_owned(),
            Err(_) => return Err(Status::new(Code::Unauthenticated, "invalid_auth_token")),
        },
        None => return Ok(None),
    };

    match user_id_for_access_token(&access_token, conn) {
        Ok(user_id) => Ok(Some(user_id)),
        // The client's cue to fetch a new access token with its refresh token (`AccessToken`);
        // only if *that* fails is the session actually over.
        Err(_) => Err(Status::new(Code::Unauthenticated, "invalid_auth_token")),
    }
}

pub fn get_auth_user<T>(
    request: &Request<T>,
    conn: &mut PgPooledConnection,
) -> Result<Option<models::User>, Status> {
    let user_id = get_auth_user_id(request, conn);
    match user_id {
        Ok(Some(user_id)) => Ok(schema::users::table
            .select(models::USER_COLUMNS)
            .filter(users::id.eq(user_id))
            .first::<models::User>(conn)
            .ok()),
        Ok(None) => Ok(None),
        Err(status) => Err(status),
    }
    // let user: models::User = match user_id {
    //     Err(status) => return Err(status),
    //     Ok(user_id) => schema::users::table
    //         .filter(users::id.eq(user_id))
    //         .first::<models::User>(conn)
    //         .unwrap(),
    // };
    // Ok(user)
}
