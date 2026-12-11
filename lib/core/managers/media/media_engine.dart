import 'package:flutter/widgets.dart';

/// The camera or microphone could not be opened. Trying again would not help.
class MediaPermissionException implements Exception {
  const MediaPermissionException();
}

/// The WebRTC work of one join. The app uses `WebRtcMediaEngine`; tests use a fake.
abstract class MediaEngine {
  /// Called when a peer connection fails and the join must be redone.
  set onFailed(void Function()? handler);

  /// Called when the first picture or sound from the other person arrives.
  set onRemoteMedia(void Function()? handler);

  Future<void> openLocalMedia({required bool muted, required bool cameraOff});

  /// The offers are returned only after ICE gathering, because the server takes one message, not a trickle.
  Future<String> createPublishOffer();

  Future<void> setPublishAnswer(String sdp);

  Future<String> createSubscribeOffer();

  Future<void> setSubscribeAnswer(String sdp);

  void setMuted(bool muted);

  void setCameraEnabled(bool enabled);

  Future<void> switchCamera();

  /// Lines for the on-screen statistics panel.
  Future<List<String>> stats();

  Widget localView();

  Widget remoteView();

  Future<void> close();
}
