import 'package:flutter/widgets.dart';

/// The media of one group call: the same upload as a 1:1 call, and one download with a line per seat.
abstract class GroupEngine {
  set onFailed(void Function()? handler);

  /// Called when the line of a seat has a picture to show.
  set onSeat(void Function(int seat)? handler);

  Future<void> openLocalMedia({required bool muted, required bool cameraOff});

  Future<String> createPublishOffer();

  Future<void> setPublishAnswer(String sdp);

  Future<String> createDownlinkOffer();

  Future<void> setDownlinkAnswer(String sdp);

  /// Sends only the sizes the server asked for (`media.layers`).
  Future<void> setSendLayers(List<String> need);

  /// Whether what is received comes over TCP, the slower way round a network that blocks UDP.
  Future<bool> usesTcp();

  void setMuted(bool muted);

  void setCameraEnabled(bool enabled);

  Future<void> switchCamera();

  Widget localView();

  Widget seatView(int seat);

  Future<void> close();
}
