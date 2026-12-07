part of 'media_cubit.dart';

enum MediaStatus {
  off,
  joining,

  /// Sending, and waiting for the other person's media or already receiving it.
  joined,

  /// Failed; another try is on the way.
  retrying,

  /// The camera or microphone is not allowed.
  denied,
}

class MediaState extends Equatable {
  const MediaState({
    this.status = MediaStatus.off,
    this.muted = false,
    this.cameraOff = false,
    this.hasLocal = false,
    this.hasRemote = false,
  });

  final MediaStatus status;
  final bool muted;
  final bool cameraOff;
  final bool hasLocal;
  final bool hasRemote;

  MediaState copyWith({MediaStatus? status, bool? muted, bool? cameraOff, bool? hasLocal, bool? hasRemote}) =>
      MediaState(
        status: status ?? this.status,
        muted: muted ?? this.muted,
        cameraOff: cameraOff ?? this.cameraOff,
        hasLocal: hasLocal ?? this.hasLocal,
        hasRemote: hasRemote ?? this.hasRemote,
      );

  @override
  List<Object?> get props => [status, muted, cameraOff, hasLocal, hasRemote];
}
