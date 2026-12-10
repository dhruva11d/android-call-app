import 'package:call_app/core/managers/push/incoming_call_push.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 9, 10);
  Map<String, dynamic> data({Object? type = 'incoming_call', Object? id = 'c1', Object? name = 'Meena', Object? expires}) => {
        'type': type,
        'call_id': id,
        'caller_name': name,
        'expires_at': expires ?? now.add(const Duration(seconds: 40)).toIso8601String(),
      };

  test('a good push gives the call, the caller and how long it still rings', () {
    final push = IncomingCallPush.tryParse(data(), now)!;
    expect(push.callId, 'c1');
    expect(push.callerName, 'Meena');
    expect(push.timeLeft(now), const Duration(seconds: 40));
  });

  test('a call that already ran out is ignored, which is what a late push is', () {
    expect(IncomingCallPush.tryParse(data(expires: now.toIso8601String()), now), isNull);
    expect(IncomingCallPush.tryParse(data(expires: now.subtract(const Duration(minutes: 1)).toIso8601String()), now), isNull);
  });

  test('anything else, or anything malformed, is ignored instead of crashing', () {
    expect(IncomingCallPush.tryParse(data(type: 'promotion'), now), isNull);
    expect(IncomingCallPush.tryParse(data(id: ''), now), isNull);
    expect(IncomingCallPush.tryParse(data(id: 'x' * 65), now), isNull);
    expect(IncomingCallPush.tryParse(data(id: 7), now), isNull);
    expect(IncomingCallPush.tryParse(data(name: '   '), now), isNull);
    expect(IncomingCallPush.tryParse(data(name: null), now), isNull);
    expect(IncomingCallPush.tryParse(data(expires: 'tomorrow'), now), isNull);
    expect(IncomingCallPush.tryParse(const {}, now), isNull);
  });

  test('a very long name is cut so it cannot fill the screen', () {
    final push = IncomingCallPush.tryParse(data(name: 'M' * 500), now)!;
    expect(push.callerName.length, 60);
  });

  test('a called-off ring names the call and the caller, and anything else is not one', () {
    final over = CancelledCallPush.tryParse(const {'type': 'cancel_call', 'call_id': 'c1', 'caller_name': 'Meena'})!;
    expect((over.callId, over.callerName), ('c1', 'Meena'));
    expect(CancelledCallPush.tryParse(data()), isNull);
    expect(CancelledCallPush.tryParse(const {'type': 'cancel_call', 'call_id': '', 'caller_name': 'Meena'}), isNull);
    expect(IncomingCallPush.tryParse(const {'type': 'cancel_call', 'call_id': 'c1', 'caller_name': 'Meena'}, now), isNull);
  });
}
