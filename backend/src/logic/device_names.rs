//! Names for the devices (sessions, i.e. refresh tokens) people sign in on, as shown in their list of sessions
//! (`GetCurrentUserRefreshTokens`) and renameable there (`UpdateRefreshToken`).
//!
//! A client may say what to call the device it is signing in on (`device_name` on the login/create-account requests --
//! the retired Tamagui and Flutter apps did, naming themselves, and their sessions are still listed). One that doesn't (the Elm SPA, `curl`) gets a description made from
//! the request's `User-Agent`, when that looks like a browser: "Firefox 127 on Android 14" -- plus " via rellm.org" when the
//! request's `Origin` (which a browser sets itself, whatever the page's script does) shows it came through another frontend than this
//! server's own (`via_host_of`). Whatever the source, a name is
//! cleaned up (`clean_device_name`) before it is stored: it is user-controlled text that is shown back to the user, in
//! lists, so it is kept short and free of control and bidirectional-override characters. It is never logged.

use tonic::{Code, Request, Status};

use crate::db_connection::PgPooledConnection;
use crate::protos::*;

/// The longest a device name may be, in characters. Longer ones are cut short when they come from a login (a label isn't worth
/// failing a sign-in over) and refused when someone renames a device (`device_name_too_long_max_100`).
pub const MAX_DEVICE_NAME_CHARS: usize = 100;

/// Characters that are invisible or reorder the text around them, besides the control characters (`char::is_control`) --
/// zero-width spaces/joiners and the directional marks, embeddings, overrides and isolates -- which a name has no use for and
/// which could be used to make one read as something else.
fn is_invisible_formatting(c: char) -> bool {
    matches!(c, '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2060}' | '\u{2066}'..='\u{2069}' | '\u{FEFF}')
}

/// `raw` with control and invisible formatting characters removed and surrounding whitespace trimmed; `None` if nothing is left.
/// Not shortened -- see `clamp_device_name`/`validate_device_name`.
pub fn clean_device_name(raw: &str) -> Option<String> {
    let cleaned: String = raw
        .chars()
        .filter(|c| !c.is_control() && !is_invisible_formatting(*c))
        .collect();
    let cleaned = cleaned.trim();
    if cleaned.is_empty() {
        None
    } else {
        Some(cleaned.to_string())
    }
}

/// A device name given at sign-in: cleaned, and cut to `MAX_DEVICE_NAME_CHARS` if it is longer.
pub fn clamp_device_name(raw: &str) -> Option<String> {
    clean_device_name(raw).map(|name| {
        // Cutting may leave whitespace at the end.
        let cut: String = name.chars().take(MAX_DEVICE_NAME_CHARS).collect();
        cut.trim_end().to_string()
    })
}

/// A device name given when renaming: cleaned, and refused if it is longer than `MAX_DEVICE_NAME_CHARS`. `Ok(None)` clears it.
pub fn validate_device_name(raw: &str) -> Result<Option<String>, Status> {
    let cleaned = clean_device_name(raw);
    if cleaned.as_ref().is_some_and(|name| name.chars().count() > MAX_DEVICE_NAME_CHARS) {
        return Err(Status::new(
            Code::InvalidArgument,
            format!("device_name_too_long_max_{}", MAX_DEVICE_NAME_CHARS),
        ));
    }
    Ok(cleaned)
}

/// The request's `User-Agent` header, if it has a (visible-ASCII) one.
pub fn user_agent<T>(request: &Request<T>) -> Option<String> {
    request
        .metadata()
        .get("user-agent")
        .and_then(|value| value.to_str().ok())
        .map(str::to_string)
}

fn needs_default(device_name: &Option<String>) -> bool {
    device_name
        .as_deref()
        .and_then(clean_device_name)
        .is_none()
}

/// The host (and `:port`, when not the default) of the request's `Origin` header -- the site whose page made the request, which a browser
/// sets itself on every cross-origin and `POST` request. `None` when there is none (not a browser), it is `null`, or it isn't a plain host.
pub fn origin_host<T>(request: &Request<T>) -> Option<String> {
    let origin = request.metadata().get("origin")?.to_str().ok()?;
    let authority = origin.split_once("://")?.1;
    clean_via_host(authority)
}

/// The frontend host this server calls its own: its configured public `frontend_host` when it sits behind a CDN with a separate backend
/// (`external_cdn_config`), else the host the request was addressed to (it serves its frontend itself, so those are one and the same).
pub fn own_frontend_host(cdn_config: Option<&ExternalCdnConfig>, request_host: Option<&str>) -> Option<String> {
    cdn_config
        .filter(|c| !c.cdn_grpc && !c.frontend_host.is_empty())
        .map(|c| c.frontend_host.as_str())
        .or(request_host)
        .and_then(clean_via_host)
}

/// What to say a session was made "via": `origin_host`, unless it is `own_frontend` -- signing in at rellm.org's own frontend needs no
/// "via", but signing in through backend.rellm.org (another frontend for the same server) or another Rellm server's does.
pub fn via_host_of(origin_host: Option<String>, own_frontend: Option<&str>) -> Option<String> {
    origin_host.filter(|origin| Some(origin.as_str()) != own_frontend)
}

/// `via_host_of` for `request`. Reads the server configuration (for the CDN settings) only if the request has an `Origin` at all.
pub fn request_via_host<T>(request: &Request<T>, conn: &mut PgPooledConnection) -> Option<String> {
    let origin = origin_host(request)?;
    let cdn_config = crate::rpcs::get_server_configuration_proto(conn).ok().and_then(|c| c.external_cdn_config);
    let request_host = request.extensions().get::<crate::logic::subdomains::RequestHost>().map(|h| h.0.as_str());
    via_host_of(Some(origin), own_frontend_host(cdn_config.as_ref(), request_host).as_deref())
}

/// The longest host accepted for a session's "via", in characters.
const MAX_VIA_HOST_CHARS: usize = 80;

/// `raw` as a host to name a session after ("rellm.org", "backend.rellm.org", "localhost:1234"): lower-cased, and only if it is a
/// plain host name -- letters, digits, `-` and `.` (not leading or trailing), then optionally `:` and a port -- of at most
/// `MAX_VIA_HOST_CHARS` characters. Anything else is `None`: it is text from the client that will be shown back, so it isn't taken on trust.
pub fn clean_via_host(raw: &str) -> Option<String> {
    let host = raw.trim().to_ascii_lowercase();
    let (name, port) = match host.split_once(':') {
        Some((name, port)) => (name, Some(port)),
        None => (host.as_str(), None),
    };
    let name_ok = !name.is_empty()
        && !name.starts_with(['.', '-'])
        && !name.ends_with(['.', '-'])
        && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '.');
    let port_ok = port.is_none_or(|p| !p.is_empty() && p.len() <= 5 && p.chars().all(|c| c.is_ascii_digit()));
    if name_ok && port_ok && host.chars().count() <= MAX_VIA_HOST_CHARS {
        Some(host)
    } else {
        None
    }
}

/// The name a session gets when its client didn't name it: the browser and OS described from `user_agent` (`describe_user_agent`),
/// then " via <host>" if `via_host` (see `clean_via_host`) is a host to name -- "Chrome 126 on macOS via rellm.org". With a
/// `via_host` but no browser in the `User-Agent` it is "Browser via rellm.org" (only a browser app sends one); with neither, `None`.
pub fn automatic_device_name(user_agent: Option<&str>, via_host: Option<&str>) -> Option<String> {
    let described = user_agent.and_then(describe_user_agent);
    match (described, via_host.and_then(clean_via_host)) {
        (Some(device), Some(via)) => Some(format!("{device} via {via}")),
        (Some(device), None) => Some(device),
        (None, Some(via)) => Some(format!("Browser via {via}")),
        (None, None) => None,
    }
}

/// Gives a `LoginRequest` that names no device its automatic name (see `automatic_device_name`). One that names its device is left alone.
pub fn default_login_device_name(request: &mut LoginRequest, user_agent: Option<&str>, via_host: Option<&str>) {
    let slot = match &mut request.request {
        Some(login_request::Request::UsernamePassword(r)) => &mut r.device_name,
        Some(login_request::Request::Sms(r)) => &mut r.device_name,
        Some(login_request::Request::Email(r)) => &mut r.device_name,
        None => return,
    };
    if needs_default(slot) {
        *slot = automatic_device_name(user_agent, via_host);
    }
}

/// Gives a `RedeemSignInCodeRequest` that names no device its automatic name (see `automatic_device_name`).
pub fn default_redeem_device_name(request: &mut RedeemSignInCodeRequest, user_agent: Option<&str>, via_host: Option<&str>) {
    if needs_default(&request.device_name) {
        request.device_name = automatic_device_name(user_agent, via_host);
    }
}

/// Gives an `AccessTokenRequest` that names no device its automatic name (see `automatic_device_name`). `AccessToken` uses the name to
/// keep an un-renamed session's current (see `rpcs::access_token`), so one the server can make nothing of stays `None` and changes nothing.
pub fn default_access_token_device_name(request: &mut AccessTokenRequest, user_agent: Option<&str>, via_host: Option<&str>) {
    if needs_default(&request.device_name) {
        request.device_name = automatic_device_name(user_agent, via_host);
    }
}

/// Gives a `CreateAccountRequest` that names no device its automatic name (see `automatic_device_name`).
pub fn default_create_account_device_name(request: &mut CreateAccountRequest, user_agent: Option<&str>, via_host: Option<&str>) {
    if needs_default(&request.device_name) {
        request.device_name = automatic_device_name(user_agent, via_host);
    }
}

/// The major version following `token` in `ua` ("Chrome/126.0.0.0" -> "126" for `"Chrome/"`), if there is one.
fn version_after(ua: &str, token: &str) -> Option<String> {
    let rest = &ua[ua.find(token)? + token.len()..];
    let digits: String = rest.chars().take_while(char::is_ascii_digit).collect();
    if digits.is_empty() { None } else { Some(digits) }
}

/// Whether the iOS version the `User-Agent` names is the one WebKit freezes it at ("18_6"), so it says nothing about the real version.
fn ios_version_is_frozen(ua: &str) -> bool {
    ["iPhone OS ", "CPU OS "].iter().any(|token| {
        ua.find(token).is_some_and(|i| {
            let rest = &ua[i + token.len()..];
            rest.strip_prefix("18_6").is_some_and(|after| !after.starts_with(|c: char| c.is_ascii_digit()))
        })
    })
}

fn browser(ua: &str) -> Option<String> {
    // Order matters: most browsers' user agents also say "Chrome" and/or "Safari" (and Chromium-based ones "Mozilla"), so
    // the more specific names are tried first.
    const BROWSERS: &[(&str, &str)] = &[
        ("EdgA/", "Edge"),
        ("EdgiOS/", "Edge"),
        ("Edg/", "Edge"),
        ("OPR/", "Opera"),
        ("OPiOS/", "Opera"),
        ("SamsungBrowser/", "Samsung Internet"),
        ("FxiOS/", "Firefox"),
        ("Firefox/", "Firefox"),
        ("CriOS/", "Chrome"),
        ("Chromium/", "Chromium"),
        ("Chrome/", "Chrome"),
    ];
    for (token, name) in BROWSERS {
        if ua.contains(token) {
            return Some(match version_after(ua, token) {
                Some(version) => format!("{name} {version}"),
                None => name.to_string(),
            });
        }
    }
    // Safari says "Version/17.5 ... Safari/605.1.15"; without "Version/" it's something that merely embeds WebKit.
    if ua.contains("Safari/") {
        return version_after(ua, "Version/").map(|version| format!("Safari {version}"));
    }
    None
}

/// The operating system, with its major version only where the user agent gives a real one: macOS, Windows and Linux
/// browsers all send frozen or absent versions these days ("Mac OS X 10_15_7", "Windows NT 10.0"), so they're named bare.
fn operating_system(ua: &str) -> Option<String> {
    // Chromium browsers on Android send a *reduced* User-Agent, "Linux; Android 10; K", whatever the real version and device are, so
    // "10" there says nothing: name the OS bare, as for the frozen iOS version below.
    if ua.contains("Android 10; K)") {
        return Some("Android".to_string());
    }
    if let Some(version) = version_after(ua, "Android ") {
        return Some(format!("Android {version}"));
    }
    if ua.contains("Android") {
        return Some("Android".to_string());
    }
    if ua.contains("iPhone") || ua.contains("iPad") || ua.contains("iPod") {
        // "CPU iPhone OS 17_5 like Mac OS X" / "CPU OS 17_5 like Mac OS X" -- but from iOS 26 on, WebKit freezes that at 18_6 whatever
        // the real version is. Safari numbers itself like iOS from 26 ("Version/27.0" on iOS 27), so it vouches for the real version;
        // any other browser reporting the frozen value could be on any later iOS, so it gets the bare "iOS".
        let is_safari = browser(ua).is_some_and(|b| b.starts_with("Safari "));
        let safari_version = if is_safari { version_after(ua, "Version/") } else { None };
        if let Some(version) = safari_version.filter(|v| v.parse::<u32>().is_ok_and(|v| v >= 26)) {
            return Some(format!("iOS {version}"));
        }
        let version = version_after(ua, "iPhone OS ").or_else(|| version_after(ua, "CPU OS "));
        return Some(match version {
            Some(_) if !is_safari && ios_version_is_frozen(ua) => "iOS".to_string(),
            Some(version) => format!("iOS {version}"),
            None => "iOS".to_string(),
        });
    }
    if ua.contains("CrOS") {
        return Some("ChromeOS".to_string());
    }
    if ua.contains("Windows") {
        return Some("Windows".to_string());
    }
    if ua.contains("Macintosh") || ua.contains("Mac OS X") {
        return Some("macOS".to_string());
    }
    if ua.contains("Linux") || ua.contains("X11") {
        return Some("Linux".to_string());
    }
    None
}

/// Describes the browser and operating system a `User-Agent` header names, e.g. "Chrome 126 on Android 14" or "Safari 17 on
/// macOS" -- `None` if it isn't a browser's (`curl/8.5.0`, `okhttp/4.12.0`, ...), which says nothing a person would recognize.
pub fn describe_user_agent(ua: &str) -> Option<String> {
    let browser = browser(ua)?;
    Some(match operating_system(ua) {
        Some(os) => format!("{browser} on {os}"),
        None => browser,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn describes_common_browsers() {
        let cases = [
            (
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36",
                "Chrome 126 on Windows",
            ),
            (
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.2592.87",
                "Edge 126 on Windows",
            ),
            (
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36 OPR/111.0.0.0",
                "Opera 111 on Windows",
            ),
            (
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
                "Safari 17 on macOS",
            ),
            (
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:127.0) Gecko/20100101 Firefox/127.0",
                "Firefox 127 on macOS",
            ),
            (
                "Mozilla/5.0 (X11; Ubuntu; Linux x86_64; rv:127.0) Gecko/20100101 Firefox/127.0",
                "Firefox 127 on Linux",
            ),
            (
                "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36",
                "Chrome 126 on ChromeOS",
            ),
            (
                "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.6478.122 Mobile Safari/537.36",
                "Chrome 126 on Android 14",
            ),
            (
                "Mozilla/5.0 (Linux; Android 14; SAMSUNG SM-S918B) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/25.0 Chrome/121.0.0.0 Mobile Safari/537.36",
                "Samsung Internet 25 on Android 14",
            ),
            (
                "Mozilla/5.0 (Android 14; Mobile; rv:127.0) Gecko/127.0 Firefox/127.0",
                "Firefox 127 on Android 14",
            ),
            (
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1",
                "Safari 17 on iOS 17",
            ),
            (
                "Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/126.0.6478.153 Mobile/15E148 Safari/604.1",
                "Chrome 126 on iOS 16",
            ),
            (
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/127.0 Mobile/15E148 Safari/605.1.15",
                "Firefox 127 on iOS 17",
            ),
            // Chromium on Android reports a reduced User-Agent ("Android 10; K") whatever the real version is, so it is named without one.
            (
                "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36",
                "Chrome 126 on Android",
            ),
            (
                "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36 EdgA/126.0.0.0",
                "Edge 126 on Android",
            ),
            (
                "Mozilla/5.0 (Linux; Android 10; SM-G960F) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/108.0.0.0 Mobile Safari/537.36",
                "Chrome 108 on Android 10",
            ),
            // iOS 26+ freezes the OS version in the User-Agent at 18_6. Safari's own version tracks iOS and says the truth; other
            // browsers can't, so they get no version (a real iOS 18.6 Safari still says 18).
            (
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1",
                "Safari 27 on iOS 27",
            ),
            (
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1",
                "Safari 18 on iOS 18",
            ),
            (
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/140.0.7339.122 Mobile/15E148 Safari/604.1",
                "Chrome 140 on iOS",
            ),
            (
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/138.0.7204.119 Mobile/15E148 Safari/604.1",
                "Chrome 138 on iOS 18",
            ),
        ];
        for (ua, expected) in cases {
            assert_eq!(describe_user_agent(ua).as_deref(), Some(expected), "{ua}");
        }
    }

    #[test]
    fn says_nothing_for_what_is_not_a_browser() {
        for ua in ["curl/8.5.0", "okhttp/4.12.0", "dart-grpc/2.0.0 grpc-dart/3.2.4", "", "Mozilla/5.0 (Linux; Android 14)"] {
            assert_eq!(describe_user_agent(ua), None, "{ua}");
        }
    }

    #[test]
    fn via_hosts_are_plain_host_names_only() {
        for (raw, expected) in [
            ("rellm.org", Some("rellm.org")),
            ("  Backend.Rellm.ORG ", Some("backend.rellm.org")),
            ("localhost:1234", Some("localhost:1234")),
            ("127.0.0.2", Some("127.0.0.2")),
            ("", None),
            (".rellm.org", None),
            ("rellm.org.", None),
            ("-rellm.org", None),
            ("rellm.org:", None),
            ("rellm.org:80a", None),
            ("rellm.org:123456", None),
            ("evil.org/path", None),
            ("evil.org, admin", None),
            ("rellm.org\u{202E}", None),
            ("a b", None),
            ("http://rellm.org", None),
        ] {
            assert_eq!(clean_via_host(raw).as_deref(), expected, "{raw:?}");
        }
        assert!(clean_via_host(&"a".repeat(MAX_VIA_HOST_CHARS)).is_some());
        assert!(clean_via_host(&"a".repeat(MAX_VIA_HOST_CHARS + 1)).is_none());
    }

    #[test]
    fn the_automatic_name_says_which_frontend_it_was_used_through() {
        const CHROME: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
        assert_eq!(automatic_device_name(Some(CHROME), None).as_deref(), Some("Chrome 126 on Windows"));
        assert_eq!(automatic_device_name(Some(CHROME), Some("rellm.org")).as_deref(), Some("Chrome 126 on Windows via rellm.org"));
        assert_eq!(automatic_device_name(Some(CHROME), Some("not a host")).as_deref(), Some("Chrome 126 on Windows"));
        assert_eq!(automatic_device_name(Some("curl/8.5.0"), Some("rellm.org")).as_deref(), Some("Browser via rellm.org"));
        assert_eq!(automatic_device_name(Some("curl/8.5.0"), None), None);
        assert_eq!(automatic_device_name(None, Some("bad host")), None);
    }

    #[test]
    fn a_name_the_client_sets_is_not_given_a_via() {
        const CHROME: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
        let mut login = LoginRequest {
            request: Some(login_request::Request::UsernamePassword(UsernamePasswordLoginRequest {
                device_name: Some("Rellm Flutter App".to_string()),
                ..Default::default()
            })),
            code_challenge: None,
        };
        default_login_device_name(&mut login, Some(CHROME), Some("rellm.org"));
        match &login.request {
            Some(login_request::Request::UsernamePassword(r)) => assert_eq!(r.device_name.as_deref(), Some("Rellm Flutter App")),
            _ => unreachable!(),
        }
        let mut unnamed = LoginRequest {
            request: Some(login_request::Request::UsernamePassword(UsernamePasswordLoginRequest::default())),
            code_challenge: None,
        };
        default_login_device_name(&mut unnamed, Some(CHROME), Some("rellm.org"));
        match &unnamed.request {
            Some(login_request::Request::UsernamePassword(r)) => assert_eq!(r.device_name.as_deref(), Some("Chrome 126 on Windows via rellm.org")),
            _ => unreachable!(),
        }
        let mut create = CreateAccountRequest::default();
        default_create_account_device_name(&mut create, Some(CHROME), Some("rellm.org"));
        assert_eq!(create.device_name.as_deref(), Some("Chrome 126 on Windows via rellm.org"));
        let mut refresh = AccessTokenRequest::default();
        default_access_token_device_name(&mut refresh, Some(CHROME), Some("rellm.org"));
        assert_eq!(refresh.device_name.as_deref(), Some("Chrome 126 on Windows via rellm.org"));
    }

    fn request_with_origin(origin: Option<&str>) -> Request<()> {
        let mut request = Request::new(());
        if let Some(origin) = origin {
            request.metadata_mut().insert("origin", origin.parse().unwrap());
        }
        request
    }

    #[test]
    fn the_origin_header_is_the_frontend_a_request_came_through() {
        let host_of = |origin: Option<&str>| origin_host(&request_with_origin(origin));
        assert_eq!(host_of(Some("https://rellm.org")).as_deref(), Some("rellm.org"));
        assert_eq!(host_of(Some("https://Backend.Rellm.org")).as_deref(), Some("backend.rellm.org"));
        assert_eq!(host_of(Some("http://localhost:1234")).as_deref(), Some("localhost:1234"));
        assert_eq!(host_of(Some("null")), None);
        assert_eq!(host_of(Some("https://evil.org/path?x")), None);
        assert_eq!(host_of(Some("https://user@evil.org")), None);
        assert_eq!(host_of(None), None);
    }

    #[test]
    fn a_session_is_via_a_frontend_only_when_that_is_not_the_servers_own() {
        let behind_cdn = ExternalCdnConfig {
            frontend_host: "rellm.org".to_string(),
            backend_host: "backend.rellm.org".to_string(),
            cdn_grpc: false,
            ..Default::default()
        };
        let via = |cdn: Option<&ExternalCdnConfig>, request_host: Option<&str>, origin: Option<&str>| {
            via_host_of(origin.and_then(clean_via_host), own_frontend_host(cdn, request_host).as_deref())
        };
        // Behind a CDN: the configured frontend host is the server's own, whatever host the gRPC request was addressed to.
        assert_eq!(via(Some(&behind_cdn), Some("backend.rellm.org"), Some("rellm.org")), None);
        assert_eq!(via(Some(&behind_cdn), Some("backend.rellm.org"), Some("jonline.io")).as_deref(), Some("jonline.io"));
        // The backend host is a frontend too -- not the server's own.
        assert_eq!(via(Some(&behind_cdn), Some("backend.rellm.org"), Some("backend.rellm.org")).as_deref(), Some("backend.rellm.org"));
        // No CDN settings (or gRPC through the CDN): the request's own host is the frontend, port included.
        assert_eq!(via(None, Some("rellm.org"), Some("rellm.org")), None);
        assert_eq!(via(None, Some("rellm.org"), Some("jonline.io")).as_deref(), Some("jonline.io"));
        assert_eq!(via(None, Some("localhost:8000"), Some("localhost:1234")).as_deref(), Some("localhost:1234"));
        assert_eq!(via(None, Some("localhost:8000"), Some("localhost:8000")), None);
        let cdn_grpc = ExternalCdnConfig { cdn_grpc: true, ..behind_cdn };
        assert_eq!(via(Some(&cdn_grpc), Some("rellm.org"), Some("rellm.org")), None);
        // Not a browser (no Origin): no "via".
        assert_eq!(via(None, Some("rellm.org"), None), None);
    }

    #[test]
    fn a_browser_on_an_unrecognized_system_is_named_alone() {
        assert_eq!(
            describe_user_agent("Mozilla/5.0 (PlayStation) AppleWebKit/605.1.15 Version/16.0 Safari/605.1.15").as_deref(),
            Some("Safari 16")
        );
    }

    #[test]
    fn cleaning_removes_control_and_invisible_characters_and_trims() {
        assert_eq!(clean_device_name("  My\u{0}\n Phone \u{202E}").as_deref(), Some("My Phone"));
        assert_eq!(clean_device_name("zero\u{200B}width").as_deref(), Some("zerowidth"));
        assert_eq!(clean_device_name(" \t\n "), None);
        assert_eq!(clean_device_name(""), None);
    }

    #[test]
    fn sign_in_names_are_cut_and_renames_are_refused_when_too_long() {
        let long = "é".repeat(MAX_DEVICE_NAME_CHARS + 5);
        assert_eq!(clamp_device_name(&long).unwrap().chars().count(), MAX_DEVICE_NAME_CHARS);
        let err = validate_device_name(&long).unwrap_err();
        assert_eq!(err.code(), Code::InvalidArgument);
        assert_eq!(err.message(), "device_name_too_long_max_100");
        assert_eq!(validate_device_name(&"x".repeat(MAX_DEVICE_NAME_CHARS)).unwrap().unwrap().len(), MAX_DEVICE_NAME_CHARS);
        assert_eq!(validate_device_name("   ").unwrap(), None);
    }

    #[test]
    fn only_requests_without_a_device_name_get_the_user_agents() {
        const CHROME: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
        let login = |device_name: Option<&str>| LoginRequest {
            request: Some(login_request::Request::UsernamePassword(UsernamePasswordLoginRequest {
                device_name: device_name.map(str::to_string),
                ..Default::default()
            })),
            code_challenge: None,
        };
        let name_of = |request: &LoginRequest| match &request.request {
            Some(login_request::Request::UsernamePassword(r)) => r.device_name.clone(),
            _ => unreachable!(),
        };
        let mut unnamed = login(None);
        default_login_device_name(&mut unnamed, Some(CHROME), None);
        assert_eq!(name_of(&unnamed).as_deref(), Some("Chrome 126 on Windows"));
        let mut blank = login(Some("  "));
        default_login_device_name(&mut blank, Some(CHROME), None);
        assert_eq!(name_of(&blank).as_deref(), Some("Chrome 126 on Windows"));
        let mut named = login(Some("Rellm Flutter App"));
        default_login_device_name(&mut named, Some(CHROME), None);
        assert_eq!(name_of(&named).as_deref(), Some("Rellm Flutter App"));
        let mut no_browser = login(None);
        default_login_device_name(&mut no_browser, Some("curl/8.5.0"), None);
        assert_eq!(name_of(&no_browser), None);

        let mut refresh = AccessTokenRequest::default();
        default_access_token_device_name(&mut refresh, Some(CHROME), None);
        assert_eq!(refresh.device_name.as_deref(), Some("Chrome 126 on Windows"));
        let mut refresh_without_browser = AccessTokenRequest::default();
        default_access_token_device_name(&mut refresh_without_browser, Some("curl/8.5.0"), None);
        assert_eq!(refresh_without_browser.device_name, None);

        let mut create = CreateAccountRequest::default();
        default_create_account_device_name(&mut create, Some(CHROME), None);
        assert_eq!(create.device_name.as_deref(), Some("Chrome 126 on Windows"));
    }
}
