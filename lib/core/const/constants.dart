import 'package:flutter/widgets.dart';

class Constants {
  static const String appName = 'Call';

  /// The screen size the layouts are drawn for; flutter_screenutil scales from it.
  static const Size designSize = Size(375, 812);

  /// Sent to the server with the push address; keep it equal to `version` in pubspec.yaml.
  static const String appVersion = '1.0.0';

  static const Duration httpTimeout = Duration(seconds: 15);

  /// How long the screen of a finished call stays, so the reason can be read, before the contacts return.
  static const Duration endedScreenTime = Duration(seconds: 3);
}
