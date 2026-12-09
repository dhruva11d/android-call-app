// The whole app with the network, storage and camera replaced: screens, navigation and wiring.
import 'package:call_app/config/environment/build_types.dart';
import 'package:call_app/config/environment/environment.dart';
import 'package:call_app/core/const/constants.dart';
import 'package:call_app/core/datasource/local/local_datasource.dart';
import 'package:call_app/core/di/service_locator.dart';
import 'package:call_app/core/events/events_client.dart';
import 'package:call_app/core/http_client/dio_client.dart';
import 'package:call_app/core/managers/push/incoming_call_notifier.dart';
import 'package:call_app/core/managers/push/push_gateway.dart';
import 'package:call_app/runner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_http.dart';
import 'support/fake_push.dart';
import 'support/fake_server.dart';

const bob = {'id': 'bob-id', 'display_name': 'Bob'};

void main() {
  late FakeServer socketServer;
  late FakeHttp http;
  late FakePushGateway gateway;
  late FakeIncomingCallNotifier notifier;

  setUp(() async {
    await serviceLocator.reset();
    serviceLocator.allowReassignment = true;
    setUpServiceLocator(const Environment(buildType: BuildType.dev, serverUrl: 'http://x'));
    socketServer = FakeServer();
    http = FakeHttp((r) => switch (r.uri.path) {
          '/v1/connections' => const Reply(200, [bob]),
          '/v1/devices/current' => const Reply(204),
          _ => Reply(200, sessionJson()),
        });
    gateway = FakePushGateway();
    notifier = FakeIncomingCallNotifier();
    serviceLocator
      ..registerLazySingleton<DioClient>(() => http.client)
      ..registerLazySingleton<LocalDatasource>(MemoryLocalDatasource.new)
      ..registerLazySingleton<PushGateway>(() => gateway)
      ..registerLazySingleton<IncomingCallNotifier>(() => notifier)
      ..registerLazySingleton<EventsClient>(() => socketServer.client(
            pingEvery: const Duration(days: 1),
            silenceLimit: const Duration(days: 1),
          ));
  });

  /// Lets timers and streams run; pumpAndSettle would wait for ever on a progress spinner.
  Future<void> pumps(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('sign in, see people, receive a call, decline it, sign out', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CallApp());
    await pumps(tester);
    expect(find.text('Sign in'), findsWidgets);

    await tester.enterText(find.byType(TextFormField).at(0), 'ravi');
    await tester.enterText(find.byType(TextFormField).at(1), 'a long practice passphrase');
    await tester.tap(find.byType(FilledButton));
    await pumps(tester);
    expect(find.text('Bob'), findsOneWidget);
    expect(http.calls, contains('PUT /v1/devices/current'), reason: 'signing in registers the phone for push');

    socketServer.socket.deliver({'type': 'hello.ok', 'open_call': null});
    await pumps(tester);
    socketServer.socket.deliver({'type': 'call.incoming', 'call_id': 'c1', 'from': bob});
    await pumps(tester);
    expect(find.text('Incoming call'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(notifier.cancelled, greaterThan(0), reason: 'a call on screen removes its notification');

    await tester.tap(find.byIcon(Icons.call_end));
    await pumps(tester);
    final declined = socketServer.socket.last('call.decline');
    socketServer.socket.deliver(
        {'type': 'call.state', 'reply_to': declined['id'], 'call_id': 'c1', 'state': 'ended', 'end_reason': 'declined'});
    await pumps(tester);
    expect(find.text('Call declined.'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await pumps(tester);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Incoming call'), findsNothing);

    await tester.tap(find.byIcon(Icons.logout));
    await pumps(tester);
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('the other person cancels: the ended screen shows why, then returns to the contacts by itself', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CallApp());
    await pumps(tester);
    await tester.enterText(find.byType(TextFormField).at(0), 'ravi');
    await tester.enterText(find.byType(TextFormField).at(1), 'a long practice passphrase');
    await tester.tap(find.byType(FilledButton));
    await pumps(tester);
    socketServer.socket.deliver({'type': 'hello.ok', 'open_call': null});
    await pumps(tester);
    socketServer.socket.deliver({'type': 'call.incoming', 'call_id': 'c1', 'from': bob});
    await pumps(tester);
    expect(find.text('Incoming call'), findsOneWidget);

    socketServer.socket.deliver({'type': 'call.state', 'call_id': 'c1', 'state': 'ended', 'end_reason': 'cancelled'});
    await pumps(tester);
    expect(find.text('Call cancelled.'), findsOneWidget);

    await tester.pump(Constants.endedScreenTime);
    await pumps(tester);
    expect(find.text('Call cancelled.'), findsNothing);
    expect(find.text('Bob'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.logout));
    await pumps(tester);
  });
}
