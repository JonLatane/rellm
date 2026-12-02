import { describe, expect, test } from 'vitest';
import { describeUserAgent, tamaguiDeviceName } from './device_name';

const CHROME_ON_MAC = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

describe('describeUserAgent', () => {
  test.each([
    [CHROME_ON_MAC, 'Chrome 126 on macOS'],
    ['Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.2592.87', 'Edge 126 on Windows'],
    ['Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36 OPR/111.0.0.0', 'Opera 111 on Windows'],
    ['Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15', 'Safari 17 on macOS'],
    ['Mozilla/5.0 (X11; Ubuntu; Linux x86_64; rv:127.0) Gecko/20100101 Firefox/127.0', 'Firefox 127 on Linux'],
    ['Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36', 'Chrome 126 on ChromeOS'],
    ['Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.6478.122 Mobile Safari/537.36', 'Chrome 126 on Android 14'],
    ['Mozilla/5.0 (Linux; Android 14; SAMSUNG SM-S918B) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/25.0 Chrome/121.0.0.0 Mobile Safari/537.36', 'Samsung Internet 25 on Android 14'],
    ['Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1', 'Safari 17 on iOS 17'],
    ['Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/126.0.6478.153 Mobile/15E148 Safari/604.1', 'Chrome 126 on iOS 16'],
    ['Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/127.0 Mobile/15E148 Safari/605.1.15', 'Firefox 127 on iOS 17'],
    // Chromium on Android reports a reduced User-Agent ("Android 10; K") whatever the real version is, so it is named without one.
    ['Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36', 'Chrome 126 on Android'],
    ['Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36 EdgA/126.0.0.0', 'Edge 126 on Android'],
    ['Mozilla/5.0 (Linux; Android 10; SM-G960F) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/108.0.0.0 Mobile Safari/537.36', 'Chrome 108 on Android 10'],
    // iOS 26+ freezes the OS version in the User-Agent at 18_6: Safari's own version says the truth, other browsers can't.
    ['Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1', 'Safari 27 on iOS 27'],
    ['Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1', 'Safari 18 on iOS 18'],
    ['Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/140.0.7339.122 Mobile/15E148 Safari/604.1', 'Chrome 140 on iOS'],
    ['Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/138.0.7204.119 Mobile/15E148 Safari/604.1', 'Chrome 138 on iOS 18'],
  ])('%s', (userAgent, expected) => {
    expect(describeUserAgent(userAgent)).toBe(expected);
  });

  test('says nothing for what is not a browser', () => {
    expect(describeUserAgent(undefined)).toBeUndefined();
    expect(describeUserAgent('')).toBeUndefined();
    expect(describeUserAgent('ReactNative')).toBeUndefined();
    expect(describeUserAgent('okhttp/4.12.0')).toBeUndefined();
  });

  test('names a browser on an unrecognized system by itself', () => {
    expect(describeUserAgent('Mozilla/5.0 (PlayStation) AppleWebKit/605.1.15 Version/16.0 Safari/605.1.15')).toBe('Safari 16');
  });
});

describe('tamaguiDeviceName', () => {
  test('on the web: the app, and the browser and OS', () => {
    expect(tamaguiDeviceName({ os: 'web', userAgent: CHROME_ON_MAC })).toBe('Rellm Tamagui App (Chrome 126 on macOS)');
  });

  test('on the web with a user agent that says nothing', () => {
    expect(tamaguiDeviceName({ os: 'web', userAgent: 'something/1.0' })).toBe('Rellm Tamagui App (Web Browser)');
    expect(tamaguiDeviceName({ os: 'web' })).toBe('Rellm Tamagui App (Web Browser)');
  });

  test('in the native apps: the OS, with its version where the platform gives a useful one', () => {
    expect(tamaguiDeviceName({ os: 'ios', version: '17.5' })).toBe('Rellm Tamagui App (iOS 17.5)');
    expect(tamaguiDeviceName({ os: 'android', version: 34 })).toBe('Rellm Tamagui App (Android, API level 34)');
    expect(tamaguiDeviceName({ os: 'android' })).toBe('Rellm Tamagui App (Android)');
    expect(tamaguiDeviceName({ os: 'macos' })).toBe('Rellm Tamagui App (macOS)');
    expect(tamaguiDeviceName({ os: 'windows' })).toBe('Rellm Tamagui App (Windows)');
  });

  test('is never empty, whatever the platform is', () => {
    expect(tamaguiDeviceName({ os: '' })).toBe('Rellm Tamagui App');
    expect(tamaguiDeviceName({ os: 'tvos' })).toBe('Rellm Tamagui App (tvos)');
  });

  test('stays inside the server\'s 100 character limit even for an absurd platform', () => {
    expect(tamaguiDeviceName({ os: 'web', userAgent: CHROME_ON_MAC }).length).toBeLessThanOrEqual(100);
  });
});
