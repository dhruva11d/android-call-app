import 'dart:convert';
import 'dart:io';

import 'package:call_app/core/managers/media/group_layout.dart';
import 'package:flutter_test/flutter_test.dart';

/// The same vectors as the web app and webrtc-call-app/testdata.
void main() {
  const now = 100000;
  final cases = (jsonDecode(File('test/support/layout_vectors.json').readAsStringSync()) as Map<String, dynamic>)['cases']
      as List<dynamic>;

  for (final c in cases.cast<Map<String, dynamic>>()) {
    test('layout ${c['name']}', () {
      final others = (c['others'] as List<dynamic>).cast<String>();
      final spoke = c['spoke'] as Map<String, dynamic>? ?? const {};
      final ago = c['promotedAgo'] as int?;
      final out = layout(
        people: [
          for (final (i, id) in others.indexed)
            LayoutPerson(
                id: id, joinedAt: i + 1, seat: i + 1, lastSpokeAt: spoke[id] == null ? 0 : now - (spoke[id] as int)),
        ],
        pinned: c['pinned'] as String?,
        dominant: c['dominant'] as String?,
        before: Layout(
            visible: (c['before'] as List<dynamic>?)?.cast<String>() ?? const [],
            lastPromoteAt: ago == null ? 0 : now - ago),
        now: now,
      );
      expect(out.visible, c['visible']);
      if (c['overflow'] != null) expect(out.overflow, c['overflow']);
      if (c['speakerHidden'] != null) expect(out.speakerHidden, c['speakerHidden']);
      expect({...out.visible, ...out.overflow}, others.toSet());
    });
  }
}
