import 'dart:async';

import '../../const/constants.dart';
import '../../data_models/error/app_exceptions.dart';
import '../../logger/logger.dart';
import '../../repository/repository.dart';
import 'push_gateway.dart';

/// Tells the server which push address belongs to the signed-in person's phone.
class PushManager {
  PushManager({required this.gateway, required this.repository, this.appVersion = Constants.appVersion});

  final PushGateway gateway;
  final AppRepository repository;
  final String appVersion;

  StreamSubscription<String>? _changes;
  bool _running = false;
  String? _registered;

  /// Call when a person is signed in.
  Future<void> start() async {
    if (_running) return;
    _running = true;
    _changes = gateway.tokenChanges.listen((token) => unawaited(_register(token)));
    final token = await gateway.token();
    if (token != null) await _register(token);
    // After registering, so that a person who is slow to answer the permission question is not left unreachable.
    await gateway.askPermission();
  }

  /// Call when the connection to the server comes back: a registration that failed is tried again.
  Future<void> retry() async {
    if (!_running) return;
    final token = await gateway.token();
    if (token != null && token != _registered) await _register(token);
  }

  /// Call on sign-out. The server forgets the phone itself when the session ends.
  Future<void> stop() async {
    _running = false;
    _registered = null;
    await _changes?.cancel();
    _changes = null;
  }

  Future<void> _register(String token) async {
    try {
      await repository.registerDevice(token, appVersion);
      _registered = token;
    } on ApiException catch (e) {
      Logger.log(tag: LogTag.app, message: 'push: the server refused this phone (${e.code})');
    } on NetworkException {
      Logger.log(tag: LogTag.app, message: 'push: could not reach the server to register this phone');
    } on SignedOutException {
      // The login ended while this ran; signing out stops the manager.
    }
  }
}
