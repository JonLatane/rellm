/**
 * Names for the sessions this app signs in as -- what shows up, per device, in the list of sessions on the Rellm server's `/sessions`
 * page (`RefreshTokenMetadata.device_name`, sent as `device_name` when logging in or creating an account) -- so a user can tell their
 * devices apart and spot one that isn't theirs: "Rellm Tamagui App (Chrome 126 on macOS)", "Rellm Tamagui App (iOS 17.5)".
 *
 * Pure functions (nothing here touches `react-native` or `navigator`), so they are easy to test; `tamaguiDeviceName`'s callers pass in
 * what the platform says. The browser/OS description mirrors the one the server makes from a `User-Agent`
 * (`backend/src/logic/device_names.rs`) for clients that send no name, e.g. the Elm app.
 */

export const TAMAGUI_APP_NAME = 'Rellm Tamagui App';

/** The major version following `token` in `ua` ("Chrome/126.0.0.0" -> "126" for `"Chrome/"`), if there is one. */
function versionAfter(ua: string, token: string): string | undefined {
  const index = ua.indexOf(token);
  if (index < 0) return undefined;
  return /^\d+/.exec(ua.slice(index + token.length))?.[0];
}

// Order matters: most browsers' user agents also say "Chrome" and/or "Safari", so the more specific names come first.
const BROWSERS: ReadonlyArray<readonly [token: string, name: string]> = [
  ['EdgA/', 'Edge'],
  ['EdgiOS/', 'Edge'],
  ['Edg/', 'Edge'],
  ['OPR/', 'Opera'],
  ['OPiOS/', 'Opera'],
  ['SamsungBrowser/', 'Samsung Internet'],
  ['FxiOS/', 'Firefox'],
  ['Firefox/', 'Firefox'],
  ['CriOS/', 'Chrome'],
  ['Chromium/', 'Chromium'],
  ['Chrome/', 'Chrome'],
];

function browserOf(ua: string): string | undefined {
  for (const [token, name] of BROWSERS) {
    if (ua.includes(token)) {
      const version = versionAfter(ua, token);
      return version ? `${name} ${version}` : name;
    }
  }
  // Safari says "Version/17.5 ... Safari/605.1.15"; without "Version/" it's something that merely embeds WebKit.
  if (ua.includes('Safari/')) {
    const version = versionAfter(ua, 'Version/');
    if (version) return `Safari ${version}`;
  }
  return undefined;
}

/** The operating system, with its major version only where the user agent gives a real one (macOS, Windows and Linux don't). */
function operatingSystemOf(ua: string): string | undefined {
  // Chromium browsers on Android send a reduced User-Agent, "Linux; Android 10; K", whatever the real version and device are, so "10"
  // there says nothing: name the OS bare.
  if (ua.includes('Android 10; K)')) return 'Android';
  const android = versionAfter(ua, 'Android ');
  if (android) return `Android ${android}`;
  if (ua.includes('Android')) return 'Android';
  if (/iPhone|iPad|iPod/.test(ua)) {
    // From iOS 26 on, WebKit freezes the version in "CPU iPhone OS 18_6 like Mac OS X" at 18_6. Safari numbers itself like iOS from 26
    // ("Version/27.0" on iOS 27), so it vouches for the real version; any other browser reporting the frozen value could be on any
    // later iOS, so it gets the bare "iOS".
    const isSafari = browserOf(ua)?.startsWith('Safari ') ?? false;
    const safari = isSafari ? versionAfter(ua, 'Version/') : undefined;
    if (safari && Number(safari) >= 26) return `iOS ${safari}`;
    const ios = versionAfter(ua, 'iPhone OS ') ?? versionAfter(ua, 'CPU OS ');
    if (!isSafari && /(?:iPhone|CPU) OS 18_6(?!\d)/.test(ua)) return 'iOS';
    return ios ? `iOS ${ios}` : 'iOS';
  }
  if (ua.includes('CrOS')) return 'ChromeOS';
  if (ua.includes('Windows')) return 'Windows';
  if (ua.includes('Macintosh') || ua.includes('Mac OS X')) return 'macOS';
  if (ua.includes('Linux') || ua.includes('X11')) return 'Linux';
  return undefined;
}

/** "Chrome 126 on Android 14", "Safari 17 on macOS", ... -- `undefined` if `userAgent` isn't a browser's. */
export function describeUserAgent(userAgent: string | undefined): string | undefined {
  if (!userAgent) return undefined;
  const browser = browserOf(userAgent);
  if (!browser) return undefined;
  const os = operatingSystemOf(userAgent);
  return os ? `${browser} on ${os}` : browser;
}

export type DevicePlatform = {
  /** React Native's `Platform.OS`: 'web' in a browser, else 'ios' | 'android' | 'macos' | 'windows'. */
  os: string;
  /** React Native's `Platform.Version`: iOS's version string ("17.5"), Android's API level (34), ... */
  version?: string | number;
  /** `navigator.userAgent`, when there is one (a browser's; React Native has a non-browser placeholder or none). */
  userAgent?: string;
};

/**
 * What to call this app's session: the app, and in brackets where it runs -- the browser and OS on the web, the OS (and version, where
 * the platform gives a useful one) in the native apps. Never empty, and short enough for the server's 100 character limit.
 */
export function tamaguiDeviceName({ os, version, userAgent }: DevicePlatform): string {
  let where: string | undefined;
  switch (os) {
    case 'web':
      where = describeUserAgent(userAgent) ?? 'Web Browser';
      break;
    case 'ios':
      where = version ? `iOS ${version}` : 'iOS';
      break;
    case 'android':
      // `Platform.Version` is the API level (34), not the release (14): say what it is.
      where = typeof version === 'number' ? `Android, API level ${version}` : 'Android';
      break;
    case 'macos':
      where = 'macOS';
      break;
    case 'windows':
      where = 'Windows';
      break;
    default:
      where = os || undefined;
  }
  return where ? `${TAMAGUI_APP_NAME} (${where})` : TAMAGUI_APP_NAME;
}
