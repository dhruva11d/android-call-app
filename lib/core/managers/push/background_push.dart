import 'package:firebase_messaging/firebase_messaging.dart';

import 'incoming_call_notifier.dart';
import 'incoming_call_push.dart';

/// Runs when a push arrives while the app is in the background or closed, in a process that may have just
/// started: it can use nothing but what it creates itself.
@pragma('vm:entry-point')
Future<void> onBackgroundPush(RemoteMessage message) async {
  final now = DateTime.now();
  final notifier = LocalIncomingCallNotifier();
  final call = IncomingCallPush.tryParse(message.data, now);
  if (call != null) return notifier.show(call, now);
  final over = CancelledCallPush.tryParse(message.data);
  if (over != null) {
    await notifier.cancel(over.callId);
    await notifier.showMissed(over);
  }
}
