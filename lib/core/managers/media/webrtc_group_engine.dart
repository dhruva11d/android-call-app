import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../e2ee/frames.dart';
import 'call_stats.dart';
import 'group_engine.dart';
import 'webrtc_media_engine.dart';

const _seats = 10;

class WebRtcGroupEngine implements GroupEngine {
  WebRtcGroupEngine({FrameTransforms? frames}) : _upload = WebRtcMediaEngine(frames: frames);

  final WebRtcMediaEngine _upload;
  final _renderers = <int, RTCVideoRenderer>{};

  RTCPeerConnection? _downlink;
  void Function()? _onFailed;
  void Function(int seat)? _onSeat;
  bool _closed = false;

  @override
  set onFailed(void Function()? handler) {
    _onFailed = handler;
    _upload.onFailed = handler;
  }

  @override
  set onSeat(void Function(int seat)? handler) => _onSeat = handler;

  @override
  Future<void> openLocalMedia({required bool muted, required bool cameraOff}) =>
      _upload.openLocalMedia(muted: muted, cameraOff: cameraOff);

  @override
  Future<String> createPublishOffer() => _upload.createPublishOffer();

  @override
  Future<void> setPublishAnswer(String sdp) => _upload.setPublishAnswer(sdp);

  @override
  Future<bool> usesTcp() async => connectionPath(await statRows(_downlink)) == 'tcp';

  @override
  Future<String> createDownlinkOffer() async {
    final pc = _downlink = await _upload.connection('downlink', onFailed: () => _onFailed?.call());
    pc.onTrack = _onTrack;
    // Ten voices, then ten pictures: the server fills the lines in this order and never renegotiates.
    for (final kind in [RTCRtpMediaType.RTCRtpMediaTypeAudio, RTCRtpMediaType.RTCRtpMediaTypeVideo]) {
      for (var i = 0; i < _seats; i++) {
        final line =
            await pc.addTransceiver(kind: kind, init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly));
        await _upload.decrypting(pc, line, kind == RTCRtpMediaType.RTCRtpMediaTypeVideo ? 'video' : 'audio', 'seat:$i');
      }
    }
    return _upload.offer(pc);
  }

  /// Voices play by themselves; only pictures need a renderer. The server names each line's stream "seatN".
  Future<void> _onTrack(RTCTrackEvent event) async {
    if (_closed || event.track.kind != 'video' || event.streams.isEmpty) return;
    final id = event.streams.first.id;
    final seat = id.startsWith('seat') ? int.tryParse(id.substring(4)) : null;
    if (seat == null || _renderers.containsKey(seat)) return;
    final renderer = _renderers[seat] = RTCVideoRenderer();
    await renderer.initialize();
    if (_closed) return;
    await renderer.setSrcObject(stream: event.streams.first, trackId: event.track.id);
    _onSeat?.call(seat);
  }

  @override
  Future<void> setDownlinkAnswer(String sdp) => _downlink!.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));

  @override
  Future<void> setSendLayers(List<String> need) => _upload.setSendLayers(need);

  @override
  void setMuted(bool muted) => _upload.setMuted(muted);

  @override
  void setCameraEnabled(bool enabled) => _upload.setCameraEnabled(enabled);

  @override
  Future<void> switchCamera() => _upload.switchCamera();

  @override
  Widget localView() => _upload.localView();

  @override
  Widget seatView(int seat) {
    final renderer = _renderers[seat];
    if (renderer == null) return const SizedBox.expand();
    // RTCVideoView reads the picture size only when it is built, so it is rebuilt when the renderer changes.
    return ValueListenableBuilder<RTCVideoValue>(
      valueListenable: renderer,
      builder: (_, _, _) => RTCVideoView(renderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final renderer in _renderers.values) {
      renderer.srcObject = null;
      await renderer.dispose();
    }
    _renderers.clear();
    await _upload.close();
  }
}
