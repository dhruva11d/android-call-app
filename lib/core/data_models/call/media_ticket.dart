import 'package:equatable/equatable.dart';

/// `call.accepted.media`: how to join the media room of this call (PROTOCOL.md section 8).
class MediaTicket extends Equatable {
  const MediaTicket({
    required this.sfuUrl,
    required this.token,
    required this.room,
    required this.publishAs,
    required this.watch,
  });

  factory MediaTicket.fromJson(Map<String, dynamic> j) => MediaTicket(
        sfuUrl: j['sfu_url'] as String,
        token: j['token'] as String,
        room: j['room'] as String,
        publishAs: j['publish_as'] as String,
        watch: [for (final w in j['watch'] as List<dynamic>) w as String],
      );

  final String sfuUrl;

  /// A secret: it is sent in the Authorization header and never printed.
  final String token;
  final String room;
  final String publishAs;
  final List<String> watch;

  @override
  String toString() => 'MediaTicket($room)';

  @override
  List<Object?> get props => [sfuUrl, token, room, publishAs, watch];
}
