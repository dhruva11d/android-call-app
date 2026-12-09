import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../../localization/language/language_en.dart';
import 'incoming_call_push.dart';

/// The plain notification for a call that arrives while the app is closed. Phase 5.4 replaces it with a
/// full-screen call screen; this one is what a phone that refuses that permission will always get.
abstract class IncomingCallNotifier {
  Future<void> show(IncomingCallPush call, DateTime now);

  Future<void> cancelAll();
}

class LocalIncomingCallNotifier implements IncomingCallNotifier {
  LocalIncomingCallNotifier({FlutterLocalNotificationsPlugin? plugin}) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const channelId = 'incoming_calls';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_call')),
    );
    _ready = true;
  }

  @override
  Future<void> show(IncomingCallPush call, DateTime now) async {
    await _init();
    // No BuildContext here: this can run in a process that has no screen yet.
    final words = LanguageEn();
    await _plugin.show(
      id: notificationId(call.callId),
      title: call.callerName,
      body: words.incomingCall,
      payload: call.callId,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          words.incomingCallsChannel,
          channelDescription: words.incomingCallsChannelDescription,
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.call,
          // The notification goes away when the ring ends, so it never offers a call that is over.
          timeoutAfter: call.timeLeft(now).inMilliseconds,
        ),
      ),
    );
  }

  @override
  Future<void> cancelAll() async {
    await _init();
    await _plugin.cancelAll();
  }

  /// One notification per call: a repeated push for the same call replaces it.
  static int notificationId(String callId) => callId.hashCode & 0x7fffffff;
}
