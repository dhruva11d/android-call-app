import '../../data_models/auth/session.dart';
import '../../data_models/call/device_key.dart';
import '../../data_models/connection/connection.dart';
import '../../http_client/dio_client.dart';
import 'remote_datasource.dart';

class RemoteDatasourceImpl implements RemoteDatasource {
  RemoteDatasourceImpl({required this.client});

  final DioClient client;

  @override
  Future<Session> register(String username, String displayName, String password) => _session(
      '/v1/register', {'username': username, 'display_name': displayName, 'password': password});

  @override
  Future<Session> login(String username, String password) =>
      _session('/v1/session', {'username': username, 'password': password});

  @override
  Future<Session> refresh(String refreshToken) => _session('/v1/session/refresh', {'refresh_token': refreshToken});

  @override
  Future<void> logout(String accessToken) => client.send('DELETE', '/v1/session', token: accessToken);

  @override
  Future<String> createInvite(String accessToken) async {
    final response = await client.send('POST', '/v1/invite', token: accessToken);
    return (response.data as Map<String, dynamic>)['code'] as String;
  }

  @override
  Future<RedeemResult> redeem(String accessToken, String code) async {
    final response = await client.send('POST', '/v1/invite/redeem', token: accessToken, body: {'code': code});
    final data = response.data as Map<String, dynamic>;
    return RedeemResult(
      person: Connection.fromJson(data['user'] as Map<String, dynamic>),
      alreadyConnected: data['already_connected'] as bool,
    );
  }

  @override
  Future<List<Connection>> connections(String accessToken) async {
    final response = await client.send('GET', '/v1/connections', token: accessToken);
    return [for (final c in response.data as List<dynamic>) Connection.fromJson(c as Map<String, dynamic>)];
  }

  @override
  Future<void> removeConnection(String accessToken, String userId) =>
      client.send('DELETE', '/v1/connections/$userId', token: accessToken);

  @override
  Future<Map<String, dynamic>> getCall(String accessToken, String callId) async =>
      (await client.send('GET', '/v1/calls/$callId', token: accessToken)).data as Map<String, dynamic>;

  @override
  Future<void> deleteAccount(String accessToken, String password) =>
      client.send('DELETE', '/v1/me', token: accessToken, body: {'password': password});

  @override
  Future<void> registerDevice(String accessToken, String pushToken, String appVersion) =>
      client.send('PUT', '/v1/devices/current', token: accessToken, body: {'push_token': pushToken, 'app_version': appVersion});

  @override
  Future<List<DeviceKey>> e2eeKeys(String accessToken, String userId) async {
    final response = await client.send('GET', '/v1/e2ee/keys', token: accessToken, query: {'user_id': userId});
    final keys = (response.data as Map<String, dynamic>)['keys'] as List<dynamic>? ?? const [];
    return [for (final k in keys) DeviceKey.fromJson(k as Map<String, dynamic>)];
  }

  @override
  Future<void> registerKeys(String accessToken, DeviceKey key) =>
      client.send('PUT', '/v1/e2ee/keys', token: accessToken, body: key.toJson());

  Future<Session> _session(String path, Map<String, String> body) async =>
      Session.fromJson((await client.send('POST', path, body: body)).data as Map<String, dynamic>);
}
