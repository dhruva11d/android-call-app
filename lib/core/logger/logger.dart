import 'package:flutter/foundation.dart';

class LogTag {
  static const String app = 'app';
  static const String http = 'http';
  static const String events = 'events';
  static const String media = 'media';
  static const String crash = 'crash';
}

class Logger {
  /// Never pass a token, password, invite code or SDP: logs get copied into chats and bug reports.
  static void log({required String tag, required String message}) {
    if (kDebugMode) debugPrint('${DateTime.now().toIso8601String()} [$tag] $message');
  }
}
