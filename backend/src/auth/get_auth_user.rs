use diesel::*;
use tonic::{Code, Request, Status};

use crate::db_connection::*;
use crate::models;
use crate::schema;
use crate::schema::user_access_tokens::dsl as user_access_tokens;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;
use crate::schema::users::dsl as users;

/// The session an access token belongs to, if the token is still good: `(user_id, refresh_token_id)`.
/// The access token itself mustn't have expired *and* neither may the refresh token it was minted
/// from (a refresh token that has expired takes its access tokens with it). Expiry is checked
/// here, on every request, rather than left to the `delete_expired_tokens` job, which only runs
/// every couple of minutes -- so an access token's advertised lifetime is its real lifetime.
pub fn session_for_access_token(
    access_token: &str,
    conn: &mut PgPooledConnection,
) -> QueryResult<(i64, i64)> {
    schema::user_access_tokens::table
        .inner_join(schema::user_refresh_tokens::table)
        .select((user_refresh_tokens::user_id, user_refresh_tokens::id))
        .filter(user_access_tokens::token.eq(access_token))
        .filter(user_access_tokens::expires_at.gt(diesel::dsl::now))
        .filter(
            user_refresh_tokens::expires_at
                .is_null()
                .or(user_refresh_tokens::expires_at.gt(diesel::dsl::now.nullable())),
        )
        .first::<(i64, i64)>(conn)
}

/// The user an access token belongs to, if it is still good -- see [`session_for_access_token`].
pub fn user_id_for_access_token(
    access_token: &str,
    conn: &mut PgPooledConnection,
) -> QueryResult<i64> {
    session_for_access_token(access_token, conn).map(|(user_id, _)| user_id)
}

/// The user making a request *and* the session (refresh token) its access token was minted from, resolved together in
/// one lookup. For RPCs whose behavior depends on the session (`session_rpc!`): resolving it by a second query would
/// leave a gap in which a session being deleted turns "no session" into a request that skips the checks that depend on
/// it -- so there is no second query, and no `Option` to fall back to.
pub fn get_auth_user_and_session<T>(
    request: &Request<T>,
    conn: &mut PgPooledConnection,
) -> Result<Option<(models::User, i64)>, Status> {
    let access_token = match request.metadata().get("authorization") {
        Some(token) => match token.to_str() {
            Ok(token) => token.to_owned(),
            Err(_) => return Err(Status::new(Code::Unauthenticated, "invalid_auth_token")),
        },
        None => return Ok(None),
    };
    let (user_id, session) = session_for_access_token(&access_token, conn)
        .map_err(|_| Status::new(Code::Unauthenticated, "invalid_auth_token"))?;
    Ok(schema::users::table
        .select(models::USER_COLUMNS)
        .filter(users::id.eq(user_id))
        .first::<models::User>(conn)
        .ok()
        .map(|user| (user, session)))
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

/// For a long-lived stream authenticated once (`StreamInbox`): the user an access token belongs to, and how much longer the *session*
/// lasts -- the sooner of the access token's expiry and its refresh token's (if it has one). Fails like [`session_for_access_token`] for
/// a token that is not good.
pub fn user_and_session_lifetime(
    access_token: &str,
    conn: &mut PgPooledConnection,
) -> Result<(models::User, std::time::Duration), Status> {
    use diesel::dsl::sql;
    use diesel::sql_types::{Double, Nullable};
    let invalid = || Status::new(Code::Unauthenticated, "invalid_auth_token");
    let (user_id, _) = session_for_access_token(access_token, conn).map_err(|_| invalid())?;
    // Both expiries as seconds from the database's own clock, the one `session_for_access_token` compared them against.
    let (access_seconds, refresh_seconds): (f64, Option<f64>) = schema::user_access_tokens::table
        .inner_join(schema::user_refresh_tokens::table)
        .select((
            sql::<Double>("EXTRACT(EPOCH FROM (user_access_tokens.expires_at - now()))::float8"),
            sql::<Nullable<Double>>("EXTRACT(EPOCH FROM (user_refresh_tokens.expires_at - now()))::float8"),
        ))
        .filter(user_access_tokens::token.eq(access_token))
        .first(conn)
        .map_err(|_| invalid())?;
    let seconds = refresh_seconds.map_or(access_seconds, |refresh| refresh.min(access_seconds));
    let user = schema::users::table
        .select(models::USER_COLUMNS)
        .filter(users::id.eq(user_id))
        .first::<models::User>(conn)
        .map_err(|_| invalid())?;
    Ok((user, std::time::Duration::from_secs_f64(seconds.max(0.0))))
}
