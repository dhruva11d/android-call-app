import '../data_models/auth/session.dart';
import '../data_models/call/device_key.dart';
import '../data_models/connection/connection.dart';

/// Everything the cubits need from the server. Signed-in calls handle their own tokens.
abstract class AppRepository {
  Session? get currentSession;

  Stream<Session?> get sessionChanges;

  Future<Session?> restoreSession();

  Future<Session> register(String username, String displayName, String password);

  Future<Session> login(String username, String password);

  Future<void> logout();

  /// For the events socket, which sends the token itself.
  Future<String> accessToken();

  Future<String> createInvite();

  Future<RedeemResult> redeem(String code);

  Future<List<Connection>> connections();

  Future<void> removeConnection(String userId);

  Future<Map<String, dynamic>> getCall(String callId);

  Future<void> deleteAccount(String password);

  /// Tells the server where to push for this phone. One phone per person: the newest replaces the old.
  Future<void> registerDevice(String pushToken, String appVersion);

  /// The public encryption keys of [userId]'s devices.
  Future<List<DeviceKey>> e2eeKeys(String userId);

  Future<void> registerKeys(DeviceKey key);
}
