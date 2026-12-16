// Runs the app's own classes against a real server:
//   flutter test test/live --dart-define=CALL_TEST_SERVER=http://127.0.0.1:8099
// It registers two throwaway accounts and deletes them at the end.
import 'package:call_app/core/data_models/call/call_data.dart';
import 'package:call_app/core/data_models/call/media_ticket.dart';
import 'package:call_app/core/datasource/remote/remote_datasource_implementation.dart';
import 'package:call_app/core/events/events_client.dart';
import 'package:call_app/core/http_client/dio_client.dart';
import 'package:call_app/core/managers/media/media_session.dart';
import 'package:call_app/core/managers/session/session_manager.dart';
import 'package:call_app/core/repository/repository.dart';
import 'package:call_app/core/repository/repository_implementation.dart';
import 'package:call_app/ui/call/cubit/call_cubit.dart';
import 'package:call_app/ui/connections/cubit/connections_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_http.dart';

const server = String.fromEnvironment('CALL_TEST_SERVER');
const password = 'a long practice passphrase';

class RecordingMedia implements MediaSession {
  final tickets = <MediaTicket>[];

  @override
  Future<void> join(MediaTicket ticket, {bool encrypted = false}) async => tickets.add(ticket);

  @override
  Future<void> leave() async {}
}

class Phone {
  Phone() {
    final remote = RemoteDatasourceImpl(client: DioClient(baseUrl: server));
    repository = RepositoryImpl(
      remoteDatasource: remote,
      sessionManager: SessionManager(remote, MemoryLocalDatasource()),
    );
    events = EventsClient(
      url: Uri.parse('${server.replaceFirst('http', 'ws')}/v1/events'),
      accessToken: repository.accessToken,
      stillSignedIn: () async => true,
    );
    call = CallCubit(repository: repository, events: events, media: media);
  }

  late final AppRepository repository;
  final media = RecordingMedia();
  late final EventsClient events;
  late final CallCubit call;

  Future<void> online() async {
    final up = events.status.firstWhere((s) => s == LinkStatus.online);
    events.start();
    await up.timeout(const Duration(seconds: 5));
  }

  Future<T> shows<T extends CallState>([bool Function(T)? match]) async {
    bool ok(CallState s) => s is T && (match == null || match(s));
    if (ok(call.state)) return call.state as T;
    return await call.stream.firstWhere(ok).timeout(const Duration(seconds: 5)) as T;
  }

  Future<void> remove() async {
    await events.dispose();
    await call.close();
    await repository.deleteAccount(password);
  }
}

void main() {
  test('two phones: invite, call, accept, mute, hang up, and a decline learned after reconnecting', () async {
    final a = Phone();
    final b = Phone();
    final stamp = DateTime.now().millisecondsSinceEpoch % 1000000000;
    await a.repository.register('live_a_$stamp', 'Asha', password);
    await b.repository.register('live_b_$stamp', 'Bala', password);
    addTearDown(() async {
      await a.remove();
      await b.remove();
    });

    final aPeople = ConnectionsCubit(a.repository);
    final bPeople = ConnectionsCubit(b.repository);
    await aPeople.createInvite();
    await bPeople.redeem(aPeople.state.inviteCode!);
    await aPeople.load();
    final bala = aPeople.state.people.single;
    expect(bala.displayName, 'Bala');
    expect(bPeople.state.people.single.displayName, 'Asha');

    await a.online();
    await b.online();

    await a.call.call(bala);
    final incoming = await b.shows<CallOngoing>();
    expect(incoming.call.incoming, isTrue);
    expect(incoming.call.peer.displayName, 'Asha');
    await a.shows<CallOngoing>((s) => s.call.peerRinging);

    await b.call.accept();
    await a.shows<CallOngoing>((s) => s.call.phase == CallPhase.connecting);
    await b.shows<CallOngoing>((s) => s.call.phase == CallPhase.connecting);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(a.media.tickets.single.room, b.media.tickets.single.room);
    expect(a.media.tickets.single.watch, [b.media.tickets.single.publishAs]);

    a.call.sendPeerState(muted: true, cameraOff: false);
    await b.shows<CallOngoing>((s) => s.call.peerMuted);

    await b.call.hangUp();
    final overA = await a.shows<CallOver>();
    final overB = await b.shows<CallOver>();
    expect(overA.reason, isNotNull);
    expect(overA.reason, overB.reason);

    a.call.dismiss();
    b.call.dismiss();
    await a.call.call(bala);
    await b.shows<CallOngoing>();
    await a.events.stop();
    await b.call.decline();
    await b.shows<CallOver>();
    await a.online();
    expect((await a.shows<CallOver>()).reason, 'declined');
  }, skip: server.isEmpty ? 'needs --dart-define=CALL_TEST_SERVER=...' : false, timeout: const Timeout(Duration(minutes: 1)));
}
