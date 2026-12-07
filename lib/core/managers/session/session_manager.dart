import 'dart:async';

import '../../data_models/auth/session.dart';
import '../../data_models/error/app_exceptions.dart';
import '../../datasource/local/local_datasource.dart';
import '../../datasource/remote/remote_datasource.dart';

/// Owns the login. The refresh token works once: the new one is saved before anything else happens, and
/// two callers who need a token at the same moment share one refresh.
class SessionManager {
  SessionManager(this._remote, this._local, {DateTime Function()? now, this.margin = const Duration(seconds: 30)})
      : _now = now ?? DateTime.now;

  final RemoteDatasource _remote;
  final LocalDatasource _local;
  final DateTime Function() _now;

  /// A token this close to expiring is replaced before it is used.
  final Duration margin;

  final _changes = StreamController<Session?>.broadcast();
  Session? _current;
  Future<Session>? _refreshing;

  Session? get current => _current;

  Stream<Session?> get changes => _changes.stream;

  /// The saved login at app start, or null if there is none or the server has ended it.
  Future<Session?> restore() async {
    _current = await _local.loadSession();
    if (_current != null && _expiring(_current!)) {
      try {
        await _refresh();
      } on SignedOutException {
        return null;
      } on NetworkException {
        // Keep the login: no signal is not a reason to ask for the password again.
      } on ApiException {
        // The same: the server is having a bad moment.
      }
    }
    return _current;
  }

  Future<Session> register(String username, String displayName, String password) =>
      _adopt(_remote.register(username, displayName, password));

  Future<Session> login(String username, String password) => _adopt(_remote.login(username, password));

  Future<void> logout() async {
    final session = _current;
    if (session != null) {
      try {
        await _remote.logout(await accessToken());
      } on NetworkException {
        // Offline: this phone forgets the login, and the server's copy expires on its own.
      } on ApiException {
        // Already ended on the server.
      } on SignedOutException {
        // Already ended, and already cleared.
      }
    }
    await _end();
  }

  /// A valid access token, refreshed if needed.
  Future<String> accessToken() async {
    final session = _current;
    if (session == null) throw const SignedOutException();
    if (!_expiring(session)) return session.accessToken;
    return (await _refresh()).accessToken;
  }

  /// Runs [call] with a token. A refused token is refreshed and the call tried once more.
  Future<T> authed<T>(Future<T> Function(String accessToken) call) async {
    try {
      return await call(await accessToken());
    } on ApiException catch (e) {
      if (!e.isUnauthorized) rethrow;
    }
    final fresh = await _refresh();
    try {
      return await call(fresh.accessToken);
    } on ApiException catch (e) {
      if (!e.isUnauthorized) rethrow;
      await _end();
      throw const SignedOutException();
    }
  }

  bool _expiring(Session s) => !s.accessExpiresAt.isAfter(_now().add(margin));

  Future<Session> _refresh() => _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<Session> _doRefresh() async {
    final old = _current;
    if (old == null) throw const SignedOutException();
    try {
      return await _adopt(_remote.refresh(old.refreshToken));
    } on ApiException catch (e) {
      // Any 401 here (the server says `invalid_refresh`) means this refresh token is finished.
      if (e.status != 401) rethrow;
      await _end();
      throw const SignedOutException();
    }
  }

  Future<Session> _adopt(Future<Session> request) async {
    final session = await request;
    await _local.saveSession(session);
    _current = session;
    _changes.add(session);
    return session;
  }

  Future<void> _end() async {
    await _local.clearSession();
    if (_current == null) return;
    _current = null;
    _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}
