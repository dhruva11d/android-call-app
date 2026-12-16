import 'dart:async';

import 'package:call_app/core/data_models/call/media_ticket.dart';
import 'package:call_app/core/managers/media/media_engine.dart';
import 'package:call_app/core/managers/media/sfu_client.dart';
import 'package:call_app/ui/call/cubit/media_cubit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_http.dart';
import '../../support/fake_server.dart' show settle;

const ticket = MediaTicket(sfuUrl: 'http://sfu', token: 'secret', room: 'room1', publishAs: 'me', watch: ['bob']);

class FakeEngine implements MediaEngine {
  final log = <String>[];
  void Function()? failed;
  bool denied = false;
  bool muted = false;
  bool closed = false;

  @override
  set onFailed(void Function()? handler) => failed = handler;

  @override
  set onRemoteMedia(void Function()? handler) {}

  @override
  Future<void> openLocalMedia({required bool muted, required bool cameraOff}) async {
    if (denied) throw const MediaPermissionException();
    this.muted = muted;
  }

  @override
  Future<String> createPublishOffer() async => 'publish-offer';

  @override
  Future<void> setPublishAnswer(String sdp) async => log.add('publish:$sdp');

  @override
  Future<String> createSubscribeOffer() async => 'subscribe-offer';

  @override
  Future<void> setSubscribeAnswer(String sdp) async => log.add('subscribe:$sdp');

  @override
  void setMuted(bool muted) => this.muted = muted;

  @override
  void setCameraEnabled(bool enabled) {}

  @override
  Future<void> switchCamera() async {}

  @override
  Future<List<String>> stats() async => const [];

  @override
  Widget localView() => const SizedBox();

  @override
  Widget remoteView() => const SizedBox();

  @override
  Future<void> close() async => closed = true;
}

void main() {
  late FakeHttp http;
  late List<FakeEngine> engines;
  late MediaCubit cubit;
  late List<String> peers;
  late int ticketsAsked;
  var denyNext = false;

  setUp(() {
    peers = ['me', 'bob'];
    engines = [];
    ticketsAsked = 0;
    denyNext = false;
    http = FakeHttp((r) => switch (r.uri.path) {
          '/simulcast' => const Reply(200, {'type': 'answer', 'sdp': 'pub-answer'}),
          '/simulcast-room' => Reply(200, {'room': 'room1', 'publishers': peers}),
          '/simulcast-sub' => const Reply(200, {'type': 'answer', 'sdp': 'sub-answer'}, {'x-sub-id': 'sub-9'}),
          _ => const Reply(204),
        });
    cubit = MediaCubit(
      sfu: SfuClient(http.client),
      createEngine: (_) {
        final engine = FakeEngine()..denied = denyNext;
        engines.add(engine);
        return engine;
      },
      peerPoll: const Duration(milliseconds: 5),
      retryAfter: const Duration(milliseconds: 5),
    )..onNeedTicket = () => ticketsAsked++;
  });

  tearDown(() => cubit.close());

  test('publishes, then subscribes to the other person, with the token only in the header', () async {
    await cubit.join(ticket);

    expect(engines.single.log, ['publish:pub-answer', 'subscribe:sub-answer']);
    expect(http.calls, [
      'POST /simulcast',
      'GET /simulcast-room',
      'POST /simulcast-sub',
      'POST /simulcast-select',
    ]);
    for (final r in http.requests) {
      expect(r.headers['Authorization'], 'Bearer secret');
      expect('${r.uri}', isNot(contains('secret')));
    }
    expect(http.requests.last.uri.queryParameters['id'], 'sub-9');
    expect(cubit.state.status, MediaStatus.joined);
  });

  test('does not subscribe until the other person is sending', () async {
    peers = ['me'];
    unawaited(cubit.join(ticket));
    await settle(30);
    expect(http.calls, isNot(contains('POST /simulcast-sub')));
    peers = ['me', 'bob'];
    await settle(30);
    expect(http.calls, contains('POST /simulcast-sub'));
  });

  test('another ticket for the same room leaves healthy media alone', () async {
    await cubit.join(ticket);
    await cubit.join(ticket);
    expect(engines, hasLength(1));
  });

  test('a failed connection asks for a ticket, and the next ticket builds the media again', () async {
    await cubit.join(ticket);
    engines.single.failed!();
    expect(cubit.state.status, MediaStatus.retrying);
    await settle(30);
    expect(ticketsAsked, 1);

    await cubit.join(ticket);
    expect(engines, hasLength(2));
    expect(engines.first.closed, isTrue);
    expect(cubit.state.status, MediaStatus.joined);
  });

  test('a refused camera is reported and not retried', () async {
    denyNext = true;
    await cubit.join(ticket);
    await settle(30);
    expect(cubit.state.status, MediaStatus.denied);
    expect(ticketsAsked, 0);
  });

  test('leaving closes everything and stops a join that is still waiting', () async {
    peers = ['me'];
    unawaited(cubit.join(ticket));
    await settle(30);
    await cubit.leave();
    peers = ['me', 'bob'];
    await settle(30);
    expect(engines.single.closed, isTrue);
    expect(http.calls, isNot(contains('POST /simulcast-sub')));
    expect(cubit.state, const MediaState());
  });

  test('mute chosen before the media starts is applied when it does', () async {
    cubit.toggleMute();
    await cubit.join(ticket);
    expect(engines.single.muted, isTrue);
  });
}
