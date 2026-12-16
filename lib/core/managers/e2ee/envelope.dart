// The envelope that carries a call key to one device, fingerprints and the security code (server docs
// group-call/16). The server, the web app and this file are checked against the same vectors.

import 'dart:convert';
import 'dart:typed_data';

import 'package:webcrypto/webcrypto.dart';

class Identity {
  const Identity({
    required this.deviceId,
    required this.ecdh,
    required this.sign,
    required this.ecdhPublic,
    required this.signPublic,
  });

  final String deviceId;
  final EcdhPrivateKey ecdh;
  final EcdsaPrivateKey sign;
  final Uint8List ecdhPublic;
  final Uint8List signPublic;
}

class Envelope {
  const Envelope({required this.ephemeralPublic, required this.ciphertext, required this.signature});

  /// Throws if [json] is not an envelope. It comes from another device, so nothing about it is trusted.
  factory Envelope.fromJson(Object? json) {
    final map = json as Map<String, dynamic>;
    return Envelope(
      ephemeralPublic: base64Decode(map['ephemeral_public'] as String),
      ciphertext: base64Decode(map['ciphertext'] as String),
      signature: base64Decode(map['signature'] as String),
    );
  }

  final Uint8List ephemeralPublic;

  /// 12-byte IV, then the sealed call key.
  final Uint8List ciphertext;
  final Uint8List signature;

  Map<String, Object?> toJson() => {
        'ephemeral_public': base64Encode(ephemeralPublic),
        'ciphertext': base64Encode(ciphertext),
        'signature': base64Encode(signature),
      };
}

/// An envelope opens only for the call, epoch and two devices it was made for.
class KeyRoute {
  const KeyRoute({required this.callId, required this.epoch, required this.from, required this.to});

  final String callId;
  final int epoch;
  final String from;
  final String to;

  String get _aad => '$callId|$epoch|$from|$to';

  Uint8List _signed(List<int> ephemeral, List<int> ciphertext) =>
      _join([utf8.encode('call-key-sig-v1|$_aad|'), ephemeral, ciphertext]);
}

const _curve = EllipticCurve.p256;

Uint8List _join(List<List<int>> parts) {
  final out = BytesBuilder(copy: false);
  for (final part in parts) {
    out.add(part);
  }
  return out.toBytes();
}

Uint8List randomBytes(int length) {
  final bytes = Uint8List(length);
  fillRandomBytes(bytes);
  return bytes;
}

Future<Identity> newIdentity(String deviceId) async {
  final ecdh = await EcdhPrivateKey.generateKey(_curve);
  final sign = await EcdsaPrivateKey.generateKey(_curve);
  return Identity(
    deviceId: deviceId,
    ecdh: ecdh.privateKey,
    sign: sign.privateKey,
    ecdhPublic: await ecdh.publicKey.exportRawKey(),
    signPublic: await sign.publicKey.exportRawKey(),
  );
}

Future<AesGcmSecretKey> _wrapKey(KeyRoute route, EcdhPrivateKey mine, List<int> theirs) async {
  final shared = await mine.deriveBits(256, await EcdhPublicKey.importRawKey(theirs, _curve));
  final material = await HkdfSecretKey.importRawKey(shared);
  final bits = await material.deriveBits(
      256, Hash.sha256, const <int>[], utf8.encode('call-key-v1|${route.callId}|${route.epoch}'));
  return AesGcmSecretKey.importRawKey(bits);
}

Future<Envelope> seal(KeyRoute route, List<int> recipient, EcdsaPrivateKey signing, List<int> callKey) async {
  final ephemeral = await EcdhPrivateKey.generateKey(_curve);
  final ephemeralPublic = await ephemeral.publicKey.exportRawKey();
  final iv = randomBytes(12);
  final key = await _wrapKey(route, ephemeral.privateKey, recipient);
  final sealed = await key.encryptBytes(callKey, iv, additionalData: utf8.encode(route._aad));
  final ciphertext = _join([iv, sealed]);
  return Envelope(
    ephemeralPublic: ephemeralPublic,
    ciphertext: ciphertext,
    signature: await signing.signBytes(route._signed(ephemeralPublic, ciphertext), Hash.sha256),
  );
}

/// The call key, or null if the envelope is not the sender's or not for this route. [envelope] is the raw JSON.
Future<Uint8List?> openEnvelope(KeyRoute route, Object? envelope, EcdhPrivateKey mine, List<int> senderSign) async {
  try {
    final e = Envelope.fromJson(envelope);
    if (e.ciphertext.length < 12) return null;
    final verifier = await EcdsaPublicKey.importRawKey(senderSign, _curve);
    if (!await verifier.verifyBytes(e.signature, route._signed(e.ephemeralPublic, e.ciphertext), Hash.sha256)) {
      return null;
    }
    final key = await _wrapKey(route, mine, e.ephemeralPublic);
    final opened = await key.decryptBytes(e.ciphertext.sublist(12), e.ciphertext.sublist(0, 12),
        additionalData: utf8.encode(route._aad));
    return opened.length == 32 ? opened : null;
  } catch (_) {
    // Bad base64, a point off the curve, a failed tag: all mean the same, this is not a key for us.
    return null;
  }
}

Future<String> fingerprint(List<int> ecdhPublic, List<int> signPublic) async {
  final digest = await Hash.sha256.digestBytes(_join([ecdhPublic, signPublic]));
  return [for (final b in digest) b.toRadixString(16).padLeft(2, '0')].join();
}

/// Six groups of four digits, the same on every device that sees the same keys.
Future<String> securityCode(String callId, List<String> fingerprints) async {
  final sorted = [...fingerprints]..sort();
  final digest = await Hash.sha256.digestBytes(utf8.encode('security-code-v1|$callId|${sorted.join('|')}'));
  final view = ByteData.sublistView(digest);
  return [for (var i = 0; i < 6; i++) (view.getUint32(i * 4) % 10000).toString().padLeft(4, '0')].join(' ');
}
