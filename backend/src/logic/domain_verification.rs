//! Proof that a Rellm Subdomain's *custom frontend domain* (`SubdomainSettings.custom_frontend_host`) belongs to the user who
//! claimed it.
//!
//! Without it, anyone could claim `somebody-elses-site.com` for their own subdomain: the day its real owner points that
//! domain at this server (for their own site, or just to have a landing page), visitors would see the claimant's
//! content under it. So a claim is **pending** -- stored, shown to its owner, but never resolved
//! (`models::get_user_by_subdomain_frontend_host` only finds verified ones) -- until the owner publishes a DNS `TXT`
//! record only someone controlling the domain's DNS can:
//!
//! ```text
//! _rellm-challenge.<domain>   TXT   rellm-site-verification=<token>
//! ```
//!
//! `<token>` is random and specific to the claim (`subdomain_frontend_hosts.verification_token`), so a record left behind
//! from an earlier claim doesn't verify a later one.
//!
//! The lookup itself is a [`TxtLookup`], so specs can say what DNS "contains" without a network; [`DnsTxtLookup`] is the
//! real one, using the operating system's resolver configuration.

use std::time::Duration;

/// The label the challenge record lives under, beneath the claimed domain.
pub const CHALLENGE_LABEL: &str = "_rellm-challenge";

/// How long one DNS lookup may take before the domain simply counts as not (yet) verified.
const LOOKUP_TIMEOUT: Duration = Duration::from_secs(5);

/// The name to publish the challenge at for `host`.
pub fn challenge_name(host: &str) -> String {
    format!("{CHALLENGE_LABEL}.{host}")
}

/// The `TXT` value that proves a claim with `token`.
pub fn challenge_value(token: &str) -> String {
    format!("rellm-site-verification={token}")
}

/// A fresh random verification token.
pub fn new_token() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

/// How many DNS checks may be in flight at once, server-wide. A check costs a blocking thread for up to
/// [`LOOKUP_TIMEOUT`] (it holds no database connection, see [`prove`]); past this a check is refused rather than queued, so
/// one paid account re-saving a domain whose nameserver never answers can't tie up the server.
const MAX_CONCURRENT_LOOKUPS: usize = 8;

static LOOKUP_SLOTS: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(MAX_CONCURRENT_LOOKUPS);

/// Whether `host`'s DNS carries the challenge for `token`, looked up on the real DNS without blocking a runtime worker or
/// holding a database connection (callers must not hold one either -- that's the point of this being `async`). Refuses
/// with `ResourceExhausted`/`too_many_verification_checks` when [`MAX_CONCURRENT_LOOKUPS`] checks are already running.
pub async fn prove(host: &str, token: &str) -> Result<bool, tonic::Status> {
    let Ok(slot) = LOOKUP_SLOTS.try_acquire() else {
        return Err(tonic::Status::new(tonic::Code::ResourceExhausted, "too_many_verification_checks"));
    };
    let (host, token) = (host.to_string(), token.to_string());
    // The lookup is plain blocking code behind `TxtLookup`; a blocking thread keeps it off the workers. The slot moves
    // *into* that thread's closure: a request cancelled while waiting (a client that hangs up) drops this future, but the
    // lookup keeps running, so the slot must stay taken until it actually finishes -- else cancelling and retrying would
    // run more than `MAX_CONCURRENT_LOOKUPS` at once.
    crate::failures::spawn_blocking(move || {
        let _slot = slot;
        is_proven(&DnsTxtLookup, &host, &token)
    })
    .await
    .map_err(|_| {
        log::error!("A DNS verification check did not finish");
        tonic::Status::new(tonic::Code::Internal, "failed_to_verify_frontend_host")
    })
}

/// Reads `TXT` records. An unreachable resolver, a timeout, a missing name: no records.
pub trait TxtLookup {
    /// Every `TXT` string published at `name` (one string per record, a record's chunks joined).
    fn txt_records(&self, name: &str) -> Vec<String>;
}

/// Whether `host`'s DNS carries the challenge for `token`.
pub fn is_proven(lookup: &dyn TxtLookup, host: &str, token: &str) -> bool {
    let wanted = challenge_value(token);
    lookup.txt_records(&challenge_name(host)).iter().any(|record| record.trim() == wanted)
}

/// The real lookup: the operating system's DNS configuration (`/etc/resolv.conf`), through `hickory-resolver`.
pub struct DnsTxtLookup;

impl TxtLookup for DnsTxtLookup {
    fn txt_records(&self, name: &str) -> Vec<String> {
        let name = name.to_string();
        run_blocking(async move { lookup_txt(&name).await }).flatten().unwrap_or_default()
    }
}

async fn lookup_txt(name: &str) -> Option<Vec<String>> {
    use hickory_resolver::proto::rr::RData;

    let resolver = hickory_resolver::TokioResolver::builder_tokio().ok()?.build().ok()?;
    // `name.` -- absolute, so the resolver's search domains (a corporate `search` line in `resolv.conf`) never apply.
    let lookup = tokio::time::timeout(LOOKUP_TIMEOUT, resolver.txt_lookup(format!("{name}."))).await.ok()?.ok()?;
    Some(
        lookup
            .answers()
            .iter()
            .filter_map(|record| match &record.data {
                RData::TXT(txt) => Some(txt.txt_data.iter().map(|chunk| String::from_utf8_lossy(chunk).into_owned()).collect::<String>()),
                _ => None,
            })
            .collect(),
    )
}

/// Runs `future` to completion from synchronous code that may be on a Tokio worker thread (the RPC handlers are plain
/// functions called from async ones) or on no runtime at all (specs, the maintenance binaries).
fn run_blocking<T>(future: impl std::future::Future<Output = T>) -> Option<T> {
    match tokio::runtime::Handle::try_current() {
        // On a runtime: tell it this thread is about to block, then drive the future on it.
        Ok(handle) => match handle.runtime_flavor() {
            tokio::runtime::RuntimeFlavor::MultiThread => Some(tokio::task::block_in_place(|| handle.block_on(future))),
            // `block_in_place` isn't available on a current-thread runtime; no lookup rather than a panic.
            _ => None,
        },
        Err(_) => tokio::runtime::Builder::new_current_thread().enable_all().build().ok().map(|runtime| runtime.block_on(future)),
    }
}

#[cfg(test)]
mod unit_tests {
    use super::*;

    struct Fixed(Vec<&'static str>);

    impl TxtLookup for Fixed {
        fn txt_records(&self, name: &str) -> Vec<String> {
            assert_eq!(name, "_rellm-challenge.usersite.com", "the record is looked up beneath the claimed domain");
            self.0.iter().map(|s| s.to_string()).collect()
        }
    }

    #[test]
    fn only_the_claims_own_token_proves_it() {
        let token = "abc123";
        assert!(is_proven(&Fixed(vec!["rellm-site-verification=abc123"]), "usersite.com", token));
        // Other records at the name are fine, and stray whitespace is forgiven.
        assert!(is_proven(&Fixed(vec!["v=spf1 -all", " rellm-site-verification=abc123 "]), "usersite.com", token));
        // An earlier claim's token, a prefix of the right one, or nothing at all is not proof.
        assert!(!is_proven(&Fixed(vec!["rellm-site-verification=old"]), "usersite.com", token));
        assert!(!is_proven(&Fixed(vec!["rellm-site-verification=abc1234"]), "usersite.com", token));
        assert!(!is_proven(&Fixed(vec!["abc123"]), "usersite.com", token));
        assert!(!is_proven(&Fixed(vec![]), "usersite.com", token));
    }

    #[test]
    fn tokens_are_fresh_and_names_are_beneath_the_domain() {
        assert_ne!(new_token(), new_token());
        assert_eq!(new_token().len(), 32);
        assert_eq!(challenge_name("usersite.com"), "_rellm-challenge.usersite.com");
        assert_eq!(challenge_value("t"), "rellm-site-verification=t");
    }
}
