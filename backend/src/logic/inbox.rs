//! The Inbox (`inbox.proto`): what a user's Messages panel shows -- Messages, Tags, subscriptions' chats -- as a snapshot
//! (`GetInbox`, and the first frame of `StreamInbox`) and as the single changed entity an event carries.
//!
//! Nothing here is cached or stored: `inbox_events` rows (see `models::inbox_models`) say only *that* something changed, and
//! `event_for` re-reads it as the user may see it at the moment it is delivered -- so an event can never carry stale or
//! unauthorized data, and one for a message that was since removed (or a tag since withdrawn) simply carries nothing.

use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validate_permission;

/// Which listing the Messages part of the Inbox is: the user's own messages if they may read them (or are an Admin), else
/// every message on the server if they may read those, else none -- the same choice the Elm client always made
/// (`Components.Messages.eligibleServers`).
pub fn message_listing_type(user: &models::User) -> Option<MessageListingType> {
    let some_user = Some(user);
    if validate_permission(&some_user, Permission::ReadPersonalMessages).is_ok() {
        Some(MessageListingType::PersonalMessages)
    } else if validate_permission(&some_user, Permission::ReadAllSystemMessages).is_ok() {
        Some(MessageListingType::AllSystemMessages)
    } else {
        None
    }
}

fn is_admin(user: &models::User) -> bool {
    validate_permission(&Some(user), Permission::Admin).is_ok()
}

/// The user's whole Inbox. Parts they have no permission for are empty -- see `Inbox`.
pub fn snapshot(user: &models::User, conn: &mut PgPooledConnection) -> Result<Inbox, Status> {
    let messages = match message_listing_type(user) {
        Some(listing_type) => {
            crate::rpcs::get_messages(
                GetMessagesRequest {
                    listing_type: listing_type as i32,
                    ..Default::default()
                },
                &Some(user),
                conn,
            )?
            .messages
        }
        None => vec![],
    };
    let tags = crate::logic::inbox_tags(user, conn)?;
    let subscriptions = build_subscriptions_for_buyers(&[user.id], conn)?
        .remove(&user.id)
        .unwrap_or_default();
    let fulfillment_subscriptions = if is_admin(user) {
        let mut all = build_all_subscriptions(conn)?;
        attach_admin_read_markers(&mut all, user.id, conn)?;
        all
    } else {
        vec![]
    };
    Ok(Inbox {
        messages,
        tags,
        friend_tag_moderation: user
            .friend_tag_moderation
            .to_proto_moderation()
            .unwrap_or(Moderation::Pending) as i32,
        subscriptions,
        fulfillment_subscriptions,
    })
}

/// The event for a change to `kind`/`entity_id` (see `models::InboxKind`), carrying the entity as `user` may see it *now* -- or
/// nothing, if it is gone or not theirs to see.
pub fn event_for(
    user: &models::User,
    kind: models::InboxKind,
    entity_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<InboxEvent, Status> {
    let mut event = InboxEvent {
        entity_id: entity_id.to_proto_id(),
        ..Default::default()
    };
    match kind {
        models::InboxKind::Message => {
            event.kind = InboxEventKind::Message as i32;
            event.message = message(user, entity_id, conn)?;
        }
        models::InboxKind::Tag => {
            event.kind = InboxEventKind::Tag as i32;
            event.tag = crate::logic::inbox_tag(entity_id, user, conn)?;
        }
        models::InboxKind::Subscription => {
            event.kind = InboxEventKind::Subscription as i32;
            // Only the buyer's own: a subscription that is someone else's (or gone) is nothing to this user.
            event.subscription = match models::get_market_subscription(entity_id, conn) {
                Ok(row) if row.buyer_id == user.id => Some(build_subscription(entity_id, conn)?),
                _ => None,
            };
        }
        models::InboxKind::Fulfillment => {
            event.kind = InboxEventKind::Fulfillment as i32;
            event.fulfillment_subscription = if is_admin(user) {
                match models::get_market_subscription(entity_id, conn) {
                    Ok(_) => {
                        let mut subscription = build_subscription(entity_id, conn)?;
                        attach_admin_read_markers(std::slice::from_mut(&mut subscription), user.id, conn)?;
                        Some(subscription)
                    }
                    Err(_) => None,
                }
            } else {
                None
            };
        }
        // Never an event of its own: a stream answers it with a fresh snapshot (`rpcs::inbox::stream_inbox`).
        models::InboxKind::Reset => {}
    }
    Ok(event)
}

/// One Message as `user` may list it, or `None` if it doesn't exist or isn't theirs (the same access `GetMessages` gives a lookup by id).
fn message(user: &models::User, message_id: i64, conn: &mut PgPooledConnection) -> Result<Option<Message>, Status> {
    let Some(listing_type) = message_listing_type(user) else {
        return Ok(None);
    };
    match crate::rpcs::get_messages(
        GetMessagesRequest {
            listing_type: listing_type as i32,
            message_id: Some(message_id.to_proto_id()),
            ..Default::default()
        },
        &Some(user),
        conn,
    ) {
        Ok(response) => Ok(response.messages.into_iter().next()),
        Err(status) if status.code() == Code::NotFound => Ok(None),
        Err(status) => Err(status),
    }
}
