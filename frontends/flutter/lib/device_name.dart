/// Names for the sessions this app signs in as -- what shows up, per device, in the list of sessions on the Rellm server's
/// `/sessions` page (`RefreshTokenMetadata.device_name`, sent as `device_name` when logging in or creating an account) -- so a
/// user can tell their devices apart and spot one that isn't theirs: "Rellm Flutter App (Chrome 126 on macOS)",
/// "Rellm Flutter App (iOS 17.5)".
///
/// Pure Dart (no Flutter or `dart:io` imports), so it can be tested on its own; `MyPlatform.deviceName` passes in what the
/// platform says. The browser/OS description mirrors the one the server makes from a `User-Agent`
/// (`backend/src/logic/device_names.rs`) for clients that send no name, e.g. the Elm app.
library;

const flutterAppName = 'Rellm Flutter App';

/// The major version following [token] in [ua] ("Chrome/126.0.0.0" -> "126" for `"Chrome/"`), if there is one.
String? _versionAfter(String ua, String token) {
  final index = ua.indexOf(token);
  if (index < 0) return null;
  return RegExp(r'^\d+').stringMatch(ua.substring(index + token.length));
}

// Order matters: most browsers' user agents also say "Chrome" and/or "Safari", so the more specific names come first.
const _browsers = <(String, String)>[
  ('EdgA/', 'Edge'),
  ('EdgiOS/', 'Edge'),
  ('Edg/', 'Edge'),
  ('OPR/', 'Opera'),
  ('OPiOS/', 'Opera'),
  ('SamsungBrowser/', 'Samsung Internet'),
  ('FxiOS/', 'Firefox'),
  ('Firefox/', 'Firefox'),
  ('CriOS/', 'Chrome'),
  ('Chromium/', 'Chromium'),
  ('Chrome/', 'Chrome'),
];

String? _browserOf(String ua) {
  for (final (token, name) in _browsers) {
    if (ua.contains(token)) {
      final version = _versionAfter(ua, token);
      return version == null ? name : '$name $version';
    }
  }
  // Safari says "Version/17.5 ... Safari/605.1.15"; without "Version/" it's something that merely embeds WebKit.
  if (ua.contains('Safari/')) {
    final version = _versionAfter(ua, 'Version/');
    if (version != null) return 'Safari $version';
  }
  return null;
}

/// The operating system, with its major version only where the user agent gives a real one (macOS, Windows and Linux don't).
String? _operatingSystemOf(String ua) {
  // Chromium browsers on Android send a reduced User-Agent, "Linux; Android 10; K", whatever the real version and device are, so "10"
  // there says nothing: name the OS bare.
  if (ua.contains('Android 10; K)')) return 'Android';
  final android = _versionAfter(ua, 'Android ');
  if (android != null) return 'Android $android';
  if (ua.contains('Android')) return 'Android';
  if (RegExp('iPhone|iPad|iPod').hasMatch(ua)) {
    // From iOS 26 on, WebKit freezes the version in "CPU iPhone OS 18_6 like Mac OS X" at 18_6. Safari numbers itself like iOS from 26
    // ("Version/27.0" on iOS 27), so it vouches for the real version; any other browser reporting the frozen value could be on any
    // later iOS, so it gets the bare "iOS".
    final isSafari = _browserOf(ua)?.startsWith('Safari ') ?? false;
    final safari = isSafari ? _versionAfter(ua, 'Version/') : null;
    if (safari != null && int.parse(safari) >= 26) return 'iOS $safari';
    final ios = _versionAfter(ua, 'iPhone OS ') ?? _versionAfter(ua, 'CPU OS ');
    if (!isSafari && RegExp(r'(?:iPhone|CPU) OS 18_6(?!\d)').hasMatch(ua)) {
      return 'iOS';
    }
    return ios == null ? 'iOS' : 'iOS $ios';
  }
  if (ua.contains('CrOS')) return 'ChromeOS';
  if (ua.contains('Windows')) return 'Windows';
  if (ua.contains('Macintosh') || ua.contains('Mac OS X')) return 'macOS';
  if (ua.contains('Linux') || ua.contains('X11')) return 'Linux';
  return null;
}

/// "Chrome 126 on Android 14", "Safari 17 on macOS", ... -- null if [userAgent] isn't a browser's.
String? describeUserAgent(String? userAgent) {
  if (userAgent == null || userAgent.isEmpty) return null;
  final browser = _browserOf(userAgent);
  if (browser == null) return null;
  final os = _operatingSystemOf(userAgent);
  return os == null ? browser : '$browser on $os';
}

/// What to call this app's session: the app, and in brackets where it runs -- the browser and OS on the web
/// ([userAgent] is the browser's), the OS (and version, where the platform's own description has a clean one) natively.
///
/// [operatingSystem] is 'Web', 'iOS', 'macOS', 'Android', 'Linux', 'Windows' or anything else (left out);
/// [operatingSystemVersion] is `Platform.operatingSystemVersion`, which on iOS/macOS reads "Version 17.5 (Build 21F79)" and on
/// the other systems is no use (Android's is a kernel build string), so only those two are read. Never empty, and short enough
/// for the server's 100 character limit.
String flutterDeviceName({
  required String operatingSystem,
  String? operatingSystemVersion,
  String? userAgent,
}) {
  String? where;
  switch (operatingSystem) {
    case 'Web':
      where = describeUserAgent(userAgent) ?? 'Web Browser';
    case 'iOS' || 'macOS':
      final version = operatingSystemVersion == null
          ? null
          : RegExp(r'Version (\d+(?:\.\d+)?)')
              .firstMatch(operatingSystemVersion)
              ?.group(1);
      where = version == null ? operatingSystem : '$operatingSystem $version';
    case 'Android' || 'Linux' || 'Windows':
      where = operatingSystem;
  }
  return where == null ? flutterAppName : '$flutterAppName ($where)';
}
