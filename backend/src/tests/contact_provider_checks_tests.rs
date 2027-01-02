//! What the status page says of each SMS and email provider, for every answer its API may give.
//!
//! Each provider starts from answers of a healthy account; a case changes the answer of one endpoint and says
//! which check must then say what.

use std::time::Duration;

use serde_json::{Value, json};

use crate::logic::contact_integrations_status::http::Ctx;
use crate::logic::contact_integrations_status::report::ProviderReport;
use crate::logic::contact_integrations_status::{bird, mailgun, postmark, sendgrid, stalwart, telnyx, twilio};
use crate::protos::StatusLevel::{self, Error, Info, Ok as Fine, Unknown, Warning};
use crate::protos::*;
use crate::tests::factories::serve_capturing;

/// An endpoint (part of its request line) and its answer.
type Answers = Vec<(&'static str, u16, Value)>;
/// An endpoint, its changed answer, the check that should notice, its level and some of its words.
type Case = (&'static str, u16, Value, &'static str, StatusLevel, &'static str);

fn status_line(code: u16) -> &'static str {
    match code {
        200 => "HTTP/1.1 200 OK",
        401 => "HTTP/1.1 401 Unauthorized",
        403 => "HTTP/1.1 403 Forbidden",
        404 => "HTTP/1.1 404 Not Found",
        422 => "HTTP/1.1 422 Unprocessable Entity",
        503 => "HTTP/1.1 503 Service Unavailable",
        _ => "HTTP/1.1 500 Internal Server Error",
    }
}

/// The first of `answers` whose endpoint is in the request line; `404` for any other.
fn ask(answers: Answers, check: &dyn Fn(&Ctx) -> ProviderReport) -> ProviderReport {
    let (url, _) = serve_capturing(move |request, _| {
        let line = request.lines().next().unwrap();
        answers.iter().find(|(path, ..)| line.contains(path)).map(|(_, code, body)| (status_line(*code), body.clone())).unwrap_or((status_line(404), json!({})))
    });
    check(&Ctx::new(Some(&url), Duration::from_secs(10)))
}

fn says(report: &ProviderReport, name: &str, level: StatusLevel, words: &str, case: &str) {
    let all = report.checks.iter().chain(report.domains.iter().flat_map(|d| d.checks.iter()));
    let found = all.clone().any(|c| c.name == name && c.level == level as i32 && format!("{} {}", c.detail, c.fix_hint.as_deref().unwrap_or("")).contains(words));
    assert!(found, "{case}: no {level:?} \"{name}\" saying \"{words}\" in {:#?}", all.collect::<Vec<_>>());
}

fn cases(healthy: fn() -> Answers, check: &dyn Fn(&Ctx) -> ProviderReport, cases: Vec<Case>) {
    for (path, code, body, name, level, words) in cases {
        let mut answers = vec![(path, code, body.clone())];
        answers.extend(healthy());
        says(&ask(answers, check), name, level, words, &format!("{path} {code} {body}"));
    }
}

/// The answers to the credentials check that end it there, and what the page's headline then is.
fn credentials(path: &'static str, provider: &str, check: &dyn Fn(&Ctx) -> ProviderReport) {
    let refused = ask(vec![(path, 401, json!({}))], check);
    assert_eq!(refused.headline.as_deref(), Some(format!("Credentials rejected by {provider}").as_str()));
    says(&refused, "API credentials", Error, "didn't accept", provider);
    let away = check(&Ctx::new(Some("http://127.0.0.1:1"), Duration::from_secs(5)));
    assert_eq!(away.headline.as_deref(), Some(format!("Couldn't reach {provider}").as_str()));
    says(&away, "API credentials", Unknown, "Couldn't reach", provider);
    let late = check(&Ctx::new(Some("http://127.0.0.1:1"), Duration::ZERO));
    assert!(late.has_level(Unknown) && !late.has_level(Error), "no time left is nobody's fault");
}

fn metric<'a>(report: &'a ProviderReport, label: &str) -> &'a str {
    &report.metrics.iter().find(|m| m.label == label).unwrap_or_else(|| panic!("no {label} in {:?}", report.metrics)).value
}

#[test]
fn bird_is_checked_by_sender_registration_delivery_and_wallet() {
    let config = BirdConfig { bird_access_key: "key".to_string(), bird_region: "eu1".to_string(), bird_from: "+1 (555) 123-4567".to_string(), ..Default::default() };
    let check = |ctx: &Ctx| bird::check(&config, ctx);
    fn sender(status: &str) -> Value {
        json!({"data": [{"id": "s1", "sender": "+15551234567", "status": status, "destinations": {"active": ["US", "CA"]}}]})
    }
    fn healthy() -> Answers {
        vec![
            ("/requirements", 200, json!({"data": [{"status": "approved"}, {"status": "not_required"}]})),
            ("/v1/sms/senders", 200, sender("active")),
            ("/stats/summary", 200, json!({"delivery": {"accepted": 50, "delivered": 48, "failed": 1, "undelivered": 1, "delivery_rate": 0.96}})),
            ("/wallets", 200, json!({"data": [{"balance": "12.5", "currency_code": "USD"}]})),
        ]
    }
    let well = ask(healthy(), &check);
    assert!(!well.has_level(Error) && !well.has_level(Warning), "{:?}", well.checks);
    assert_eq!((metric(&well, "Delivery rate"), metric(&well, "Wallet balance"), metric(&well, "Failed / undelivered")), ("96.0%", "12.50 USD", "2"));
    assert_eq!(metric(&well, "Active destinations"), "US, CA");

    let registration = |status: &str| json!({"data": [{"status": status, "registration_mode": "required", "country_code": "US", "program": "10dlc", "rejection_reason": "blurry"}]});
    cases(healthy, &check, vec![
        ("/v1/sms/senders?", 403, json!({}), "Sender", Info, "isn't allowed to list"),
        ("/v1/sms/senders?", 500, json!({"message": "oops"}), "API credentials", Unknown, "HTTP 500 (oops)"),
        ("/v1/sms/senders?", 200, json!({"data": []}), "Sender", Error, "isn't one of"),
        ("/v1/sms/senders?", 200, sender("pending_number_ownership"), "Sender", Error, "ownership"),
        ("/v1/sms/senders?", 200, sender("pending_registrations"), "Sender", Error, "still pending"),
        ("/v1/sms/senders?", 200, sender("odd"), "Sender", Unknown, "odd"),
        ("/requirements", 200, registration("rejected"), "Carrier registration", Error, "US 10dlc: rejected (blurry)"),
        ("/requirements", 200, registration("under_review"), "Carrier registration", Warning, "US 10dlc: under_review"),
        ("/requirements", 200, json!({"data": [{"status": "rejected"}]}), "Carrier registration", Info, "No registrations are required"),
        ("/requirements", 403, json!({}), "Carrier registration", Info, "can't read"),
        ("/requirements", 500, json!({}), "Carrier registration", Unknown, "Couldn't read"),
        ("/stats/summary", 403, json!({}), "Recent delivery", Info, "can't read"),
        ("/stats/summary", 200, json!({"delivery": {"accepted": 0}}), "Recent delivery", Info, "No outbound"),
        ("/stats/summary", 200, json!({"delivery": {"accepted": 20, "delivered": 10, "rejected": 5, "expired": 5}}), "Recent delivery", Warning, "10 of 20"),
        ("/wallets", 200, json!({"data": [{"balance": 0, "currency_code": "EUR"}]}), "Wallet balance", Error, "empty (0.00 EUR)"),
    ]);
    credentials("/v1/sms/senders", "Bird", &check);

    // A sender by name, on the list's second page.
    let named = BirdConfig { bird_from: " rellm ".to_string(), ..config.clone() };
    let pages = vec![
        ("starting_after=next", 200, json!({"data": [{"sender": "Rellm", "status": "active"}]})),
        ("/v1/sms/senders", 200, json!({"data": [], "next_cursor": "next"})),
    ];
    says(&ask(pages, &|ctx| bird::check(&named, ctx)), "Sender", Fine, "\"rellm\" is active", "paged");
    let nameless = BirdConfig { bird_from: String::new(), ..config.clone() };
    says(&ask(healthy(), &|ctx| bird::check(&nameless, ctx)), "Sender", Error, "No originator", "no sender");
}

#[test]
fn mailgun_is_checked_by_domain_dns_and_delivery() {
    let config = MailgunConfig { mailgun_api_key: "key".to_string(), mailgun_domain: "MG.example.com".to_string(), ..Default::default() };
    let check = |ctx: &Ctx| mailgun::check(&config, ctx);
    fn domain(state: &str, valid: &str) -> Value {
        json!({"domain": {"state": state}, "sending_dns_records": [
            {"record_type": "TXT", "name": "k1._domainkey.mg.example.com.", "value": "k=rsa", "valid": valid},
            {"record_type": "TXT", "name": "mg.example.com", "value": "v=spf1 include:mailgun.org ~all", "valid": valid},
            {"record_type": "CNAME", "name": "email.mg.example.com", "value": "mailgun.org", "valid": valid},
        ]})
    }
    fn healthy() -> Answers {
        vec![
            ("/v4/domains/mg.example.com", 200, domain("active", "valid")),
            ("/stats/total", 200, json!({"stats": [{"accepted": {"total": 100}, "delivered": {"total": 99}, "failed": {"permanent": {"total": 1}, "temporary": {"total": 3}}}]})),
        ]
    }
    let well = ask(healthy(), &check);
    assert!(!well.has_level(Error) && !well.has_level(Warning), "{:?}", well.checks);
    assert_eq!((metric(&well, "Accepted"), metric(&well, "Failed (permanent)"), metric(&well, "Failed (temporary)")), ("100", "1", "3"));
    assert_eq!(well.domains[0].dkim_hosts, ["k1._domainkey.mg.example.com"]);
    says(&well, "Mailgun: tracking CNAME", Fine, "verified your tracking record", "healthy");

    let failing = |permanent: i32| json!({"stats": [{"accepted": {"total": 100}, "failed": {"permanent": {"total": permanent}}}]});
    cases(healthy, &check, vec![
        ("/v4/domains/", 404, json!({}), "Sending domain", Error, "doesn't have a domain called mg.example.com"),
        ("/v4/domains/", 403, json!({}), "Sending domain", Info, "can't read domain details"),
        ("/v4/domains/", 500, json!({}), "API credentials", Unknown, "HTTP 500"),
        ("/v4/domains/", 200, domain("unverified", "unknown"), "Sending domain", Error, "isn't verified yet"),
        ("/v4/domains/", 200, domain("unverified", "unknown"), "Mailgun: DKIM", Error, "k1._domainkey.mg.example.com"),
        ("/v4/domains/", 200, domain("unverified", "unknown"), "Mailgun: SPF", Error, "v=spf1"),
        ("/v4/domains/", 200, domain("unverified", "unknown"), "Mailgun: tracking CNAME", Info, "optional"),
        ("/v4/domains/", 200, domain("unverified", "unknown"), "Domain DNS records", Error, "aren't verified yet"),
        ("/v4/domains/", 200, domain("disabled", "valid"), "Sending domain", Error, "is disabled"),
        ("/v4/domains/", 200, domain("", "valid"), "Sending domain", Unknown, "didn't report"),
        ("/v4/domains/", 200, domain("odd", "valid"), "Sending domain", Warning, "odd"),
        ("/v4/domains/", 200, json!({"domain": {"state": "active", "type": "sandbox"}}), "Sandbox domain", Warning, "authorized"),
        ("/stats/total", 403, json!({}), "Recent delivery", Info, "can't read"),
        ("/stats/total", 200, json!({}), "Recent delivery", Info, "Nothing sent"),
        ("/stats/total", 200, json!({"stats": [{"accepted": {"total": 5}}]}), "Recent delivery", Fine, "too few"),
        ("/stats/total", 200, failing(7), "Recent delivery", Warning, "7.0%"),
        ("/stats/total", 200, failing(11), "Recent delivery", Error, "11.0%"),
    ]);
    credentials("/v4/domains/", "Mailgun", &check);
    assert_eq!(mailgun::api_host("eu"), "https://api.eu.mailgun.net");
    assert_eq!(mailgun::api_host("us"), "https://api.mailgun.net");
    assert_ne!(mailgun::dashboard_url("eu"), mailgun::dashboard_url("us"));
}

fn twilio_config(from: &str) -> TwilioConfig {
    TwilioConfig { twilio_account_sid: "AC1".to_string(), twilio_from_number: from.to_string(), ..Default::default() }
}

fn healthy_twilio() -> Answers {
    vec![
        ("/Balance.json", 200, json!({"balance": "50", "currency": "USD"})),
        ("/IncomingPhoneNumbers.json", 200, json!({"incoming_phone_numbers": [{"sid": "PN1", "capabilities": {"sms": true}}]})),
        ("/Messages.json", 200, json!({"messages": [{"direction": "outbound-api", "status": "delivered"}, {"direction": "inbound", "status": "received"}, {"direction": "outbound-api", "status": "sent"}, {"direction": "outbound-api", "status": "queued"}], "next_page_uri": "/more"})),
        ("/Compliance/Usa2p", 200, json!({"compliance": [{"campaign_status": "VERIFIED"}]})),
        ("/Services/MG2/PhoneNumbers", 200, json!({"phone_numbers": [{"sid": "PN1"}]})),
        ("/PhoneNumbers", 200, json!({"phone_numbers": [{"sid": "another"}]})),
        ("/v1/Services", 200, json!({"meta": {"key": "services"}, "services": [{}, {"sid": "MG1"}, {"sid": "MG2"}]})),
        ("/Tollfree/Verifications", 200, json!({"verifications": [{"status": "TWILIO_APPROVED"}]})),
        ("/Accounts/AC1.json", 200, json!({"status": "active", "type": "Full"})),
    ]
}

#[test]
fn twilio_is_checked_by_account_balance_number_and_delivery() {
    let config = twilio_config("+15551234567");
    let check = |ctx: &Ctx| twilio::check(&config, ctx);
    let well = ask(healthy_twilio(), &check);
    assert!(!well.has_level(Error) && !well.has_level(Warning), "{:?}", well.checks);
    says(&well, "Recent delivery", Fine, "1 delivered, 0 failed, 1 in flight out of 3", "healthy");
    assert_eq!(metric(&well, "Messages sent"), "at least 3");

    let failing = |code: i32| {
        let message = json!({"direction": "outbound-api", "status": "undelivered", "error_code": code});
        json!({"messages": vec![message; 10]})
    };
    cases(healthy_twilio, &check, vec![
        ("/Accounts/AC1.json", 404, json!({}), "API credentials", Error, "doesn't know the account AC1"),
        ("/Accounts/AC1.json", 500, json!({}), "API credentials", Unknown, "HTTP 500"),
        ("/Accounts/AC1.json", 200, json!({"status": "suspended"}), "API credentials", Error, "suspended"),
        ("/Balance.json", 200, json!({"balance": "0", "currency": "USD"}), "Account balance", Error, "0.00 USD"),
        ("/Balance.json", 200, json!({"balance": 2.5, "currency": "USD"}), "Account balance", Warning, "low: 2.50 USD"),
        ("/Balance.json", 403, json!({}), "Account balance", Info, "isn't allowed"),
        ("/IncomingPhoneNumbers.json", 200, json!({}), "Sender number", Error, "isn't one of"),
        ("/IncomingPhoneNumbers.json", 200, json!({}), "Carrier registration", Info, "the number wasn't found"),
        ("/IncomingPhoneNumbers.json", 200, json!({"incoming_phone_numbers": [{"capabilities": {"sms": false}}]}), "Sender number", Error, "can't send SMS"),
        ("/IncomingPhoneNumbers.json", 403, json!({}), "Sender number", Info, "can't list"),
        ("/IncomingPhoneNumbers.json", 500, json!({}), "Sender number", Unknown, "Couldn't look up"),
        ("/Messages.json", 403, json!({}), "Recent delivery", Info, "can't read"),
        ("/Messages.json", 200, json!({}), "Recent delivery", Info, "No outbound"),
        ("/Messages.json", 200, failing(30034), "Recent delivery", Warning, "10 of 10"),
        ("/Messages.json", 200, failing(30032), "Recent delivery", Warning, "toll-free number isn't verified"),
        ("/Messages.json", 200, failing(30007), "Recent delivery", Warning, "filtered texts as spam"),
        ("/Messages.json", 200, failing(1), "Recent delivery", Warning, "Most common error code: 1. Open Monitor"),
        ("/v1/Services?", 403, json!({}), "Carrier registration", Info, "can't read Messaging Services"),
        ("/v1/Services?", 500, json!({}), "Carrier registration", Unknown, "Messaging Services"),
        ("/v1/Services?", 200, json!({"services": []}), "Carrier registration", Warning, "isn't in any Messaging Service"),
        ("/Compliance/Usa2p", 200, json!({}), "Carrier registration", Warning, "no A2P 10DLC campaign"),
        ("/Compliance/Usa2p", 200, json!({"compliance": [{"campaign_status": "IN_PROGRESS"}]}), "Carrier registration", Warning, "still being reviewed"),
        ("/Compliance/Usa2p", 200, json!({"compliance": [{"campaign_status": "FAILED"}]}), "Carrier registration", Error, "FAILED"),
        ("/Compliance/Usa2p", 403, json!({}), "Carrier registration", Info, "can't read"),
        ("/Compliance/Usa2p", 500, json!({}), "Carrier registration", Unknown, "Couldn't read"),
    ]);
    credentials("/Accounts/", "Twilio", &check);
}

#[test]
fn twilio_says_how_a_toll_free_or_foreign_number_stands_with_carriers() {
    let config = twilio_config("+18885550100");
    let check = |ctx: &Ctx| twilio::check(&config, ctx);
    let verification = |status: &str| json!({"verifications": [{"status": status, "rejection_reason": "No opt-in."}]});
    const NAME: &str = "Carrier registration";
    cases(healthy_twilio, &check, vec![
        ("/nothing", 404, json!({}), NAME, Fine, "approved"),
        ("/IncomingPhoneNumbers.json", 200, json!({}), NAME, Info, "the number wasn't found"),
        ("/Tollfree/", 200, verification("TWILIO_REJECTED"), NAME, Error, "rejected. No opt-in."),
        ("/Tollfree/", 200, verification("IN_REVIEW"), NAME, Warning, "is in review"),
        ("/Tollfree/", 200, verification("ODD"), NAME, Unknown, "ODD"),
        ("/Tollfree/", 200, json!({"verifications": []}), NAME, Warning, "No toll-free verification"),
        ("/Tollfree/", 403, json!({}), NAME, Info, "can't read"),
        ("/Tollfree/", 500, json!({}), NAME, Unknown, "Couldn't read"),
    ]);
    says(&ask(healthy_twilio(), &|ctx| twilio::check(&twilio_config("+447911123456"), ctx)), NAME, Info, "doesn't apply", "a UK number");
    says(&ask(healthy_twilio(), &|ctx| twilio::check(&twilio_config(""), ctx)), "Sender number", Error, "No sender number", "no number");
}

fn telnyx_config(from: &str, profile: &str) -> TelnyxConfig {
    TelnyxConfig { telnyx_from_number: from.to_string(), telnyx_messaging_profile_id: profile.to_string(), ..Default::default() }
}

fn telnyx_number(status: &str, profile: &str) -> Value {
    let number = |n: &str| json!({"phone_number": n, "status": status, "messaging_profile_id": profile, "messaging_campaign_id": "C1"});
    json!({"data": [number("+15551234567"), number("+18885550100"), number("+447911123456")]})
}

fn healthy_telnyx() -> Answers {
    vec![
        ("/v2/balance", 200, json!({"data": {"balance": "20.00", "available_credit": "20.00", "currency": "USD"}})),
        ("/v2/phone_numbers", 200, telnyx_number("active", "P1")),
        ("/v2/messaging_profiles/P1", 200, json!({"data": {"name": "Main", "enabled": true, "whitelisted_destinations": ["US", "CA"]}})),
        ("/phone_number_campaigns/", 200, json!({"data": {"assignmentStatus": "ASSIGNED"}})),
        ("/verification/requests", 200, json!({"records": [{"verificationStatus": "Verified"}]})),
    ]
}

#[test]
fn telnyx_is_checked_by_credit_number_profile_and_registration() {
    let config = telnyx_config("+15551234567", "P1");
    let check = |ctx: &Ctx| telnyx::check(&config, ctx);
    let well = ask(healthy_telnyx(), &check);
    assert!(!well.has_level(Error) && !well.has_level(Warning), "{:?}", well.checks);
    assert_eq!((metric(&well, "Available credit"), metric(&well, "10DLC campaign"), metric(&well, "Allowed destinations")), ("20.00 USD", "C1", "US, CA"));

    let credit = |left: &str| json!({"data": {"available_credit": left, "currency": "USD"}});
    let campaign = |status: &str| json!({"data": {"assignmentStatus": status, "failureReasons": "No brand."}});
    const NAME: &str = "Carrier registration";
    cases(healthy_telnyx, &check, vec![
        ("/v2/balance", 200, credit("0"), "Account balance", Error, "No credit"),
        ("/v2/balance", 200, credit("3"), "Account balance", Warning, "low: 3.00 USD"),
        ("/v2/balance", 403, json!({}), "Account balance", Info, "isn't allowed"),
        ("/v2/balance", 500, json!({}), "API credentials", Fine, "accepted"),
        ("/v2/phone_numbers", 403, json!({}), "Sender number", Info, "can't list"),
        ("/v2/phone_numbers", 500, json!({}), "Sender number", Unknown, "Couldn't look up"),
        ("/v2/phone_numbers", 200, json!({"data": []}), "Sender number", Error, "isn't a number on this"),
        ("/v2/phone_numbers", 200, telnyx_number("port-pending", "P1"), "Sender number", Warning, "port-pending"),
        ("/v2/phone_numbers", 200, telnyx_number("active", ""), "Messaging profile assignment", Error, "isn't assigned"),
        ("/v2/messaging_profiles/", 200, json!({"data": {"name": "Main", "enabled": false}}), "Messaging profile", Error, "is disabled"),
        ("/v2/messaging_profiles/", 404, json!({}), "Messaging profile", Error, "doesn't exist"),
        ("/v2/messaging_profiles/", 403, json!({}), "Messaging profile", Info, "can't read"),
        ("/v2/messaging_profiles/", 500, json!({}), "Messaging profile", Unknown, "Couldn't read"),
        ("/phone_number_campaigns/", 200, campaign("PENDING_ASSIGNMENT"), NAME, Warning, "pending"),
        ("/phone_number_campaigns/", 200, campaign("FAILED_ASSIGNMENT"), NAME, Error, "failed. No brand."),
        ("/phone_number_campaigns/", 200, campaign("ODD"), NAME, Warning, "ODD"),
        ("/phone_number_campaigns/", 404, json!({}), NAME, Warning, "isn't assigned to a 10DLC campaign"),
        ("/phone_number_campaigns/", 403, json!({}), NAME, Info, "can't read"),
        ("/phone_number_campaigns/", 500, json!({}), NAME, Unknown, "Couldn't read"),
    ]);
    let refused = ask(vec![("/v2/phone_numbers", 401, json!({}))], &check);
    assert_eq!(refused.headline.as_deref(), Some("Credentials rejected by Telnyx"));
    let away = check(&Ctx::new(Some("http://127.0.0.1:1"), Duration::from_secs(5)));
    assert_eq!(away.headline.as_deref(), Some("Couldn't reach Telnyx"));

    let toll_free = telnyx_config("+18885550100", "P1");
    let verification = |status: &str| json!({"records": [{"verificationStatus": status, "reason": "No opt-in."}]});
    cases(healthy_telnyx, &|ctx| telnyx::check(&toll_free, ctx), vec![
        ("/nothing", 404, json!({}), NAME, Fine, "approved"),
        ("/verification/requests", 200, verification("Rejected"), NAME, Error, "rejected. No opt-in."),
        ("/verification/requests", 200, verification("In Progress"), NAME, Warning, "In Progress"),
        ("/verification/requests", 200, verification("Odd"), NAME, Unknown, "Odd"),
        ("/verification/requests", 200, json!({}), NAME, Warning, "No toll-free verification"),
        ("/verification/requests", 403, json!({}), NAME, Info, "can't read"),
        ("/verification/requests", 500, json!({}), NAME, Unknown, "Couldn't read"),
    ]);
    says(&ask(healthy_telnyx(), &|ctx| telnyx::check(&telnyx_config("+447911123456", "P1"), ctx)), NAME, Info, "doesn't apply", "a UK number");
    let unset = ask(healthy_telnyx(), &|ctx| telnyx::check(&telnyx_config("", ""), ctx));
    says(&unset, "Sender number", Error, "No sender number", "nothing set");
    says(&unset, "Messaging profile", Error, "No Messaging Profile ID", "nothing set");
}

#[test]
fn sendgrid_is_checked_by_scopes_reputation_domain_and_delivery() {
    let config = SendgridConfig { sendgrid_from_address: "News@mail.example.com".to_string(), ..Default::default() };
    let check = |ctx: &Ctx| sendgrid::check(&config, ctx);
    fn domains(valid: bool) -> Value {
        json!([{"domain": "other.test"}, {"domain": "example.com", "valid": valid, "dns": {
            "dkim1": {"host": "s1._domainkey.example.com", "type": "cname", "data": "s1.sendgrid.net", "valid": valid},
            "mail_cname": {"host": "em1.example.com", "type": "cname", "data": "u1.sendgrid.net", "valid": valid},
        }}])
    }
    fn stats(requests: i32, bounces: i32, spam: i32) -> Value {
        json!([{"stats": [{"metrics": {"requests": requests, "delivered": requests - bounces, "bounces": bounces, "blocks": 1, "spam_reports": spam}}]}, {"stats": []}])
    }
    fn healthy() -> Answers {
        vec![
            ("/v3/scopes", 200, json!({"scopes": ["mail.send"]})),
            ("/v3/user/account", 200, json!({"type": "paid", "reputation": 99.5})),
            ("/whitelabel/domains", 200, domains(true)),
            ("/v3/stats", 200, stats(1000, 10, 0)),
            ("/verified_senders", 200, json!({"results": [{"from_email": "news@mail.example.com", "verified": true}]})),
        ]
    }
    let well = ask(healthy(), &check);
    assert!(!well.has_level(Error) && !well.has_level(Warning), "{:?}", well.checks);
    assert_eq!((metric(&well, "Plan type"), metric(&well, "Sender reputation"), metric(&well, "Blocked")), ("paid", "99.5", "1"));
    assert_eq!(well.domains[0].dkim_hosts, ["s1._domainkey.example.com"]);

    cases(healthy, &check, vec![
        ("/v3/scopes", 200, json!({"scopes": ["stats.read"]}), "API credentials", Error, "isn't allowed to send"),
        ("/v3/scopes", 403, json!({}), "API credentials", Fine, "accepted"),
        ("/v3/scopes", 500, json!({"errors": [{"message": "down"}]}), "API credentials", Unknown, "HTTP 500 (down)"),
        ("/v3/user/account", 200, json!({"reputation": 80}), "Sender reputation", Warning, "80.0"),
        ("/v3/user/account", 403, json!({}), "Account", Info, "can't read account details"),
        ("/whitelabel/domains", 200, domains(false), "Domain authentication", Error, "s1.sendgrid.net"),
        ("/whitelabel/domains", 403, json!({}), "Domain authentication", Info, "can't read"),
        ("/whitelabel/domains", 200, json!([]), "Sender verification", Fine, "verified Single Sender"),
        ("/v3/stats", 403, json!({}), "Recent delivery", Info, "can't read statistics"),
        ("/v3/stats", 200, stats(1000, 60, 0), "Recent delivery", Warning, "6.0%"),
        ("/v3/stats", 200, stats(1000, 0, 4), "Recent delivery", Error, "0.40%"),
    ]);
    let without_domain = || -> Answers { healthy().into_iter().filter(|(path, ..)| *path != "/verified_senders").map(|(p, c, b)| if p == "/whitelabel/domains" { (p, 200, json!([])) } else { (p, c, b) }).collect() };
    for (code, answer, level, words) in [
        (200, json!({"results": [{"from_email": "news@mail.example.com"}]}), Error, "isn't verified as a sender"),
        (200, json!({}), Error, "Neither News@mail.example.com nor mail.example.com"),
        (403, json!({}), Info, "can't read sender verification"),
    ] {
        let mut answers = without_domain();
        answers.push(("/verified_senders", code, answer));
        says(&ask(answers, &check), "Sender verification", level, words, "no domain");
    }
    assert!(!ask(without_domain(), &check).checks.iter().any(|c| c.name == "Sender verification"), "nothing is said of what couldn't be asked");
    let broken = SendgridConfig { sendgrid_from_address: "nobody".to_string(), ..Default::default() };
    let broken = ask(healthy(), &|ctx| sendgrid::check(&broken, ctx));
    says(&broken, "Sending domain", Error, "\"nobody\" isn't a valid", "bad address");
    assert!(broken.domains.is_empty() && metric(&broken, "Emails requested") == "1000");
    credentials("/v3/scopes", "SendGrid", &check);
    assert_eq!(sendgrid::api_host("eu"), "https://api.eu.sendgrid.com");
}

#[test]
fn postmark_is_checked_by_server_domain_signature_and_delivery() {
    let config = PostmarkConfig {
        postmark_account_token: "account".to_string(),
        postmark_from_address: "news@example.com".to_string(),
        postmark_message_stream: "broadcast".to_string(),
        ..Default::default()
    };
    let check = |ctx: &Ctx| postmark::check(&config, ctx);
    fn domain(changes: Value) -> Value {
        let mut domain = json!({"Name": "Example.com", "ID": 7, "DKIMVerified": true, "DKIMHost": "pm._domainkey.example.com", "ReturnPathDomain": "bounces.example.com", "ReturnPathDomainVerified": true});
        domain.as_object_mut().unwrap().extend(changes.as_object().unwrap().clone());
        domain
    }
    fn healthy() -> Answers {
        vec![
            ("/stats/outbound", 200, json!({"Sent": 100, "Bounced": 1, "BounceRate": 1.0})),
            ("/domains/7", 200, domain(json!({}))),
            ("/domains?", 200, json!({"Domains": [domain(json!({}))]})),
            ("/server", 200, json!({"Name": "Main", "DeliveryType": "Live"})),
        ]
    }
    let well = ask(healthy(), &check);
    assert!(!well.has_level(Error) && !well.has_level(Warning), "{:?}", well.checks);
    assert_eq!((metric(&well, "Server"), metric(&well, "Bounced")), ("Main", "1 (1.00%)"));
    cases(healthy, &check, vec![
        ("/server", 200, json!({"DeliveryType": "Sandbox"}), "Server mode", Warning, "never delivers"),
        ("/server", 500, json!({}), "API credentials", Unknown, "HTTP 500"),
        ("/server", 422, json!({}), "API credentials", Error, "didn't accept"),
        ("/stats/outbound", 403, json!({}), "Recent delivery", Info, "can't read"),
        ("/stats/outbound", 500, json!({}), "Sending domain", Fine, "covered by"),
        ("/domains?", 401, json!({}), "Sending domain", Warning, "Account API token"),
        ("/domains?", 500, json!({}), "Sending domain", Unknown, "Couldn't read"),
        ("/domains?", 200, json!({"Domains": []}), "Sending domain", Error, "isn't verified in Postmark"),
        ("/domains/7", 200, domain(json!({"WeakDKIM": true})), "Postmark: DKIM key strength", Warning, "weaker"),
        ("/domains/7", 200, domain(json!({"DKIMPendingHost": "new._domainkey.example.com", "DKIMPendingTextValue": "k=new"})), "Postmark: DKIM rotation", Info, "k=new"),
        ("/domains/7", 200, domain(json!({"ReturnPathDomain": ""})), "Postmark: Return-Path", Info, "optional"),
        ("/domains/7", 200, domain(json!({"ReturnPathDomainVerified": false, "ReturnPathDomainCNAMEValue": "pm.mtasv.net"})), "Postmark: Return-Path", Warning, "pm.mtasv.net"),
        ("/domains/7", 200, domain(json!({"DKIMVerified": false})), "Domain DKIM", Error, "hasn't verified"),
    ]);
    for (confirmed, level, words) in [(true, Fine, "confirmed Sender Signature"), (false, Error, "isn't confirmed")] {
        let mut answers = vec![("/domains?", 200, json!({})), ("/senders", 200, json!({"SenderSignatures": [{"EmailAddress": "News@example.com", "Confirmed": confirmed}]}))];
        answers.extend(healthy());
        says(&ask(answers, &check), "Sending domain", level, words, "a signature");
    }
    let broken = PostmarkConfig { postmark_from_address: "nobody".to_string(), ..config.clone() };
    says(&ask(healthy(), &|ctx| postmark::check(&broken, ctx)), "Sending domain", Error, "isn't a valid", "bad address");
    credentials("/server", "Postmark", &check);
}

#[test]
fn stalwart_is_checked_by_its_port_and_management_api() {
    let open = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = open.local_addr().unwrap().port() as i32;
    let config = StalwartConfig {
        stalwart_sending_enabled: true,
        stalwart_receiving_enabled: true,
        stalwart_smtp_host: "127.0.0.1".to_string(),
        stalwart_smtp_port: port,
        stalwart_from_address: "news@example.com".to_string(),
        stalwart_management_url: "https://mail.example.com/".to_string(),
        stalwart_management_token: "token".to_string(),
        ..Default::default()
    };
    let run = |config: &StalwartConfig, ctx: &Ctx| stalwart::check(config, ctx, Duration::from_millis(500));
    let check = |ctx: &Ctx| run(&config, ctx);
    fn healthy() -> Answers {
        vec![
            ("/healthz/ready", 200, json!({})),
            ("/api/account", 200, json!({"edition": "community"})),
            ("/api/queue/messages", 200, json!({"data": {"total": 3}})),
            ("/api/reports/dmarc", 200, json!({"data": {"total": 9}})),
            ("/api/dns/records/example.com", 200, json!({"data": [{"name": "202401._domainkey.example.com."}, {"name": "example.com."}]})),
        ]
    }
    let well = ask(healthy(), &check);
    assert!(!well.has_level(Error) && !well.has_level(Warning), "{:?}", well.checks);
    assert_eq!((metric(&well, "Edition"), metric(&well, "Messages queued"), metric(&well, "DMARC reports received")), ("community", "3", "9"));
    assert_eq!(well.domains[0].dkim_hosts, ["202401._domainkey.example.com"]);
    cases(healthy, &check, vec![
        ("/healthz/ready", 503, json!({}), "Server health", Error, "not ready"),
        ("/api/account", 401, json!({}), "Management API", Error, "didn't accept"),
        ("/api/account", 403, json!({}), "Management API", Warning, "isn't allowed"),
        ("/api/account", 404, json!({}), "Management API", Info, "doesn't offer"),
    ]);
    says(&ask(vec![], &check), "Queue and reports", Info, "aren't available", "an old version");
    says(&check(&Ctx::new(Some("http://127.0.0.1:1"), Duration::from_secs(5))), "Management API", Error, "Couldn't reach", "away");

    let bare = StalwartConfig { stalwart_smtp_host: String::new(), stalwart_management_url: String::new(), ..config.clone() };
    let bare = ask(healthy(), &|ctx| run(&bare, ctx));
    says(&bare, "Sending configuration", Error, "missing", "no host");
    says(&bare, "Management API", Info, "No management URL", "no host");
    drop(open);
    says(&ask(healthy(), &check), "SMTP submission", Error, "Couldn't connect to 127.0.0.1", "closed port");
}

#[test]
fn dns_is_asked_over_https_and_every_kind_of_answer_is_understood() {
    use crate::logic::contact_integrations_status::dns::{DnsAnswer, DnsLookup, DnsResolver, DohResolver, RecordType, TYPE_MX};

    let (url, asked) = serve_capturing(|request, _| {
        let line = request.lines().next().unwrap();
        match line {
            _ if line.contains("mail.test") => ("HTTP/1.1 200 OK", json!({"Status": 0, "Answer": [{"type": 15, "data": "10 mx.mail.test."}]})),
            _ if line.contains("nowhere.test") => ("HTTP/1.1 200 OK", json!({"Status": 3})),
            _ if line.contains("broken.test") => ("HTTP/1.1 200 OK", json!({"Status": 2})),
            _ => (status_line(503), json!({})),
        }
    });
    let dns = DohResolver::at(&url);
    let found = DnsLookup::Found(vec![DnsAnswer { rtype: TYPE_MX, data: "10 mx.mail.test.".to_string() }]);
    assert_eq!(dns.lookup("mail.test", RecordType::Mx), found);
    assert!(asked.lock().unwrap()[0].contains("name=mail.test&type=MX"));
    assert_eq!(dns.lookup("nowhere.test", RecordType::Txt), DnsLookup::NotFound);
    assert!(asked.lock().unwrap()[1].contains("type=TXT"));
    assert_eq!(dns.lookup("broken.test", RecordType::Txt).failed(), Some("DNS lookup failed (rcode 2)"));
    assert_eq!(dns.lookup("busy.test", RecordType::Txt).failed(), Some("DNS resolver returned HTTP 503"));
    let away = DohResolver::at("http://127.0.0.1:1").lookup("mail.test", RecordType::Mx);
    assert!(away.failed().unwrap().starts_with("DNS resolver unreachable"), "{away:?}");
}
