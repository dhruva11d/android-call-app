import 'package:equatable/equatable.dart';

/// The data of the server's push for a new call (PROTOCOL.md section 9).
class IncomingCallPush extends Equatable {
  const IncomingCallPush({required this.callId, required this.callerName, required this.expiresAt});

  final String callId;
  final String callerName;
  final DateTime expiresAt;

  /// Null for anything that is not a call that is still ringing. The data comes from the
  /// network, so nothing in it is trusted to have the right shape.
  static IncomingCallPush? tryParse(Map<String, dynamic> data, DateTime now) {
    if (data['type'] != 'incoming_call') return null;
    final callId = _callId(data);
    final name = _callerName(data);
    final expires = data['expires_at'];
    if (callId == null || name == null || expires is! String) return null;
    final expiresAt = DateTime.tryParse(expires);
    if (expiresAt == null || !expiresAt.isAfter(now)) return null;
    return IncomingCallPush(callId: callId, callerName: name, expiresAt: expiresAt);
  }

  Duration timeLeft(DateTime now) => expiresAt.difference(now);

  @override
  List<Object?> get props => [callId, callerName, expiresAt];
}

/// The data of the server's push for a ring that ended without an answer.
class CancelledCallPush extends Equatable {
  const CancelledCallPush({required this.callId, required this.callerName});

  final String callId;
  final String callerName;

  static CancelledCallPush? tryParse(Map<String, dynamic> data) {
    if (data['type'] != 'cancel_call') return null;
    final callId = _callId(data);
    final name = _callerName(data);
    if (callId == null || name == null) return null;
    return CancelledCallPush(callId: callId, callerName: name);
  }

  @override
  List<Object?> get props => [callId, callerName];
}

const _longestName = 60;

String? _callId(Map<String, dynamic> data) {
  final id = data['call_id'];
  return id is String && id.isNotEmpty && id.length <= 64 ? id : null;
}

String? _callerName(Map<String, dynamic> data) {
  final name = data['caller_name'];
  if (name is! String || name.trim().isEmpty) return null;
  final trimmed = name.trim();
  return trimmed.length > _longestName ? trimmed.substring(0, _longestName) : trimmed;
}
