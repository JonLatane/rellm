//! Which network address a request came from, for per-client limits (`logic::auth_throttle`) -- but only if the deployment says how to
//! find it, because a wrong guess is worse than none: behind a reverse proxy the connection's own peer address is the *proxy's*, one
//! address shared by every user, and limiting failures per client would let one person's typos (or one attacker's guesses) lock
//! everyone out.
//!
//! `RELLM_CLIENT_IP_SOURCE`:
//! - unset, empty or `none` (the default): addresses aren't used, only per-account limits apply;
//! - `peer`: the connection's own address -- when clients connect to this server directly;
//! - `x-forwarded-for:N`: the Nth address from the right of the `X-Forwarded-For` header -- N is how many trusted proxies sit in front
//!   of the server (`1`: the address the nearest one saw connecting; `2` when a CDN is in front of that proxy, ...). Entries further
//!   left are whatever the client or an outer, untrusted hop claimed, so they are never used.
//!
//! IPv6 addresses are reduced to their /64 (a client typically holds a whole one, so rotating within it must not escape the limit).

use std::net::{IpAddr, Ipv6Addr};

use tonic::Request;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClientIpSource {
    None,
    Peer,
    /// The Nth entry from the right of `X-Forwarded-For` (1 = last).
    ForwardedFor(usize),
}

pub fn parse_source(setting: &str) -> ClientIpSource {
    let setting = setting.trim().to_ascii_lowercase();
    match setting.as_str() {
        "" | "none" => ClientIpSource::None,
        "peer" => ClientIpSource::Peer,
        other => match other.strip_prefix("x-forwarded-for:").map(str::parse::<usize>) {
            Some(Ok(hops)) if hops >= 1 => ClientIpSource::ForwardedFor(hops),
            _ => {
                log::warn!("RELLM_CLIENT_IP_SOURCE is not understood; client addresses won't be used");
                ClientIpSource::None
            }
        },
    }
}

/// The client's address as `source` defines it, if it can be found and is an address.
pub fn pick_client_ip(source: ClientIpSource, peer: Option<IpAddr>, forwarded_for: Option<&str>) -> Option<IpAddr> {
    match source {
        ClientIpSource::None => None,
        ClientIpSource::Peer => peer,
        ClientIpSource::ForwardedFor(hops) => forwarded_for?
            .split(',')
            .rev()
            .nth(hops - 1)?
            .trim()
            .parse::<IpAddr>()
            .ok(),
    }
}

/// The text a client address is recorded under: the address, or an IPv6 address's /64.
pub fn canonical(ip: IpAddr) -> String {
    match ip {
        IpAddr::V4(v4) => v4.to_string(),
        IpAddr::V6(v6) => {
            let mut segments = v6.segments();
            for segment in segments.iter_mut().skip(4) {
                *segment = 0;
            }
            format!("{}/64", Ipv6Addr::from(segments))
        }
    }
}

lazy_static! {
    static ref SOURCE: ClientIpSource = parse_source(&std::env::var("RELLM_CLIENT_IP_SOURCE").unwrap_or_default());
}

/// The key (see `logic::auth_throttle::client_subject`) to record this request's client under, or `None` if the deployment doesn't
/// say how to identify clients or the address can't be found.
pub fn client_key<T>(request: &Request<T>) -> Option<String> {
    let forwarded_for = request
        .metadata()
        .get("x-forwarded-for")
        .and_then(|value| value.to_str().ok());
    let ip = pick_client_ip(*SOURCE, request.remote_addr().map(|a| a.ip()), forwarded_for)?;
    Some(crate::logic::auth_throttle::client_subject(&canonical(ip)))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ip(s: &str) -> IpAddr {
        s.parse().unwrap()
    }

    #[test]
    fn the_setting_is_parsed_and_unknown_ones_mean_off() {
        assert_eq!(parse_source(""), ClientIpSource::None);
        assert_eq!(parse_source("none"), ClientIpSource::None);
        assert_eq!(parse_source("PEER"), ClientIpSource::Peer);
        assert_eq!(parse_source("x-forwarded-for:1"), ClientIpSource::ForwardedFor(1));
        assert_eq!(parse_source("X-Forwarded-For: 2"), ClientIpSource::None, "no space allowed after the colon");
        assert_eq!(parse_source("x-forwarded-for:0"), ClientIpSource::None);
        assert_eq!(parse_source("x-forwarded-for:two"), ClientIpSource::None);
        assert_eq!(parse_source("cf-connecting-ip"), ClientIpSource::None);
    }

    #[test]
    fn nothing_is_used_unless_configured() {
        let peer = Some(ip("10.0.0.1"));
        assert_eq!(pick_client_ip(ClientIpSource::None, peer, Some("1.2.3.4")), None);
        assert_eq!(pick_client_ip(ClientIpSource::Peer, peer, Some("1.2.3.4")), peer);
        assert_eq!(pick_client_ip(ClientIpSource::Peer, None, None), None);
    }

    #[test]
    fn forwarded_for_counts_trusted_hops_from_the_right_and_ignores_what_a_client_claims() {
        // The client sent "6.6.6.6"; the CDN added the client's real address; the proxy added the CDN's.
        let header = "6.6.6.6, 203.0.113.9, 198.51.100.7";
        assert_eq!(pick_client_ip(ClientIpSource::ForwardedFor(1), None, Some(header)), Some(ip("198.51.100.7")));
        assert_eq!(pick_client_ip(ClientIpSource::ForwardedFor(2), None, Some(header)), Some(ip("203.0.113.9")));
        // More hops than entries, a missing header, or something that isn't an address: no client.
        assert_eq!(pick_client_ip(ClientIpSource::ForwardedFor(4), None, Some(header)), None);
        assert_eq!(pick_client_ip(ClientIpSource::ForwardedFor(1), None, None), None);
        assert_eq!(pick_client_ip(ClientIpSource::ForwardedFor(1), None, Some("not-an-ip")), None);
    }

    #[test]
    fn ipv6_clients_are_keyed_by_their_slash_64() {
        assert_eq!(canonical(ip("203.0.113.9")), "203.0.113.9");
        assert_eq!(canonical(ip("2001:db8:1:2:aaaa:bbbb:cccc:dddd")), "2001:db8:1:2::/64");
        assert_eq!(canonical(ip("2001:db8:1:2:1::1")), canonical(ip("2001:db8:1:2:ffff::2")));
        assert_ne!(canonical(ip("2001:db8:1:2::1")), canonical(ip("2001:db8:1:3::1")));
    }
}
