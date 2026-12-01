import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'device_name.dart';

class MyPlatform {
  static const bool isWeb = kIsWeb;
  static const bool isNative = !kIsWeb;
  static final bool isIOS = !kIsWeb && Platform.isIOS;
  static bool get isIPad {
    Size size = WidgetsBinding.instance.renderView.size;
    return isIOS && !isMacOS && size.width > 600 || size.height > 600;
  }

  static final bool isMacOS = !kIsWeb && Platform.isMacOS;
  static final bool isAppleOS = isIOS || isMacOS;
  static final bool isAndroid = !kIsWeb && Platform.isAndroid;
  static final bool isMobile = isAndroid || isIOS;
  static const bool isDebug = kDebugMode;

  static String appVersion = "unknown";

  static String get operatingSystem => isWeb
      ? 'Web'
      : isIOS
          ? 'iOS'
          : isMacOS
              ? 'macOS'
              : isAndroid
                  ? 'Android'
                  : 'Other OS';

  /// What this app's sessions are called in the user's list of sessions on the Rellm server (its `/sessions` page), so a
  /// device can be told from another: the app, and the browser and OS on the web, or the OS natively (see
  /// [flutterDeviceName]). Sent as `device_name` when logging in or creating an account.
  static String get deviceName => flutterDeviceName(
        operatingSystem: isWeb
            ? 'Web'
            : Platform.isLinux
                ? 'Linux'
                : Platform.isWindows
                    ? 'Windows'
                    : operatingSystem,
        operatingSystemVersion: isWeb ? null : Platform.operatingSystemVersion,
        userAgent: isWeb ? web.window.navigator.userAgent : null,
      );

  static String get userAgent =>
      "$operatingSystem:Rellm:v$appVersion (by Jon Latané)";
}
