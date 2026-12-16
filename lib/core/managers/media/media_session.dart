import '../../data_models/call/media_ticket.dart';

/// The camera, microphone and peer connections of one call, as the call logic sees them.
abstract class MediaSession {
  /// Called with every ticket that arrives. Joining a room this session is already connected to does
  /// nothing: the socket reconnecting must not restart healthy media.
  Future<void> join(MediaTicket ticket, {bool encrypted = false});

  Future<void> leave();
}
