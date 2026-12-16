/// One entry of a WebRTC statistics report.
typedef StatRow = ({String type, Map<dynamic, dynamic> values});

/// How the media of one connection travels: "udp", or "tcp" when the network blocks UDP. null while nothing is chosen.
String? connectionPath(List<StatRow> rows) {
  Object? idOf(StatRow row) => row.values['id'];
  StatRow? find(bool Function(StatRow) test) {
    for (final row in rows) {
      if (test(row)) return row;
    }
    return null;
  }

  final chosen = find((r) => r.type == 'transport')?.values['selectedCandidatePairId'];
  final pair = find((r) =>
      r.type == 'candidate-pair' &&
      (chosen != null ? idOf(r) == chosen : r.values['nominated'] == true && r.values['state'] == 'succeeded'));
  if (pair == null) return null;
  return find((r) => idOf(r) == pair.values['localCandidateId'])?.values['protocol'] as String?;
}

/// Turns two peer connections' statistics into the few lines that say where video is being lost or delayed.
/// Rates need the previous reading, so one reader is kept for the whole join.
class CallStatsReader {
  DateTime? _at;
  final _before = <String, num>{};

  List<String> read(List<StatRow> send, List<StatRow> receive, DateTime now) {
    final seconds = _at == null ? 0.0 : now.difference(_at!).inMilliseconds / 1000;
    _at = now;
    final path = connectionPath(send);
    return [..._sent(send, seconds), ..._received(receive, seconds), if (path != null) 'path $path'];
  }

  List<String> _sent(List<StatRow> rows, double seconds) {
    final lines = <String>[];
    for (final row in rows.where((r) => _isVideo(r, 'media-source'))) {
      lines.add('camera ${_whole(row.values['framesPerSecond'])} fps');
    }
    final layers = rows.where((r) => _isVideo(r, 'outbound-rtp')).toList()
      ..sort((a, b) => (_num(a.values['frameWidth']) ?? 0).compareTo(_num(b.values['frameWidth']) ?? 0));
    for (final row in layers) {
      final v = row.values;
      final name = '${v['rid'] ?? v['ssrc']}';
      final kbps = _kbps(_change('tx:$name', v['bytesSent']), seconds);
      lines.add('send $name ${_size(v)} ${_whole(v['framesPerSecond'])}fps ${kbps}kbps '
          'limit:${v['qualityLimitationReason'] ?? '-'}');
    }
    for (final row in rows.where((r) => _isAudio(r, 'outbound-rtp'))) {
      lines.add('voice sent ${_kbps(_change('voiceSent', row.values['bytesSent']), seconds)}kbps');
    }
    return lines;
  }

  List<String> _received(List<StatRow> rows, double seconds) {
    final lines = <String>[];
    for (final row in rows.where((r) => _isVideo(r, 'inbound-rtp'))) {
      final v = row.values;
      final kbps = _kbps(_change('rx', v['bytesReceived']), seconds);
      final got = _change('got', v['packetsReceived']);
      final lost = _change('lost', v['packetsLost']);
      final lossPercent = got == null || lost == null || got + lost == 0 ? '-' : (100 * lost / (got + lost)).toStringAsFixed(1);
      final waited = _change('wait', v['jitterBufferDelay']);
      final shown = _change('shown', v['jitterBufferEmittedCount']);
      final bufferMs = waited == null || shown == null || shown == 0 ? '-' : (1000 * waited / shown).round().toString();
      lines
        ..add('got ${_size(v)} ${_whole(v['framesPerSecond'])}fps ${kbps}kbps')
        ..add('lost $lossPercent%  dropped ${_whole(v['framesDropped'])}  freezes ${_whole(v['freezeCount'])}')
        ..add('buffer ${bufferMs}ms');
    }
    // Concealed: sound the receiver had to guess because it did not arrive. This is what "robotic" is.
    for (final row in rows.where((r) => _isAudio(r, 'inbound-rtp'))) {
      final v = row.values;
      final kbps = _kbps(_change('voice', v['bytesReceived']), seconds);
      final samples = _change('samples', v['totalSamplesReceived']);
      final concealed = _change('concealed', v['concealedSamples']);
      final guessed = samples == null || concealed == null || samples == 0 ? '-' : (100 * concealed / samples).toStringAsFixed(1);
      final waited = _change('voiceWait', v['jitterBufferDelay']);
      final played = _change('voicePlayed', v['jitterBufferEmittedCount']);
      final bufferMs = waited == null || played == null || played == 0 ? '-' : (1000 * waited / played).round().toString();
      lines.add('voice ${kbps}kbps guessed $guessed% lost ${_whole(v['packetsLost'])} buffer ${bufferMs}ms');
    }
    for (final row in rows) {
      final rtt = _num(row.values['currentRoundTripTime']);
      if (row.type == 'candidate-pair' && row.values['nominated'] == true && rtt != null) {
        lines.add('round trip ${(rtt * 1000).round()}ms');
        break;
      }
    }
    return lines;
  }

  /// How much a running total grew since the last reading; null on the first one.
  num? _change(String key, Object? value) {
    final total = _num(value);
    if (total == null) return null;
    final old = _before[key];
    _before[key] = total;
    return old == null || total < old ? null : total - old;
  }

  static bool _isVideo(StatRow row, String type) =>
      row.type == type && (row.values['kind'] ?? row.values['mediaType']) == 'video';

  static bool _isAudio(StatRow row, String type) =>
      row.type == type && (row.values['kind'] ?? row.values['mediaType']) == 'audio';

  static num? _num(Object? value) => value is num ? value : num.tryParse('$value');

  static String _whole(Object? value) => _num(value)?.round().toString() ?? '-';

  static String _size(Map<dynamic, dynamic> v) => '${_whole(v['frameWidth'])}x${_whole(v['frameHeight'])}';

  static String _kbps(num? bytes, double seconds) =>
      bytes == null || seconds <= 0 ? '-' : (bytes * 8 / seconds / 1000).round().toString();
}
