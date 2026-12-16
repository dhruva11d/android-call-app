import 'package:equatable/equatable.dart';

/// Which people get the three big tiles (webrtc-call-app/docs/group-call/07 section 4). No clock and no
/// randomness: the web app has the same function and both run the same vectors.
const tiles = 3;
const _promoteGap = 3000;
const _spokeKeep = 3000;

class LayoutPerson {
  const LayoutPerson({required this.id, required this.joinedAt, required this.seat, this.lastSpokeAt = 0});

  final String id;
  final int joinedAt;
  final int seat;
  final int lastSpokeAt;
}

class Layout extends Equatable {
  const Layout({this.visible = const [], this.overflow = const [], this.speakerHidden, this.lastPromoteAt = 0});

  final List<String> visible;
  final List<String> overflow;

  /// Somebody speaking who is not in a tile.
  final String? speakerHidden;
  final int lastPromoteAt;

  @override
  List<Object?> get props => [visible, overflow, speakerHidden, lastPromoteAt];
}

Layout layout({
  required List<LayoutPerson> people,
  required Layout before,
  required int now,
  String? pinned,
  String? dominant,
  List<String> active = const [],
}) {
  final ordered = [...people]
    ..sort((a, b) => a.joinedAt != b.joinedAt ? a.joinedAt.compareTo(b.joinedAt) : a.seat.compareTo(b.seat));
  final ids = [for (final p in ordered) p.id];
  final byId = {for (final p in ordered) p.id: p};
  var lastPromoteAt = before.lastPromoteAt;
  final pin = ids.contains(pinned) ? pinned : null;

  if (ids.length <= tiles) {
    final visible = pin == null ? ids : [pin, ...ids.where((id) => id != pin)];
    return Layout(visible: visible, lastPromoteAt: lastPromoteAt);
  }

  final visible = before.visible.where(ids.contains).take(tiles).toList();
  for (final id in ids) {
    if (visible.length >= tiles) break;
    if (!visible.contains(id)) visible.add(id);
  }

  // The visible person who spoke longest ago and may be replaced; -1 when all of them just spoke.
  int victim(String? spare) {
    var found = -1;
    LayoutPerson? quietest;
    for (var i = 0; i < visible.length; i++) {
      final person = byId[visible[i]]!;
      if (person.id == spare || now - person.lastSpokeAt < _spokeKeep) continue;
      if (quietest == null ||
          person.lastSpokeAt < quietest.lastSpokeAt ||
          (person.lastSpokeAt == quietest.lastSpokeAt && person.joinedAt >= quietest.joinedAt)) {
        found = i;
        quietest = person;
      }
    }
    return found;
  }

  if (pin != null) {
    if (!visible.contains(pin)) {
      final out = victim(null);
      visible[out < 0 ? tiles - 1 : out] = pin;
    }
    final at = visible.indexOf(pin);
    visible[at] = visible[0];
    visible[0] = pin;
  }
  if (dominant != null && ids.contains(dominant) && !visible.contains(dominant) && now - lastPromoteAt >= _promoteGap) {
    final out = victim(pin);
    if (out >= 0) {
      visible[out] = dominant;
      lastPromoteAt = now;
    }
  }

  final overflow = [for (final id in ids) if (!visible.contains(id)) id];
  String? speakerHidden;
  for (final id in [?dominant, ...active]) {
    if (overflow.contains(id)) {
      speakerHidden = id;
      break;
    }
  }
  return Layout(visible: visible, overflow: overflow, speakerHidden: speakerHidden, lastPromoteAt: lastPromoteAt);
}
