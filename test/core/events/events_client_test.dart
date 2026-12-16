import 'dart:async';

import 'package:call_app/core/data_models/error/app_exceptions.dart';
import 'package:call_app/core/events/events_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_server.dart';

void main() {
  late FakeServer server;
  late EventsClient client;

  setUp(() => server = FakeServer());
  tearDown(() => client.dispose());

  test('says hello first with the access token, and is online only after hello.ok', () async {
    client = server.client()..start();
    await settle();
    expect(server.socket.sent.single, {
      'v': 1,
      'type': 'hello',
      'access_token': 'access-1',
      'caps': ['group'],
    });
    expect(client.currentStatus, LinkStatus.connecting);
    server.socket.deliver({'type': 'hello.ok', 'open_call': null});
    await settle();
    expect(client.currentStatus, LinkStatus.online);
  });

  test('a request is answered by the message with its id, or by an error', () async {
    client = server.client();
    await server.bringOnline(client);

    final ok = client.request('call.end', {'call_id': 'c1'}, id: 'r1');
    server.socket.deliver({'type': 'call.state', 'reply_to': 'r1', 'call_id': 'c1', 'state': 'ended'});
    expect((await ok)['state'], 'ended');

    final refused = client.request('call.end', {'call_id': 'c2'}, id: 'r2');
    server.socket.deliver({'type': 'error', 'reply_to': 'r2', 'code': 'not_found'});
    await expectLater(refused, throwsA(isA<EventError>().having((e) => e.code, 'code', 'not_found')));
  });

  test('when a socket drops, a waiting request fails and the status is already not online', () async {
    client = server.client();
    await server.bringOnline(client);

    final seen = client
        .request('call.end', {'call_id': 'c1'})
        .then<LinkStatus?>((_) => null, onError: (Object _) => client.currentStatus);
    server.socket.drop();
    expect(await seen, isNot(anyOf(isNull, LinkStatus.online)));
  });

  test('reconnects after a drop and says hello again', () async {
    client = server.client();
    await server.bringOnline(client);
    server.socket.drop();
    await settle(30);
    expect(server.sockets, hasLength(2));
    expect(server.socket.sent.single['type'], 'hello');
  });

  test('keeps trying while the server is down', () async {
    server.down = true;
    client = server.client()..start();
    await settle(30);
    expect(server.sockets, isEmpty);
    server.down = false;
    await settle(30);
    expect(server.sockets, hasLength(1));
  });

  test('replaced by another phone: stops and does not fight for the line', () async {
    client = server.client();
    await server.bringOnline(client);
    server.socket.drop(4001);
    await settle(30);
    expect(client.currentStatus, LinkStatus.replaced);
    expect(server.sockets, hasLength(1));
  });

  test('refused login that is really dead: signed out', () async {
    client = server.client(stillSignedIn: () async => false);
    await server.bringOnline(client);
    server.socket.drop(4401);
    await settle(30);
    expect(client.currentStatus, LinkStatus.signedOut);
    expect(server.sockets, hasLength(1));
  });

  test('refused login that could be renewed, or cannot be checked: tries again', () async {
    for (final check in <Future<bool> Function()>[() async => true, () async => throw const NetworkException()]) {
      server = FakeServer();
      client = server.client(stillSignedIn: check);
      await server.bringOnline(client);
      server.socket.drop(4401);
      await settle(30);
      expect(server.sockets, hasLength(2));
      await client.dispose();
    }
  });

  test('stopping while the login is being checked opens no new socket', () async {
    final answer = Completer<bool>();
    client = server.client(stillSignedIn: () => answer.future);
    await server.bringOnline(client);
    server.socket.drop(4401);
    await settle();
    await client.stop();
    client.start();
    await settle();
    answer.complete(true);
    await settle(30);
    expect(server.sockets, hasLength(2), reason: 'the first one and the one from start()');
  });

  test('pings, and gives up on a socket that has gone silent', () async {
    client = server.client(pingEvery: const Duration(milliseconds: 10), silenceLimit: const Duration(milliseconds: 60));
    await server.bringOnline(client);
    final first = server.socket;
    await settle(150);
    expect(first.ofType('ping'), isNotEmpty);
    expect(first.closed, isTrue);
    expect(server.sockets.length, greaterThan(1));
  });
}
