import 'package:equatable/equatable.dart';

import 'media_ticket.dart';

class Participant extends Equatable {
  const Participant({
    required this.userId,
    required this.name,
    required this.joined,
    this.seat,
    this.deviceId,
    this.muted = false,
    this.cameraOff = false,
    this.joinedAt,
    this.lost = false,
  });

  factory Participant.fromJson(Map<String, dynamic> j) => Participant(
        userId: j['user_id'] as String,
        name: j['name'] as String,
        joined: j['status'] == 'joined',
        seat: j['seat'] as int?,
        deviceId: j['device_id'] as String?,
        muted: j['muted'] as bool? ?? false,
        cameraOff: j['camera_off'] as bool? ?? false,
        joinedAt: DateTime.tryParse(j['joined_at'] as String? ?? ''),
        lost: j['media'] == 'lost',
      );

  final String userId;
  final String name;

  /// False while the person is still being rung.
  final bool joined;

  /// The person's download line, the same for everybody in the call.
  final int? seat;

  /// The device the person is on. Only in an encrypted call.
  final String? deviceId;
  final bool muted;
  final bool cameraOff;
  final DateTime? joinedAt;

  /// The server is not receiving this person at the moment.
  final bool lost;

  @override
  List<Object?> get props => [userId, name, joined, seat, deviceId, muted, cameraOff, joinedAt, lost];
}

/// `call.participants`, also `hello.ok.open_call` of a group call: the whole truth, newest version wins.
class GroupSnapshot extends Equatable {
  const GroupSnapshot({
    required this.callId,
    required this.version,
    required this.hostId,
    required this.participants,
    this.e2ee = false,
  });

  factory GroupSnapshot.fromJson(Map<String, dynamic> j) => GroupSnapshot(
        callId: (j['call_id'] ?? j['id']) as String,
        version: j['version'] as int,
        hostId: j['host_id'] as String,
        e2ee: j['e2ee'] as bool? ?? false,
        participants: [
          for (final p in j['participants'] as List<dynamic>) Participant.fromJson(p as Map<String, dynamic>),
        ],
      );

  final String callId;
  final int version;
  final String hostId;
  final List<Participant> participants;
  final bool e2ee;

  Participant? of(String userId) {
    for (final p in participants) {
      if (p.userId == userId) return p;
    }
    return null;
  }

  /// Everybody in the call except [me].
  List<Participant> others(String? me) =>
      [for (final p in participants) if (p.joined && p.seat != null && p.userId != me) p];

  @override
  List<Object?> get props => [callId, version, hostId, participants, e2ee];
}

/// `call.accepted.media` of a group call.
class GroupTicket extends Equatable {
  const GroupTicket({required this.sfuUrl, required this.token, required this.room, required this.publishAs});

  factory GroupTicket.fromJson(Map<String, dynamic> j) => GroupTicket(
        sfuUrl: j['sfu_url'] as String,
        token: j['token'] as String,
        room: j['room'] as String,
        publishAs: j['publish_as'] as String,
      );

  final String sfuUrl;

  /// A secret, like [MediaTicket.token].
  final String token;
  final String room;
  final String publishAs;

  /// Sending works as in a 1:1 call, so it takes the same ticket.
  MediaTicket get upload => MediaTicket(sfuUrl: sfuUrl, token: token, room: room, publishAs: publishAs, watch: const []);

  @override
  String toString() => 'GroupTicket($room)';

  @override
  List<Object?> get props => [sfuUrl, token, room, publishAs];
}

enum Tier { full, main, grid, hidden }

/// What this phone wants from one seat.
class Want extends Equatable {
  const Want({required this.seat, required this.tier, this.pinned = false});

  final int seat;
  final Tier tier;
  final bool pinned;

  Map<String, Object?> toJson() => {'seat': seat, 'tier': tier.name, 'pinned': pinned};

  @override
  List<Object?> get props => [seat, tier, pinned];
}
