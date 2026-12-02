import 'package:flutter_test/flutter_test.dart';
import 'package:rellm/device_name.dart';

const chromeOnMac =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

void main() {
  group('describeUserAgent', () {
    const cases = {
      chromeOnMac: 'Chrome 126 on macOS',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.2592.87':
          'Edge 126 on Windows',
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15':
          'Safari 17 on macOS',
      'Mozilla/5.0 (X11; Ubuntu; Linux x86_64; rv:127.0) Gecko/20100101 Firefox/127.0':
          'Firefox 127 on Linux',
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.6478.122 Mobile Safari/537.36':
          'Chrome 126 on Android 14',
      'Mozilla/5.0 (Linux; Android 14; SAMSUNG SM-S918B) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/25.0 Chrome/121.0.0.0 Mobile Safari/537.36':
          'Samsung Internet 25 on Android 14',
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1':
          'Safari 17 on iOS 17',
      'Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/126.0.6478.153 Mobile/15E148 Safari/604.1':
          'Chrome 126 on iOS 16',
      // Chromium on Android reports a reduced User-Agent ("Android 10; K") whatever the real version is, so it is named without one.
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36':
          'Chrome 126 on Android',
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36 EdgA/126.0.0.0':
          'Edge 126 on Android',
      'Mozilla/5.0 (Linux; Android 10; SM-G960F) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/108.0.0.0 Mobile Safari/537.36':
          'Chrome 108 on Android 10',
      // iOS 26+ freezes the OS version in the User-Agent at 18_6: Safari's own version says the truth, other browsers can't.
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1':
          'Safari 27 on iOS 27',
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1':
          'Safari 18 on iOS 18',
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/140.0.7339.122 Mobile/15E148 Safari/604.1':
          'Chrome 140 on iOS',
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/138.0.7204.119 Mobile/15E148 Safari/604.1':
          'Chrome 138 on iOS 18',
    };
    cases.forEach((userAgent, expected) {
      test(expected, () => expect(describeUserAgent(userAgent), expected));
    });

    test('says nothing for what is not a browser', () {
      expect(describeUserAgent(null), isNull);
      expect(describeUserAgent(''), isNull);
      expect(describeUserAgent('Dart/3.4 (dart:io)'), isNull);
    });
  });

  group('flutterDeviceName', () {
    test('on the web: the app, and the browser and OS', () {
      expect(
          flutterDeviceName(operatingSystem: 'Web', userAgent: chromeOnMac),
          'Rellm Flutter App (Chrome 126 on macOS)');
      expect(flutterDeviceName(operatingSystem: 'Web'),
          'Rellm Flutter App (Web Browser)');
    });

    test('on iOS and macOS: the OS and its version', () {
      expect(
          flutterDeviceName(
              operatingSystem: 'iOS',
              operatingSystemVersion: 'Version 17.5 (Build 21F79)'),
          'Rellm Flutter App (iOS 17.5)');
      expect(
          flutterDeviceName(
              operatingSystem: 'macOS',
              operatingSystemVersion: 'Version 14.5 (Build 23F79)'),
          'Rellm Flutter App (macOS 14.5)');
      expect(flutterDeviceName(operatingSystem: 'iOS'),
          'Rellm Flutter App (iOS)');
    });

    test('elsewhere: the OS alone, never its version string', () {
      expect(
          flutterDeviceName(
              operatingSystem: 'Android',
              operatingSystemVersion: 'Linux 6.1.75-android14-11 #1 SMP'),
          'Rellm Flutter App (Android)');
      expect(flutterDeviceName(operatingSystem: 'Windows'),
          'Rellm Flutter App (Windows)');
      expect(flutterDeviceName(operatingSystem: 'Linux'),
          'Rellm Flutter App (Linux)');
    });

    test('is never empty, whatever the platform is', () {
      expect(flutterDeviceName(operatingSystem: 'Other OS'), 'Rellm Flutter App');
    });
  });
}
