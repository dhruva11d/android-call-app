import 'dart:async';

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
  int cancelled = 0;

  @override
  Future<void> show(IncomingCallPush call, DateTime now) async {}

  @override
  Future<void> cancelAll() async => cancelled++;
}
