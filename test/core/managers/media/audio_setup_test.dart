import 'package:flutter_test/flutter_test.dart';

import 'package:call_app/core/managers/media/audio_setup.dart';

void main() {
  test('the phone\'s own echo and noise removal is off, so that WebRTC\'s does the work', () {
    expect(audioOptions()['androidUseHardwareAudioProcessing'], false);
  });

  test('the phone is put in call mode', () {
    final configuration = audioOptions()['androidAudioConfiguration'] as Map<String, dynamic>;
    expect(configuration['androidAudioMode'], 'inCommunication');
  });
}
