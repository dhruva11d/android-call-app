import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:webcrypto/webcrypto.dart';

import '../../data_models/call/device_key.dart';
import '../../logger/logger.dart';
import '../../repository/repository.dart';
import 'envelope.dart';

/// The first fingerprints seen for each person, to notice when one changes.
abstract class Pins {
  Future<List<String>> known(String userId);

  Future<void> add(String userId, String fingerprint);
}

/// Which calls this phone has seen encrypted, and the highest key number it has seen in each (-1: none yet). No key is
/// kept. It outlives a restart of the app, so that the server cannot use one to replay an old key or to call the call
/// plain.
abstract class CallMemory {
  int? epoch(String callId);

  void note(String callId, int epoch);
}

/// Text kept encrypted on the phone. The app uses the Android Keystore; tests use a map.
abstract class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);
}

class KeystoreSecretStore implements SecretStore {
  const KeystoreSecretStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
}

/// This phone's encryption keys for the person who is signed in, made at first use, and their pins.
class KeyStore implements Pins, CallMemory {
  KeyStore({required this.repository, this.store = const KeystoreSecretStore()});

  final AppRepository repository;
  final SecretStore store;

  String? _userId;
  Future<Identity?>? _identity;

  /// Read with the identity, which is loaded before the app says hello, so it is there before any call message.
  final _calls = <String, int>{};
  String? _callsFor;
  Future<void> _saving = Future.value();

  @override
  int? epoch(String callId) => _callsFor == _me ? _calls[callId] : null;

  @override
  void note(String callId, int epoch) {
    final me = _me;
    if (me != _callsFor) {
      _calls.clear();
      _callsFor = me;
    }
    _calls
      ..remove(callId)
      ..[callId] = epoch;
    while (_calls.length > 50) {
      _calls.remove(_calls.keys.first);
    }
    final text = jsonEncode(_calls);
    _saving = _saving.then((_) => store.write('e2ee.calls.$me', text)).catchError((Object e) {
      Logger.log(tag: LogTag.app, message: 'encrypted calls not saved: ${e.runtimeType}');
    });
  }

  Future<void> _loadCalls(String userId) async {
    if (_callsFor == userId) return;
    final saved = await store.read('e2ee.calls.$userId');
    _calls.clear();
    _callsFor = userId;
    if (saved == null) return;
    try {
      _calls.addAll((jsonDecode(saved) as Map<String, dynamic>).cast<String, int>());
    } catch (e) {
      Logger.log(tag: LogTag.app, message: 'saved encrypted calls cannot be read: ${e.runtimeType}');
    }
  }

  String? get _me => repository.currentSession?.user.id;

  /// Null if the keys cannot be made or registered now. It is tried again at the next call of this.
  Future<Identity?> identity() {
    final userId = _me;
    if (userId == null) return Future.value();
    if (_userId == userId && _identity != null) return _identity!;
    _userId = userId;
    late final Future<Identity?> loading;
    loading = _load(userId).then<Identity?>((i) => i, onError: (Object e) {
      Logger.log(tag: LogTag.app, message: 'encryption keys not ready: ${e.runtimeType}');
      if (identical(_identity, loading)) _identity = null;
      return null;
    });
    return _identity = loading;
  }

  Future<Identity> _load(String userId) async {
    await _loadCalls(userId);
    final slot = 'e2ee.identity.$userId';
    var identity = await _decode(await store.read(slot));
    if (identity == null) {
      identity = await newIdentity(_uuid());
      await store.write(
        slot,
        jsonEncode({
          'device_id': identity.deviceId,
          'ecdh_private': base64Encode(await identity.ecdh.exportPkcs8Key()),
          'ecdh_public': base64Encode(identity.ecdhPublic),
          'sign_private': base64Encode(await identity.sign.exportPkcs8Key()),
          'sign_public': base64Encode(identity.signPublic),
        }),
      );
    }
    final mine = DeviceKey(
      deviceId: identity.deviceId,
      ecdhPublic: base64Encode(identity.ecdhPublic),
      signPublic: base64Encode(identity.signPublic),
    );
    if (!(await repository.e2eeKeys(userId)).contains(mine)) await repository.registerKeys(mine);
    return identity;
  }

  Future<Identity?> _decode(String? saved) async {
    if (saved == null) return null;
    try {
      final j = jsonDecode(saved) as Map<String, dynamic>;
      return Identity(
        deviceId: j['device_id'] as String,
        ecdh: await EcdhPrivateKey.importPkcs8Key(base64Decode(j['ecdh_private'] as String), EllipticCurve.p256),
        sign: await EcdsaPrivateKey.importPkcs8Key(base64Decode(j['sign_private'] as String), EllipticCurve.p256),
        ecdhPublic: base64Decode(j['ecdh_public'] as String),
        signPublic: base64Decode(j['sign_public'] as String),
      );
    } catch (e) {
      Logger.log(tag: LogTag.app, message: 'saved encryption keys cannot be read: ${e.runtimeType}');
      return null;
    }
  }

  static String _uuid() {
    final b = randomBytes(16);
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  Future<Map<String, dynamic>> _pins() async {
    final saved = await store.read('e2ee.pins.$_me');
    if (saved == null) return {};
    try {
      return jsonDecode(saved) as Map<String, dynamic>;
    } on FormatException {
      return {};
    }
  }

  @override
  Future<List<String>> known(String userId) async =>
      [for (final p in (await _pins())[userId] as List<dynamic>? ?? const []) p as String];

  @override
  Future<void> add(String userId, String fingerprint) async {
    final all = await _pins();
    final prints = {...(all[userId] as List<dynamic>? ?? const []).cast<String>(), fingerprint}.toList();
    all[userId] = prints.length > 5 ? prints.sublist(prints.length - 5) : prints;
    await store.write('e2ee.pins.$_me', jsonEncode(all));
  }
}
