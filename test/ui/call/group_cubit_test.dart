import 'package:call_app/core/events/events_client.dart';
import 'package:call_app/core/managers/media/group_engine.dart';
import 'package:call_app/core/managers/media/sfu_client.dart';
import 'package:call_app/ui/call/cubit/group_cubit.dart';
import 'package:call_app/ui/call/cubit/media_cubit.dart' show MediaStatus;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_http.dart';
import '../../support/fake_server.dart';

class FakeGroupEngine implements GroupEngine {
  final log = <String>[];
  bool closed = false;

  @override
  Future<bool> usesTcp() async => false;

  @override
  set onFailed(void Function()? handler) {}

  @override
  set onSeat(void Function(int seat)? handler) {}

  @override
  Future<void> openLocalMedia({required bool muted, required bool cameraOff}) async => log.add('open muted=$muted');

  @override
  Future<String> createPublishOffer() async => 'publish-offer';

  @override
  Future<void> setPublishAnswer(String sdp) async {}

  @override
  Future<String> createDownlinkOffer() async => 'down-offer';

  @override
  Future<void> setDownlinkAnswer(String sdp) async {}

  @override
  Future<void> setSendLayers(List<String> need) async => log.add('layers ${need.join()}');

  @override
  void setMuted(bool muted) {}

  @override
  void setCameraEnabled(bool enabled) {}

  @override
  Future<void> switchCamera() async {}

  @override
  Widget localView() => const SizedBox();

  @override
  Widget seatView(int seat) => const SizedBox();

  @override
  Future<void> close() async => closed = true;
}

Map<String, Object?> person(String id, int? seat, [String status = 'joined']) => {
      'user_id': id,
      'name': id.toUpperCase(),
      'seat': seat,
      'status': status,
      'muted': false,
      'camera_off': false,
      'joined_at': '2026-01-01T10:00:0${seat ?? 0}Z',
      'media': 'connected',
    };

const media = {'sfu_url': 'http://sfu', 'token': 'secret', 'room': 'r1', 'publish_as': 'me', 'seat': 0, 'slots': 10};

void main() {
  late FakeServer server;
  late EventsClient events;
  late FakeHttp http;
  late FakeGroupEngine engine;
  late GroupCubit cubit;

  setUp(() async {
    server = FakeServer();
    events = server.client();
    engine = FakeGroupEngine();
    http = FakeHttp((r) => Reply(
        200, const {'sdp': 'answer'}, r.uri.path == '/simulcast-down' ? const {'x-sub-id': 'd1'} : const {}));
    cubit = GroupCubit(
      events: events,
      sfu: SfuClient(http.client),
      createEngine: (_) => engine,
      me: () => 'me',
      wantGap: const Duration(milliseconds: 5),
    );
    await server.bringOnline(events);
  });

  tearDown(() async {
    await cubit.close();
    await events.dispose();
  });

  Future<void> deliver(Map<String, Object?> message) async {
    server.socket.deliver(message);
    await settle(20);
  }

  Future<void> snapshot(int version, List<Map<String, Object?>> participants) => deliver({
        'type': 'call.participants',
        'call_id': 'g1',
        'kind': 'group',
        'state': 'active',
        'version': version,
        'host_id': 'me',
        'participants': participants,
      });

  test('starts a call, sends and receives, asks for the three it shows, and ends', () async {
    final started = cubit.start(['a', 'b', 'c', 'd']);
    await settle();
    final sent = server.socket.last('call.start');
    expect(sent['to_user_ids'], ['a', 'b', 'c', 'd']);
    await deliver({'type': 'call.state', 'reply_to': sent['id'], 'call_id': 'g1', 'state': 'ringing', 'kind': 'group'});
    await started;
    await snapshot(2, [
      person('me', 0),
      person('a', 1),
      person('b', 2),
      person('c', 3),
      person('d', 4),
      person('e', null, 'invited'),
    ]);
    await deliver({'type': 'call.accepted', 'call_id': 'g1', 'kind': 'group', 'media': media});

    for (var i = 0; i < 200 && http.calls.length < 3; i++) {
      await settle(10);
    }

    expect(cubit.state.media, MediaStatus.joined);
    expect(http.calls, ['POST /simulcast', 'POST /simulcast-down', 'POST /simulcast-want']);
    expect(http.requests.last.data, {
      'sub': 'd1',
      'want': [
        for (final seat in [1, 2, 3]) {'seat': seat, 'tier': 'main', 'pinned': false},
        {'seat': 4, 'tier': 'hidden', 'pinned': false},
      ],
    });

    await deliver({'type': 'media.layers', 'call_id': 'g1', 'need': ['q']});
    expect(engine.log.last, 'layers q');

    await snapshot(1, [person('me', 0)]);
    expect(cubit.state.view.overflow, ['d'], reason: 'an older version changes nothing');

    await deliver({'type': 'call.state', 'call_id': 'g1', 'kind': 'group', 'state': 'ended', 'end_reason': 'completed'});
    expect(cubit.state.call, const GroupOver('completed'));
    expect(engine.closed, isTrue);
  });

  test('is not pulled back into a call it left by a snapshot that was already on its way', () async {
    await snapshot(9, [person('me', 0)]);
    expect(cubit.state.call, isA<GroupIn>());
    await cubit.leave();
    await snapshot(9, [person('me', 0)]);
    expect(cubit.state.call, const GroupIdle());
  });

  test('joins with a pasted link, and leaves the screen when the host removes them', () async {
    await cubit.joinLink('https://web.example/join#nothing');
    expect(cubit.state.call, const GroupIdle(errorCode: 'link_invalid'));

    final joined = cubit.joinLink('https://web.example/join#g4.SECRET');
    await settle();
    final sent = server.socket.last('call.join');
    expect([sent['call_id'], sent['link_token']], ['g4', 'SECRET']);
    await deliver({'type': 'call.state', 'reply_to': sent['id'], 'call_id': 'g4', 'state': 'active', 'kind': 'group'});
    await joined;
    expect(cubit.state.call, isA<GroupIn>());

    await deliver({'type': 'call.removed', 'call_id': 'g4'});
    expect(cubit.state.call, const GroupOver('removed'));
  });

  test('rings, and joins nothing before the person accepts', () async {
    await deliver({
      'type': 'call.incoming',
      'call_id': 'g2',
      'kind': 'group',
      'from': {'id': 'h', 'display_name': 'H'},
      'others_count': 2,
    });
    await deliver({'type': 'call.accepted', 'call_id': 'other', 'kind': 'group', 'media': media});
    expect(cubit.state.call, const GroupIncoming(callId: 'g2', from: 'H', others: 2));
    await cubit.decline();
    expect(server.socket.last('call.decline')['call_id'], 'g2');
    expect(http.calls, isEmpty);
  });

  test('stays muted when a 1:1 call becomes a group call, also when it learns that on reconnecting', () async {
    cubit.carryOver(muted: true, cameraOff: false);
    await deliver({
      'type': 'hello.ok',
      'server_caps': ['group'],
      'open_call': {
        'call_id': 'g3',
        'kind': 'group',
        'state': 'active',
        'version': 1,
        'host_id': 'me',
        'participants': [person('me', 0)],
      },
    });
    await deliver({'type': 'call.accepted', 'call_id': 'g3', 'kind': 'group', 'media': media});
    expect(engine.log.first, 'open muted=true');
    expect(cubit.state.muted, isTrue);
  });
}
