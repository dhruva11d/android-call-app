import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../logger/logger.dart';
import '../media/call_stats.dart';
import 'envelope.dart';

/// The same constant as the web app. It is not a secret (testdata/e2ee_vectors.json, app_salt).
const frameSalt = 'call-app-e2ee-v1';

/// What happened to frames since the last report. [received] is keyed by person's line and kind: "peer|audio",
/// "seat:3|video". Voice and video are kept apart, so that one working cannot hide the other failing.
class FrameReport {
  const FrameReport({this.sent = 0, this.received = const {}});

  final int sent;
  final Map<String, ({int ok, int bad})> received;
}

/// What the key manager needs of the frame encryption.
abstract class FrameKeys {
  void install(int index, Uint8List material);

  /// Frames are sent with this key from now on.
  void use(int index);

  void drop(int index);

  void reset();

  Stream<FrameReport> get reports;
}

/// What a media engine needs of it. A line is attached before its connection has an answer, so that no frame
/// leaves or plays first. Both methods throw if the encryptor cannot be attached: the join must then fail.
abstract class FrameTransforms {
  Future<void> encrypt(RTCPeerConnection pc, RTCRtpSender sender, String kind);

  Future<void> decrypt(RTCPeerConnection pc, RTCRtpReceiver receiver, String kind, String id);

  /// Called after [pc] is closed.
  Future<void> detach(RTCPeerConnection pc);
}

class _Line {
  _Line(this.pc, this.cryptor, {required this.sending, required this.kind, required this.id, this.trackId});

  final RTCPeerConnection pc;
  final FrameCryptor cryptor;
  final bool sending;
  final String kind;
  final String id;
  final String? trackId;
  FrameCryptorState state = FrameCryptorState.FrameCryptorStateNew;

  /// Made for a call that has ended. It stays on, with scrambled keys, until its connection is detached.
  bool retired = false;
}

/// The WebRTC library's own frame encryptor, one per sender and receiver, all on one key ring per call.
///
/// An encryptor that is switched off passes frames on in the clear, whatever `discardFrameWhenCryptorNotReady`
/// says (measured on Android). So an encryptor is never switched off: until there is a key, and again once the
/// call has ended, every slot of the ring holds a random key that nobody else has.
class NativeFrames implements FrameKeys, FrameTransforms {
  final _lines = <_Line>[];
  final _retiredProviders = <KeyProvider>[];
  final _reports = StreamController<FrameReport>.broadcast();
  final _meter = FrameMeter();

  KeyProvider? _provider;
  bool _hasKey = false;
  int? _sendIndex;
  Timer? _poll;
  bool _polling = false;
  Future<void> _queue = Future.value();

  @override
  Stream<FrameReport> get reports => _reports.stream;

  /// Work on the encryptors runs in order: "use" must not overtake the key it names.
  Future<void> _run(Future<void> Function() work) {
    final result = _queue.then((_) => work());
    _queue = result.catchError((Object _) {});
    return result;
  }

  void _later(String what, Future<void> Function() work) {
    unawaited(_run(work).catchError((Object e) {
      // Without the step, frames are dropped and the lock never shows: it fails closed.
      Logger.log(tag: LogTag.media, message: 'encryption $what failed: ${e.runtimeType}');
    }));
  }

  Future<KeyProvider> _ring() async {
    final existing = _provider;
    if (existing != null) return existing;
    final ring = await frameCryptorFactory.createDefaultKeyProvider(KeyProviderOptions(
      sharedKey: true,
      ratchetSalt: Uint8List.fromList(utf8.encode(frameSalt)),
      ratchetWindowSize: 0,
      // Below 0 the library never reports a frame it could not decrypt.
      failureTolerance: 10,
      keyRingSize: _slots,
      discardFrameWhenCryptorNotReady: true,
    ));
    await _scramble(ring);
    return _provider = ring;
  }

  static const _slots = 16;

  static Future<void> _scramble(KeyProvider ring) async {
    for (var index = _slots - 1; index >= 0; index--) {
      await ring.setSharedKey(key: randomBytes(32), index: index);
    }
  }

  static Future<void> _switchOn(FrameCryptor cryptor) async {
    if (!await cryptor.setEnabled(true)) throw StateError('the encryptor did not switch on');
  }

  @override
  void install(int index, Uint8List material) => _later('key', () async {
        await (await _ring()).setSharedKey(key: material, index: index);
        _hasKey = true;
      });

  @override
  void use(int index) => _later('switch', () async {
        if (!_hasKey) return;
        _sendIndex = index;
        for (final line in _current(sending: true)) {
          await line.cryptor.setKeyIndex(index);
        }
      });

  /// The library cannot remove a key, so the slot is overwritten with one that nobody has.
  @override
  void drop(int index) => _later('drop', () async {
        if (index == _sendIndex) return;
        await _provider?.setSharedKey(key: randomBytes(32), index: index);
      });

  @override
  void reset() => _later('reset', () async {
        _hasKey = false;
        _sendIndex = null;
        final old = _provider;
        _provider = null;
        if (old != null) _retiredProviders.add(old);
        for (final line in _lines) {
          line.retired = true;
        }
        // The connections may stay open for a moment yet: what they still send must not be readable.
        if (old != null) await _scramble(old);
        await _tidy();
      });

  List<_Line> _current({required bool sending}) =>
      [for (final line in _lines) if (!line.retired && line.sending == sending) line];

  @override
  Future<void> encrypt(RTCPeerConnection pc, RTCRtpSender sender, String kind) => _run(() async {
        final cryptor = await frameCryptorFactory.createFrameCryptorForRtpSender(
          participantId: 'me',
          sender: sender,
          algorithm: Algorithm.kAesGcm,
          keyProvider: await _ring(),
        );
        final line = _add(_Line(pc, cryptor, sending: true, kind: kind, id: ''));
        await cryptor.setKeyIndex(_sendIndex ?? 0);
        await _switchOn(line.cryptor);
      });

  @override
  Future<void> decrypt(RTCPeerConnection pc, RTCRtpReceiver receiver, String kind, String id) => _run(() async {
        final cryptor = await frameCryptorFactory.createFrameCryptorForRtpReceiver(
          participantId: id,
          receiver: receiver,
          algorithm: Algorithm.kAesGcm,
          keyProvider: await _ring(),
        );
        _add(_Line(pc, cryptor, sending: false, kind: kind, id: id, trackId: receiver.track?.id));
        await _switchOn(cryptor);
      });

  _Line _add(_Line line) {
    line.cryptor.onFrameCryptorStateChanged = (_, state) => line.state = state;
    _lines.add(line);
    _poll ??= Timer.periodic(const Duration(milliseconds: 500), (_) => unawaited(_measure()));
    return line;
  }

  @override
  Future<void> detach(RTCPeerConnection pc) => _run(() async {
        final gone = [for (final line in _lines) if (identical(line.pc, pc)) line];
        _lines.removeWhere(gone.contains);
        for (final line in gone) {
          _meter.forget(line);
          try {
            await line.cryptor.dispose();
          } catch (e) {
            Logger.log(tag: LogTag.media, message: 'encryptor not released: ${e.runtimeType}');
          }
        }
        if (_lines.isEmpty) {
          _poll?.cancel();
          _poll = null;
        }
        await _tidy();
      });

  Future<void> _tidy() async {
    if (_lines.any((line) => line.retired)) return;
    final old = [..._retiredProviders];
    _retiredProviders.clear();
    for (final provider in old) {
      try {
        await provider.dispose();
      } catch (e) {
        Logger.log(tag: LogTag.media, message: 'key ring not released: ${e.runtimeType}');
      }
    }
  }

  Future<void> _measure() async {
    if (_polling) return;
    _polling = true;
    try {
      final samples = <LineSample>[];
      final lines = [for (final line in _lines) if (!line.retired) line];
      for (final pc in {for (final line in lines) line.pc}) {
        final List<StatsReport> stats;
        try {
          stats = await pc.getStats();
        } catch (_) {
          continue; // closed while it was being read
        }
        final rows = [for (final r in stats) (type: r.type, values: {...r.values, 'id': r.id})];
        for (final line in lines) {
          if (identical(line.pc, pc)) {
            samples.add(sampleOf(line, rows, sending: line.sending, kind: line.kind, id: line.id, trackId: line.trackId, state: line.state));
          }
        }
      }
      final report = _meter.read(samples);
      if (report.sent > 0 || report.received.isNotEmpty) _reports.add(report);
    } finally {
      _polling = false;
    }
  }
}

enum CryptoHealth { unknown, ok, failing }

CryptoHealth healthOf(FrameCryptorState state) => switch (state) {
      FrameCryptorState.FrameCryptorStateOk || FrameCryptorState.FrameCryptorStateKeyRatcheted => CryptoHealth.ok,
      FrameCryptorState.FrameCryptorStateNew => CryptoHealth.unknown,
      _ => CryptoHealth.failing,
    };

/// One line's encryptor state and its running totals from the connection's statistics.
class LineSample {
  const LineSample({
    required this.line,
    required this.sending,
    required this.kind,
    required this.id,
    required this.health,
    required this.packets,
    required this.frames,
  });

  final Object line;
  final bool sending;
  final String kind;
  final String id;
  final CryptoHealth health;
  final int packets;

  /// Decoded video frames of a receiving line; 0 otherwise.
  final int frames;
}

LineSample sampleOf(Object line, List<StatRow> rows,
    {required bool sending, required String kind, required String id, String? trackId, required FrameCryptorState state}) {
  int total(String field) {
    var sum = 0;
    for (final row in rows) {
      final v = row.values;
      if (row.type != (sending ? 'outbound-rtp' : 'inbound-rtp')) continue;
      if ((v['kind'] ?? v['mediaType']) != kind) continue;
      if (!sending && v['trackIdentifier'] != trackId) continue;
      sum += (v[field] as num?)?.toInt() ?? 0;
    }
    return sum;
  }

  return LineSample(
    line: line,
    sending: sending,
    kind: kind,
    id: id,
    health: healthOf(state),
    packets: total(sending ? 'packetsSent' : 'packetsReceived'),
    frames: sending ? 0 : total('framesDecoded'),
  );
}

/// Turns encryptor states and packet counts into "this many frames went through" reports. The library says Ok only
/// when the state changes, so Ok alone proves nothing about who is on a line now: something must also have arrived.
class FrameMeter {
  /// Voice has no count of decoded frames that leaves out concealment. It counts once more packets than the
  /// library tolerates failing have arrived without it reporting a failure.
  static const _provenAfter = 15;
  static const _quietTicks = 3;

  final _last = <Object, ({int packets, int frames, int proven, int quiet})>{};

  void forget(Object line) => _last.remove(line);

  FrameReport read(List<LineSample> samples) {
    var sent = 0;
    final received = <String, ({int ok, int bad})>{};
    for (final s in samples) {
      final before = _last[s.line] ?? (packets: 0, frames: 0, proven: 0, quiet: 0);
      final packets = s.packets - before.packets;
      final frames = s.frames - before.frames;
      var proven = before.proven;
      var quiet = packets > 0 ? 0 : before.quiet + 1;
      var ok = 0, bad = 0;
      if (s.sending) {
        if (s.health == CryptoHealth.ok && packets > 0) sent += packets;
      } else if (packets <= 0) {
        // A line that went silent may be somebody else's when it speaks again.
        if (quiet >= _quietTicks) proven = 0;
      } else if (s.health == CryptoHealth.failing) {
        bad = packets;
        proven = 0;
      } else if (s.health == CryptoHealth.ok) {
        if (s.kind == 'video') {
          ok = frames > 0 ? frames : 0;
        } else {
          proven += packets;
          if (proven > _provenAfter) ok = packets;
        }
      }
      _last[s.line] = (packets: s.packets, frames: s.frames, proven: proven, quiet: quiet);
      if (ok > 0 || bad > 0) {
        final key = '${s.id}|${s.kind}';
        final sum = received[key] ?? (ok: 0, bad: 0);
        received[key] = (ok: sum.ok + ok, bad: sum.bad + bad);
      }
    }
    return FrameReport(sent: sent, received: received);
  }
}
