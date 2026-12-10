import 'dart:typed_data';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../../localization/language/language_en.dart';
import 'incoming_call_push.dart';

/// The notifications for a call that arrives while the app is not on screen. The ringing one opens the app
/// full screen on a locked phone; a phone that refuses that permission gets it as a banner that still rings.
abstract class IncomingCallNotifier {
  Future<void> show(IncomingCallPush call, DateTime now);

  Future<void> showMissed(CancelledCallPush call);

  /// Stops the ringing notification of this call. A missed-call notification stays.
  Future<void> cancel(String callId);
}

class LocalIncomingCallNotifier implements IncomingCallNotifier {
  LocalIncomingCallNotifier({FlutterLocalNotificationsPlugin? plugin}) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// Android never changes the sound of a channel that exists, so a new sound needs a new id.
  static const ringChannelId = 'incoming_calls_ring';
  static const missedChannelId = 'missed_calls';

  /// MainActivity.kt shows the app over the lock screen only for a payload that starts like this.
  static const ringPayload = 'ring:';

  /// Android's FLAG_INSISTENT: the sound repeats until the notification is gone.
  static const _insistent = 4;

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
      id: ringId(call.callId),
      title: call.callerName,
      body: words.incomingCall,
      payload: '$ringPayload${call.callId}',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          ringChannelId,
          words.incomingCallsChannel,
          channelDescription: words.incomingCallsChannelDescription,
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.call,
          visibility: NotificationVisibility.public,
          fullScreenIntent: true,
          ongoing: true,
          sound: const UriAndroidNotificationSound('content://settings/system/ringtone'),
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
          vibrationPattern: Int64List.fromList([0, 1000, 1000]),
          additionalFlags: Int32List.fromList([_insistent]),
          // The notification goes away when the ring ends, so it never offers a call that is over.
          timeoutAfter: call.timeLeft(now).inMilliseconds,
        ),
      ),
    );
  }

  @override
  Future<void> showMissed(CancelledCallPush call) async {
    await _init();
    final words = LanguageEn();
    await _plugin.show(
      id: ringId('missed:${call.callId}'),
      title: call.callerName,
      body: words.missedCall,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          missedChannelId,
          words.missedCallsChannel,
          category: AndroidNotificationCategory.missedCall,
        ),
      ),
    );
  }

  @override
  Future<void> cancel(String callId) async {
    await _init();
    await _plugin.cancel(id: ringId(callId));
  }

  /// One notification per call: a repeated push for the same call replaces it.
  static int ringId(String callId) => callId.hashCode & 0x7fffffff;
}
