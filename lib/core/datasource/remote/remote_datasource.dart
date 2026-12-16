import '../../data_models/auth/session.dart';
import '../../data_models/call/device_key.dart';
import '../../data_models/connection/connection.dart';

/// The control API (PROTOCOL.md section 2). Throws `ApiException` and `NetworkException`.
abstract class RemoteDatasource {
  Future<Session> register(String username, String displayName, String password);

  Future<Session> login(String username, String password);

  Future<Session> refresh(String refreshToken);

  Future<void> logout(String accessToken);

  Future<String> createInvite(String accessToken);

  Future<RedeemResult> redeem(String accessToken, String code);

  Future<List<Connection>> connections(String accessToken);

  Future<void> removeConnection(String accessToken, String userId);

  Future<Map<String, dynamic>> getCall(String accessToken, String callId);

  Future<void> deleteAccount(String accessToken, String password);

  Future<void> registerDevice(String accessToken, String pushToken, String appVersion);

  Future<List<DeviceKey>> e2eeKeys(String accessToken, String userId);

  Future<void> registerKeys(String accessToken, DeviceKey key);
}
