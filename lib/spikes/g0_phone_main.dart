// G0-e and G0-b phone halves (docs/group-call/reports/G0.md in the server repo): a throwaway test agent, not part of the app.
// It asks the lab server on the PC for a test (through `adb reverse tcp:18090 tcp:18090`), runs it with the plugin's native
// frame encryptor and posts what happened. Build: flutter build apk --debug -t lib/spikes/g0_phone_main.dart
//
// The test key is a fixed public value (bytes 0..31), the same one the lab driver uses with LAB_PUBLIC_KEY=1. It protects nothing.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

const _lab = 'http://127.0.0.1:18090';
final _testKey = Uint8List.fromList(List<int>.generate(32, (i) => i));
final _testKey1 = Uint8List.fromList(List<int>.generate(32, (i) => 32 + i)); // the second public test key
final _salt = Uint8List.fromList(utf8.encode('g0-lab-salt'));
final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);

final _lines = <String>[];
final _status = ValueNotifier<String>('starting');
final _tick = ValueNotifier<int>(0);
final _local = RTCVideoRenderer();
final _remote = RTCVideoRenderer();
final _grid = List.generate(9, (_) => RTCVideoRenderer()); // G0-b: one tile per seat

// RTCVideoView reads renderer.renderVideo only when it is built (not inside its own ValueListenableBuilder),
// so without this wrapper a view built before srcObject was set stays empty for ever.
Widget _tile(RTCVideoRenderer r, {bool mirror = false}) => ValueListenableBuilder<RTCVideoValue>(
      valueListenable: r,
      builder: (_, __, ___) => RTCVideoView(r, mirror: mirror),
    );

void _log(String m) {
  debugPrint('G0E $m');
  _lines.add(m);
  if (_lines.length > 40) _lines.removeAt(0);
  _tick.value++;
}

Future<dynamic> _send(String method, String path, [Object? body]) async {
  final req = await _client.openUrl(method, Uri.parse('$_lab$path'));
  if (body != null) {
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
  }
  final res = await req.close();
  final text = await res.transform(utf8.decoder).join();
  if (res.statusCode >= 400) throw 'lab $path ${res.statusCode}: $text';
  return text.isEmpty ? null : jsonDecode(text);
}

Object? _plain(Object? v) {
  if (v is num) return v.isFinite ? v : v.toString();
  if (v == null || v is String || v is bool) return v;
  if (v is Map) return {for (final e in v.entries) '${e.key}': _plain(e.value)};
  if (v is Iterable) return [for (final x in v) _plain(x)];
  return v.toString();
}

num _n(Object? v) => v is num ? v : (num.tryParse('$v') ?? 0);

Map<String, Object?> _pick(StatsReport r, List<String> keys) => {
      for (final k in keys)
        if (r.values.containsKey(k)) k: _plain(r.values[k]),
    };

const _inboundKeys = [
  'kind', 'packetsReceived', 'packetsLost', 'bytesReceived', 'framesDecoded', 'keyFramesDecoded', 'framesDropped',
  'frameWidth', 'frameHeight', 'framesPerSecond', 'decoderImplementation', 'pliCount', 'nackCount', 'freezeCount',
  'totalSamplesReceived', 'concealedSamples', 'audioLevel', 'jitter',
];
const _outboundKeys = [
  'kind', 'rid', 'ssrc', 'active', 'packetsSent', 'bytesSent', 'framesEncoded', 'keyFramesEncoded', 'frameWidth', 'frameHeight',
  'framesPerSecond', 'encoderImplementation', 'qualityLimitationReason', 'targetBitrate', 'pliCount', 'nackCount',
];

Future<Map<String, Object?>> _inbound(RTCRtpReceiver r) async {
  for (final s in await r.getStats()) {
    if (s.type == 'inbound-rtp') return _pick(s, _inboundKeys);
  }
  return {};
}

Future<List<Map<String, Object?>>> _outbound(RTCRtpSender s) async => [
      for (final r in await s.getStats())
        if (r.type == 'outbound-rtp') _pick(r, _outboundKeys),
    ];

Future<Map<String, Object?>> _pair(RTCPeerConnection pc) async {
  final reports = await pc.getStats();
  final byId = {for (final r in reports) r.id: r};
  for (final r in reports) {
    if (r.type != 'candidate-pair' || '${r.values['nominated']}' != 'true' || '${r.values['state']}' != 'succeeded') continue;
    final l = byId['${r.values['localCandidateId']}'];
    final m = byId['${r.values['remoteCandidateId']}'];
    return {
      if (l != null) 'local': _pick(l, ['candidateType', 'protocol', 'networkType']),
      if (m != null) 'remote': _pick(m, ['candidateType', 'protocol', 'address']),
    };
  }
  return {};
}

// The key provider and the cryptors of one test. States are all the plugin reports (it reports changes, not frames).
class _Crypto {
  KeyProvider? _provider;
  final _cryptors = <FrameCryptor>[];
  final states = <String, String>{};
  final seen = <String>{};
  final setKeyUs = <String, int>{}; // time of each setSharedKey call (PBKDF2 with 100000 rounds), in microseconds
  final log = <String>[]; // every state change with its time, to see how long a missing key lasts
  final _clock = Stopwatch()..start();

  // salt and kdf ('pbkdf2' or 'hkdf') exist for the break checks: a salt or derivation different from the browser's must fail.
  Future<void> init(Map<String, dynamic> cmd) async {
    _provider = await frameCryptorFactory.createDefaultKeyProvider(KeyProviderOptions(
      sharedKey: true,
      ratchetSalt: cmd['salt'] is String ? Uint8List.fromList(utf8.encode(cmd['salt'] as String)) : _salt,
      ratchetWindowSize: 0,
      failureTolerance: cmd['tolerance'] is num ? (cmd['tolerance'] as num).toInt() : -1, // -1 = never report DecryptionFailed
      keyRingSize: 16,
      discardFrameWhenCryptorNotReady: false,
      keyDerivationAlgorithm: cmd['kdf'] == 'hkdf' ? KeyDerivationAlgorithm.kHKDF : KeyDerivationAlgorithm.kPBKDF2,
    ));
    await _setKey(_testKey, 0);
    if (cmd['key1'] == true) await _setKey(_testKey1, 1);
  }

  Future<void> _setKey(Uint8List key, int index) async {
    final sw = Stopwatch()..start();
    await _provider!.setSharedKey(key: key, index: index);
    setKeyUs['key$index'] = sw.elapsedMicroseconds;
  }

  // The sender side of a key change: install key 1, then send with index 1 (the receiver must already have it: E-6).
  Future<void> switchToKey1() async {
    await _setKey(_testKey1, 1);
    for (final c in _cryptors) {
      await c.setKeyIndex(1);
    }
  }

  Future<void> _start(FrameCryptor c) async {
    c.onFrameCryptorStateChanged = (id, state) {
      final name = state.name.replaceFirst('FrameCryptorState', '');
      states[id] = name;
      seen.add(name);
      if (log.length < 60) log.add('${_clock.elapsedMilliseconds}ms $id $name');
    };
    _cryptors.add(c);
    await c.setKeyIndex(0);
    await c.setEnabled(true);
  }

  Future<void> forSender(String id, RTCRtpSender s) async => _start(await frameCryptorFactory.createFrameCryptorForRtpSender(
      participantId: id, sender: s, algorithm: Algorithm.kAesGcm, keyProvider: _provider!));

  Future<void> forReceiver(String id, RTCRtpReceiver r) async => _start(await frameCryptorFactory.createFrameCryptorForRtpReceiver(
      participantId: id, receiver: r, algorithm: Algorithm.kAesGcm, keyProvider: _provider!));

  Map<String, Object?> summary() => {'states': states, 'statesSeen': seen.toList()..sort(), 'log': log, 'setKeyUs': setKeyUs};

  Future<void> installKey1() => _setKey(_testKey1, 1);

  Future<void> dispose() async {
    for (final c in _cryptors) {
      await c.dispose();
    }
    await _provider?.dispose();
  }
}

Future<void> _prefer(RTCRtpTransceiver t, List<RTCRtpCodecCapability> caps, List<String> mimes) async {
  final first = [
    for (final m in mimes)
      for (final c in caps)
        if (c.mimeType.toLowerCase() == m) c,
  ];
  if (first.isEmpty) return;
  await t.setCodecPreferences([...first, ...caps.where((c) => !first.contains(c))]);
}

// Keep only these codecs on a line (what the plan calls "trim"); the offer gets much smaller.
Future<void> _only(RTCRtpTransceiver t, List<RTCRtpCodecCapability> caps, List<String> mimes) async {
  final keep = [for (final c in caps) if (mimes.contains(c.mimeType.toLowerCase())) c];
  if (keep.isNotEmpty) await t.setCodecPreferences(keep);
}

// Not trickle: the lab takes one offer and gives one answer, so wait for the candidates (at most 6 s).
Future<void> _gathered(RTCPeerConnection pc, Future<void> Function() start) async {
  final done = Completer<void>();
  pc.onIceGatheringState = (s) {
    if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) done.complete();
  };
  await start();
  await Future.any([done.future, Future<void>.delayed(const Duration(seconds: 6))]);
}

Future<Map<String, dynamic>> _exchange(RTCPeerConnection pc, String path, RTCSessionDescription offer) async {
  await _gathered(pc, () => pc.setLocalDescription(offer));
  final local = (await pc.getLocalDescription())!;
  final answer = await _send('POST', path, {'type': local.type, 'sdp': local.sdp}) as Map<String, dynamic>;
  await pc.setRemoteDescription(RTCSessionDescription(answer['sdp'] as String, answer['type'] as String));
  return answer;
}

// The phone shows the picture of seat 0 and takes the pictures of the other seats off the screen (they are not used here).
Future<Map<String, Object?>> _view(Map<String, dynamic> cmd) async {
  final pub = _n(cmd['pub']).toInt();
  final rid = cmd['rid'] as String? ?? 'h';
  final hold = _n(cmd['secs'] ?? 6).toInt();
  final red = cmd['red'] == true;
  final encrypted = cmd['enc'] != 'off';
  final rep = <String, Object?>{'test': 'view', 'pub': pub, 'enc': encrypted ? 'native' : 'off', 'red': red, 'salt': cmd['salt'], 'kdf': cmd['kdf']};
  final crypto = _Crypto();
  if (encrypted) await crypto.init(cmd);
  final pc = await createPeerConnection({'sdpSemantics': 'unified-plan'});
  final clock = Stopwatch()..start();
  pc.onConnectionState = (s) {
    _log('view ${s.name}');
    if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) rep['connectedMs'] ??= clock.elapsedMilliseconds;
  };
  pc.onTrack = (e) {
    if (e.track.kind == 'video' && e.streams.isNotEmpty && e.streams.first.id == 'seat0') _remote.srcObject = e.streams.first;
  };
  try {
    final audio = <RTCRtpTransceiver>[];
    final video = <RTCRtpTransceiver>[];
    final init = RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly);
    for (var i = 0; i < 10; i++) {
      audio.add(await pc.addTransceiver(kind: RTCRtpMediaType.RTCRtpMediaTypeAudio, init: init));
    }
    for (var i = 0; i < 10; i++) {
      video.add(await pc.addTransceiver(kind: RTCRtpMediaType.RTCRtpMediaTypeVideo, init: init));
    }
    if (red) {
      final caps = (await getRtpReceiverCapabilities('audio')).codecs ?? [];
      for (final t in audio) {
        await _prefer(t, caps, ['audio/red', 'audio/opus']);
      }
    }
    if (encrypted) {
      for (var i = 0; i < 10; i++) {
        await crypto.forReceiver('slot$i-audio', audio[i].receiver);
        await crypto.forReceiver('slot$i-video', video[i].receiver);
      }
    }
    final offer = await pc.createOffer();
    rep['offerBytes'] = offer.sdp?.length;
    final answer = await _exchange(pc, '/down${red ? '?red=1' : ''}', offer);
    rep['answerBytes'] = (answer['sdp'] as String).length;
    rep['negotiatedMs'] = clock.elapsedMilliseconds;

    final wait = Stopwatch()..start();
    for (;;) {
      final s = await _send('GET', '/stats') as Map<String, dynamic>;
      final p = (s['pubs'] as Map<String, dynamic>)['$pub'] as Map<String, dynamic>?;
      if (p != null && _n((p['audio'] as Map)['packets']) >= 20) break;
      if (wait.elapsedMilliseconds > 90000) throw 'publisher $pub never appeared';
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    rep['waitedForPublisherMs'] = wait.elapsedMilliseconds;

    final first = Stopwatch()..start();
    await _send('POST', '/slot?slot=0&pub=$pub&rid=$rid');
    var firstMs = -1;
    while (first.elapsedMilliseconds < 20000) {
      if (_n((await _inbound(video[0].receiver))['framesDecoded']) >= 1) {
        firstMs = first.elapsedMilliseconds;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    rep['firstFrameMs'] = firstMs;
    _log('view first frame after $firstMs ms');
    await Future<void>.delayed(const Duration(seconds: 2));
    rep['afterWarmup'] = {'video': await _inbound(video[0].receiver), 'audio': await _inbound(audio[0].receiver)};

    final layers = <String, Object?>{};
    for (final r2 in ['q', 'f', 'h']) {
      final before = _n((await _inbound(video[0].receiver))['frameWidth']);
      final t = Stopwatch()..start();
      await _send('POST', '/slot?slot=0&pub=$pub&rid=$r2');
      var ms = -1;
      while (t.elapsedMilliseconds < 10000) {
        final w = _n((await _inbound(video[0].receiver))['frameWidth']);
        if (w > 0 && w != before) {
          ms = t.elapsedMilliseconds;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      layers[r2] = {'ms': ms, 'widthBefore': before, 'widthAfter': _n((await _inbound(video[0].receiver))['frameWidth'])};
      _log('view layer $r2: ${layers[r2]}');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    }
    rep['layers'] = layers;

    final f0 = _n((await _inbound(video[0].receiver))['framesDecoded']);
    final perSecond = <num>[];
    var prev = f0;
    for (var s = 0; s < hold; s++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final now = _n((await _inbound(video[0].receiver))['framesDecoded']);
      perSecond.add(now - prev);
      prev = now;
      if (encrypted && s + 1 == _n(cmd['key1At'] ?? -1).toInt()) {
        await crypto.installKey1();
        rep['key1InstalledAtHoldSecond'] = s + 1;
        rep['key1InstalledAtMs'] = crypto._clock.elapsedMilliseconds;
        _log('key 1 installed');
      }
    }
    final end = await _inbound(video[0].receiver);
    rep['hold'] = {'seconds': hold, 'framesDecoded': _n(end['framesDecoded']) - f0, 'framesPerSecond': perSecond};
    rep['video'] = end;
    rep['audio'] = await _inbound(audio[0].receiver);
    rep['pair'] = await _pair(pc);
    rep['cryptor'] = crypto.summary();
    return rep;
  } finally {
    _remote.srcObject = null;
    await crypto.dispose();
    await pc.close();
  }
}

List<String?> _mids(String? sdp) => [for (final m in RegExp(r'a=mid:(\S+)').allMatches(sdp ?? '')) m.group(1)];

// G0-b phone: n pictures at once (slot k shows publisher k, in tile k). Checks the line numbers (mid), the seat ids, and the pictures
// and audio packets per second of every slot. No encryption here.
Future<Map<String, Object?>> _gridTest(Map<String, dynamic> cmd) async {
  final n = _n(cmd['n'] ?? 9).toInt().clamp(1, 9);
  final hold = _n(cmd['secs'] ?? 10).toInt();
  final trim = cmd['trim'] == true;
  final list = cmd['rids'];
  final rids = <String>[
    for (var k = 0; k < n; k++) (list is List && k < list.length ? list[k] as String : (cmd['rid'] as String? ?? 'h')),
  ];
  final rep = <String, Object?>{'test': 'grid', 'n': n, 'rids': rids, 'trim': trim};
  final pc = await createPeerConnection({'sdpSemantics': 'unified-plan'});
  final clock = Stopwatch()..start();
  final tracks = <Object?>[];
  pc.onConnectionState = (s) {
    _log('grid ${s.name}');
    if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) rep['connectedMs'] ??= clock.elapsedMilliseconds;
  };
  pc.onTrack = (e) {
    final id = e.streams.isEmpty ? null : e.streams.first.id;
    tracks.add({'mid': e.transceiver?.mid, 'kind': e.track.kind, 'stream': id});
    final m = id == null ? null : RegExp(r'^seat(\d+)$').firstMatch(id);
    if (m != null && e.track.kind == 'video') {
      final k = int.parse(m.group(1)!);
      if (k < _grid.length) unawaited(_grid[k].setSrcObject(stream: e.streams.first, trackId: e.track.id));
    }
  };
  try {
    final audio = <RTCRtpTransceiver>[];
    final video = <RTCRtpTransceiver>[];
    final init = RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly);
    for (var i = 0; i < 10; i++) {
      audio.add(await pc.addTransceiver(kind: RTCRtpMediaType.RTCRtpMediaTypeAudio, init: init));
    }
    for (var i = 0; i < 10; i++) {
      video.add(await pc.addTransceiver(kind: RTCRtpMediaType.RTCRtpMediaTypeVideo, init: init));
    }
    if (trim) {
      final ac = (await getRtpReceiverCapabilities('audio')).codecs ?? [];
      final vc = (await getRtpReceiverCapabilities('video')).codecs ?? [];
      for (final x in audio) {
        await _only(x, ac, ['audio/opus']);
      }
      for (final x in video) {
        await _only(x, vc, ['video/vp8']);
      }
    }
    final offer = await pc.createOffer();
    rep['offerBytes'] = offer.sdp?.length;
    rep['offerMids'] = _mids(offer.sdp);
    final answer = await _exchange(pc, '/down', offer);
    rep['answerBytes'] = (answer['sdp'] as String).length;
    rep['answerMids'] = _mids(answer['sdp'] as String);
    rep['negotiatedMs'] = clock.elapsedMilliseconds;
    rep['transceiverMids'] = [for (final x in await pc.getTransceivers()) x.mid];

    final wait = Stopwatch()..start();
    for (;;) {
      final s = await _send('GET', '/stats') as Map<String, dynamic>;
      final pubs = s['pubs'] as Map<String, dynamic>;
      var up = 0;
      for (var k = 0; k < n; k++) {
        final p = pubs['$k'] as Map<String, dynamic>?;
        if (p != null && _n((p['audio'] as Map)['packets']) >= 20) up++;
      }
      if (up == n) break;
      if (wait.elapsedMilliseconds > 90000) throw 'only $up of $n publishers appeared';
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    rep['waitedForPublishersMs'] = wait.elapsedMilliseconds;

    final assign = Stopwatch()..start();
    for (var k = 0; k < n; k++) {
      await _send('POST', '/slot?slot=$k&pub=$k&rid=${rids[k]}');
    }
    rep['assignedMs'] = assign.elapsedMilliseconds;
    final firstMs = List<int>.filled(n, -1);
    while (assign.elapsedMilliseconds < 25000 && firstMs.contains(-1)) {
      for (var k = 0; k < n; k++) {
        if (firstMs[k] >= 0) continue;
        if (_n((await _inbound(video[k].receiver))['framesDecoded']) >= 1) firstMs[k] = assign.elapsedMilliseconds;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    rep['firstFrameMs'] = firstMs;
    _log('grid first frames $firstMs');
    await Future<void>.delayed(const Duration(seconds: 3));
    rep['tiles'] = [
      for (var k = 0; k < n; k++)
        {'src': _grid[k].srcObject?.id, 'renderVideo': _grid[k].value.renderVideo, 'w': _grid[k].value.width, 'h': _grid[k].value.height},
    ];

    // One getStats call a second for all lines (18 calls a second slowed the phone and made each "second" 1.2 to 1.7 s long).
    final vId = [for (var k = 0; k < n; k++) video[k].receiver.track?.id];
    final aId = [for (var k = 0; k < n; k++) audio[k].receiver.track?.id];
    var unmatched = 0;
    Future<List<List<num>>> snap() async {
      final v = List<num>.filled(n, 0);
      final a = List<num>.filled(n, 0);
      var seen = 0;
      for (final r in await pc.getStats()) {
        if (r.type != 'inbound-rtp') continue;
        final id = '${r.values['trackIdentifier']}';
        final fv = vId.indexOf(id);
        final fa = aId.indexOf(id);
        if (fv >= 0) {
          v[fv] = _n(r.values['framesDecoded']);
          seen++;
        }
        if (fa >= 0) {
          a[fa] = _n(r.values['packetsReceived']);
          seen++;
        }
      }
      if (seen < 2 * n) unmatched++;
      return [v, a];
    }

    var prev = await snap();
    final fps = [for (var k = 0; k < n; k++) <num>[]];
    final aps = [for (var k = 0; k < n; k++) <num>[]];
    final tMs = <int>[clock.elapsedMilliseconds];
    var slowestStatsMs = 0;
    _log('grid hold');
    for (var s = 0; s < hold; s++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final lap = Stopwatch()..start();
      final cur = await snap();
      if (lap.elapsedMilliseconds > slowestStatsMs) slowestStatsMs = lap.elapsedMilliseconds;
      tMs.add(clock.elapsedMilliseconds);
      for (var k = 0; k < n; k++) {
        fps[k].add(cur[0][k] - prev[0][k]);
        aps[k].add(cur[1][k] - prev[1][k]);
      }
      prev = cur;
    }
    _log('grid hold done');
    rep['hold'] = {
      'seconds': hold,
      'sampleTimesMs': tMs,
      'framesPerSample': fps,
      'audioPacketsPerSample': aps,
      'slowestStatsMs': slowestStatsMs,
      'samplesMissingALine': unmatched,
    };
    rep['video'] = [for (var k = 0; k < n; k++) await _inbound(video[k].receiver)];
    rep['audio'] = [for (var k = 0; k < n; k++) await _inbound(audio[k].receiver)];
    rep['tracks'] = tracks;
    rep['pair'] = await _pair(pc);
    return rep;
  } finally {
    for (final r in _grid) {
      r.srcObject = null;
    }
    await pc.close();
  }
}

// G0-b phone: turn one simulcast layer off or on with setParameters. The plugin matches an encoding by its rid but also writes the
// size and bit rate it is given, so each layer's own values are passed again (otherwise the default 1.0 would resize it).
Future<void> _toggleLayer(RTCRtpSender s, String rid, bool active, List<Object?> events, Stopwatch clock, {bool bare = false}) async {
  const cfg = {'q': [4.0, 150000], 'h': [2.0, 500000], 'f': [1.0, 1500000]};
  final c = cfg[rid]!;
  final name = '$rid-${active ? 'on' : 'off'}';
  await _send('POST', '/phone/mark?name=$name-start');
  final t = Stopwatch()..start();
  final ok = await s.setParameters(RTCRtpParameters(
    // bare = the break test: only rid and active, so the plugin's default scale of 1.0 is what it writes
    encodings: [bare ? RTCRtpEncoding(rid: rid, active: active) : RTCRtpEncoding(rid: rid, active: active, scaleResolutionDownBy: c[0] as double, maxBitrate: c[1] as int)],
  ));
  final ms = t.elapsedMilliseconds;
  await _send('POST', '/phone/mark?name=$name-done');
  events.add({'rid': rid, 'active': active, 'bare': bare, 'ok': ok, 'setParametersMs': ms, 'atMs': clock.elapsedMilliseconds});
  _log('layer $name ok=$ok in $ms ms');
}

Future<Map<String, Object?>> _publish(Map<String, dynamic> cmd) async {
  final id = _n(cmd['id'] ?? 5).toInt();
  final secs = _n(cmd['secs'] ?? 40).toInt();
  final sim = cmd['sim'] != false;
  final red = cmd['red'] == true;
  final dtx = cmd['dtx'] == true;
  final encrypted = cmd['enc'] != 'off';
  final rep = <String, Object?>{'test': 'publish', 'id': id, 'enc': encrypted ? 'native' : 'off', 'sim': sim, 'red': red, 'dtx': dtx, 'salt': cmd['salt'], 'kdf': cmd['kdf']};
  final crypto = _Crypto();
  if (encrypted) await crypto.init(cmd);
  final stream = await navigator.mediaDevices.getUserMedia({
    'audio': true,
    'video': {'facingMode': 'user', 'width': 1280, 'height': 720, 'frameRate': 30},
  });
  _local.srcObject = stream;
  final pc = await createPeerConnection({'sdpSemantics': 'unified-plan'});
  final clock = Stopwatch()..start();
  pc.onConnectionState = (s) {
    _log('publish ${s.name}');
    if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) rep['connectedMs'] ??= clock.elapsedMilliseconds;
  };
  try {
    final audio = await pc.addTransceiver(
      track: stream.getAudioTracks().first,
      kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly, streams: [stream]),
    );
    if (red) await _prefer(audio, (await getRtpSenderCapabilities('audio')).codecs ?? [], ['audio/red', 'audio/opus']);
    final video = await pc.addTransceiver(
      track: stream.getVideoTracks().first,
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(
        direction: TransceiverDirection.SendOnly,
        streams: [stream],
        sendEncodings: sim
            ? [
                RTCRtpEncoding(rid: 'q', scaleResolutionDownBy: 4, maxBitrate: 150000),
                RTCRtpEncoding(rid: 'h', scaleResolutionDownBy: 2, maxBitrate: 500000),
                RTCRtpEncoding(rid: 'f', scaleResolutionDownBy: 1, maxBitrate: 1500000),
              ]
            : null,
      ),
    );
    await _prefer(video, (await getRtpSenderCapabilities('video')).codecs ?? [], ['video/vp8']);
    if (encrypted) {
      await crypto.forSender('pub$id-audio', audio.sender);
      await crypto.forSender('pub$id-video', video.sender);
    }
    final offer = await pc.createOffer();
    await _exchange(pc, '/pub?id=$id${dtx ? '&dtx=1' : ''}', offer);
    rep['negotiatedMs'] = clock.elapsedMilliseconds;

    final samples = <Object?>[];
    final plan = cmd['layerPlan'] is List ? (cmd['layerPlan'] as List).cast<Map<String, dynamic>>() : const <Map<String, dynamic>>[];
    final layerEvents = <Object?>[];
    final layerTimeline = <Object?>[];
    for (var t = 0; t < secs; t++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (t % 5 == 4) samples.add({'t': t + 1, 'video': await _outbound(video.sender)});
      for (final step in plan) {
        if (t + 1 == _n(step['off']).toInt()) await _toggleLayer(video.sender, step['rid'] as String, false, layerEvents, clock, bare: step['bare'] == true);
        if (t + 1 == _n(step['on']).toInt()) await _toggleLayer(video.sender, step['rid'] as String, true, layerEvents, clock, bare: step['bare'] == true);
      }
      if (plan.isNotEmpty) layerTimeline.add({'t': t + 1, 'layers': await _outbound(video.sender)});
      if (encrypted && t + 1 == _n(cmd['rekeyAt'] ?? -1).toInt()) {
        await crypto.switchToKey1();
        rep['rekeyedAfterS'] = t + 1;
        _log('sender now uses key 1');
      }
      if (t == 11) {
        final frames = [for (final v in await _outbound(video.sender)) _n(v['framesEncoded'])];
        if (frames.every((f) => f == 0)) throw 'no video frame was encoded in 12 s (is the phone unlocked and this app in front?)';
      }
    }
    rep['samples'] = samples;
    if (plan.isNotEmpty) {
      rep['layerEvents'] = layerEvents;
      rep['layerTimeline'] = layerTimeline;
    }
    rep['video'] = await _outbound(video.sender);
    rep['audio'] = await _outbound(audio.sender);
    rep['pair'] = await _pair(pc);
    rep['cryptor'] = crypto.summary();
    return rep;
  } finally {
    _local.srcObject = null;
    for (final t in stream.getTracks()) {
      await t.stop();
    }
    await stream.dispose();
    await crypto.dispose();
    await pc.close();
  }
}

Future<Map<String, Object?>> _info() async => {
      'test': 'info',
      'dart': Platform.version.split(' ').first,
      'videoSend': [for (final c in (await getRtpSenderCapabilities('video')).codecs ?? <RTCRtpCodecCapability>[]) c.mimeType],
      'audioSend': [for (final c in (await getRtpSenderCapabilities('audio')).codecs ?? <RTCRtpCodecCapability>[]) c.mimeType],
    };

Future<void> _agent() async {
  for (;;) {
    String test = 'wait';
    try {
      final cmd = await _send('GET', '/phone/next') as Map<String, dynamic>;
      test = cmd['test'] as String? ?? 'wait';
      if (test == 'wait') {
        _status.value = 'waiting for a test';
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      _status.value = 'running $test';
      _log('start ${jsonEncode(cmd)}');
      final rep = switch (test) {
        'view' => await _view(cmd),
        'publish' => await _publish(cmd),
        'grid' => await _gridTest(cmd),
        'info' => await _info(),
        _ => <String, Object?>{'test': test, 'error': 'unknown test'},
      };
      await _send('POST', '/phone/report', _plain(rep));
      _log('done $test');
    } catch (e) {
      _log('error in $test: $e');
      try {
        await _send('POST', '/phone/report', {'test': test, 'error': '$e'});
      } catch (_) {
        // the lab is not reachable: the next poll will say so
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _local.initialize();
  await _remote.initialize();
  for (final r in _grid) {
    await r.initialize();
  }
  runApp(const _App());
  unawaited(_agent());
}

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Column(children: [
              ValueListenableBuilder<String>(valueListenable: _status, builder: (_, s, __) => Padding(padding: const EdgeInsets.all(8), child: Text('G0 phone spike: $s'))),
              SizedBox(
                height: 80,
                child: ValueListenableBuilder<int>(
                  valueListenable: _tick,
                  builder: (_, __, ___) => ListView(children: [for (final l in _lines.skip(_lines.length > 6 ? _lines.length - 6 : 0)) Text(l, style: const TextStyle(fontSize: 10))]),
                ),
              ),
              Expanded(
                child: GridView.count(
                  crossAxisCount: 3,
                  childAspectRatio: 16 / 9,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (var i = 0; i < 9; i++)
                      Container(
                        color: Colors.black,
                        margin: const EdgeInsets.all(1),
                        child: _tile(_grid[i]),
                      ),
                  ],
                ),
              ),
              SizedBox(
                height: 100,
                child: Row(children: [
                  Expanded(child: _tile(_local, mirror: true)),
                  Expanded(child: _tile(_remote)),
                ]),
              ),
            ]),
          ),
        ),
      );
}
