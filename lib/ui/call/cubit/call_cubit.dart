import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../core/data_models/call/call_data.dart';
import '../../../core/data_models/call/media_ticket.dart';
import '../../../core/data_models/connection/connection.dart';
import '../../../core/data_models/error/app_exceptions.dart';
import '../../../core/events/events_client.dart';
import '../../../core/managers/e2ee/key_manager.dart';
import '../../../core/managers/media/media_session.dart';
import '../../../core/repository/repository.dart';

part 'call_state.dart';

/// Shows the call the server says exists. It has no timers and decides nothing about a call: a tap sends
/// a request, and what appears on screen is the answer.
class CallCubit extends Cubit<CallState> {
  CallCubit({required this.repository, required this.events, required this.media, this.keys}) : super(const CallIdle()) {
    _subscription = events.messages.listen(_onMessage);
  }

  final AppRepository repository;
  final EventsClient events;
  final MediaSession media;
  final KeyManager? keys;

  /// A call that was already going on when this app connected.
  String? _resumed;

  /// The call is going on as a group call, which must start as muted as this one was.
  void Function()? onUpgrade;

  late final StreamSubscription<Map<String, dynamic>> _subscription;
  bool _cancelled = false;

  Future<void> call(Connection peer) async {
    if (state is CallStarting || state is CallOngoing) return;
    _cancelled = false;
    emit(CallStarting(peer));
    // The same id on every try: if only the answer was lost, the server returns the call it already made.
    final id = newRequestId();
    for (var attempt = 0;; attempt++) {
      try {
        final reply = await events.request('call.start', {'to_user_id': peer.id}, id: id);
        _started(peer, reply);
        return;
      } on EventError catch (e) {
        if (!_cancelled) emit(CallIdle(errorCode: errorCodeOf(e)));
        return;
      } on NotOnlineException catch (e) {
        if (attempt > 0 || !await _backOnline()) {
          if (!_cancelled) emit(CallIdle(errorCode: errorCodeOf(e)));
          return;
        }
      }
    }
  }

  void _started(Connection peer, Map<String, dynamic> reply) {
    final callId = reply['call_id'] as String;
    final phase = phaseOf(reply['state'] as String);
    if (_cancelled) {
      // The person gave up before the server answered: cancel the call that now exists.
      events.send('call.cancel', {'call_id': callId, 'id': newRequestId()});
      return;
    }
    final data = CallData(id: callId, phase: phase, incoming: false, peer: peer);
    emit(phase == CallPhase.ended ? CallOver(data, reply['end_reason'] as String?) : CallOngoing(data));
  }

  Future<bool> _backOnline() async {
    if (events.currentStatus == LinkStatus.online) return true;
    try {
      await events.status.firstWhere((s) => s == LinkStatus.online).timeout(events.replyTimeout);
      return true;
    } on TimeoutException {
      return false;
    } on StateError {
      return false;
    }
  }

  Future<void> accept() => _ask('call.accept');

  Future<void> decline() => _ask('call.decline');

  /// The one red button. Which request it sends depends on what the server last said.
  Future<void> hangUp() async {
    final s = state;
    if (s is CallStarting) {
      _cancelled = true;
      emit(const CallIdle());
      return;
    }
    if (s is! CallOngoing) return;
    if (s.call.phase != CallPhase.ringing) return _ask('call.end');
    return _ask(s.call.incoming ? 'call.decline' : 'call.cancel');
  }

  void dismiss() {
    if (state is CallOver || state is CallIdle) emit(const CallIdle());
  }

  /// Called on sign-out: nothing of the previous person's call may stay on screen.
  Future<void> reset() async {
    _cancelled = true;
    keys?.end();
    await media.leave();
    emit(const CallIdle());
  }

  void sendPeerState({required bool muted, required bool cameraOff}) {
    final s = state;
    if (s is CallOngoing) events.send('peer.state', {'call_id': s.call.id, 'muted': muted, 'camera_off': cameraOff});
  }

  /// The media layer asks for this when it must join again, for example after a network change.
  void renewMedia() {
    final s = state;
    if (s is CallOngoing) events.send('call.media', {'call_id': s.call.id, 'id': newRequestId()});
  }

  Future<void> _ask(String type) async {
    final s = state;
    if (s is! CallOngoing) return;
    try {
      // The answer also arrives on the message stream, which is where the screen is updated.
      await events.request(type, {'call_id': s.call.id});
    } on EventError catch (e) {
      if (e.code == 'not_found') {
        await _over(s.call, null);
      } else {
        _notice(s.call.id, errorCodeOf(e));
      }
    } on NotOnlineException catch (e) {
      _notice(s.call.id, errorCodeOf(e));
    }
  }

  void _notice(String callId, String errorCode) {
    final s = state;
    if (s is CallOngoing && s.call.id == callId) emit(CallOngoing(s.call, errorCode: errorCode));
  }

  void _onMessage(Map<String, dynamic> m) {
    // Group calls belong to GroupCubit. A group reply to call.invite can carry this call's id while it is
    // still a 1:1 call.
    if (m['kind'] == 'group' && m['type'] != 'call.participants') return;
    switch (m['type']) {
      case 'hello.ok':
        final open = m['open_call'] as Map<String, dynamic>?;
        // Also the group call that this 1:1 call has just become.
        if (open != null && open.containsKey('participants')) {
          unawaited(_release((open['call_id'] ?? open['id']) as String));
        } else {
          unawaited(_onSnapshot(open));
        }
      case 'call.participants':
        unawaited(_release(m['call_id'] as String));
      case 'call.incoming':
        _onIncoming(m);
      case 'call.state':
        unawaited(_onState(m));
      case 'call.ringing':
        _update(m, (c) => c.copyWith(peerRinging: true));
      case 'peer.state':
        _update(m, (c) => c.copyWith(peerMuted: m['muted'] as bool, peerCameraOff: m['camera_off'] as bool));
      case 'call.accepted':
        final s = state;
        if (s is CallOngoing && s.call.id == m['call_id']) {
          final leader = m['leader_id'] as String?;
          if (m['e2ee'] == true && leader != null) {
            keys?.update(KeyCallInfo(
              callId: s.call.id,
              leaderId: leader,
              others: [Member(userId: s.call.peer.id, deviceId: m['peer_device_id'] as String?)],
              resumed: _resumed == s.call.id,
            ));
          }
          unawaited(media.join(
            MediaTicket.fromJson(m['media'] as Map<String, dynamic>),
            encrypted: m['e2ee'] == true || (keys?.covers(s.call.id) ?? false),
          ));
        }
    }
  }

  /// Somebody was added: the call goes on as a group call, so this screen lets go without ending it.
  Future<void> _release(String callId) async {
    final s = state;
    if (s is! CallOngoing || s.call.id != callId) return;
    onUpgrade?.call(); // before media.leave() forgets whether the person was muted
    emit(const CallIdle());
    await media.leave();
  }

  void _update(Map<String, dynamic> m, CallData Function(CallData) change) {
    final s = state;
    if (s is CallOngoing && s.call.id == m['call_id']) emit(CallOngoing(change(s.call)));
  }

  /// Sent by the server on every connection: it replaces whatever the screen showed.
  Future<void> _onSnapshot(Map<String, dynamic>? open) async {
    final s = state;
    if (s is CallStarting) return; // the retry of call.start will answer
    if (open == null) {
      if (s is CallOngoing) await _endedWhileAway(s.call);
      return;
    }
    final peer = Connection.fromJson(open['peer'] as Map<String, dynamic>);
    final data = CallData(
      id: open['id'] as String,
      phase: phaseOf(open['state'] as String),
      incoming: open['role'] == 'callee',
      peer: peer,
    );
    if (data.phase != CallPhase.ringing && !(s is CallOngoing && s.call.id == data.id)) _resumed = data.id;
    emit(CallOngoing(data));
    if (data.phase == CallPhase.ringing) {
      if (data.incoming) _confirmRinging(data.id);
    } else {
      renewMedia(); // the app may have restarted and have no ticket any more
    }
  }

  Future<void> _endedWhileAway(CallData call) async {
    String? reason;
    try {
      reason = (await repository.getCall(call.id))['end_reason'] as String?;
    } on ApiException {
      reason = null;
    } on NetworkException {
      reason = null;
    } on SignedOutException {
      return;
    }
    if (isClosed) return;
    final now = state;
    if (now is CallOngoing && now.call.id == call.id) await _over(call, reason);
  }

  void _onIncoming(Map<String, dynamic> m) {
    final callId = m['call_id'] as String;
    final s = state;
    // The server allows one call per person, so anything else here is a repeat or arrived late.
    if (s is CallOngoing || s is CallStarting || (s is CallOver && s.call.id == callId)) return;
    final peer = Connection.fromJson(m['from'] as Map<String, dynamic>);
    emit(CallOngoing(CallData(id: callId, phase: CallPhase.ringing, incoming: true, peer: peer)));
    _confirmRinging(callId);
  }

  void _confirmRinging(String callId) => events.send('call.received', {'call_id': callId, 'id': newRequestId()});

  Future<void> _onState(Map<String, dynamic> m) async {
    final s = state;
    // Only the call on screen. Ended is final, so a late message cannot bring a finished call back.
    if (s is! CallOngoing || s.call.id != m['call_id']) return;
    final phase = phaseOf(m['state'] as String);
    if (phase == CallPhase.ended) {
      await _over(s.call, m['end_reason'] as String?);
    } else if (phase != s.call.phase) {
      emit(CallOngoing(s.call.copyWith(phase: phase)));
    }
  }

  Future<void> _over(CallData call, String? reason) async {
    emit(CallOver(call.copyWith(phase: CallPhase.ended), reason));
    keys?.end();
    _resumed = null;
    await media.leave();
  }

  @override
  Future<void> close() async {
    await _subscription.cancel();
    return super.close();
  }
}
