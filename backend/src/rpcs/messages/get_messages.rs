use std::time::{Duration, SystemTime, UNIX_EPOCH};

use diesel::{
    dsl::sql,
    sql_types::{BigInt, Bool, Text, Timestamp},
    *,
};
use diesel_full_text_search::{
    configuration::TsConfigurationByName, to_tsquery_with_search_config, TsVectorExtensions,
};
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::prefix_tsquery_text;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validate_permission;
use crate::schema::{message_recipients, messages, messaging_groups, users};

const PAGE_SIZE: i64 = 200;

/// 10000-01-01T00:00:00Z in microseconds since the epoch: a `page_cursor` must name an instant before it (any stored
/// message is, fractional microseconds of the last second of year 9999 included).
const CURSOR_MICROS_LIMIT: u64 = 253_402_300_800_000_000;

/// Where a listing's next page starts: strictly older than this point. Messages are ordered by
/// `(created_at, id)` newest first, so a page boundary can fall *inside* a run of messages sharing a
/// `created_at` (one transaction inserts many with the same `now()`; `sent_before` travels as whole
/// seconds): `id` is the tie-break that makes the boundary exact.
#[derive(Clone, Copy)]
struct Cutoff {
    created_at: SystemTime,
    /// `None` for a plain `sent_before`, which has no message to break ties with.
    id: Option<i64>,
}

/// The request's cutoff: `page_cursor` (what a previous response's `next_page_cursor` said) wins over
/// `sent_before`. A cursor is `<microseconds since the epoch>.<message id>`; clients treat it as opaque.
fn cutoff(request: &GetMessagesRequest) -> Result<Option<Cutoff>, Status> {
    if let Some(cursor) = request.page_cursor.as_deref() {
        let invalid = || Status::new(Code::InvalidArgument, "invalid_page_cursor");
        let (micros, id) = cursor.split_once('.').ok_or_else(invalid)?;
        let micros: u64 = micros.parse().map_err(|_| invalid())?;
        let id: i64 = id.parse().map_err(|_| invalid())?;
        // Only instants the database can hold (and Diesel can encode) are cursors: anything past year 9999 is not one, and
        // would otherwise fail later as an internal error.
        if micros >= CURSOR_MICROS_LIMIT || id < 0 {
            return Err(invalid());
        }
        let created_at = UNIX_EPOCH
            .checked_add(Duration::from_micros(micros))
            .ok_or_else(invalid)?;
        return Ok(Some(Cutoff {
            created_at,
            id: Some(id),
        }));
    }
    Ok(request.sent_before.as_ref().map(|ts| Cutoff {
        created_at: ts.to_db(),
        id: None,
    }))
}

/// The cursor that continues a listing after `last`, the oldest message it returned.
fn next_page_cursor(last: &models::Message) -> Option<String> {
    let micros = last.created_at.duration_since(UNIX_EPOCH).ok()?.as_micros();
    Some(format!("{micros}.{}", last.id))
}

/// Narrows a boxed `messages` query to what lies strictly past `cutoff`, in `(created_at, id)` order.
macro_rules! apply_cutoff {
    ($query:expr, $cutoff:expr) => {
        match $cutoff {
            Some(Cutoff {
                created_at,
                id: Some(id),
            }) => $query
                // The plain bound lets the existing `(messaging_group_id, created_at)` index seek straight to the boundary
                // instant and skip everything already returned; the row comparison then settles the ties at that instant.
                .filter(messages::created_at.le(created_at))
                .filter(
                    diesel::dsl::sql::<Bool>("(messages.created_at, messages.id) < (")
                        .bind::<Timestamp, _>(created_at)
                        .sql(", ")
                        .bind::<BigInt, _>(id)
                        .sql(")"),
                ),
            Some(Cutoff {
                created_at,
                id: None,
            }) => $query.filter(messages::created_at.lt(created_at)),
            None => $query,
        }
    };
}

// `request.search_text`, trimmed and required non-empty - mirrors `get_users::required_search_text`/
// `get_posts::get_search_posts`'s own inline check.
fn required_search_text(request: &GetMessagesRequest) -> Result<&str, Status> {
    let search_text = request
        .search_text
        .as_deref()
        .map(str::trim)
        .filter(|search_text| !search_text.is_empty())
        .ok_or(Status::new(Code::InvalidArgument, "search_text_required"))?;
    if prefix_tsquery_text(search_text).is_empty() {
        return Err(Status::new(Code::InvalidArgument, "search_text_required"));
    }
    Ok(search_text)
}

pub fn get_messages(
    request: GetMessagesRequest,
    user: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Result<GetMessagesResponse, Status> {
    let is_system_listing = matches!(
        request.listing_type(),
        MessageListingType::AllSystemMessages | MessageListingType::AllSystemMessagesTextSearch
    );
    validate_permission(
        user,
        if is_system_listing {
            Permission::ReadAllSystemMessages
        } else {
            Permission::ReadPersonalMessages
        },
    )?;
    // `validate_permission` treats an anonymous (`None`) `user` as having no permissions at all,
    // so succeeding above guarantees `user` is `Some` here.
    let user = user.ok_or(Status::new(
        Code::Unauthenticated,
        "authentication_required",
    ))?;

    let cutoff = cutoff(&request)?;
    // Every listing fetches `PAGE_SIZE + 1` messages: the extra (oldest) one only says there are older ones, and is
    // dropped below. A single message is not a listing.
    let is_listing = request.message_id.is_none();
    let mut result = match (
        request.to_owned().message_id,
        request.to_owned().message_group_id,
        request.to_owned().from_email,
    ) {
        (Some(message_id), _, _) => {
            get_by_message_id(user, &message_id, is_system_listing, conn)?
        }
        (_, Some(message_group_id), _) => {
            get_messaging_group_messages(user, &message_group_id, is_system_listing, cutoff, conn)?
        }
        (_, _, Some(from_email)) => {
            get_by_from_email(user, &from_email, is_system_listing, cutoff, conn)?
        }
        _ if is_system_listing => get_system_messages(
            match request.listing_type() {
                MessageListingType::AllSystemMessagesTextSearch => {
                    Some(required_search_text(&request)?)
                }
                _ => None,
            },
            cutoff,
            conn,
        )?,
        _ => get_personal_messages(
            user,
            match request.listing_type() {
                MessageListingType::PersonalMessagesTextSearch => {
                    Some(required_search_text(&request)?)
                }
                _ => None,
            },
            cutoff,
            conn,
        )?,
    };

    let has_next_page = is_listing && result.len() > PAGE_SIZE as usize;
    result.truncate(PAGE_SIZE as usize);
    let next_page_cursor = if has_next_page {
        result.last().and_then(|message| next_page_cursor(&message.0))
    } else {
        None
    };

    Ok(GetMessagesResponse {
        messages: convert_messages(&result, user.id, conn),
        has_next_page: Some(has_next_page),
        next_page_cursor,
    })
}

fn get_by_message_id(
    user: &models::User,
    message_id: &str,
    is_system_listing: bool,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalableMessage>, Status> {
    let message_db_id = message_id.to_string().to_db_id_or_err("message_id")?;
    let (message, sender, group) = messages::table
        .left_join(users::table.on(messages::from_user_id.eq(users::id.nullable())))
        .inner_join(
            messaging_groups::table.on(messages::messaging_group_id.eq(messaging_groups::id)),
        )
        .filter(messages::id.eq(message_db_id))
        .select((
            models::MESSAGE_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            messaging_groups::all_columns,
        ))
        .first::<(
            models::Message,
            Option<models::Author>,
            models::MessagingGroup,
        )>(conn)
        .map_err(|e| lookup_error(e, "message_not_found"))?;

    // Non-admin access is limited to messages the user sent or was a To/Cc/Bcc recipient of -
    // matching `get_personal_messages`' own access filter (see its doc comment).
    if !is_system_listing {
        let is_bcc_recipient = message_recipients::table
            .filter(message_recipients::message_id.eq(message_db_id))
            .filter(message_recipients::user_id.eq(user.id))
            .count()
            .get_result::<i64>(conn)
            .unwrap_or(0)
            > 0;
        let is_participant = message.from_user_id == Some(user.id)
            || group.sorted_user_ids.contains(&Some(user.id))
            || is_bcc_recipient;
        if !is_participant {
            return Err(Status::new(Code::NotFound, "message_not_found"));
        }
    }

    let viewing_user_id = if is_system_listing {
        None
    } else {
        Some(user.id)
    };
    Ok(vec![MarshalableMessage(
        message,
        sender,
        Some(group),
        viewing_user_id,
    )])
}

fn get_messaging_group_messages(
    user: &models::User,
    message_group_id: &str,
    is_system_listing: bool,
    cutoff: Option<Cutoff>,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalableMessage>, Status> {
    let group_db_id = message_group_id
        .to_string()
        .to_db_id_or_err("message_group_id")?;
    let group = messaging_groups::table
        .find(group_db_id)
        .first::<models::MessagingGroup>(conn)
        .map_err(|e| lookup_error(e, "messaging_group_not_found"))?;

    // Unlike `get_by_message_id`, Bcc'd recipients don't get a pass here - browsing an entire
    // group's history is exactly the access `MessagingGroup.sorted_user_ids` (deliberately
    // excluding Bcc) is meant to gate. See `models::MessagingGroup`'s doc comment.
    if !is_system_listing && !group.sorted_user_ids.contains(&Some(user.id)) {
        return Err(Status::new(Code::NotFound, "messaging_group_not_found"));
    }

    let mut query = messages::table
        .left_join(users::table.on(messages::from_user_id.eq(users::id.nullable())))
        .filter(messages::messaging_group_id.eq(group_db_id))
        .select((models::MESSAGE_COLUMNS, models::AUTHOR_COLUMNS.nullable()))
        .order((messages::created_at.desc(), messages::id.desc()))
        .limit(PAGE_SIZE + 1)
        .into_boxed();

    query = apply_cutoff!(query, cutoff);

    let viewing_user_id = if is_system_listing {
        None
    } else {
        Some(user.id)
    };
    let result = query
        .load::<(models::Message, Option<models::Author>)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_messages"))?
        .into_iter()
        .map(|(message, sender)| {
            MarshalableMessage(message, sender, Some(group.clone()), viewing_user_id)
        })
        .collect();

    Ok(result)
}

// Expands the client-side "grouped by sender" fallback a message with no visible
// `messaging_group` falls into (see `Message.messaging_group`'s own doc comment) - unlike
// `get_messaging_group_messages`, there's no server-side entity this is backed by, just a plain
// filter on `messages.email_headers->>'from'` matching some prior response's own `Message.from`
// verbatim. Since `from` is unauthenticated/spoofable (see `protos/messages.proto`'s top-level
// doc comment), so is this filter - two messages "from" the same address only actually share a
// sender if you already trust that address wasn't spoofed. Access is the same rule
// `get_personal_messages` uses (sender, a group member, or a Bcc recipient) for a non-admin
// caller; an admin (`is_system_listing`) sees every match server-wide, as with
// `get_system_messages`.
fn get_by_from_email(
    user: &models::User,
    from_email: &str,
    is_system_listing: bool,
    cutoff: Option<Cutoff>,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalableMessage>, Status> {
    let mut query = messages::table
        .inner_join(
            messaging_groups::table.on(messages::messaging_group_id.eq(messaging_groups::id)),
        )
        .left_join(users::table.on(messages::from_user_id.eq(users::id.nullable())))
        .left_join(
            message_recipients::table.on(message_recipients::message_id
                .eq(messages::id)
                .and(message_recipients::user_id.eq(user.id))),
        )
        .filter(messages::email_headers.is_not_null().and(
            sql::<Bool>("messages.email_headers->>'from' = ").bind::<Text, _>(from_email),
        ))
        .select((
            models::MESSAGE_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            messaging_groups::all_columns,
        ))
        .order((messages::created_at.desc(), messages::id.desc()))
        .limit(PAGE_SIZE + 1)
        .into_boxed();

    if !is_system_listing {
        query = query.filter(
            messages::from_user_id
                .eq(user.id)
                .or(messaging_groups::sorted_user_ids.contains(vec![user.id]))
                .or(message_recipients::user_id.eq(user.id)),
        );
    }

    query = apply_cutoff!(query, cutoff);

    let viewing_user_id = if is_system_listing {
        None
    } else {
        Some(user.id)
    };
    let result = query
        .load::<(
            models::Message,
            Option<models::Author>,
            models::MessagingGroup,
        )>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_messages"))?
        .into_iter()
        .map(|(message, sender, group)| {
            MarshalableMessage(message, sender, Some(group), viewing_user_id)
        })
        .collect();

    Ok(result)
}

// Messages the user sent, received (To/Cc, via their MessagingGroup membership), or was Bcc'd on
// (via `message_recipients` - see `models::MessagingGroup`'s doc comment on why Bcc isn't part of
// `sorted_user_ids`). `search_text` (when present) matches `messages.search_text` (subject/body) or
// the sender's `users.search_text` (username/real name), per `GetMessagesRequest.search_text`'s doc
// comment.
fn get_personal_messages(
    user: &models::User,
    search_text: Option<&str>,
    cutoff: Option<Cutoff>,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalableMessage>, Status> {
    let mut query = messages::table
        .inner_join(
            messaging_groups::table.on(messages::messaging_group_id.eq(messaging_groups::id)),
        )
        .left_join(users::table.on(messages::from_user_id.eq(users::id.nullable())))
        .left_join(
            message_recipients::table.on(message_recipients::message_id
                .eq(messages::id)
                .and(message_recipients::user_id.eq(user.id))),
        )
        .filter(
            messages::from_user_id
                .eq(user.id)
                .or(messaging_groups::sorted_user_ids.contains(vec![user.id]))
                .or(message_recipients::user_id.eq(user.id)),
        )
        .select((
            models::MESSAGE_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            messaging_groups::all_columns,
        ))
        .order((messages::created_at.desc(), messages::id.desc()))
        .limit(PAGE_SIZE + 1)
        .into_boxed();

    query = apply_cutoff!(query, cutoff);

    if let Some(search_text) = search_text {
        // "simple" (not "english") to match messages_build_search_text/users_build_search_text's
        // indexing config - see 2026-07-23-012047_add_search_text_no_stopwords.
        let message_query = to_tsquery_with_search_config(
            TsConfigurationByName("simple"),
            prefix_tsquery_text(search_text),
        );
        let sender_query = to_tsquery_with_search_config(
            TsConfigurationByName("simple"),
            prefix_tsquery_text(search_text),
        );
        query = query.filter(
            messages::search_text
                .matches(message_query)
                .or(users::search_text.matches(sender_query)),
        );
    }

    let result = query
        .load::<(
            models::Message,
            Option<models::Author>,
            models::MessagingGroup,
        )>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_messages"))?
        .into_iter()
        .map(|(message, sender, group)| {
            MarshalableMessage(message, sender, Some(group), Some(user.id))
        })
        .collect();

    Ok(result)
}

// `ALL_SYSTEM_MESSAGES(_TEXT_SEARCH)` - every Message on the server, `messaging_group` always
// shown (see `MarshalableMessage`'s doc comment). Requires `READ_ALL_SYSTEM_MESSAGES` (checked by
// `get_messages` before dispatching here).
fn get_system_messages(
    search_text: Option<&str>,
    cutoff: Option<Cutoff>,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalableMessage>, Status> {
    let mut query = messages::table
        .inner_join(
            messaging_groups::table.on(messages::messaging_group_id.eq(messaging_groups::id)),
        )
        .left_join(users::table.on(messages::from_user_id.eq(users::id.nullable())))
        .select((
            models::MESSAGE_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            messaging_groups::all_columns,
        ))
        .order((messages::created_at.desc(), messages::id.desc()))
        .limit(PAGE_SIZE + 1)
        .into_boxed();

    query = apply_cutoff!(query, cutoff);

    if let Some(search_text) = search_text {
        let message_query = to_tsquery_with_search_config(
            TsConfigurationByName("simple"),
            prefix_tsquery_text(search_text),
        );
        let sender_query = to_tsquery_with_search_config(
            TsConfigurationByName("simple"),
            prefix_tsquery_text(search_text),
        );
        query = query.filter(
            messages::search_text
                .matches(message_query)
                .or(users::search_text.matches(sender_query)),
        );
    }

    let result = query
        .load::<(
            models::Message,
            Option<models::Author>,
            models::MessagingGroup,
        )>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_messages"))?
        .into_iter()
        .map(|(message, sender, group)| MarshalableMessage(message, sender, Some(group), None))
        .collect();

    Ok(result)
}

/// What a failed single-row lookup means to the client: only a row that is really absent is `NotFound` -- a client treats that as
/// final (the thread is gone or not theirs) -- while any other database failure is `Internal`, which a client may simply retry.
fn lookup_error(error: diesel::result::Error, not_found: &'static str) -> Status {
    match error {
        diesel::result::Error::NotFound => Status::new(Code::NotFound, not_found),
        _ => Status::new(Code::Internal, "error_loading_messages"),
    }
}
