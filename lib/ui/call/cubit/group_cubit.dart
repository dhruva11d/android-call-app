import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';

import '../../../core/data_models/call/group_call.dart';
import '../../../core/data_models/error/app_exceptions.dart';
import '../../../core/events/events_client.dart';
import '../../../core/logger/logger.dart';
import '../../../core/managers/e2ee/key_manager.dart';
import '../../../core/managers/media/group_engine.dart';
import '../../../core/managers/media/group_layout.dart';
import '../../../core/managers/media/media_engine.dart';
import '../../../core/managers/media/sfu_client.dart';
import 'media_cubit.dart';

part 'group_state.dart';

/// Shows the group call the server says this person is in, and keeps its media. Like CallCubit it decides
/// nothing about the call: a tap sends a request and the screen shows the answer.
class GroupCubit extends Cubit<GroupState> {
  GroupCubit({
    required this.events,
    required this.sfu,
    required this.createEngine,
    required this.me,
    this.keys,
    DateTime Function()? now,
    this.retryAfter = const Duration(seconds: 2),
    this.wantGap = const Duration(milliseconds: 250),
  })  : _now = now ?? DateTime.now,
        super(const GroupState()) {
    _subscription = events.messages.listen(_onMessage);
  }

  final EventsClient events;
  final SfuClient sfu;
  final GroupEngine Function(bool encrypted) createEngine;
  final KeyManager? keys;

  /// A call this app took over while it was going on.
  String? _resumed;

  /// This person's user id.
  final String? Function() me;
  final Duration retryAfter;
  final Duration wantGap;
  final DateTime Function() _now;

  late final StreamSubscription<Map<String, dynamic>> _subscription;
  GroupEngine? _engine;
  GroupTicket? _ticket;
  String _downlinkId = '';
  int _generation = 0;
  List<String>? _need;
  int _lastSeq = 0;

  /// Calls this phone has left. A snapshot sent before the server heard of it must not bring one back.
  final _gone = <String>{};
  final _spoke = <String, int>{};
  String _lastWant = '';
  bool _wantQueued = false;
  Timer? _retry;
  Timer? _tick;
  Timer? _wantTimer;

  Widget? get localView => state.hasLocal ? _engine?.localView() : null;

  Widget? seatView(int seat) => state.pictures.contains(seat) ? _engine?.seatView(seat) : null;

  String? get _callId => switch (state.call) {
        GroupIn c => c.callId,
        GroupIncoming c => c.callId,
        _ => null,
      };

  // ---- what the person does ----

  Future<void> start(List<String> userIds) async {
    if (state.busy) return;
    try {
      final reply = await events.request('call.start', {'to_user_ids': userIds});
      final callId = reply['call_id'] as String;
      if (reply['state'] == 'ended') {
        emit(state.copyWith(call: GroupOver(reply['end_reason'] as String?)));
        return;
      }
      emit(state.copyWith(call: GroupIn(callId, someBusy: (reply['busy'] as List<dynamic>?)?.isNotEmpty ?? false)));
      _startTick();
    } on EventError catch (e) {
      emit(state.copyWith(call: GroupIdle(errorCode: errorCodeOf(e))));
    } on NotOnlineException catch (e) {
      emit(state.copyWith(call: GroupIdle(errorCode: errorCodeOf(e))));
    }
  }

  /// [text] is a whole join link or just the part after "#".
  Future<void> joinLink(String text) async {
    if (state.busy) return;
    final code = text.substring(text.indexOf('#') + 1).trim();
    final dot = code.indexOf('.');
    if (dot <= 0 || dot == code.length - 1) {
      emit(state.copyWith(call: const GroupIdle(errorCode: 'link_invalid')));
      return;
    }
    final callId = code.substring(0, dot).toLowerCase();
    try {
      await events.request('call.join', {'call_id': callId, 'link_token': code.substring(dot + 1)});
    } on EventError catch (e) {
      emit(state.copyWith(call: GroupIdle(errorCode: errorCodeOf(e))));
      return;
    } on NotOnlineException catch (e) {
      emit(state.copyWith(call: GroupIdle(errorCode: errorCodeOf(e))));
      return;
    }
    _gone.remove(callId);
    if (_callId != callId) {
      emit(state.copyWith(call: GroupIn(callId)));
      _startTick();
    }
  }

  // ---- what only the host can do; the server checks it ----

  Future<void> remove(String userId) => _ask('call.remove', {'user_id': userId});

  Future<void> endForAll() => _ask('call.end_all', const {});

  /// [action] is "on", "reset" or "off".
  Future<void> setLink(String action) async {
    final reply = await _ask('call.link', {'action': action});
    if (reply == null) return;
    final link = reply['link'] as String?;
    emit(state.copyWith(invite: () => link == null ? null : InviteLink(link, url: reply['url'] as String?)));
  }

  void closeInvite() => emit(state.copyWith(invite: () => null));

  Future<Map<String, dynamic>?> _ask(String type, Map<String, Object?> fields) async {
    final callId = _callId;
    if (callId == null) return null;
    try {
      return await events.request(type, {'call_id': callId, ...fields});
    } on EventError catch (e) {
      _refused(errorCodeOf(e));
    } on NotOnlineException catch (e) {
      _refused(errorCodeOf(e));
    }
    return null;
  }

  /// Adds people to the call [callId], which may still be a 1:1 call.
  Future<void> invite(String callId, List<String> userIds) async {
    for (final userId in userIds) {
      try {
        final reply = await events.request('call.invite', {'call_id': callId, 'user_id': userId});
        final call = state.call;
        if ((reply['busy'] as List<dynamic>?)?.isNotEmpty ?? false) {
          if (call is GroupIn) emit(state.copyWith(call: call.copyWith(someBusy: true)));
        }
      } on EventError catch (e) {
        return _refused(errorCodeOf(e));
      } on NotOnlineException catch (e) {
        return _refused(errorCodeOf(e));
      }
    }
  }

  void _refused(String errorCode) {
    final call = state.call;
    emit(state.copyWith(call: call is GroupIn ? call.copyWith(errorCode: errorCode) : GroupIdle(errorCode: errorCode)));
  }

  Future<void> accept() async {
    final call = state.call;
    if (call is! GroupIncoming) return;
    emit(state.copyWith(call: GroupIn(call.callId)));
    _startTick();
    try {
      await events.request('call.accept', {'call_id': call.callId});
    } on EventError catch (e) {
      await _stopWith(GroupIdle(errorCode: errorCodeOf(e)));
    } on NotOnlineException catch (e) {
      await _stopWith(GroupIdle(errorCode: errorCodeOf(e)));
    }
  }

  Future<void> decline() async {
    final call = state.call;
    if (call is! GroupIncoming) return;
    _gone.add(call.callId);
    events.send('call.decline', {'call_id': call.callId, 'id': newRequestId()});
    emit(state.copyWith(call: const GroupIdle()));
  }

  /// Also works with no line: the server drops whoever stops sending.
  Future<void> leave() async {
    final callId = _callId;
    if (callId != null) {
      _gone.add(callId);
      events.send('call.leave', {'call_id': callId, 'id': newRequestId()});
    }
    await _stopWith(const GroupIdle());
  }

  void dismiss() {
    if (state.call is GroupOver || state.call is GroupIdle) emit(state.copyWith(call: const GroupIdle()));
  }

  /// Called on sign-out: nothing of the previous person's call may stay on screen.
  Future<void> reset() => _stopWith(const GroupIdle());

  /// Keeps the choices of the 1:1 call that has become this one.
  void carryOver({required bool muted, required bool cameraOff}) {
    _engine?.setMuted(muted);
    _engine?.setCameraEnabled(!cameraOff);
    emit(state.copyWith(muted: muted, cameraOff: cameraOff));
  }

  void toggleMute() {
    final muted = !state.muted;
    _engine?.setMuted(muted);
    emit(state.copyWith(muted: muted));
    _sendPeerState();
  }

  void toggleCamera() {
    final cameraOff = !state.cameraOff;
    _engine?.setCameraEnabled(!cameraOff);
    emit(state.copyWith(cameraOff: cameraOff));
    _sendPeerState();
  }

  Future<void> switchCamera() async => _engine?.switchCamera();

  void togglePin(String userId) {
    emit(state.copyWith(pinned: () => state.pinned == userId ? null : userId, showAll: false));
    _relayout();
  }

  void setShowAll(bool showAll) {
    emit(state.copyWith(showAll: showAll));
    _relayout();
  }

  void retryMedia() {
    final callId = _callId;
    if (callId != null) events.send('call.media', {'call_id': callId, 'id': newRequestId()});
  }

  // ---- what the server says ----

  void _onMessage(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'hello.ok':
        emit(state.copyWith(enabled: (m['server_caps'] as List<dynamic>?)?.contains('group') ?? false));
        final open = m['open_call'] as Map<String, dynamic>?;
        _gone.clear(); // the server's word on reconnecting is newer than anything remembered
        if (open != null && open.containsKey('participants')) {
          unawaited(_adopt(GroupSnapshot.fromJson(open)));
        } else if (_callId != null) {
          unawaited(_over(null));
        }
      case 'call.incoming':
        if (m['kind'] != 'group' || state.busy) return;
        final callId = m['call_id'] as String;
        _gone.remove(callId);
        emit(state.copyWith(
          call: GroupIncoming(
            callId: callId,
            from: (m['from'] as Map<String, dynamic>)['display_name'] as String,
            others: m['others_count'] as int? ?? 0,
          ),
        ));
        _confirmRinging(callId);
      case 'call.participants':
        _onParticipants(GroupSnapshot.fromJson(m));
      case 'call.accepted':
        if (m['kind'] == 'group' && m['media'] != null && m['call_id'] == _callId) {
          unawaited(_join(
            GroupTicket.fromJson(m['media'] as Map<String, dynamic>),
            encrypted: m['e2ee'] == true || (keys?.covers(_callId!) ?? false),
          ));
        }
      case 'call.state':
        if (m['kind'] == 'group' && m['state'] == 'ended' && m['call_id'] == _callId) {
          unawaited(_over(m['end_reason'] as String?));
        }
      case 'call.removed':
        if (m['call_id'] == _callId) unawaited(_over('removed'));
      case 'call.speaking':
        final seq = m['seq'] as int? ?? 0;
        if (m['call_id'] != _callId || seq <= _lastSeq) return;
        _lastSeq = seq;
        emit(state.copyWith(
          dominant: () => m['dominant'] as String?,
          active: [for (final id in m['active'] as List<dynamic>? ?? const []) id as String],
        ));
        _relayout();
      case 'media.layers':
        if (m['call_id'] != _callId) return;
        _need = [for (final rid in m['need'] as List<dynamic>? ?? const []) rid as String];
        unawaited(_applyLayers());
    }
  }

  void _confirmRinging(String callId) => events.send('call.received', {'call_id': callId, 'id': newRequestId()});

  void _onParticipants(GroupSnapshot snapshot) {
    if (_gone.contains(snapshot.callId) || !(snapshot.of(me() ?? '')?.joined ?? false)) return;
    final call = state.call;
    if (call is GroupIn && call.callId == snapshot.callId) {
      final seen = call.snapshot;
      if (seen == null || snapshot.version > seen.version) _apply(snapshot);
    } else if (call is! GroupIn) {
      // A 1:1 call that somebody was added to, or a call accepted on the way here.
      emit(state.copyWith(call: GroupIn(snapshot.callId)));
      _startTick();
      _apply(snapshot);
    }
  }

  /// The call as the server has it when the phone connects: it replaces whatever was on screen.
  Future<void> _adopt(GroupSnapshot open) async {
    final mine = open.of(me() ?? '');
    if (mine == null) return;
    if (mine.joined) {
      final call = state.call;
      if (call is! GroupIn || call.callId != open.callId) {
        await _stopWith(GroupIn(open.callId));
        _startTick();
        _resumed = open.callId;
      }
      _apply(open);
      retryMedia(); // the app may have restarted and have no ticket any more
    } else {
      emit(state.copyWith(
        call: GroupIncoming(
          callId: open.callId,
          from: open.of(open.hostId)?.name ?? '',
          others: open.participants.length - 1,
        ),
      ));
      _confirmRinging(open.callId);
    }
  }

  void _apply(GroupSnapshot snapshot) {
    final call = state.call;
    if (call is! GroupIn) return;
    emit(state.copyWith(call: call.copyWith(snapshot: snapshot)));
    if (snapshot.e2ee) {
      keys?.update(KeyCallInfo(
        callId: snapshot.callId,
        leaderId: snapshot.hostId,
        others: [for (final p in snapshot.others(me())) Member(userId: p.userId, deviceId: p.deviceId, seat: p.seat)],
        resumed: _resumed == snapshot.callId,
      ));
    }
    _relayout();
  }

  Future<void> _over(String? reason) {
    final callId = _callId;
    if (callId != null) _gone.add(callId);
    return _stopWith(GroupOver(reason));
  }

  // ---- layout and what to ask for ----

  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _relayout());
  }

  void _relayout() {
    final call = state.call;
    if (call is! GroupIn || call.snapshot == null) return;
    final now = _now().millisecondsSinceEpoch;
    for (final id in state.active) {
      _spoke[id] = now;
    }
    final view = layout(
      people: [
        for (final p in call.snapshot!.others(me()))
          LayoutPerson(
              id: p.userId,
              joinedAt: p.joinedAt?.millisecondsSinceEpoch ?? 0,
              seat: p.seat!,
              lastSpokeAt: _spoke[p.userId] ?? 0),
      ],
      before: state.view,
      pinned: state.pinned,
      dominant: state.dominant,
      active: state.active,
      now: now,
    );
    emit(state.copyWith(view: view));
    _sendWant();
    unawaited(_readPath());
  }

  Future<void> _readPath() async {
    final generation = _generation;
    final engine = _engine;
    if (engine == null) return;
    bool limited;
    try {
      limited = await engine.usesTcp();
    } catch (_) {
      return; // the connection was closed while it was being read
    }
    if (!isClosed && generation == _generation && limited != state.limited) emit(state.copyWith(limited: limited));
  }

  List<Want> _wanted() {
    final call = state.call;
    if (call is! GroupIn || call.snapshot == null) return const [];
    final others = call.snapshot!.others(me());
    return [
      for (final p in others)
        Want(
          seat: p.seat!,
          tier: state.showAll
              ? Tier.grid
              : !state.view.visible.contains(p.userId)
                  ? Tier.hidden
                  : others.length == 1
                      ? Tier.full
                      : Tier.main,
          pinned: p.userId == state.pinned,
        ),
    ];
  }

  /// At most one list per [wantGap]: the server takes five a second.
  void _sendWant() {
    final ticket = _ticket;
    if (_downlinkId.isEmpty || ticket == null || _wantQueued) return;
    final want = _wanted();
    final key = [for (final w in want) '${w.seat}:${w.tier.name}:${w.pinned}'].join(',');
    if (key == _lastWant) return;
    _wantQueued = true;
    _lastWant = key;
    unawaited(sfu.want(ticket, _downlinkId, want).catchError((Object _) {
      _lastWant = ''; // asked again at the next tick
    }));
    _wantTimer = Timer(wantGap, () {
      _wantQueued = false;
      _sendWant();
    });
  }

  // ---- media ----

  Future<void> _join(GroupTicket ticket, {required bool encrypted}) async {
    final healthy = state.media == MediaStatus.joining || state.media == MediaStatus.joined;
    if (_ticket?.room == ticket.room && healthy) return;
    final generation = ++_generation;
    bool stale() => generation != _generation || isClosed;
    _retry?.cancel();
    await _closeEngine();
    if (stale()) return;
    _ticket = ticket;
    final engine = _engine = createEngine(encrypted);
    engine.onFailed = () => _failed(generation);
    engine.onSeat = (seat) {
      if (!stale()) emit(state.copyWith(pictures: {...state.pictures, seat}));
    };
    emit(state.copyWith(media: MediaStatus.joining, hasLocal: false, pictures: const {}));
    try {
      await engine.openLocalMedia(muted: state.muted, cameraOff: state.cameraOff);
      if (stale()) return;
      emit(state.copyWith(hasLocal: true));

      final offer = await engine.createPublishOffer();
      if (stale()) return;
      final answer = await sfu.publish(ticket.upload, offer);
      if (stale()) return;
      await engine.setPublishAnswer(answer);
      if (stale()) return;
      await _applyLayers();

      final downOffer = await engine.createDownlinkOffer();
      if (stale()) return;
      final down = await sfu.openDownlink(ticket, downOffer);
      if (stale()) return;
      await engine.setDownlinkAnswer(down.answerSdp);
      if (stale()) return;
      _downlinkId = down.id;
      _lastWant = '';
      emit(state.copyWith(media: MediaStatus.joined));
      _relayout();
      _sendPeerState();
    } on MediaPermissionException {
      if (stale()) return;
      await _closeEngine();
      emit(state.copyWith(media: MediaStatus.denied, hasLocal: false));
    } catch (e) {
      // Anything from the network or the WebRTC library: all are answered the same way, by joining again.
      Logger.log(tag: LogTag.media, message: 'group join failed: ${e.runtimeType}');
      _failed(generation);
    }
  }

  Future<void> _applyLayers() async {
    final need = _need;
    if (need == null) return;
    try {
      await _engine?.setSendLayers(need);
    } catch (e) {
      // The call works with every size being sent, so this must not stop it.
      Logger.log(tag: LogTag.media, message: 'layers not set: ${e.runtimeType}');
    }
  }

  void _sendPeerState() {
    final callId = _callId;
    if (callId != null && state.media == MediaStatus.joined) {
      events.send('peer.state', {'call_id': callId, 'muted': state.muted, 'camera_off': state.cameraOff});
    }
  }

  void _failed(int generation) {
    if (generation != _generation || isClosed) return;
    _generation++;
    emit(state.copyWith(media: MediaStatus.retrying));
    _retry?.cancel();
    _retry = Timer(retryAfter, retryMedia);
  }

  Future<void> _closeEngine() async {
    final engine = _engine;
    _engine = null;
    _downlinkId = '';
    await engine?.close();
  }

  void _stopTimers() {
    _generation++;
    _retry?.cancel();
    _tick?.cancel();
    _wantTimer?.cancel();
    _wantQueued = false;
  }

  /// Ends the media of the current call and shows [call].
  Future<void> _stopWith(GroupCall call) async {
    // Not while nothing was going on: a 1:1 call that is becoming this one has the keys.
    if (call is! GroupIn && (_ticket != null || state.call is GroupIn)) keys?.end();
    _resumed = null;
    _stopTimers();
    _ticket = null;
    _need = null;
    _lastSeq = 0;
    _spoke.clear();
    final going = call is GroupIn;
    // The views go away before the renderers behind them are disposed.
    emit(GroupState(
        enabled: state.enabled, call: call, muted: going && state.muted, cameraOff: going && state.cameraOff));
    await _closeEngine();
  }

  @override
  Future<void> close() async {
    _stopTimers();
    await _subscription.cancel();
    await _closeEngine();
    return super.close();
  }
}
