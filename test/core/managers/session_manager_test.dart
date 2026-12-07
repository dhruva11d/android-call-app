import 'package:call_app/core/data_models/auth/session.dart';
import 'package:call_app/core/data_models/error/app_exceptions.dart';
import 'package:call_app/core/datasource/local/local_datasource.dart';
import 'package:call_app/core/datasource/remote/remote_datasource_implementation.dart';
import 'package:call_app/core/managers/session/session_manager.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_http.dart';

const long = Duration(minutes: 15);

void main() {
  late DateTime now;
  late MemoryLocalDatasource local;

  setUp(() {
    now = DateTime.utc(2026, 12, 7, 12);
    local = MemoryLocalDatasource();
  });

  SessionManager manager(FakeHttp http, [LocalDatasource? store]) =>
      SessionManager(RemoteDatasourceImpl(client: http.client), store ?? local, now: () => now);

  Reply session(String access, String refresh, Duration life) =>
      Reply(200, sessionJson(access: access, refresh: refresh, expires: now.add(life)));

  /// Signs in with a token that lasts [life]; every refresh after that gives a long one.
  FakeHttp rotating(Duration life) {
    var n = 0;
    return FakeHttp((_) {
      n++;
      return session('a$n', 'r$n', n == 1 ? life : long);
    });
  }

  /// Signs in, then answers everything else with [then].
  FakeHttp signedInThen(Duration life, Reply Function(RequestOptions) then) =>
      FakeHttp((r) => r.uri.path == '/v1/session' && r.method == 'POST' ? session('a1', 'r1', life) : then(r));

  test('signing in saves the session and tells listeners', () async {
    final m = manager(rotating(long));
    final seen = <Session?>[];
    m.changes.listen(seen.add);

    final s = await m.login('ravi', 'a long practice passphrase');
    await Future<void>.delayed(Duration.zero);

    expect(s.user.displayName, 'Ravi');
    expect(local.saved!.refreshToken, 'r1');
    expect(seen.single!.accessToken, 'a1');
  });

  test('a token far from expiry is used as it is, with no request', () async {
    final http = rotating(long);
    final m = manager(http);
    await m.login('ravi', 'x');
    http.requests.clear();

    expect(await m.accessToken(), 'a1');
    expect(http.calls, isEmpty);
  });

  test('a token about to expire is replaced, and the new refresh token is saved before it is returned', () async {
    final http = rotating(const Duration(seconds: 10)); // inside the 30 s margin
    final m = manager(http);
    await m.login('ravi', 'x');

    expect(await m.accessToken(), 'a2');
    expect(local.saved!.refreshToken, 'r2', reason: 'a refresh token works once: losing r2 would lose the login');
    expect(http.calls, ['POST /v1/session', 'POST /v1/session/refresh']);
  });

  test('five requests at the same moment cause one refresh, not five', () async {
    final http = rotating(const Duration(seconds: 5));
    final m = manager(http);
    await m.login('ravi', 'x');

    final tokens = await Future.wait([for (var i = 0; i < 5; i++) m.accessToken()]);

    expect(tokens.toSet(), {'a2'});
    expect(http.calls.where((c) => c.endsWith('/refresh')).length, 1,
        reason: 'the second refresh would reuse r1 and make the server revoke the whole login');
  });

  test('when the server says the login is dead the person is signed out and the saved login is erased', () async {
    final m = manager(signedInThen(const Duration(seconds: 5), (_) => const Reply(401, {'error': 'invalid_refresh'})));
    final seen = <Session?>[];
    m.changes.listen(seen.add);
    await m.login('ravi', 'x');

    await expectLater(m.accessToken(), throwsA(isA<SignedOutException>()));
    await Future<void>.delayed(Duration.zero);

    expect(local.saved, isNull);
    expect(m.current, isNull);
    expect(seen.last, isNull);
  });

  test('a network failure while refreshing keeps the login', () async {
    final m = manager(signedInThen(const Duration(seconds: 5), (_) => throw Exception('no route to host')));
    await m.login('ravi', 'x');

    await expectLater(m.accessToken(), throwsA(isA<NetworkException>()));

    expect(m.current, isNotNull);
    expect(local.saved!.refreshToken, 'r1');
  });

  test('at app start an expired access token is refreshed, and a dead login gives no session', () async {
    final old = Session.fromJson(sessionJson(access: 'old', refresh: 'r0', expires: now.subtract(const Duration(hours: 1))));
    local.saved = old;
    expect((await manager(FakeHttp((_) => session('a9', 'r9', long))).restore())!.accessToken, 'a9');

    final dead = MemoryLocalDatasource()..saved = old;
    expect(await manager(FakeHttp((_) => const Reply(401, {'error': 'invalid_refresh'})), dead).restore(), isNull);
    expect(dead.saved, isNull);
  });

  test('nothing saved means no session', () async {
    expect(await manager(FakeHttp((_) => const Reply(500))).restore(), isNull);
  });

  test('a call the server refuses is retried once with a fresh token, and a second refusal signs out', () async {
    for (final acceptsNewToken in [true, false]) {
      final http = signedInThen(long, (r) {
        if (r.uri.path == '/v1/session/refresh') return session('a2', 'r2', long);
        final ok = acceptsNewToken && r.headers['Authorization'] == 'Bearer a2';
        return ok ? const Reply(200, <Object>[]) : const Reply(401, {'error': 'unauthorized'});
      });
      final remote = RemoteDatasourceImpl(client: http.client);
      final m = SessionManager(remote, MemoryLocalDatasource(), now: () => now);
      await m.login('ravi', 'x');

      if (acceptsNewToken) {
        expect(await m.authed(remote.connections), isEmpty, reason: 'refused with a1, then accepted with a2');
      } else {
        await expectLater(m.authed(remote.connections), throwsA(isA<SignedOutException>()));
        expect(m.current, isNull);
      }
    }
  });

  test('other errors are not a reason to refresh', () async {
    final http = signedInThen(long, (_) => const Reply(429, {'error': 'rate_limited'}));
    final remote = RemoteDatasourceImpl(client: http.client);
    final m = SessionManager(remote, local, now: () => now);
    await m.login('ravi', 'x');
    http.requests.clear();

    await expectLater(
        m.authed(remote.connections), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'rate_limited')));
    expect(http.calls, ['GET /v1/connections']);
  });

  test('logging out ends the login here even when the server cannot be reached', () async {
    final m = manager(signedInThen(long, (_) => throw Exception('offline')));
    await m.login('ravi', 'x');

    await m.logout();

    expect(m.current, isNull);
    expect(local.saved, isNull);
  });
}
