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

/// [sdp] without redundant audio. An encrypted call must not negotiate it: the server would wrap the encrypted frames
/// in it and no phone could open them. The offer is edited because the plugin ignores a refused codec preference.
String withoutRedundantAudio(String sdp) {
  final eol = sdp.contains('\r\n') ? '\r\n' : '\n';
  final out = <String>[];
  var section = <String>[];
  void flush() {
    final types = <String>{};
    if (section.isNotEmpty && section.first.startsWith('m=audio')) {
      for (final line in section) {
        final match = RegExp(r'^a=rtpmap:(\d+) red/', caseSensitive: false).firstMatch(line);
        if (match != null) types.add(match.group(1)!);
      }
    }
    for (final line in section) {
      if (types.isEmpty) {
        out.add(line);
      } else if (line.startsWith('m=audio')) {
        final parts = line.split(' ');
        out.add([...parts.take(3), ...parts.skip(3).where((t) => !types.contains(t))].join(' '));
      } else {
        final owner = RegExp(r'^a=(?:rtpmap|fmtp|rtcp-fb):(\d+) ').firstMatch(line)?.group(1);
        if (owner == null || !types.contains(owner)) out.add(line);
      }
    }
    section = <String>[];
  }

  for (final line in sdp.split(eol)) {
    if (line.startsWith('m=')) flush();
    section.add(line);
  }
  flush();
  return out.join(eol);
}
