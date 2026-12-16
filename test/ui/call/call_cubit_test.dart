import 'package:call_app/core/data_models/call/call_data.dart';
import 'package:call_app/core/data_models/call/media_ticket.dart';
import 'package:call_app/core/data_models/connection/connection.dart';
import 'package:call_app/core/events/events_client.dart';
import 'package:call_app/core/managers/media/media_session.dart';
import 'package:call_app/ui/call/cubit/call_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_http.dart';
import '../../support/fake_server.dart';

const bob = Connection(id: 'bob-id', displayName: 'Bob');

class RecordingMedia implements MediaSession {
  final joined = <MediaTicket>[];
  int left = 0;

  @override
  Future<void> join(MediaTicket ticket, {bool encrypted = false}) async => joined.add(ticket);

  @override
  Future<void> leave() async => left++;
}

Map<String, Object?> openCall(String state, {String role = 'caller'}) => {
      'id': 'c1',
      'state': state,
      'role': role,
      'peer': {'id': 'bob-id', 'display_name': 'Bob'},
    };

void main() {
  late FakeServer server;
  late EventsClient events;
  late RecordingMedia media;
  late CallCubit cubit;
  setUp(() async {
    server = FakeServer();
    events = server.client();
    media = RecordingMedia();
    // GET /v1/calls/{id} answers that the call was missed.
    final repository = repositoryOn(FakeHttp(
        (r) => r.uri.path == '/v1/session' ? Reply(200, sessionJson()) : const Reply(200, {'end_reason': 'missed'})));
    await repository.login('ravi', 'x');
    cubit = CallCubit(repository: repository, events: events, media: media);
    await server.bringOnline(events);
  });

  tearDown(() async {
    await cubit.close();
    await events.dispose();
  });

  CallData ongoing() => (cubit.state as CallOngoing).call;

  Future<void> deliver(Map<String, Object?> message) async {
    server.socket.deliver(message);
    await settle();
  }

  Future<void> state(String name, {String? reason, String? replyTo}) => deliver({
        'type': 'call.state',
        'call_id': 'c1',
        'state': name,
        if (reason != null) 'end_reason': reason,
        if (replyTo != null) 'reply_to': replyTo,
      });

  Future<void> ringBob() async {
    final calling = cubit.call(bob);
    await settle();
    await state('ringing', replyTo: server.socket.last('call.start')['id'] as String);
    await calling;
  }

  Future<void> bobRings() => deliver({
        'type': 'call.incoming',
        'call_id': 'c1',
        'from': {'id': 'bob-id', 'display_name': 'Bob'},
        'expires_at': '2026-12-07T10:00:00Z',
      });

  test('calling shows what the server answered, then that the other phone rings', () async {
    final calling = cubit.call(bob);
    await settle();
    expect(cubit.state, const CallStarting(bob));
    final sent = server.socket.last('call.start');
    expect(sent['to_user_id'], 'bob-id');
    await state('ringing', replyTo: sent['id'] as String);
    await calling;
    expect(ongoing().phase, CallPhase.ringing);
    expect(ongoing().incoming, isFalse);
    expect(ongoing().peerRinging, isFalse);
    await deliver({'type': 'call.ringing', 'call_id': 'c1'});
    expect(ongoing().peerRinging, isTrue);
  });

  test('a lost answer to call.start is retried with the same id, so there is one call', () async {
    final calling = cubit.call(bob);
    await settle();
    final first = server.socket.last('call.start');
    server.socket.drop();
    await settle(30);
    await deliver({'type': 'hello.ok', 'open_call': openCall('ringing')});
    final second = server.socket.last('call.start');
    expect(second['id'], first['id']);
    await state('ringing', replyTo: second['id'] as String);
    await calling;
    expect(ongoing().id, 'c1');
  });

  test('busy and refused are shown, not turned into a call', () async {
    var calling = cubit.call(bob);
    await settle();
    await state('ended', reason: 'busy', replyTo: server.socket.last('call.start')['id'] as String);
    await calling;
    expect((cubit.state as CallOver).reason, 'busy');

    calling = cubit.call(bob);
    await settle();
    await deliver({'type': 'error', 'reply_to': server.socket.last('call.start')['id'], 'code': 'not_connected'});
    await calling;
    expect((cubit.state as CallIdle).errorCode, 'not_connected');
  });

  test('giving up before the server answers cancels the call it then reports', () async {
    final calling = cubit.call(bob);
    await settle();
    final sent = server.socket.last('call.start');
    await cubit.hangUp();
    expect(cubit.state, const CallIdle());
    await state('ringing', replyTo: sent['id'] as String);
    await calling;
    expect(server.socket.last('call.cancel')['call_id'], 'c1');
    expect(cubit.state, const CallIdle());
  });

  test('an incoming call is confirmed as ringing, accepted, and joins media with its ticket', () async {
    await bobRings();
    expect(ongoing().incoming, isTrue);
    expect(server.socket.last('call.received')['call_id'], 'c1');

    final accepting = cubit.accept();
    await settle();
    await state('connecting', replyTo: server.socket.last('call.accept')['id'] as String);
    await accepting;
    expect(ongoing().phase, CallPhase.connecting);

    await deliver({
      'type': 'call.accepted',
      'call_id': 'c1',
      'media': {'sfu_url': 'http://sfu', 'token': 'secret', 'room': 'room1', 'publish_as': 'me', 'watch': ['bobid']},
    });
    expect(media.joined.single.room, 'room1');
    expect(media.joined.single.watch, ['bobid']);
    expect('${media.joined.single}', isNot(contains('secret')));
  });

  test('the red button sends cancel, decline or end according to the server state', () async {
    await ringBob();
    cubit.hangUp().ignore();
    await settle();
    expect(server.socket.ofType('call.cancel'), hasLength(1));
    await state('ended', reason: 'cancelled');

    cubit.dismiss();
    await deliver({'type': 'hello.ok', 'open_call': openCall('ringing', role: 'callee')});
    cubit.hangUp().ignore();
    await settle();
    expect(server.socket.ofType('call.decline'), hasLength(1));

    await state('active');
    cubit.hangUp().ignore();
    await settle();
    expect(server.socket.ofType('call.end'), hasLength(1));
  });

  test('ended is final: media stops and a late message cannot bring the call back', () async {
    await ringBob();
    await state('ended', reason: 'declined');
    expect((cubit.state as CallOver).reason, 'declined');
    expect(media.left, 1);
    await state('active');
    await bobRings();
    expect(cubit.state, isA<CallOver>());
    cubit.dismiss();
    expect(cubit.state, const CallIdle());
  });

  test('a call that ended while the phone was away shows why', () async {
    await ringBob();
    server.socket.drop();
    await settle(30);
    final over = cubit.stream.firstWhere((s) => s is CallOver).timeout(const Duration(seconds: 5));
    await deliver({'type': 'hello.ok', 'open_call': null});
    expect((await over as CallOver).reason, 'missed');
  });

  test('after a restart the snapshot brings the call back and asks for a new ticket', () async {
    await deliver({'type': 'hello.ok', 'open_call': openCall('active')});
    expect(ongoing().phase, CallPhase.active);
    expect(server.socket.last('call.media')['call_id'], 'c1');
  });

  test('a tap with no connection says so and leaves the call as it was', () async {
    await ringBob();
    server.down = true;
    server.socket.drop();
    await settle();
    await cubit.hangUp();
    final shown = cubit.state as CallOngoing;
    expect(shown.call.phase, CallPhase.ringing);
    expect(shown.errorCode, 'offline');
  });

  test('mute and camera of the other person are shown only for this call', () async {
    await deliver({'type': 'hello.ok', 'open_call': openCall('active')});
    await deliver({'type': 'peer.state', 'call_id': 'other', 'muted': true, 'camera_off': true});
    expect(ongoing().peerMuted, isFalse);
    await deliver({'type': 'peer.state', 'call_id': 'c1', 'muted': true, 'camera_off': false});
    expect(ongoing().peerMuted, isTrue);
    expect(ongoing().peerCameraOff, isFalse);
  });
}
