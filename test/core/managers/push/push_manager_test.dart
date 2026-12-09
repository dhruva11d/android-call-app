import 'package:call_app/core/managers/push/push_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/fake_http.dart';
import '../../../support/fake_push.dart';

void main() {
  late FakeHttp http;
  late FakePushGateway gateway;
  late PushManager manager;

  setUp(() async {
    http = FakeHttp((_) => const Reply(204));
    http.handler = (r) => r.uri.path == '/v1/session' ? Reply(200, sessionJson()) : const Reply(204);
    final repository = repositoryOn(http);
    await repository.login('ravi', 'a long practice passphrase');
    http.requests.clear();
    gateway = FakePushGateway();
    manager = PushManager(gateway: gateway, repository: repository, appVersion: '9.9.9');
  });

  tearDown(() => manager.stop());

  Iterable<dynamic> registrations() => [
        for (final r in http.requests)
          if (r.method == 'PUT' && r.uri.path == '/v1/devices/current') r,
      ];

  test('signing in sends this phone\'s address, signed in, and only then asks for the permission', () async {
    await manager.start();
    final sent = registrations().single;
    expect(sent.data, {'push_token': 'token-1', 'app_version': '9.9.9'});
    expect(sent.headers['Authorization'], 'Bearer a1');
    expect(gateway.events, ['permission']);
  });

  test('a new address from Firebase replaces the old one on the server', () async {
    await manager.start();
    gateway.changes.add('token-2');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(registrations().map((r) => r.data['push_token']), ['token-1', 'token-2']);
  });

  test('a refused or unreachable server does not break sign-in, and the next try registers', () async {
    http.handler = (_) => const Reply(500, {'error': 'internal'});
    await manager.start();
    expect(registrations(), hasLength(1));

    http.handler = (_) => const Reply(204);
    await manager.retry();
    expect(registrations(), hasLength(2));

    await manager.retry();
    expect(registrations(), hasLength(2), reason: 'once it is registered, the link coming back must not send it again');
  });

  test('no address yet means nothing is sent, and signing out stops listening', () async {
    gateway.currentToken = null;
    await manager.start();
    expect(registrations(), isEmpty);

    await manager.stop();
    gateway.changes.add('token-3');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(registrations(), isEmpty);
    await manager.retry();
    expect(registrations(), isEmpty, reason: 'a signed-out phone must not register');
  });
}
