import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:call_app/core/data_models/call/device_key.dart';
import 'package:call_app/core/events/events_client.dart';
import 'package:call_app/core/managers/e2ee/envelope.dart';
import 'package:call_app/core/managers/e2ee/frames.dart';
import 'package:call_app/core/managers/e2ee/key_manager.dart';
import 'package:call_app/core/managers/e2ee/key_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:webcrypto/webcrypto.dart';

// A copy of the server repository's testdata/e2ee_vectors.json.
final vectors = jsonDecode(File('test/e2ee_vectors.json').readAsStringSync()) as Map<String, dynamic>;

String b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

class FakeTimers implements KeyTimers {
  DateTime now = DateTime.utc(2026);
  final _due = <({DateTime at, Duration? gap, void Function() run, Object id})>[];

  @override
  Cancel after(Duration wait, void Function() run) => _add(wait, null, run);

  @override
  Cancel every(Duration gap, void Function() run) => _add(gap, gap, run);

  Cancel _add(Duration wait, Duration? gap, void Function() run) {
    final id = Object();
    _due.add((at: now.add(wait), gap: gap, run: run, id: id));
    return () => _due.removeWhere((t) => t.id == id);
  }

  void advance(Duration by) {
    final end = now.add(by);
    while (true) {
      final ready = [for (final t in _due) if (!t.at.isAfter(end)) t]..sort((a, b) => a.at.compareTo(b.at));
      if (ready.isEmpty) break;
      final t = ready.first;
      _due.remove(t);
      now = t.at;
      if (t.gap != null) _due.add((at: t.at.add(t.gap!), gap: t.gap, run: t.run, id: t.id));
      t.run();
    }
    now = end;
  }
}

class FakeFrames implements FrameKeys {
  final log = <String>[];
  final keys = <int, List<int>>{};
  int? sending;
  final _reports = StreamController<FrameReport>.broadcast(sync: true);

  @override
  Stream<FrameReport> get reports => _reports.stream;

  void report(FrameReport report) => _reports.add(report);

  @override
  void install(int index, Uint8List material) {
    log.add('install $index');
    keys[index] = material;
  }

  @override
  void use(int index) {
    log.add('use $index');
    sending = index;
  }

  @override
  void drop(int index) {
    log.add('drop $index');
    keys.remove(index);
  }

  @override
  void reset() {
    log.add('reset');
    keys.clear();
    sending = null;
  }
}

class MemoryPins implements Pins {
  final all = <String, List<String>>{};

  @override
  Future<List<String>> known(String userId) async => all[userId] ?? [];

  @override
  Future<void> add(String userId, String fingerprint) async => (all[userId] ??= []).add(fingerprint);
}

class MemoryCalls implements CallMemory {
  final all = <String, int>{};

  @override
  int? epoch(String callId) => all[callId];

  @override
  void note(String callId, int epoch) => all[callId] = epoch;
}

class FakeEvents extends EventsClient {
  FakeEvents(this.onSend)
      : super(url: Uri.parse('ws://test'), accessToken: () async => '', stillSignedIn: () async => true);

  final void Function(String type, Map<String, Object?> fields) onSend;
  final incoming = StreamController<Map<String, dynamic>>.broadcast(sync: true);

  @override
  Stream<Map<String, dynamic>> get messages => incoming.stream;

  @override
  void send(String type, Map<String, Object?> fields) => onSend(type, fields);
}

class Phone {
  Phone(this.world, this.userId, this.id) {
    events = FakeEvents((type, fields) => world.relay(this, type, fields));
    manager = KeyManager(
      events: events,
      identity: () async => id,
      keysOf: world.keysOf,
      pins: pins,
      memory: world.memories[userId] ??= MemoryCalls(),
      frames: frames,
      me: () => userId,
      timers: world.timers,
      now: () => world.timers.now,
    );
  }

  final World world;
  final String userId;
  final Identity id;
  final frames = FakeFrames();
  final pins = MemoryPins();
  late final FakeEvents events;
  late final KeyManager manager;
}

/// A small server: it relays call.key messages between phones, as the real one does.
class World {
  final timers = FakeTimers();
  final phones = <String, Phone>{};
  String leader = 'asha';

  /// Device keys the server hands out beside, or in place of, the real ones.
  final extra = <String, List<Identity>>{};

  /// What each phone keeps across a restart of the app.
  final memories = <String, MemoryCalls>{};
  final delivered = <({String to, Map<String, dynamic> message})>[];
  bool silent = false;

  /// The same phone with the app started again: same device keys and storage, nothing in memory.
  Phone restart(String userId) {
    final old = phones[userId]!;
    old.manager.end();
    return phones[userId] = Phone(this, userId, old.id);
  }
  final replaced = <String, Identity>{};

  Future<Phone> phone(String userId) async => phones[userId] = Phone(this, userId, await newIdentity('dev-$userId'));

  Future<List<DeviceKey>> keysOf(String userId) async {
    final real = replaced[userId] ?? phones[userId]?.id;
    return [
      for (final id in [if (real != null) real, ...?extra[userId]])
        DeviceKey(deviceId: id.deviceId, ecdhPublic: base64Encode(id.ecdhPublic), signPublic: base64Encode(id.signPublic)),
    ];
  }

  void relay(Phone from, String type, Map<String, Object?> fields) {
    final callId = fields['call_id'];
    if (silent || (phones.containsKey(from.userId) && phones[from.userId] != from)) return;
    if (type == 'call.key.send') {
      // Through JSON, as on the wire.
      final sent = jsonDecode(jsonEncode(fields)) as Map<String, dynamic>;
      for (final to in sent['to'] as List<dynamic>) {
        for (final p in phones.values) {
          if (p.id.deviceId != (to as Map<String, dynamic>)['device_id']) continue;
          final message = <String, dynamic>{
            'type': 'call.key',
            'call_id': callId,
            'epoch': sent['epoch'],
            'from_device': from.id.deviceId,
            'from_user_id': from.userId,
            'envelope': to['envelope'],
          };
          delivered.add((to: p.userId, message: message));
          p.events.incoming.add(message);
        }
      }
    } else if (type == 'call.key.request') {
      for (final p in phones.values) {
        if (p == from || (fields['again'] != true && p.userId != leader)) continue;
        p.events.incoming.add({'type': 'call.key.needed', 'call_id': callId, 'device_id': from.id.deviceId, 'user_id': from.userId});
      }
    }
  }

  /// Tells every phone in [who] that exactly [who] are in the call.
  Future<void> inCall(List<String> who, {bool resumed = false}) async {
    for (final userId in who) {
      phones[userId]!.manager.update(KeyCallInfo(
        callId: 'call-1',
        leaderId: leader,
        others: [for (final o in who) if (o != userId) Member(userId: o, deviceId: 'dev-$o', seat: who.indexOf(o))],
        resumed: resumed,
      ));
    }
    await settle();
  }

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      for (final p in phones.values) {
        await p.manager.idle();
      }
      await Future<void>.delayed(Duration.zero);
    }
  }
}

void main() {
  group('key envelope', () {
    test('opens the shared vector only for its route', () async {
      final v = vectors['envelope'] as Map<String, dynamic>;
      final public = base64Decode((v['recipient'] as Map<String, dynamic>)['public'] as String);
      final mine = await EcdhPrivateKey.importJsonWebKey({
        'kty': 'EC',
        'crv': 'P-256',
        'd': b64url(base64Decode((v['recipient'] as Map<String, dynamic>)['d'] as String)),
        'x': b64url(public.sublist(1, 33)),
        'y': b64url(public.sublist(33)),
      }, EllipticCurve.p256);
      final sender = base64Decode((v['sender_sign'] as Map<String, dynamic>)['public'] as String);
      KeyRoute route({int? epoch, String? to}) => KeyRoute(
          callId: v['call_id'] as String,
          epoch: epoch ?? v['epoch'] as int,
          from: v['from_device'] as String,
          to: to ?? v['to_device'] as String);

      expect(await openEnvelope(route(), v['sealed'], mine, sender), base64Decode(v['call_key'] as String));
      expect(await openEnvelope(route(epoch: 8), v['sealed'], mine, sender), isNull);
      expect(await openEnvelope(route(to: v['from_device'] as String), v['sealed'], mine, sender), isNull);
    });

    test('round trips, and refuses another sender and garbage', () async {
      final a = await newIdentity('a'), b = await newIdentity('b'), other = await newIdentity('c');
      const route = KeyRoute(callId: 'call', epoch: 1, from: 'a', to: 'b');
      final key = randomBytes(32);
      final envelope = (await seal(route, b.ecdhPublic, a.sign, key)).toJson();
      expect(await openEnvelope(route, envelope, b.ecdh, a.signPublic), key);
      expect(await openEnvelope(route, envelope, b.ecdh, other.signPublic), isNull);
      expect(await openEnvelope(route, {'ciphertext': 5}, b.ecdh, a.signPublic), isNull);
      expect(await openEnvelope(route, null, b.ecdh, a.signPublic), isNull);
    });

    test('makes the shared fingerprints and security code', () async {
      final v = vectors['security_code'] as Map<String, dynamic>;
      final prints = <String>[];
      for (final d in (v['devices'] as List<dynamic>).cast<Map<String, dynamic>>()) {
        final print = await fingerprint(base64Decode(d['ecdh_public'] as String), base64Decode(d['sign_public'] as String));
        expect(print, d['fingerprint']);
        prints.add(print);
      }
      expect(await securityCode(v['call_id'] as String, prints), v['code']);
      expect(await securityCode(v['call_id'] as String, prints.reversed.toList()), v['code']);
    });

    test('the frame salt is the shared one', () {
      expect(frameSalt, vectors['app_salt']);
    });
  });

  group('key manager', () {
    late World world;
    late Phone asha, ben, cara;

    setUp(() async {
      world = World();
      asha = await world.phone('asha');
      ben = await world.phone('ben');
      cara = await world.phone('cara');
    });

    test('everybody gets the leader\'s key and sees the same code', () async {
      await world.inCall(['asha', 'ben', 'cara']);
      expect(asha.frames.keys[0], hasLength(32));
      expect(ben.frames.keys[0], asha.frames.keys[0]);
      expect(cara.frames.keys[0], asha.frames.keys[0]);
      expect(asha.manager.state.code, isNotNull);
      expect(ben.manager.state.code, asha.manager.state.code);
      expect(cara.manager.state.code, asha.manager.state.code);
    });

    test('the lock needs a sent frame and an opened frame from every person', () async {
      await world.inCall(['asha', 'ben', 'cara']);
      expect(asha.manager.state.status, LockStatus.securing);
      asha.frames.report(const FrameReport(sent: 5, received: {'seat:1': (ok: 5, bad: 0)}));
      expect(asha.manager.state.status, LockStatus.securing);
      asha.frames.report(const FrameReport(received: {'seat:2': (ok: 1, bad: 0)}));
      expect(asha.manager.state.status, LockStatus.encrypted);
    });

    test('frames that cannot be opened for 2 s are said so', () async {
      await world.inCall(['asha', 'ben']);
      ben.frames.report(const FrameReport(sent: 5, received: {'peer': (ok: 0, bad: 9)}));
      expect(ben.manager.state.status, LockStatus.securing);
      world.timers.advance(const Duration(seconds: 2));
      ben.frames.report(const FrameReport(received: {'peer': (ok: 0, bad: 9)}));
      expect(ben.manager.state.status, LockStatus.cannotDecrypt);
      expect(ben.manager.state.cannot, ['asha']);
      ben.frames.report(const FrameReport(received: {'peer': (ok: 3, bad: 0)}));
      expect(ben.manager.state.status, LockStatus.encrypted);
    });

    test('good video does not hide voice that cannot be opened', () async {
      await world.inCall(['asha', 'ben']);
      ben.frames.report(const FrameReport(sent: 5, received: {'peer|audio': (ok: 0, bad: 25), 'peer|video': (ok: 5, bad: 0)}));
      expect(ben.manager.state.status, LockStatus.securing);
      world.timers.advance(const Duration(seconds: 2));
      ben.frames.report(const FrameReport(received: {'peer|audio': (ok: 0, bad: 25), 'peer|video': (ok: 5, bad: 0)}));
      expect(ben.manager.state.status, LockStatus.cannotDecrypt);
      ben.frames.report(const FrameReport(received: {'peer|audio': (ok: 25, bad: 0)}));
      expect(ben.manager.state.status, LockStatus.encrypted);
    });

    test('a person leaving makes a new key, used after the delay, which they never get', () async {
      await world.inCall(['asha', 'ben', 'cara']);
      final first = asha.frames.keys[0];
      await world.inCall(['asha', 'ben']);
      expect(asha.frames.keys[1], isNot(first));
      expect(ben.frames.keys[1], asha.frames.keys[1]);
      expect(cara.frames.keys.containsKey(1), isFalse);
      expect(asha.frames.sending, 0);
      world.timers.advance(switchDelay);
      expect(asha.frames.sending, 1);
      expect(ben.frames.sending, 1);
      world.timers.advance(keepOld);
      expect(ben.frames.keys.containsKey(0), isFalse);
    });

    test('somebody who joins later gets the key in use, without a new one', () async {
      await world.inCall(['asha', 'ben']);
      await world.inCall(['asha', 'ben', 'cara']);
      expect(cara.frames.keys[0], asha.frames.keys[0]);
      expect(asha.frames.keys.keys, [0]);
    });

    test('a key from somebody who is not the leader does not replace the key in use', () async {
      await world.inCall(['asha', 'ben', 'cara']);
      const route = KeyRoute(callId: 'call-1', epoch: 5, from: 'dev-cara', to: 'dev-ben');
      final envelope = await seal(route, ben.id.ecdhPublic, cara.id.sign, randomBytes(32));
      ben.events.incoming.add({
        'type': 'call.key', 'call_id': 'call-1', 'epoch': 5,
        'from_device': 'dev-cara', 'from_user_id': 'cara', 'envelope': envelope.toJson(),
      });
      await world.settle();
      expect(ben.frames.keys.containsKey(5), isFalse);
    });

    test('no key is taken from somebody who is not in the call, whatever the server delivers', () async {
      final evil = await newIdentity('dev-evil');
      world.extra['evil'] = [evil];
      ben.manager.update(const KeyCallInfo(
          callId: 'call-1', leaderId: 'asha', others: [Member(userId: 'asha', deviceId: 'dev-asha', seat: 0)]));
      await world.settle();
      const route = KeyRoute(callId: 'call-1', epoch: 5, from: 'dev-evil', to: 'dev-ben');
      final envelope = await seal(route, ben.id.ecdhPublic, evil.sign, randomBytes(32));
      ben.events.incoming.add({
        'type': 'call.key', 'call_id': 'call-1', 'epoch': 5,
        'from_device': 'dev-evil', 'from_user_id': 'evil', 'envelope': envelope.toJson(),
      });
      await world.settle();
      expect(ben.frames.keys, isEmpty);
    });

    test('the key goes to nobody but the device that is in the call', () async {
      await world.inCall(['asha', 'ben']);
      final receivers = <Object?>[];
      final added = await newIdentity('dev-added-by-the-server');
      world.extra['ben'] = [added];
      world.phones['spy'] = Phone(world, 'spy', added);
      world.phones['spy']!.events.incoming.stream.listen((m) => receivers.add(m['type']));
      asha.events.incoming.add({
        'type': 'call.key.needed', 'call_id': 'call-1', 'user_id': 'ben', 'device_id': 'dev-added-by-the-server',
      });
      await world.settle();
      expect(receivers, isEmpty);
    });

    test('a key signed by a new key of a person already seen is flagged', () async {
      ben.manager.update(const KeyCallInfo(
          callId: 'call-1', leaderId: 'asha', others: [Member(userId: 'asha', deviceId: 'dev-asha', seat: 0)]));
      await world.settle();
      expect(ben.pins.all['asha'], hasLength(1));
      final swapped = await newIdentity('dev-asha');
      world.replaced['asha'] = swapped;
      const route = KeyRoute(callId: 'call-1', epoch: 0, from: 'dev-asha', to: 'dev-ben');
      final envelope = await seal(route, ben.id.ecdhPublic, swapped.sign, randomBytes(32));
      ben.events.incoming.add({
        'type': 'call.key', 'call_id': 'call-1', 'epoch': 0,
        'from_device': 'dev-asha', 'from_user_id': 'asha', 'envelope': envelope.toJson(),
      });
      await world.settle();
      expect(ben.manager.state.status, LockStatus.unverified);
      expect(ben.manager.state.changed, ['asha']);
    });

    test('an old key replayed after a restart is not taken: somebody who was removed still holds it', () async {
      await world.inCall(['asha', 'ben', 'cara']);
      final recorded = world.delivered.firstWhere((d) => d.to == 'ben' && d.message['epoch'] == 0).message;
      await world.inCall(['asha', 'ben']);
      world.timers.advance(switchDelay);
      world.silent = true;
      final again = world.restart('ben');
      again.manager.update(const KeyCallInfo(
          callId: 'call-1', leaderId: 'asha', resumed: true, others: [Member(userId: 'asha', deviceId: 'dev-asha', seat: 0)]));
      await world.settle();
      again.events.incoming.add(recorded);
      await world.settle();
      expect(again.frames.keys, isEmpty);

      world.silent = false;
      world.timers.advance(const Duration(milliseconds: 2500));
      await world.settle();
      expect(again.frames.keys[1], asha.frames.keys[1]);
    });

    test('a call that was encrypted is still known to be after a restart', () async {
      await world.inCall(['asha', 'ben']);
      final again = world.restart('ben');
      expect(again.manager.covers('call-1'), isTrue);
      expect(again.manager.covers('some-other-call'), isFalse);
    });

    test('a host that restarts and hears nothing in time makes a key the others will take', () async {
      await world.inCall(['asha', 'ben', 'cara']);
      await world.inCall(['asha', 'ben']);
      world.timers.advance(switchDelay);
      world.silent = true;
      final again = world.restart('asha');
      again.manager.update(const KeyCallInfo(
          callId: 'call-1', leaderId: 'asha', resumed: true, others: [Member(userId: 'ben', deviceId: 'dev-ben', seat: 1)]));
      await world.settle();
      world.silent = false;
      world.timers.advance(const Duration(milliseconds: 2500));
      await world.settle();
      expect(again.frames.keys[2], hasLength(32));
      expect(ben.frames.keys[2], again.frames.keys[2]);
    });

    test('a new host makes a fresh key', () async {
      await world.inCall(['asha', 'ben', 'cara']);
      world.leader = 'ben';
      await world.inCall(['ben', 'cara']);
      expect(ben.frames.keys[1], isNotNull);
      expect(cara.frames.keys[1], ben.frames.keys[1]);
    });

    test('a different key than last time is flagged until the person goes on', () async {
      ben.pins.all['asha'] = ['some-older-fingerprint'];
      await world.inCall(['asha', 'ben']);
      expect(ben.manager.state.status, LockStatus.unverified);
      expect(ben.manager.state.changed, ['asha']);
      ben.manager.accept();
      await world.settle();
      expect(ben.manager.state.status, LockStatus.securing);
    });

    test('the end of the call forgets the key', () async {
      await world.inCall(['asha', 'ben']);
      expect(asha.manager.covers('call-1'), isTrue);
      asha.manager.end();
      expect(asha.frames.log.last, 'reset');
      expect(asha.manager.covers('call-1'), isTrue);
      expect(asha.manager.state, const Lock());
    });
  });

  group('frame meter', () {
    LineSample line(String kind, CryptoHealth health, int packets, [int frames = 0, bool sending = false]) =>
        LineSample(line: kind, sending: sending, kind: kind, id: 'seat:1', health: health, packets: packets, frames: frames);

    test('a video line counts only frames that were decoded', () {
      final meter = FrameMeter();
      expect(meter.read([line('video', CryptoHealth.ok, 40, 0)]).received, isEmpty);
      expect(meter.read([line('video', CryptoHealth.ok, 80, 12)]).received['seat:1|video'], (ok: 12, bad: 0));
    });

    test('an old Ok proves nothing while nothing arrives', () {
      final meter = FrameMeter();
      meter.read([line('video', CryptoHealth.ok, 80, 12)]);
      expect(meter.read([line('video', CryptoHealth.ok, 80, 12)]).received, isEmpty);
    });

    test('a voice line counts only after more packets than may fail unreported', () {
      final meter = FrameMeter();
      expect(meter.read([line('audio', CryptoHealth.ok, 10)]).received, isEmpty);
      expect(meter.read([line('audio', CryptoHealth.ok, 30)]).received['seat:1|audio'], (ok: 20, bad: 0));
    });

    test('a voice line that went silent has to prove itself again', () {
      final meter = FrameMeter();
      meter.read([line('audio', CryptoHealth.ok, 30)]);
      for (var i = 0; i < 3; i++) {
        meter.read([line('audio', CryptoHealth.ok, 30)]);
      }
      expect(meter.read([line('audio', CryptoHealth.ok, 38)]).received, isEmpty);
    });

    test('packets on a failing line are bad', () {
      final meter = FrameMeter();
      expect(meter.read([line('audio', CryptoHealth.failing, 25)]).received['seat:1|audio'], (ok: 0, bad: 25));
    });

    test('sent counts only while the encryptor says Ok', () {
      final meter = FrameMeter();
      expect(meter.read([line('video', CryptoHealth.unknown, 10, 0, true)]).sent, 0);
      expect(meter.read([line('video', CryptoHealth.ok, 25, 0, true)]).sent, 15);
    });

    test('a line reads only its own track from the statistics', () {
      final sample = sampleOf(Object(), [
        (type: 'inbound-rtp', values: {'kind': 'video', 'trackIdentifier': 'a', 'packetsReceived': 7, 'framesDecoded': 3}),
        (type: 'inbound-rtp', values: {'kind': 'video', 'trackIdentifier': 'b', 'packetsReceived': 99, 'framesDecoded': 50}),
        (type: 'outbound-rtp', values: {'kind': 'video', 'packetsSent': 1000}),
      ], sending: false, kind: 'video', id: 'seat:0', trackId: 'a', state: FrameCryptorState.FrameCryptorStateOk);
      expect((sample.packets, sample.frames, sample.health), (7, 3, CryptoHealth.ok));
    });
  });
}
