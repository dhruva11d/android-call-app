import 'package:equatable/equatable.dart';

import '../connection/connection.dart';

/// The server's states (PROTOCOL.md section 4). The app never invents one.
enum CallPhase { ringing, connecting, active, reconnecting, ended }

CallPhase phaseOf(String name) => CallPhase.values.byName(name);

class CallData extends Equatable {
  const CallData({
    required this.id,
    required this.phase,
    required this.incoming,
    required this.peer,
    this.peerRinging = false,
    this.peerMuted = false,
    this.peerCameraOff = false,
  });

  final String id;
  final CallPhase phase;
  final bool incoming;
  final Connection peer;
  final bool peerRinging;
  final bool peerMuted;
  final bool peerCameraOff;

  CallData copyWith({CallPhase? phase, bool? peerRinging, bool? peerMuted, bool? peerCameraOff}) => CallData(
        id: id,
        phase: phase ?? this.phase,
        incoming: incoming,
        peer: peer,
        peerRinging: peerRinging ?? this.peerRinging,
        peerMuted: peerMuted ?? this.peerMuted,
        peerCameraOff: peerCameraOff ?? this.peerCameraOff,
      );

  @override
  List<Object?> get props => [id, phase, incoming, peer, peerRinging, peerMuted, peerCameraOff];
}
