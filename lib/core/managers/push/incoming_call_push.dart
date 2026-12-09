import 'package:equatable/equatable.dart';

/// The push the server sends for a new call (docs/PROTOCOL.md section 9 in the server repository).
class IncomingCallPush extends Equatable {
  const IncomingCallPush({required this.callId, required this.callerName, required this.expiresAt});

  final String callId;
  final String callerName;
  final DateTime expiresAt;

  /// Null for anything that is not a usable incoming call that is still ringing. The data comes from the
  /// network, so nothing in it is trusted to have the right shape.
  static IncomingCallPush? tryParse(Map<String, dynamic> data, DateTime now) {
    if (data['type'] != 'incoming_call') return null;
    final callId = data['call_id'];
    final name = data['caller_name'];
    final expires = data['expires_at'];
    if (callId is! String || callId.isEmpty || callId.length > 64) return null;
    if (name is! String || name.trim().isEmpty) return null;
    if (expires is! String) return null;
    final expiresAt = DateTime.tryParse(expires);
    if (expiresAt == null || !expiresAt.isAfter(now)) return null;
    final trimmed = name.trim();
    return IncomingCallPush(
      callId: callId,
      callerName: trimmed.length > _longestName ? trimmed.substring(0, _longestName) : trimmed,
      expiresAt: expiresAt,
    );
  }

  Duration timeLeft(DateTime now) => expiresAt.difference(now);

  static const _longestName = 60;

  @override
  List<Object?> get props => [callId, callerName, expiresAt];
}
