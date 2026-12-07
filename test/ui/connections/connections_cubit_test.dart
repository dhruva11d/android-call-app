import 'package:call_app/core/data_models/connection/connection.dart';
import 'package:call_app/ui/connections/cubit/connections_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_http.dart';

const bob = Connection(id: 'bob-id', displayName: 'Bob');
const bobJson = {'id': 'bob-id', 'display_name': 'Bob'};

void main() {
  late FakeHttp http;
  late ConnectionsCubit cubit;

  setUp(() async {
    http = FakeHttp((_) => Reply(200, sessionJson()));
    final repository = repositoryOn(http);
    await repository.login('ravi', 'x');
    cubit = ConnectionsCubit(repository);
  });

  test('redeeming a code adds the person; a bad code says so and keeps the list', () async {
    http.handler = (r) => r.uri.path.endsWith('/redeem')
        ? const Reply(200, {'user': bobJson, 'already_connected': false})
        : const Reply(200, [bobJson]);
    await cubit.redeem('code');
    expect(cubit.state.people, [bob]);
    expect(cubit.state.connected, const RedeemResult(person: bob, alreadyConnected: false));

    http.handler = (_) => const Reply(404, {'error': 'invalid_code'});
    await cubit.redeem('nope');
    expect(cubit.state.people, [bob]);
    expect(cubit.state.loading, isFalse);
    expect(cubit.state.errorCode, 'invalid_code');
    expect(cubit.state.connected, isNull);
  });

  test('an invite code stays while other things happen, and signing out forgets everything', () async {
    http.handler = (r) => r.method == 'POST' ? const Reply(201, {'code': 'ABC'}) : const Reply(200, [bobJson]);
    await cubit.createInvite();
    await cubit.load();
    expect(cubit.state.inviteCode, 'ABC');
    expect(cubit.state.people, [bob]);

    cubit.reset();
    expect(cubit.state, const ConnectionsState());
  });
}
