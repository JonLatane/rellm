use std::collections::HashMap;

use diesel::*;
use prost_wkt_types::Timestamp;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::protos::session_push_registration::Channel;
use crate::protos::*;
use crate::schema::{apns_devices, fcm_devices, push_subscriptions};

/// The most registrations listed for one session.
const MAX_LISTED_PER_SESSION: usize = 20;

/// Fills in `push_registrations` on each of `sessions` (session IDs are `RefreshTokenMetadata.id`): the Web Push subscriptions, APNs
/// devices and FCM devices bound to that session (`refresh_token_id`). Only what each delivers *to* is reported -- the push service's
/// host, the app's bundle ID or package name -- never the endpoint or device token, which are secrets.
pub(super) fn attach_push_registrations(
    sessions: &mut [&mut RefreshTokenMetadata],
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let ids: Vec<i64> = sessions.iter().map(|s| s.id as i64).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let internal = |what: &str, e: diesel::result::Error| {
        log::error!(
            "Failed to load {} for sessions: {:?}",
            what,
            crate::logic::log_redaction::safe_error(&e)
        );
        Status::new(Code::Internal, "data_error")
    };
    let mut found: HashMap<i64, Vec<SessionPushRegistration>> = HashMap::new();

    let web: Vec<(Option<i64>, String, std::time::SystemTime)> = push_subscriptions::table
        .filter(push_subscriptions::refresh_token_id.eq_any(&ids))
        .order(push_subscriptions::created_at.desc())
        .select((push_subscriptions::refresh_token_id, push_subscriptions::endpoint, push_subscriptions::created_at))
        .load(conn)
        .map_err(|e| internal("web push subscriptions", e))?;
    for (session, endpoint, created_at) in web {
        if let Some(session) = session {
            found.entry(session).or_default().push(SessionPushRegistration {
                channel: Channel::Web as i32,
                target: push_service_host(&endpoint),
                sandbox: false,
                created_at: Some(Timestamp::from(created_at)),
            });
        }
    }

    let apns: Vec<(Option<i64>, String, bool, std::time::SystemTime)> = apns_devices::table
        .filter(apns_devices::refresh_token_id.eq_any(&ids))
        .order(apns_devices::created_at.desc())
        .select((apns_devices::refresh_token_id, apns_devices::bundle_id, apns_devices::sandbox, apns_devices::created_at))
        .load(conn)
        .map_err(|e| internal("APNs devices", e))?;
    for (session, bundle_id, sandbox, created_at) in apns {
        if let Some(session) = session {
            found.entry(session).or_default().push(SessionPushRegistration {
                channel: Channel::Apns as i32,
                target: bundle_id,
                sandbox,
                created_at: Some(Timestamp::from(created_at)),
            });
        }
    }

    let fcm: Vec<(Option<i64>, String, std::time::SystemTime)> = fcm_devices::table
        .filter(fcm_devices::refresh_token_id.eq_any(&ids))
        .order(fcm_devices::created_at.desc())
        .select((fcm_devices::refresh_token_id, fcm_devices::package_name, fcm_devices::created_at))
        .load(conn)
        .map_err(|e| internal("FCM devices", e))?;
    for (session, package_name, created_at) in fcm {
        if let Some(session) = session {
            found.entry(session).or_default().push(SessionPushRegistration {
                channel: Channel::Fcm as i32,
                target: package_name,
                sandbox: false,
                created_at: Some(Timestamp::from(created_at)),
            });
        }
    }

    for session in sessions.iter_mut() {
        let mut registrations = found.remove(&(session.id as i64)).unwrap_or_default();
        // Newest first across the three channels (each query is newest first, but only within its own), then no more than a screenful:
        // an account piling up subscriptions can't make every read heavy, and what is cut is the oldest, whatever its channel.
        registrations.sort_by_key(|r| std::cmp::Reverse(r.created_at.as_ref().map(|t| (t.seconds, t.nanos))));
        registrations.truncate(MAX_LISTED_PER_SESSION);
        session.push_registrations = registrations;
    }
    Ok(())
}

/// The host a Web Push endpoint is at (`https://fcm.googleapis.com/fcm/send/<secret>` -> `fcm.googleapis.com`): the endpoint's path is
/// the capability to push to the browser, so it is never reported. An address that isn't a URL with a host is "unknown".
pub(super) fn push_service_host(endpoint: &str) -> String {
    let host = endpoint
        .trim()
        .split_once("://")
        .map(|(_, rest)| rest)
        .and_then(|rest| rest.split(['/', '?', '#']).next())
        .and_then(|authority| authority.rsplit('@').next())
        .map(|host_port| match host_port.strip_prefix('[') {
            // An IPv6 literal keeps its brackets and everything inside them; only a port after them goes.
            Some(rest) => rest.split_once(']').map_or(String::new(), |(addr, _)| format!("[{}]", addr)).to_ascii_lowercase(),
            None => host_port.split(':').next().unwrap_or(host_port).to_ascii_lowercase(),
        })
        .unwrap_or_default();
    if host.is_empty() { "unknown".to_string() } else { host }
}

#[cfg(test)]
mod tests {
    use super::push_service_host;

    #[test]
    fn the_host_of_a_push_endpoint_never_carries_its_secret_path() {
        assert_eq!(push_service_host("https://fcm.googleapis.com/fcm/send/abc:def"), "fcm.googleapis.com");
        assert_eq!(push_service_host("https://Web.Push.Apple.com:443/wpush/v2/SECRET?x=1"), "web.push.apple.com");
        assert_eq!(push_service_host("https://user:pw@updates.push.services.mozilla.com/wpush/v2/x"), "updates.push.services.mozilla.com");
        assert_eq!(push_service_host("https://[2001:DB8::1]:8443/wpush/SECRET"), "[2001:db8::1]");
        assert_eq!(push_service_host("not a url"), "unknown");
        assert_eq!(push_service_host("https:///path"), "unknown");
    }
}
