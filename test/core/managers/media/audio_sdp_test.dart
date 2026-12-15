import 'package:call_app/core/managers/media/audio_sdp.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('asks for resends on the voice codecs only, and only once', () {
    final offer = [
      'm=audio 9 UDP/TLS/RTP/SAVPF 63 111',
      'a=rtpmap:63 red/48000/2',
      'a=rtpmap:111 opus/48000/2',
      'm=video 9 UDP/TLS/RTP/SAVPF 98',
      'a=rtpmap:98 red/90000',
      '',
    ].join('\r\n');

    final asked = askForAudioResends(offer);

    expect(RegExp(r'a=rtcp-fb:\d+ nack').allMatches(asked).map((m) => m[0]), ['a=rtcp-fb:63 nack', 'a=rtcp-fb:111 nack']);
    expect(askForAudioResends(asked), asked);
  });
}
