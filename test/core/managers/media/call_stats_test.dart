import 'package:call_app/core/managers/media/call_stats.dart';
import 'package:flutter_test/flutter_test.dart';

StatRow row(String type, Map<String, Object> values) => (type: type, values: values);

void main() {
  test('the path follows the chosen pair to the way this end sends', () {
    StatRow row(String type, String id, [Map<String, Object> more = const {}]) => (type: type, values: {'id': id, ...more});
    final rows = [
      row('transport', 't', {'selectedCandidatePairId': 'p2'}),
      row('candidate-pair', 'p1', {'localCandidateId': 'u', 'nominated': true, 'state': 'succeeded'}),
      row('candidate-pair', 'p2', {'localCandidateId': 'c'}),
      row('local-candidate', 'u', {'protocol': 'udp'}),
      row('local-candidate', 'c', {'protocol': 'tcp'}),
    ];
    expect(connectionPath(rows), 'tcp');
    expect(connectionPath(rows.sublist(1)), 'udp');
    expect(connectionPath(const []), isNull);
  });

  test('rates, loss and buffer delay come from the difference between two readings', () {
    final reader = CallStatsReader();
    final start = DateTime(2026);
    List<StatRow> send(int bytes) => [
          row('media-source', {'kind': 'video', 'framesPerSecond': 30}),
          row('outbound-rtp', {
            'kind': 'video',
            'rid': 'h',
            'frameWidth': 640,
            'frameHeight': 360,
            'framesPerSecond': 18,
            'bytesSent': bytes,
            'qualityLimitationReason': 'bandwidth',
          }),
        ];
    List<StatRow> receive(int bytes, int got, int lost, double waited, int shown) => [
          row('inbound-rtp', {
            'kind': 'audio',
            'bytesReceived': bytes ~/ 10,
            'totalSamplesReceived': got * 960,
            'concealedSamples': lost * 192,
            'packetsLost': lost,
            'jitterBufferDelay': waited,
            'jitterBufferEmittedCount': shown,
          }),
          row('inbound-rtp', {
            'kind': 'video',
            'bytesReceived': bytes,
            'packetsReceived': got,
            'packetsLost': lost,
            'jitterBufferDelay': waited,
            'jitterBufferEmittedCount': shown,
            'framesDropped': 4,
          }),
          row('candidate-pair', {'nominated': true, 'currentRoundTripTime': 0.045}),
        ];

    expect(reader.read(send(0), receive(0, 0, 0, 0, 0), start), contains('lost -%  dropped 4  freezes -'));
    final lines = reader.read(
        send(50000), receive(100000, 95, 5, 6.0, 40), start.add(const Duration(seconds: 2)));

    expect(lines, [
      'camera 30 fps',
      'send h 640x360 18fps 200kbps limit:bandwidth',
      'got -x- -fps 400kbps',
      'lost 5.0%  dropped 4  freezes -',
      'buffer 150ms',
      'voice 40kbps guessed 1.1% lost 5 buffer 150ms',
      'round trip 45ms',
    ]);
  });
}
