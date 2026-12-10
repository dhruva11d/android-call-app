import 'dart:async';

import 'package:call_app/core/managers/device/device_platform.dart';
import 'package:call_app/core/managers/push/incoming_call_notifier.dart';
import 'package:call_app/core/managers/push/incoming_call_push.dart';
import 'package:call_app/core/managers/push/push_gateway.dart';

/// Stands where Firebase would be.
class FakePushGateway implements PushGateway {
  String? currentToken = 'token-1';
  final changes = StreamController<String>.broadcast();
  final events = <String>[];

  @override
  Future<void> init() async => events.add('init');

  @override
  Future<String?> token() async => currentToken;

  @override
  Stream<String> get tokenChanges => changes.stream;

  @override
  Future<bool> askPermission() async {
    events.add('permission');
    return true;
  }
}

class FakeIncomingCallNotifier implements IncomingCallNotifier {
  final cancelled = <String>[];

  @override
  Future<void> show(IncomingCallPush call, DateTime now) async {}

  @override
  Future<void> showMissed(CancelledCallPush call) async {}

  @override
  Future<void> cancel(String callId) async => cancelled.add(callId);
}

/// Stands where Android would be.
class FakeDevicePlatform implements DevicePlatform {
  bool ringing = false;
  bool overLockScreen = false;
  bool fullScreenAllowed = true;
  int settingsOpened = 0;

  @override
  Future<void> startRinging() async => ringing = true;

  @override
  Future<void> stopRinging() async => ringing = false;

  @override
  Future<void> setCallOnLockScreen(bool allowed) async => overLockScreen = allowed;

  String? serviceFor;

  @override
  Future<bool> startCallService({required String title, required String text}) async {
    serviceFor = title;
    return true;
  }

  @override
  Future<void> stopCallService() async => serviceFor = null;

  @override
  Future<bool> canShowFullScreen() async => fullScreenAllowed;

  @override
  Future<void> openFullScreenSettings() async => settingsOpened++;
}
