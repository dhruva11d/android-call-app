import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../data_models/call/device_key.dart';
import '../../events/events_client.dart';
import '../../logger/logger.dart';
import 'envelope.dart';
import 'frames.dart';
import 'key_store.dart';

/// [none]: not an encrypted call. [encrypted] is shown only for what this app itself has seen (16 section 4.4).
enum LockStatus { none, securing, encrypted, unverified, cannotDecrypt }

class Lock extends Equatable {
  const Lock({this.status = LockStatus.none, this.cannot = const [], this.changed = const [], this.code});

  final LockStatus status;

  /// People whose frames cannot be opened.
  final List<String> cannot;

  /// People whose security key is not the one seen before.
  final List<String> changed;
  final String? code;

  @override
  List<Object?> get props => [status, cannot, changed, code];
}

class Member {
  const Member({required this.userId, this.deviceId, this.seat});

  final String userId;
  final String? deviceId;
  final int? seat;
}

class KeyCallInfo {
  const KeyCallInfo({required this.callId, required this.leaderId, required this.others, this.resumed = false});

  final String callId;

  /// Who makes the keys: the host, or the caller of a 1:1 call.
  final String leaderId;

  /// Everybody else who is in.
  final List<Member> others;

  /// This app took over a call that was already going on, so others may hold a key.
  final bool resumed;
}

typedef Cancel = void Function();

abstract class KeyTimers {
  Cancel after(Duration wait, void Function() run);

  Cancel every(Duration gap, void Function() run);
}

class SystemKeyTimers implements KeyTimers {
  const SystemKeyTimers();

  @override
  Cancel after(Duration wait, void Function() run) => Timer(wait, run).cancel;

  @override
  Cancel every(Duration gap, void Function() run) => Timer.periodic(gap, (_) => run()).cancel;
}

/// A new key is installed at once and used this much later, so every receiver has it first (decision E-6).
const switchDelay = Duration(seconds: 1);
const keepOld = Duration(seconds: 10);
const answerWait = Duration(seconds: 2);
const _failAfter = Duration(seconds: 2);
const _forgetFailure = Duration(seconds: 5);
const _askAgain = [Duration(seconds: 2), Duration(seconds: 4), Duration(seconds: 8), Duration(seconds: 12)];

/// Keeps the key of the encrypted call this phone is in, and says what the lock shows. The key lives only in
/// memory and is never logged. The rules are the same as the web app's key manager.
class KeyManager extends Cubit<Lock> {
  KeyManager({
    required this.events,
    required this.identity,
    required this.keysOf,
    required this.pins,
    required this.memory,
    required this.frames,
    required this.me,
    this.timers = const SystemKeyTimers(),
    DateTime Function()? now,
  })  : _now = now ?? DateTime.now,
        super(const Lock()) {
    _messages = events.messages.listen((m) {
      if (m['type'] == 'call.key') _run(() => _receive(m));
      if (m['type'] == 'call.key.needed') _run(() => _answer(m));
    });
    _reports = frames.reports.listen(_report);
  }

  final EventsClient events;
  final Future<Identity?> Function() identity;
  final Future<List<DeviceKey>> Function(String userId) keysOf;
  final Pins pins;
  final CallMemory memory;
  final FrameKeys frames;
  final String? Function() me;
  final KeyTimers timers;
  final DateTime Function() _now;

  late final StreamSubscription<Map<String, dynamic>> _messages;
  late final StreamSubscription<FrameReport> _reports;

  String? _callId;
  KeyCallInfo? _call;
  ({int epoch, Uint8List material})? _key;
  bool _sent = false;
  final _opened = <String>{};
  /// Lines that cannot be opened at the moment, keyed "userId|kind".
  final _bad = <String, ({DateTime since, DateTime last})>{};
  final _reasked = <String>{};
  final _changed = <String, String>{};
  String? _code;
  final _deviceKeys = <String, DeviceKey>{};

  /// A key message that came before this app knew the call or its new leader.
  Map<String, dynamic>? _held;
  int _asked = 0;

  /// This app makes the keys now, but first asks whether somebody holds the one in use.
  bool _waiting = false;
  final _stops = <Cancel>[];
  Cancel? _stopAsk;
  Cancel? _stopSwitch;
  int _generation = 0;
  Future<void> _queue = Future.value();

  /// Whether [callId] was ever known here to be encrypted, also before a restart of the app. Such a call stays
  /// encrypted whatever a later message says: the server must not be able to switch encryption off.
  bool covers(String callId) => _callId == callId || memory.epoch(callId) != null;

  /// Called with every snapshot or ticket of an encrypted call.
  void update(KeyCallInfo info) {
    if (_callId != null && _callId != info.callId) end();
    _callId = info.callId;
    if (memory.epoch(info.callId) == null) memory.note(info.callId, -1);
    _run(() => _apply(info));
  }

  /// The call is over or left: the key is forgotten.
  void end() {
    _generation++;
    for (final stop in _stops) {
      stop();
    }
    _stops.clear();
    _stopAsk?.call();
    _stopSwitch?.call();
    if (_callId != null) frames.reset();
    _callId = null;
    _call = null;
    _key = null;
    _sent = false;
    _asked = 0;
    _waiting = false;
    _code = null;
    _held = null;
    _opened.clear();
    _bad.clear();
    _reasked.clear();
    _changed.clear();
    _deviceKeys.clear();
    if (!isClosed) emit(const Lock());
  }

  /// The person has seen that a security key changed and goes on.
  void accept() => _run(() async {
        for (final entry in _changed.entries.toList()) {
          await pins.add(entry.key, entry.value);
        }
        _changed.clear();
        _publish();
      });

  void _run(Future<void> Function() work) {
    final generation = _generation;
    _queue = _queue.then((_) => generation == _generation ? work() : null).catchError((Object e) {
      Logger.log(tag: LogTag.media, message: 'encryption: ${e.runtimeType}');
    });
  }

  /// Completes when the work queued so far is done; for tests.
  Future<void> idle() => _queue;

  Future<void> _apply(KeyCallInfo info) async {
    final before = _call;
    _call = info;
    if (before == null) _stops.add(timers.every(const Duration(milliseconds: 500), _publish));
    bool isIn(List<Member> people, String userId) => people.any((o) => o.userId == userId);
    for (final gone in before?.others.where((o) => !isIn(info.others, o.userId)) ?? const <Member>[]) {
      _opened.remove(gone.userId);
      _bad.removeWhere((line, _) => line.startsWith('${gone.userId}|'));
      _changed.remove(gone.userId);
    }
    _publish();

    final leader = info.leaderId == me();
    if (_key == null) {
      await _takeHeld();
      final promoted = before != null && before.leaderId != info.leaderId;
      if (_key == null && leader) {
        // An app that takes over a call, or a new host that never got the key: somebody may hold one.
        final others = info.others.isNotEmpty;
        if (others && !_waiting && (promoted || (info.resumed && before == null))) {
          _waiting = true;
          _ask();
          _stops.add(timers.after(answerWait, () => _run(() async {
                if (_key == null) await _newKey(_unused(info.callId));
              })));
        } else if (!_waiting || !others) {
          await _newKey(_unused(info.callId));
        }
      } else if (_key == null && (before == null || promoted)) {
        _ask();
      }
    } else if (leader && before != null) {
      final left = before.others.any((o) => !isIn(info.others, o.userId));
      if (left || before.leaderId != info.leaderId) {
        await _newKey(_key!.epoch + 1);
      } else {
        await _sendKey([
          for (final o in info.others)
            if (!before.others.any((b) => b.userId == o.userId && b.deviceId == o.deviceId)) o,
        ]);
      }
    } else if (_held != null && _held!['from_user_id'] == info.leaderId) {
      await _takeHeld();
    }
    await _verify();
  }

  Future<void> _takeHeld() async {
    final held = _held;
    if (held == null) return;
    _held = null;
    await _receive(held);
  }

  /// The first key number above every one seen in this call: others refuse a new key with an old number.
  int _unused(String callId) => (memory.epoch(callId) ?? -1) + 1;

  Future<void> _newKey(int epoch) async {
    _install(epoch, randomBytes(32));
    await _sendKey(_call?.others ?? const []);
  }

  void _install(int epoch, Uint8List material) {
    final previous = _key;
    _key = (epoch: epoch, material: material);
    final call = _call;
    if (call != null) memory.note(call.callId, epoch);
    _waiting = false;
    final index = epoch % 16;
    frames.install(index, material);
    _stopSwitch?.call();
    _stopAsk?.call();
    if (previous == null) {
      frames.use(index);
    } else {
      _stopSwitch = timers.after(switchDelay, () => frames.use(index));
      _stops.add(timers.after(switchDelay + keepOld, () => frames.drop(previous.epoch % 16)));
    }
    _publish();
  }

  Future<DeviceKey?> _deviceKey(String userId, String deviceId, {bool fresh = false}) async {
    final at = '$userId|$deviceId';
    if (!_deviceKeys.containsKey(at) || fresh) {
      for (final key in await keysOf(userId)) {
        _deviceKeys['$userId|${key.deviceId}'] = key;
      }
    }
    return _deviceKeys[at];
  }

  Future<void> _sendKey(List<Member> members) async {
    final call = _call;
    final key = _key;
    final mine = await identity();
    if (call == null || key == null || mine == null) return;
    final to = <Map<String, Object?>>[];
    for (final member in members) {
      final deviceId = member.deviceId;
      if (deviceId == null) continue; // away: it asks when it is back
      final theirs = await _deviceKey(member.userId, deviceId);
      if (theirs == null) continue;
      final route = KeyRoute(callId: call.callId, epoch: key.epoch, from: mine.deviceId, to: deviceId);
      final envelope = await seal(route, base64Decode(theirs.ecdhPublic), mine.sign, key.material);
      to.add({'device_id': deviceId, 'envelope': envelope.toJson()});
    }
    if (to.isNotEmpty && identical(_call, call)) {
      events.send('call.key.send', {'call_id': call.callId, 'epoch': key.epoch, 'to': to});
    }
  }

  /// Whether this person is in the call with this device. The security code and the pinned keys cover exactly
  /// these, so a key is given to and taken from nobody else: the server names senders and askers, and it is not
  /// trusted.
  bool _isIn(KeyCallInfo call, Object? userId, Object? deviceId) =>
      deviceId != null && call.others.any((o) => o.userId == userId && o.deviceId == deviceId);

  Future<void> _answer(Map<String, dynamic> m) async {
    final call = _call;
    final userId = m['user_id'], deviceId = m['device_id'];
    if (call == null || m['call_id'] != call.callId || _key == null || userId is! String || deviceId is! String) return;
    if (!_isIn(call, userId, deviceId)) return;
    await _sendKey([Member(userId: userId, deviceId: deviceId)]);
    await _verify();
  }

  Future<void> _receive(Map<String, dynamic> m) async {
    final call = _call;
    if (call == null || m['call_id'] != call.callId) {
      _held = m;
      return;
    }
    final mine = await identity();
    final epoch = m['epoch'], fromDevice = m['from_device'], fromUser = m['from_user_id'];
    if (mine == null || epoch is! int || fromDevice is! String || fromUser is! String) return;
    final held = _key;
    // Without a key (a restarted app) the remembered number decides: an older key may be known to somebody removed.
    if (held != null ? epoch <= held.epoch : epoch < (memory.epoch(call.callId) ?? -1)) return;
    if ((held != null && fromUser != call.leaderId) || !_isIn(call, fromUser, fromDevice)) {
      _held = m; // the snapshot naming the new host or this person's device may still be on its way
      return;
    }
    final route = KeyRoute(callId: call.callId, epoch: epoch, from: fromDevice, to: mine.deviceId);
    Uint8List? material;
    for (final fresh in [false, true]) {
      final theirs = await _deviceKey(fromUser, fromDevice, fresh: fresh);
      if (theirs != null) {
        material = await openEnvelope(route, m['envelope'], mine.ecdh, base64Decode(theirs.signPublic));
      }
      if (material != null) break;
    }
    final now = _call;
    if (material == null || now == null || now.callId != call.callId || _callId != call.callId) return;
    final takingOver = _waiting && now.leaderId == me();
    _install(epoch, material);
    // Whoever made that key is no longer the host: a new one, as after any change of host.
    if (takingOver) await _newKey(epoch + 1);
    // Opening it may have fetched a new public key for the sender, which has to be compared with the pinned one.
    await _verify();
  }

  void _ask() {
    final call = _call;
    if (call == null || _key != null) return;
    events.send('call.key.request', {'call_id': call.callId, 'id': newRequestId(), 'again': _asked > 0});
    final wait = _askAgain[_asked < _askAgain.length ? _asked : _askAgain.length - 1];
    _asked++;
    _stopAsk?.call();
    _stopAsk = timers.after(wait, _ask);
  }

  /// Remembers each person's key, notices a changed one and makes the security code.
  Future<void> _verify() async {
    final call = _call;
    final mine = await identity();
    if (call == null || mine == null) return;
    final prints = [await fingerprint(mine.ecdhPublic, mine.signPublic)];
    var complete = true;
    for (final member in call.others) {
      final key = member.deviceId == null ? null : await _deviceKey(member.userId, member.deviceId!);
      if (key == null) {
        complete = false;
        continue;
      }
      final print = await fingerprint(base64Decode(key.ecdhPublic), base64Decode(key.signPublic));
      prints.add(print);
      final known = await pins.known(member.userId);
      if (!identical(_call, call)) return;
      if (known.isEmpty) {
        await pins.add(member.userId, print);
      } else if (!known.contains(print)) {
        _changed[member.userId] = print;
      }
    }
    // With a device missing the code would differ from the others' for no bad reason, so none is shown.
    final code = complete && call.others.isNotEmpty ? await securityCode(call.callId, prints) : null;
    if (!identical(_call, call)) return;
    _code = code;
    _publish();
  }

  void _report(FrameReport report) {
    final call = _call;
    if (call == null) return;
    if (report.sent > 0) _sent = true;
    final now = _now();
    for (final entry in report.received.entries) {
      final parts = entry.key.split('|');
      final id = parts.first;
      final Member? person;
      if (id.startsWith('seat:')) {
        final seat = int.tryParse(id.substring(5));
        person = call.others.where((o) => o.seat == seat).firstOrNull;
      } else {
        person = call.others.firstOrNull;
      }
      if (person == null) continue;
      final line = '${person.userId}|${parts.length > 1 ? parts[1] : ''}';
      if (entry.value.ok > 0) {
        _opened.add(person.userId);
        _bad.remove(line);
        if (!_bad.keys.any((l) => l.startsWith('${person!.userId}|'))) _reasked.remove(person.userId);
      } else if (entry.value.bad > 0) {
        _bad[line] = (since: _bad[line]?.since ?? now, last: now);
      }
    }
    _publish();
  }

  void _publish() {
    final call = _call;
    if (call == null || isClosed) return;
    final now = _now();
    _bad.removeWhere((_, f) => now.difference(f.last) > _forgetFailure);
    final cannot = {
      for (final e in _bad.entries)
        if (now.difference(e.value.since) >= _failAfter) e.key.split('|').first,
    }.toList();
    final fresh = [for (final id in cannot) if (!_reasked.contains(id)) id];
    if (fresh.isNotEmpty) {
      // The key may be the wrong one: asked for once more.
      _reasked.addAll(fresh);
      events.send('call.key.request', {'call_id': call.callId, 'id': newRequestId(), 'again': true});
    }
    final failing = {for (final line in _bad.keys) line.split('|').first};
    final all =
        call.others.isNotEmpty && call.others.every((o) => _opened.contains(o.userId) && !failing.contains(o.userId));
    final status = cannot.isNotEmpty
        ? LockStatus.cannotDecrypt
        : _changed.isNotEmpty
            ? LockStatus.unverified
            : _key != null && _sent && all
                ? LockStatus.encrypted
                : LockStatus.securing;
    final next = Lock(status: status, cannot: cannot, changed: _changed.keys.toList(), code: _code);
    if (next != state) emit(next);
  }

  @override
  Future<void> close() async {
    end();
    await _messages.cancel();
    await _reports.cancel();
    return super.close();
  }
}
