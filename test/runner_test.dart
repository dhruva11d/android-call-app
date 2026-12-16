// The whole app with the network, storage and camera replaced: screens, navigation and wiring.
import 'package:call_app/config/environment/build_types.dart';
import 'package:call_app/config/environment/environment.dart';
import 'package:call_app/core/const/constants.dart';
import 'package:call_app/core/datasource/local/local_datasource.dart';
import 'package:call_app/core/di/service_locator.dart';
import 'package:call_app/core/events/events_client.dart';
import 'package:call_app/core/http_client/dio_client.dart';
import 'package:call_app/core/managers/device/device_platform.dart';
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
  late FakeDevicePlatform device;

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
    device = FakeDevicePlatform();
    serviceLocator
      ..registerLazySingleton<DioClient>(() => http.client)
      ..registerLazySingleton<LocalDatasource>(MemoryLocalDatasource.new)
      ..registerLazySingleton<DevicePlatform>(() => device)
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
    expect(notifier.cancelled, contains('c1'), reason: 'a call on screen removes its notification');
    expect(device.ringing, isTrue, reason: 'on screen, the app itself rings');
    expect(device.overLockScreen, isTrue);

    await tester.tap(find.byIcon(Icons.call_end));
    await pumps(tester);
    final declined = socketServer.socket.last('call.decline');
    socketServer.socket.deliver(
        {'type': 'call.state', 'reply_to': declined['id'], 'call_id': 'c1', 'state': 'ended', 'end_reason': 'declined'});
    await pumps(tester);
    expect(find.text('Call declined.'), findsOneWidget);
    expect(device.ringing, isFalse);

    await tester.tap(find.text('Close'));
    await pumps(tester);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Incoming call'), findsNothing);
    expect(device.overLockScreen, isFalse, reason: 'without a call the contacts stay behind the lock screen');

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

  testWidgets('off screen the notification rings, on screen the app does', (tester) async {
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

    void lifecycle(List<AppLifecycleState> steps) => steps.forEach(tester.binding.handleAppLifecycleStateChanged);
    lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    socketServer.socket.deliver({'type': 'call.incoming', 'call_id': 'c1', 'from': bob});
    await pumps(tester);
    expect(device.ringing, isFalse);
    expect(notifier.cancelled, isEmpty, reason: 'removing the notification would leave a backgrounded phone silent');

    lifecycle([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await pumps(tester);
    expect(device.ringing, isTrue);
    expect(notifier.cancelled, contains('c1'));

    socketServer.socket.deliver({'type': 'call.state', 'call_id': 'c1', 'state': 'ended', 'end_reason': 'cancelled'});
    await pumps(tester);
    expect(device.ringing, isFalse);

    await tester.pump(Constants.endedScreenTime);
    await pumps(tester);
    await tester.tap(find.byIcon(Icons.logout));
    await pumps(tester);
  });

  testWidgets('the call service runs from answering to the end, and starts only on screen', (tester) async {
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
    expect(device.serviceFor, isNull, reason: 'a ringing call must not touch the camera or microphone');

    void lifecycle(List<AppLifecycleState> steps) => steps.forEach(tester.binding.handleAppLifecycleStateChanged);
    lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    socketServer.socket.deliver({'type': 'call.state', 'call_id': 'c1', 'state': 'connecting'});
    await pumps(tester);
    expect(device.serviceFor, isNull, reason: 'Android refuses to start it from the background');

    lifecycle([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await pumps(tester);
    expect(device.serviceFor, 'Bob');

    lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    await pumps(tester);
    expect(device.serviceFor, 'Bob', reason: 'leaving the app must not stop it: that is what it is for');

    lifecycle([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    socketServer.socket.deliver({'type': 'call.state', 'call_id': 'c1', 'state': 'ended', 'end_reason': 'completed'});
    await pumps(tester);
    expect(device.serviceFor, isNull);

    await tester.pump(Constants.endedScreenTime);
    await pumps(tester);
    await tester.tap(find.byIcon(Icons.logout));
    await pumps(tester);
  });

  testWidgets('a 1:1 call that someone is added to becomes a group call on a phone-sized screen', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CallApp());
    await pumps(tester);
    await tester.enterText(find.byType(TextFormField).at(0), 'ravi');
    await tester.enterText(find.byType(TextFormField).at(1), 'a long practice passphrase');
    await tester.tap(find.byType(FilledButton));
    await pumps(tester);
    socketServer.socket.deliver({'type': 'hello.ok', 'open_call': null, 'server_caps': ['group']});
    await pumps(tester);
    expect(find.text('New group call'), findsOneWidget);

    socketServer.socket.deliver({'type': 'call.incoming', 'call_id': 'c1', 'from': bob});
    await pumps(tester);
    socketServer.socket.deliver({'type': 'call.state', 'call_id': 'c1', 'state': 'active'});
    await pumps(tester);
    expect(find.text('Add person'), findsOneWidget);

    Map<String, Object?> person(String id, int? seat, [String status = 'joined']) =>
        {'user_id': id, 'name': 'Person $id', 'seat': seat, 'status': status, 'joined_at': '2026-01-01T10:00:00Z'};
    socketServer.socket.deliver({
      'type': 'call.participants',
      'call_id': 'c1',
      'kind': 'group',
      'version': 3,
      'host_id': 'bob-id',
      'participants': [
        person('u1', 0),
        for (var seat = 1; seat <= 8; seat++) person('p$seat', seat),
        person('p9', null, 'invited'),
      ],
    });
    await pumps(tester);
    expect(find.text('Group call · 9 people'), findsOneWidget);
    expect(find.text('+5'), findsOneWidget);
    expect(find.text('Ringing: Person p9'), findsOneWidget);
    expect(device.serviceFor, 'Group call');
    expect(device.overLockScreen, isTrue);

    await tester.tap(find.text('All people'));
    await pumps(tester);
    expect(find.text('Person p1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end));
    await pumps(tester);
    expect(socketServer.socket.last('call.leave')['call_id'], 'c1');
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Group call · 9 people'), findsNothing);
    expect(device.serviceFor, isNull);
    expect(device.overLockScreen, isFalse);

    await tester.tap(find.byIcon(Icons.logout));
    await pumps(tester);
  });

  testWidgets('a phone that refuses full-screen calls says so and offers the setting', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    device.fullScreenAllowed = false;

    await tester.pumpWidget(const CallApp());
    await pumps(tester);
    await tester.enterText(find.byType(TextFormField).at(0), 'ravi');
    await tester.enterText(find.byType(TextFormField).at(1), 'a long practice passphrase');
    await tester.tap(find.byType(FilledButton));
    await pumps(tester);
    await tester.tap(find.text('Allow'));
    expect(device.settingsOpened, 1);

    await tester.tap(find.byIcon(Icons.logout));
    await pumps(tester);
  });
}
