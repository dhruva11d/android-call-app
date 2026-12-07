import '../../data_models/auth/session.dart';

/// Where the login is kept between app starts.
abstract class LocalDatasource {
  Future<Session?> loadSession();

  Future<void> saveSession(Session session);

  Future<void> clearSession();
}
