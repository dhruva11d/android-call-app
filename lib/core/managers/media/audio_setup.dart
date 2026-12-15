import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Settings for the phone's audio, given to WebRTC once at launch, before the first call.
///
/// Many phones' own echo and noise removal is weak, and WebRTC switches its own off whenever the phone's is on. With
/// the phone's switched off, WebRTC's software echo canceller and noise suppressor (the ones Chrome uses) do the work.
/// Call mode lets the phone treat the speaker as a call speaker, which echo cancelling needs.
Map<String, dynamic> audioOptions() => {
      'androidUseHardwareAudioProcessing': false,
      'androidAudioConfiguration': AndroidAudioConfiguration.communication.toMap(),
    };

Future<void> setUpAudio() => WebRTC.initialize(options: audioOptions());
