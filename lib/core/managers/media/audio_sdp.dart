/// Adds "please resend lost packets" to the voice codecs of an offer. WebRTC leaves it out for audio, and
/// the server can only agree to what an offer asks for.
String askForAudioResends(String sdp) {
  final eol = sdp.contains('\r\n') ? '\r\n' : '\n';
  final lines = sdp.split(eol);
  final present = lines.toSet();
  final voice = RegExp(r'^a=rtpmap:(\d+) (?:opus|red)/48000', caseSensitive: false);
  final out = <String>[];
  for (final line in lines) {
    out.add(line);
    final match = voice.firstMatch(line);
    if (match == null) continue;
    final wanted = 'a=rtcp-fb:${match[1]} nack';
    if (!present.contains(wanted)) out.add(wanted);
  }
  return out.join(eol);
}
