import 'package:call_app/core/data_models/auth/session.dart';
import 'package:call_app/core/data_models/auth/user.dart';
import 'package:call_app/core/data_models/error/app_exceptions.dart';
import 'package:call_app/ui/auth/cubit/auth_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_http.dart';

const ravi = User(id: 'u1', username: 'ravi', displayName: 'Ravi');

void main() {
  late FakeHttp http;
  late MemoryLocalDatasource local;

  setUp(() {
    http = FakeHttp((_) => Reply(200, sessionJson()));
    local = MemoryLocalDatasource();
  });

  AuthCubit cubitUnderTest() => AuthCubit(repositoryOn(http, local: local));

  Future<List<AuthState>> record(AuthCubit cubit, Future<void> Function() action) async {
    final states = <AuthState>[];
    final sub = cubit.stream.listen(states.add);
    await action();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    return states;
  }

  test('with no saved login the app asks to sign in; with one it goes straight in', () async {
    final empty = cubitUnderTest();
    expect(await record(empty, empty.start), [const AuthSignedOut()]);

    local.saved = Session.fromJson(sessionJson());
    final saved = cubitUnderTest();
    expect(await record(saved, saved.start), [const AuthSignedIn(ravi)]);
  });

  test('sign-in goes busy then in; a wrong password or no network says so', () async {
    final cubit = cubitUnderTest();
    Future<List<AuthState>> signIn() => record(cubit, () => cubit.login(username: 'ravi', password: 'x'));

    http.handler = (_) => const Reply(401, {'error': 'bad_credentials'});
    expect(await signIn(), [const AuthBusy(), const AuthSignedOut(errorCode: 'bad_credentials')]);

    http.handler = (_) => throw Exception('no route');
    expect(await signIn(), [const AuthBusy(), const AuthSignedOut(errorCode: 'offline')]);

    http.handler = (_) => Reply(200, sessionJson());
    expect(await signIn(), [const AuthBusy(), const AuthSignedIn(ravi)]);
  });

  test('a login the server ends while the app is open is explained; logging out is not', () async {
    final repository = repositoryOn(http, local: local);
    final cubit = AuthCubit(repository);
    await cubit.login(username: 'ravi', password: 'x');
    expect(await record(cubit, cubit.logout), [const AuthSignedOut()]);

    await cubit.login(username: 'ravi', password: 'x');
    http.handler = (_) => const Reply(401, {'error': 'unauthorized'});
    final states = await record(cubit, () async {
      await expectLater(repository.connections(), throwsA(isA<SignedOutException>()));
    });
    expect(states, [const AuthSignedOut(errorCode: 'signed_out')]);
  });
}
