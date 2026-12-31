//! **Federated post IDs**: how a post of any network Rellm federates with is named in the protocol and stored in the database
//! (`user_starred_federated_posts`, `user_saved_federated_posts`). The format is documented for clients on
//! `FederatedPostRequest.post_id` in `posts.proto`; it is the web app's own address for the post (`/post/{id}`, see
//! `Components.Posts.postHref`/`starKey` in the Elm SPA).
//!
//! [`FederatedPostId::parse`] is the only way in and [`FederatedPostId`]'s `Display` the only way out. Whatever is parsed is fully
//! validated, and displays in one canonical spelling, so two spellings of one post are one database value. Nothing here contacts
//! another server.

use std::fmt;

use tonic::{Code, Status};

use super::{ToDbId, ToProtoId};

/// The longest canonical ID stored (the columns are `VARCHAR(800)`): a 128-character DID, a 512-character record key and the rest.
const MAX_LENGTH: usize = 800;

/// A post on another server or network -- or, for `Rellm`, possibly on this one (see [`FederatedPostId::is_on`]).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum FederatedPostId {
    /// `{post_id}@{host}`: a post of the Rellm server whose *frontend* host is `host` (lower case, perhaps with a `:port`).
    Rellm { post_id: String, host: String },
    /// `{status_id}@mastodon:{host}`: a status of a Mastodon(-compatible) instance.
    Mastodon { status_id: String, host: String },
    /// `{did}~{rkey}@bluesky`: the `app.bsky.feed.post` record `rkey` of the account `did`.
    Bluesky { did: String, rkey: String },
}

impl FederatedPostId {
    /// Parses any accepted spelling: `None` unless every part is well-formed.
    pub fn parse(raw: &str) -> Option<FederatedPostId> {
        // Longer than any valid spelling, `at://` and `@bluesky:{handle}` included.
        if raw.len() > MAX_LENGTH + 300 {
            return None;
        }
        // `at://{did}/app.bsky.feed.post/{rkey}`, bare or with the web app's `@bluesky:` host tag.
        let (id, host) = match raw.split_once('@') {
            Some(parts) => parts,
            None if raw.starts_with("at://") => (raw, "bluesky"),
            None => return None,
        };
        let parsed = if host == "bluesky" || host.starts_with("bluesky:") {
            // What follows `bluesky:` is at most the handle the post was reached through, which says nothing about the post.
            let handle = host.strip_prefix("bluesky:").unwrap_or("");
            if !handle.is_empty() && !is_public_hostname(handle) {
                return None;
            }
            let (did, rkey) = match id.strip_prefix("at://") {
                Some(path) => path.split_once("/app.bsky.feed.post/")?,
                None => id.split_once('~')?,
            };
            (is_did(did) && is_record_key(rkey))
                .then(|| FederatedPostId::Bluesky { did: did.to_string(), rkey: rkey.to_string() })
        } else if let Some(instance) = host.strip_prefix("mastodon:") {
            (is_public_hostname(instance) && is_status_id(id))
                .then(|| FederatedPostId::Mastodon { status_id: id.to_string(), host: instance.to_ascii_lowercase() })
        } else {
            let post_id = id.to_string();
            // Re-encoding is the check that this is *the* spelling of the ID, not just something that decodes.
            let canonical = post_id.to_db_id().ok().is_some_and(|db_id| db_id.to_proto_id() == post_id);
            (canonical && is_server_host(host))
                .then(|| FederatedPostId::Rellm { post_id, host: host.to_ascii_lowercase() })
        }?;
        (parsed.to_string().len() <= MAX_LENGTH).then_some(parsed)
    }

    /// `parse`, failing as the RPCs do. The message never repeats the input (see CLAUDE.md on logging).
    pub fn parse_or_err(raw: &str) -> Result<FederatedPostId, Status> {
        FederatedPostId::parse(raw).ok_or_else(|| Status::new(Code::InvalidArgument, "invalid_federated_post_id"))
    }

    /// The plain post ID, if this is a post of a Rellm server known by one of `own_hosts` (lower case).
    pub fn is_on(&self, own_hosts: &[String]) -> Option<&str> {
        match self {
            FederatedPostId::Rellm { post_id, host } if own_hosts.contains(host) => Some(post_id),
            _ => None,
        }
    }
}

impl fmt::Display for FederatedPostId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            FederatedPostId::Rellm { post_id, host } => write!(f, "{post_id}@{host}"),
            FederatedPostId::Mastodon { status_id, host } => write!(f, "{status_id}@mastodon:{host}"),
            FederatedPostId::Bluesky { did, rkey } => write!(f, "{did}~{rkey}@bluesky"),
        }
    }
}

/// A Mastodon status ID is a number; other software speaking its API (GoToSocial, Pleroma) uses ULIDs and flake IDs.
fn is_status_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && s.chars().all(|c| c.is_ascii_alphanumeric())
}

/// A DNS name with at least two labels.
fn is_public_hostname(s: &str) -> bool {
    s.contains('.') && is_hostname(s)
}

fn is_hostname(s: &str) -> bool {
    s.len() <= 253
        && s.split('.').all(|label| {
            !label.is_empty()
                && label.len() <= 63
                && !label.starts_with('-')
                && !label.ends_with('-')
                && label.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
        })
}

/// A Rellm frontend host: a DNS name or IPv4 address, or `localhost` in development, with an optional port.
fn is_server_host(s: &str) -> bool {
    let (name, port) = match s.split_once(':') {
        Some((name, port)) => (name, Some(port)),
        None => (s, None),
    };
    let port_ok = port.is_none_or(|p| p.chars().all(|c| c.is_ascii_digit()) && p.parse::<u16>().is_ok_and(|n| n > 0) && !p.starts_with('0'));
    port_ok && (is_public_hostname(name) || name.eq_ignore_ascii_case("localhost"))
}

fn is_did(s: &str) -> bool {
    let mut parts = s.splitn(3, ':');
    let well_formed = parts.next() == Some("did")
        && parts.next().is_some_and(|method| !method.is_empty() && method.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit()))
        && parts.next().is_some_and(|id| !id.is_empty());
    well_formed && s.len() <= 128 && s.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, ':' | '.' | '-' | '_'))
}

fn is_record_key(s: &str) -> bool {
    !s.is_empty()
        && s != "."
        && s != ".."
        && s.len() <= 512
        && s.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_' | '~' | ':'))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn canonical(raw: &str) -> Option<String> {
        FederatedPostId::parse(raw).map(|id| id.to_string())
    }

    const DID: &str = "did:plc:z72i7hdynmk6r22z27h6tvur";

    #[test]
    fn every_network_parses_and_is_already_canonical() {
        let rellm = format!("{}@bullcity.social", 1234i64.to_proto_id());
        for id in [
            rellm.as_str(),
            "113700000000000000@mastodon:mastodon.social",
            "01HE7Y659ZWZG1SRNS3JTMZGQ6@mastodon:gts.example.org",
            &format!("{DID}~3lbqexample2x@bluesky"),
            "did:web:example.com~3lbqexample2x@bluesky",
        ] {
            assert_eq!(canonical(id).as_deref(), Some(id));
        }
        let local = format!("{}@localhost:8000", 1234i64.to_proto_id());
        assert_eq!(canonical(&local), Some(local));
    }

    #[test]
    fn other_spellings_become_the_canonical_one() {
        let bluesky = format!("{DID}~3lbq@bluesky");
        for spelling in [
            format!("{DID}~3lbq@bluesky:"),
            format!("{DID}~3lbq@bluesky:jon.bsky.social"),
            format!("at://{DID}/app.bsky.feed.post/3lbq"),
            format!("at://{DID}/app.bsky.feed.post/3lbq@bluesky:"),
        ] {
            assert_eq!(canonical(&spelling), Some(bluesky.clone()), "{spelling}");
        }
        assert_eq!(canonical("12@mastodon:Mastodon.Social").as_deref(), Some("12@mastodon:mastodon.social"));
        let id = 1234i64.to_proto_id();
        assert_eq!(canonical(&format!("{id}@BullCity.social")), Some(format!("{id}@bullcity.social")));
    }

    #[test]
    fn anything_malformed_is_refused() {
        let id = 1234i64.to_proto_id();
        for bad in [
            "".to_string(),
            "@".to_string(),
            id.clone(),
            format!("{id}@"),
            format!("{id}@nodots"),
            format!("{id}@bad_host.com"),
            format!("{id}@-bad.com"),
            format!("{id}@a..com"),
            format!("{id}@example.com:0"),
            format!("{id}@example.com:99999"),
            format!("{id}@example.com:80:80"),
            format!("{id}@example.com/path"),
            format!("{id}@example.com@example.com"),
            format!(" {id}@example.com"),
            "0OIl@example.com".to_string(),
            "abc@example.com".to_string(),
            "12@mastodon:".to_string(),
            "12@mastodon:localhost".to_string(),
            "1 2@mastodon:mastodon.social".to_string(),
            "../1@mastodon:mastodon.social".to_string(),
            format!("{DID}@bluesky"),
            format!("{DID}~@bluesky"),
            format!("{DID}~a/b@bluesky"),
            format!("{DID}~3lbq@bluesky:not a handle"),
            "did:~3lbq@bluesky".to_string(),
            "jon.bsky.social~3lbq@bluesky".to_string(),
            format!("at://{DID}/app.bsky.feed.like/3lbq"),
            format!("{DID}~{}@bluesky", "a".repeat(513)),
            format!("{id}@{}.com", "a.".repeat(500)),
        ] {
            assert_eq!(canonical(&bad), None, "{bad}");
        }
    }

    #[test]
    fn a_post_of_this_server_is_recognized_by_its_host() {
        let id = 1234i64.to_proto_id();
        let own = vec!["bullcity.social".to_string()];
        assert_eq!(FederatedPostId::parse(&format!("{id}@BULLCITY.social")).unwrap().is_on(&own), Some(id.as_str()));
        assert_eq!(FederatedPostId::parse(&format!("{id}@rellm.org")).unwrap().is_on(&own), None);
        assert_eq!(FederatedPostId::parse("12@mastodon:bullcity.social").unwrap().is_on(&own), None);
    }
}
