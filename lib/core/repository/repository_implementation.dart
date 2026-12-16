import '../data_models/auth/session.dart';
import '../data_models/call/device_key.dart';
import '../data_models/connection/connection.dart';
import '../datasource/remote/remote_datasource.dart';
import '../managers/session/session_manager.dart';
import 'repository.dart';

class RepositoryImpl implements AppRepository {
  RepositoryImpl({required this.remoteDatasource, required this.sessionManager});

  final RemoteDatasource remoteDatasource;
  final SessionManager sessionManager;

  @override
  Session? get currentSession => sessionManager.current;

  @override
  Stream<Session?> get sessionChanges => sessionManager.changes;

  @override
  Future<Session?> restoreSession() => sessionManager.restore();

  @override
  Future<Session> register(String username, String displayName, String password) =>
      sessionManager.register(username, displayName, password);

  @override
  Future<Session> login(String username, String password) => sessionManager.login(username, password);

  @override
  Future<void> logout() => sessionManager.logout();

  @override
  Future<String> accessToken() => sessionManager.accessToken();

  @override
  Future<String> createInvite() => sessionManager.authed(remoteDatasource.createInvite);

  @override
  Future<RedeemResult> redeem(String code) => sessionManager.authed((t) => remoteDatasource.redeem(t, code));

  @override
  Future<List<Connection>> connections() => sessionManager.authed(remoteDatasource.connections);

  @override
  Future<void> removeConnection(String userId) =>
      sessionManager.authed((t) => remoteDatasource.removeConnection(t, userId));

  @override
  Future<Map<String, dynamic>> getCall(String callId) =>
      sessionManager.authed((t) => remoteDatasource.getCall(t, callId));

  @override
  Future<void> deleteAccount(String password) =>
      sessionManager.authed((t) => remoteDatasource.deleteAccount(t, password));

  @override
  Future<List<DeviceKey>> e2eeKeys(String userId) => sessionManager.authed((t) => remoteDatasource.e2eeKeys(t, userId));

  @override
  Future<void> registerKeys(DeviceKey key) => sessionManager.authed((t) => remoteDatasource.registerKeys(t, key));

  @override
  Future<void> registerDevice(String pushToken, String appVersion) =>
      sessionManager.authed((t) => remoteDatasource.registerDevice(t, pushToken, appVersion));
}
