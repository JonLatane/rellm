//! Names for the devices (sessions, i.e. refresh tokens) people sign in on, as shown in their list of sessions
//! (`GetCurrentUserRefreshTokens`) and renameable there (`UpdateRefreshToken`).
//!
//! A client may say what to call the device it is signing in on (`device_name` on the login/create-account requests --
//! the Tamagui and Flutter apps do, naming themselves). One that doesn't (the Elm SPA, `curl`) gets a description made from
//! the request's `User-Agent`, when that looks like a browser: "Firefox 127 on Android 14". Whatever the source, a name is
//! cleaned up (`clean_device_name`) before it is stored: it is user-controlled text that is shown back to the user, in
//! lists, so it is kept short and free of control and bidirectional-override characters. It is never logged.

use tonic::{Code, Request, Status};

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

/// Gives a `LoginRequest` that names no device one described from `user_agent` (see `describe_user_agent`).
pub fn default_login_device_name(request: &mut LoginRequest, user_agent: Option<&str>) {
    let slot = match &mut request.request {
        Some(login_request::Request::UsernamePassword(r)) => &mut r.device_name,
        Some(login_request::Request::Sms(r)) => &mut r.device_name,
        Some(login_request::Request::Email(r)) => &mut r.device_name,
        None => return,
    };
    if needs_default(slot) {
        *slot = user_agent.and_then(describe_user_agent);
    }
}

/// Gives an `AccessTokenRequest` that names no device one described from `user_agent` (see `describe_user_agent`). `AccessToken` uses
/// the name to keep an un-renamed session's current (see `rpcs::access_token`), so one the server can make nothing of stays `None` and
/// changes nothing.
pub fn default_access_token_device_name(request: &mut AccessTokenRequest, user_agent: Option<&str>) {
    if needs_default(&request.device_name) {
        request.device_name = user_agent.and_then(describe_user_agent);
    }
}

/// Gives a `CreateAccountRequest` that names no device one described from `user_agent` (see `describe_user_agent`).
pub fn default_create_account_device_name(request: &mut CreateAccountRequest, user_agent: Option<&str>) {
    if needs_default(&request.device_name) {
        request.device_name = user_agent.and_then(describe_user_agent);
    }
}

/// The major version following `token` in `ua` ("Chrome/126.0.0.0" -> "126" for `"Chrome/"`), if there is one.
fn version_after(ua: &str, token: &str) -> Option<String> {
    let rest = &ua[ua.find(token)? + token.len()..];
    let digits: String = rest.chars().take_while(char::is_ascii_digit).collect();
    if digits.is_empty() { None } else { Some(digits) }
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
    if let Some(version) = version_after(ua, "Android ") {
        return Some(format!("Android {version}"));
    }
    if ua.contains("Android") {
        return Some("Android".to_string());
    }
    if ua.contains("iPhone") || ua.contains("iPad") || ua.contains("iPod") {
        // "CPU iPhone OS 17_5 like Mac OS X" / "CPU OS 17_5 like Mac OS X".
        let version = version_after(ua, "iPhone OS ").or_else(|| version_after(ua, "CPU OS "));
        return Some(match version {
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
        };
        let name_of = |request: &LoginRequest| match &request.request {
            Some(login_request::Request::UsernamePassword(r)) => r.device_name.clone(),
            _ => unreachable!(),
        };
        let mut unnamed = login(None);
        default_login_device_name(&mut unnamed, Some(CHROME));
        assert_eq!(name_of(&unnamed).as_deref(), Some("Chrome 126 on Windows"));
        let mut blank = login(Some("  "));
        default_login_device_name(&mut blank, Some(CHROME));
        assert_eq!(name_of(&blank).as_deref(), Some("Chrome 126 on Windows"));
        let mut named = login(Some("Rellm Flutter App"));
        default_login_device_name(&mut named, Some(CHROME));
        assert_eq!(name_of(&named).as_deref(), Some("Rellm Flutter App"));
        let mut no_browser = login(None);
        default_login_device_name(&mut no_browser, Some("curl/8.5.0"));
        assert_eq!(name_of(&no_browser), None);

        let mut refresh = AccessTokenRequest::default();
        default_access_token_device_name(&mut refresh, Some(CHROME));
        assert_eq!(refresh.device_name.as_deref(), Some("Chrome 126 on Windows"));
        let mut refresh_without_browser = AccessTokenRequest::default();
        default_access_token_device_name(&mut refresh_without_browser, Some("curl/8.5.0"));
        assert_eq!(refresh_without_browser.device_name, None);

        let mut create = CreateAccountRequest::default();
        default_create_account_device_name(&mut create, Some(CHROME));
        assert_eq!(create.device_name.as_deref(), Some("Chrome 126 on Windows"));
    }
}
