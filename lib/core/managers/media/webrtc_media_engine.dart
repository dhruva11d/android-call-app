import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../logger/logger.dart';
import 'audio_sdp.dart';
import 'call_stats.dart';
import 'media_engine.dart';

const _sizes = [
  (rid: 'q', scale: 4.0, bitrate: 150000),
  (rid: 'h', scale: 2.0, bitrate: 500000),
  (rid: 'f', scale: 1.0, bitrate: 1500000),
];

class WebRtcMediaEngine implements MediaEngine {
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  final _stats = CallStatsReader();

  MediaStream? _local;
  RTCPeerConnection? _publisher;
  RTCPeerConnection? _subscriber;
  RTCRtpSender? _videoSender;
  void Function()? _onFailed;
  void Function()? _onRemoteMedia;
  bool _closed = false;

  @override
  set onFailed(void Function()? handler) => _onFailed = handler;

  @override
  set onRemoteMedia(void Function()? handler) => _onRemoteMedia = handler;

  @override
  Future<void> openLocalMedia({required bool muted, required bool cameraOff}) async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
    try {
      _local = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': {'facingMode': 'user', 'width': 1280, 'height': 720, 'frameRate': 30},
      });
    } catch (e) {
      // The plugin reports a refused permission as a plain string, so there is no type to match.
      Logger.log(tag: LogTag.media, message: 'camera or microphone refused: ${e.runtimeType}');
      throw const MediaPermissionException();
    }
    _localRenderer.srcObject = _local;
    setMuted(muted);
    setCameraEnabled(!cameraOff);
    await Helper.setSpeakerphoneOn(true);
  }

  @override
  Future<String> createPublishOffer() async {
    final pc = _publisher = await connection('publisher');
    final stream = _local!;
    final audio = await pc.addTransceiver(
      track: stream.getAudioTracks().first,
      kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly, streams: [stream]),
    );
    await _preferRedundantAudio(audio);
    final video = await pc.addTransceiver(
      track: stream.getVideoTracks().first,
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(
        direction: TransceiverDirection.SendOnly,
        streams: [stream],
        // Three sizes of the same picture, lowest first; the server forwards the one a viewer can take.
        sendEncodings: [
          for (final e in _sizes) RTCRtpEncoding(rid: e.rid, scaleResolutionDownBy: e.scale, maxBitrate: e.bitrate),
        ],
      ),
    );
    await _preferVp8(video);
    await _preferSmoothMotion(video.sender);
    _videoSender = video.sender;
    return offer(pc);
  }

  /// Each voice packet then carries the one before it too, so one lost packet is not heard.
  Future<void> _preferRedundantAudio(RTCRtpTransceiver transceiver) async {
    try {
      final codecs = (await getRtpSenderCapabilities('audio')).codecs ?? [];
      final red = [for (final c in codecs) if (c.mimeType.toLowerCase() == 'audio/red') c];
      if (red.isEmpty) return;
      await transceiver.setCodecPreferences([...red, ...codecs.where((c) => !red.contains(c))]);
    } catch (e) {
      // The call works without it, so it must not stop the join.
      Logger.log(tag: LogTag.media, message: 'redundant audio not set: ${e.runtimeType}');
    }
  }

  /// On a busy phone or a weak link a softer picture is better than a jerky one.
  Future<void> _preferSmoothMotion(RTCRtpSender sender) async {
    try {
      final parameters = sender.parameters;
      parameters.degradationPreference = RTCDegradationPreference.MAINTAIN_FRAMERATE;
      await sender.setParameters(parameters);
    } catch (e) {
      // The call works without it, so it must not stop the join.
      Logger.log(tag: LogTag.media, message: 'frame rate preference not set: ${e.runtimeType}');
    }
  }

  /// Phone hardware H.264 encoders often cannot send simulcast; the software VP8 encoder can.
  Future<void> _preferVp8(RTCRtpTransceiver transceiver) async {
    final codecs = (await getRtpSenderCapabilities('video')).codecs ?? [];
    final vp8 = [for (final c in codecs) if (c.mimeType.toLowerCase() == 'video/vp8') c];
    if (vp8.isEmpty) return;
    await transceiver.setCodecPreferences([...vp8, ...codecs.where((c) => !vp8.contains(c))]);
  }

  @override
  Future<void> setPublishAnswer(String sdp) => _publisher!.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));

  @override
  Future<String> createSubscribeOffer() async {
    final pc = _subscriber = await connection('subscriber');
    pc.onTrack = (event) {
      if (_closed || event.streams.isEmpty) return;
      _remoteRenderer.srcObject = event.streams.first;
      _onRemoteMedia?.call();
    };
    for (final kind in [RTCRtpMediaType.RTCRtpMediaTypeVideo, RTCRtpMediaType.RTCRtpMediaTypeAudio]) {
      await pc.addTransceiver(kind: kind, init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly));
    }
    return offer(pc);
  }

  @override
  Future<void> setSubscribeAnswer(String sdp) =>
      _subscriber!.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));

  /// Turns upload sizes off and on. The plugin writes whatever an encoding holds, so each size is repeated.
  Future<void> setSendLayers(List<String> need) async {
    await _videoSender?.setParameters(RTCRtpParameters(encodings: [
      for (final e in _sizes)
        RTCRtpEncoding(
            rid: e.rid, active: need.contains(e.rid), scaleResolutionDownBy: e.scale, maxBitrate: e.bitrate),
    ]));
  }

  Future<RTCPeerConnection> connection(String name, {void Function()? onFailed}) async {
    final pc = await createPeerConnection({'sdpSemantics': 'unified-plan'});
    pc.onConnectionState = (state) {
      Logger.log(tag: LogTag.media, message: '$name ${state.name}');
      if (!_closed && state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) (onFailed ?? _onFailed)?.call();
    };
    return pc;
  }

  Future<String> offer(RTCPeerConnection pc) async {
    final gathered = Completer<void>();
    pc.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete && !gathered.isCompleted) gathered.complete();
    };
    final created = await pc.createOffer();
    await pc.setLocalDescription(RTCSessionDescription(askForAudioResends(created.sdp!), created.type));
    // Whatever has been found after 3 s is used: one slow network interface must not stall the call.
    await gathered.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    return (await pc.getLocalDescription())!.sdp!;
  }

  @override
  void setMuted(bool muted) {
    for (final track in _local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
  }

  @override
  void setCameraEnabled(bool enabled) {
    for (final track in _local?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = enabled;
    }
  }

  @override
  Future<void> switchCamera() async {
    final tracks = _local?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (tracks.isNotEmpty) await Helper.switchCamera(tracks.first);
  }

  @override
  Future<List<String>> stats() async {
    if (_closed) return const [];
    return _stats.read(await _rows(_publisher), await _rows(_subscriber), DateTime.now());
  }

  Future<List<StatRow>> _rows(RTCPeerConnection? pc) async =>
      [for (final r in await pc?.getStats() ?? <StatsReport>[]) (type: r.type, values: r.values)];

  @override
  Widget localView() =>
      RTCVideoView(_localRenderer, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover);

  @override
  Widget remoteView() => RTCVideoView(_remoteRenderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _localRenderer.srcObject = null;
    _remoteRenderer.srcObject = null;
    // Stopping the tracks is what turns the camera light off.
    for (final track in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      await track.stop();
    }
    await _local?.dispose();
    await _publisher?.close();
    await _subscriber?.close();
    await _localRenderer.dispose();
    await _remoteRenderer.dispose();
  }
}
