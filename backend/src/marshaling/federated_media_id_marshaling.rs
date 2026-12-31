//! **Federated media IDs**: how a media item of another Rellm server is named in the protocol and stored in the database
//! (`user_starred_federated_media`, `user_saved_federated_media`): `{media id}@{frontend host}`, documented for clients on
//! `MediaStarRequest.media_id` in `media.proto`. The same parts and rules as a Rellm [`FederatedPostId`], which does the work; Mastodon and
//! Bluesky have no counterpart, as their files belong to a post.

use std::fmt;

use tonic::{Code, Status};

use super::FederatedPostId;

/// A media item on some Rellm server, possibly this one (see [`FederatedMediaId::is_on`]).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct FederatedMediaId(FederatedPostId);

impl FederatedMediaId {
    pub fn parse(raw: &str) -> Option<FederatedMediaId> {
        FederatedPostId::parse(raw).filter(|id| matches!(id, FederatedPostId::Rellm { .. })).map(FederatedMediaId)
    }

    /// `parse`, failing as the RPCs do. The message never repeats the input (see CLAUDE.md on logging).
    pub fn parse_or_err(raw: &str) -> Result<FederatedMediaId, Status> {
        FederatedMediaId::parse(raw).ok_or_else(|| Status::new(Code::InvalidArgument, "invalid_federated_media_id"))
    }

    /// The plain media ID, if this is an item of a server known by one of `own_hosts` (lower case).
    pub fn is_on(&self, own_hosts: &[String]) -> Option<&str> {
        self.0.is_on(own_hosts)
    }
}

impl fmt::Display for FederatedMediaId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        self.0.fmt(f)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::marshaling::ToProtoId;

    #[test]
    fn only_rellm_media_has_a_federated_id() {
        let id = 1234i64.to_proto_id();
        assert_eq!(FederatedMediaId::parse(&format!("{id}@BullCity.social")).unwrap().to_string(), format!("{id}@bullcity.social"));
        for bad in [id.as_str(), "12@mastodon:mastodon.social", "did:plc:abc~3lbq@bluesky", "abc@example.com", ""] {
            assert_eq!(FederatedMediaId::parse(bad), None, "{bad}");
        }
    }
}
