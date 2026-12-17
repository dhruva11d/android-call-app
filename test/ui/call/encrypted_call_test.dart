import 'package:call_app/core/data_models/call/media_ticket.dart';
import 'package:call_app/core/events/events_client.dart';
import 'package:call_app/core/managers/e2ee/frames.dart';
import 'package:call_app/core/managers/e2ee/key_manager.dart';
import 'package:call_app/core/managers/e2ee/key_store.dart';
import 'package:call_app/core/managers/media/group_engine.dart';
import 'package:call_app/core/managers/media/media_session.dart';
import 'package:call_app/core/managers/media/sfu_client.dart';
import 'package:call_app/ui/call/cubit/call_cubit.dart';
import 'package:call_app/ui/call/cubit/group_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/fake_http.dart';
import '../../support/fake_server.dart';

class RecordingMedia implements MediaSession {
  final encrypted = <bool>[];

  @override
  Future<void> join(MediaTicket ticket, {bool encrypted = false}) async => this.encrypted.add(encrypted);

  @override
  Future<void> leave() async {}
}

class MockEngine extends Mock implements GroupEngine {}

class NoFrames implements FrameKeys {
  @override
  Stream<FrameReport> get reports => const Stream.empty();

  @override
  void install(int index, _) {}

  @override
  void use(int index) {}

  @override
  void drop(int index) {}

  @override
  void reset() {}
}

class NoPins implements Pins {
  @override
  Future<List<String>> known(String userId) async => [];

  @override
  Future<void> add(String userId, String fingerprint) async {}
}

class Remembered implements CallMemory {
  final all = <String, int>{};

  @override
  int? epoch(String callId) => all[callId];

  @override
  void note(String callId, int epoch) => all[callId] = epoch;
}

void main() {
  late FakeServer server;
  late EventsClient events;
  late KeyManager keys;

  setUp(() async {
    server = FakeServer();
    events = server.client();
    keys = KeyManager(
      events: events,
      identity: () async => null,
      keysOf: (_) async => [],
      pins: NoPins(),
      memory: Remembered(),
      frames: NoFrames(),
      me: () => 'me',
    );
    await server.bringOnline(events);
  });

  tearDown(() async {
    await keys.close();
    await events.dispose();
  });

  Future<void> deliver(Map<String, Object?> message) async {
    server.socket.deliver(message);
    await settle(5);
  }

  test('a 1:1 call that was encrypted stays encrypted when a later ticket leaves the flag out', () async {
    final media = RecordingMedia();
    final cubit = CallCubit(repository: repositoryOn(FakeHttp((_) => const Reply(200))), events: events, media: media, keys: keys);
    Map<String, Object?> accepted({bool e2ee = false}) => {
          'type': 'call.accepted',
          'call_id': 'c1',
          if (e2ee) 'e2ee': true,
          if (e2ee) 'leader_id': 'asha',
          'media': {'sfu_url': 'http://sfu', 'token': 't', 'room': 'r1', 'publish_as': 'me', 'watch': ['asha']},
        };

    await deliver({'type': 'call.incoming', 'call_id': 'c1', 'from': {'id': 'asha', 'username': 'asha', 'display_name': 'Asha'}});
    await deliver(accepted(e2ee: true));
    await deliver(accepted());
    expect(media.encrypted, [true, true]);

    await deliver({'type': 'call.state', 'call_id': 'c1', 'state': 'ended', 'end_reason': 'completed'});
    expect(keys.covers('c1'), isTrue);
    await cubit.close();
  });

  test('a group call that was encrypted stays encrypted when a later ticket leaves the flag out', () async {
    final encrypted = <bool>[];
    final cubit = GroupCubit(
      events: events,
      sfu: SfuClient(FakeHttp((_) => const Reply(500)).client),
      createEngine: (e) {
        encrypted.add(e);
        final engine = MockEngine();
        when(engine.close).thenAnswer((_) async {});
        return engine;
      },
      me: () => 'me',
      keys: keys,
      retryAfter: const Duration(hours: 1),
    );
    Map<String, Object?> person(String id, int seat) =>
        {'user_id': id, 'name': id, 'seat': seat, 'status': 'joined', 'device_id': 'dev-$id'};
    Map<String, Object?> accepted(String room, {bool e2ee = false}) => {
          'type': 'call.accepted',
          'call_id': 'g1',
          'kind': 'group',
          if (e2ee) 'e2ee': true,
          'media': {'sfu_url': 'http://sfu', 'token': 't', 'room': room, 'publish_as': 'me'},
        };

    await deliver({
      'type': 'call.participants', 'call_id': 'g1', 'kind': 'group', 'version': 1, 'host_id': 'asha', 'e2ee': true,
      'participants': [person('asha', 0), person('me', 1)],
    });
    expect(keys.covers('g1'), isTrue);
    await deliver(accepted('r1'));
    await deliver(accepted('r2'));
    expect(encrypted, [true, true]);

    await cubit.leave();
    expect(keys.covers('g1'), isTrue);
    await cubit.close();
  });
}
