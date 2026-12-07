import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../data_models/auth/session.dart';
import '../../logger/logger.dart';
import 'local_datasource.dart';

/// Encrypted with a key held by the Android Keystore, not plain SharedPreferences: the refresh token is
/// as good as the password for 60 days.
class LocalDatasourceImpl implements LocalDatasource {
  LocalDatasourceImpl({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'session';

  final FlutterSecureStorage _storage;

  @override
  Future<Session?> loadSession() async {
    try {
      final raw = await _storage.read(key: _key);
      return raw == null ? null : Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on PlatformException catch (e) {
      Logger.log(tag: LogTag.app, message: 'saved login cannot be read: ${e.code}');
    } on FormatException {
      Logger.log(tag: LogTag.app, message: 'saved login is not valid');
    }
    await clearSession();
    return null;
  }

  @override
  Future<void> saveSession(Session session) => _storage.write(key: _key, value: jsonEncode(session.toJson()));

  @override
  Future<void> clearSession() => _storage.delete(key: _key);
}
