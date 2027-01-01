// The volume ride: a hand on the fader of the finished edit, as an engineer
// has it there in mastering. It hears ahead, so it is never late, and moves so
// slowly that nobody hears it move.
//
//  - In the drops it brings what is louder or quieter than the rest of them
//    for some beats back to them.
//  - Breaks come out alike: each near one level under the drops, and without
//    dips and swells of their own, though their shape stays.
//  - The step down from a drop into a break is a short slope.
//
// What is a gap on purpose stays one, a drop still comes in at once, and the
// intro and the ending keep their shape.

import 'dart:math' as math;
import 'dart:typed_data';

/// How far a break should be under the drops, dB: no further than the first,
/// no closer than the second.
const _under = 5.5, _over = 4.0;

/// The most the ride does, dB: down and up in a drop, and in a break.
const _dropDown = -3.0, _dropUp = 2.5, _breakDown = -3.0, _breakUp = 6.5;

/// What is this close to where it belongs is left alone, dB.
const _near = 0.4;

/// The gain of every step of the edit, worked out once.
class VolumeRide {
  /// Seconds of a step.
  static const step = 0.025;

  /// dB, at the start of every step.
  final Float64List db;
  const VolumeRide(this.db);

  /// The ride for an edit whose loudness is [power] (K-weighted, a value a
  /// frame). [drops]: where its kicks play, in order; [gaps]: where it stops on
  /// purpose; [beat]: a kick beat (all seconds). [own]: the parts the user
  /// turned up or down: each is evened out in itself and stays where it was
  /// put.
  factory VolumeRide.of(
    Float32List power,
    int sr, {
    required List<(double, double)> drops,
    required List<(double, double)> gaps,
    required double beat,
    List<(double, double)> own = const [],
  }) {
    final hop = (step * sr).round(), n = power.length ~/ hop;
    final out = Float64List(n + 1);
    if (n < 2 || drops.isEmpty) return VolumeRide(out);
    final p = Float64List(n);
    for (var j = 0; j < n; j++) {
      var s = 0.0;
      for (var i = j * hop; i < (j + 1) * hop; i++) {
        s += power[i];
      }
      p[j] = s / hop;
    }
    int at(double t) => (t / step).round().clamp(0, n);
    // (Parts of a drop that follow each other are one.)
    final parts = <(int, int)>[];
    for (final (a, b) in drops) {
      final i = at(a), j = at(b);
      if (j <= i) continue;
      if (parts.isNotEmpty && i - parts.last.$2 <= 0.5 / step) {
        parts.last = (parts.last.$1, math.max(parts.last.$2, j));
      } else {
        parts.add((i, j));
      }
    }
    if (parts.isEmpty) return VolumeRide(out);
    final gap = Uint8List(n);
    for (final (a, b) in gaps) {
      gap.fillRange(at(a), math.max(at(a), at(b)), 1);
    }

    // The level a few beats around every step of [a, b), dB: of what plays
    // there, not of its gaps.
    final reach = math.max(2, (2 * beat / step).round());
    List<double?> levels(int a, int b) {
      var top = 0.0;
      for (var j = a; j < b; j++) {
        if (gap[j] == 0) top = math.max(top, p[j]);
      }
      final floor = top * 0.004; // (24 dB under its loudest moment)
      return [
        for (var j = a; j < b; j++)
          () {
            var s = 0.0, w = 0.0;
            for (
              var i = math.max(a, j - reach);
              i < math.min(b, j + reach + 1);
              i++
            ) {
              if (gap[i] == 1 || p[i] < floor) continue;
              final h = 1 + math.cos(math.pi * (i - j) / (reach + 1));
              s += h * p[i];
              w += h;
            }
            return w < 0.25 * (reach + 1)
                ? null
                : 10 * math.log(s / w + 1e-12) / math.ln10;
          }(),
      ];
    }

    double median(Iterable<double?> v) {
      final s = v.nonNulls.toList()..sort();
      return s.isEmpty ? double.nan : s[s.length ~/ 2];
    }

    // Puts [want] (null: as the ones around it) into [out], slowly.
    void ride(int a, int b, List<double?> want) {
      double? last;
      final held = [for (final w in want) last = w ?? last];
      final first = held.nonNulls.firstOrNull ?? 0;
      final v = [for (final h in held) h ?? first];
      for (var j = 0; j < v.length; j++) {
        var s = 0.0, w = 0.0;
        for (
          var i = math.max(0, j - reach);
          i < math.min(v.length, j + reach + 1);
          i++
        ) {
          final h = 1 + math.cos(math.pi * (i - j) / (reach + 1));
          s += h * v[i];
          w += h;
        }
        out[a + j] = s / w;
      }
    }

    double off(double d) => d.abs() <= _near ? 0 : d - _near * d.sign;
    final inDrops = [for (final (a, b) in parts) levels(a, b)];
    bool asked(int a, int b) => own.any((s) {
      final x = math.max(a, at(s.$1)), y = math.min(b, at(s.$2));
      return y - x > 0.5 / step;
    });
    final set = [for (final (a, b) in parts) asked(a, b)];
    final plain = [
      for (final (k, l) in inDrops.indexed)
        if (!set[k]) ...l,
    ];
    final drop = median(plain.isEmpty ? inDrops.expand((l) => l) : plain);
    if (drop.isNaN) return VolumeRide(out);
    for (final (k, (a, b)) in parts.indexed) {
      final to = set[k] ? median(inDrops[k]) : drop;
      ride(a, b, [
        for (final l in inDrops[k])
          l == null ? null : (0.85 * off(to - l)).clamp(_dropDown, _dropUp),
      ]);
    }
    for (var k = 0; k < parts.length; k++) {
      final a = parts[k].$2;
      if (k + 1 == parts.length) break;
      final b = parts[k + 1].$1;
      if (b <= a) continue;
      final l = levels(a, b);
      final mid = median(l);
      if (mid.isNaN) continue;
      final to = asked(a, b) ? mid : mid.clamp(drop - _under, drop - _over);
      ride(a, b, [
        for (final x in l)
          x == null ? null : (0.8 * off(to - x)).clamp(_breakDown, _breakUp),
      ]);
      // The slope out of the drop: a part of the step, gone in six beats.
      final slope = math.min(b - a, (6 * beat / step).round());
      final now = l.take(math.max(1, reach)).nonNulls.firstOrNull;
      if (now == null || slope < 4) continue;
      final down = drop - now - out[a];
      final more = (0.45 * (down - 2.5)).clamp(0.0, 3.0);
      for (var j = 0; j < slope; j++) {
        out[a + j] += more * (1 + math.cos(math.pi * j / slope)) / 2;
      }
    }
    out[n] = out[n - 1];
    return VolumeRide(out);
  }

  /// The gain at frame [i].
  double gainAt(int i, int sr) {
    final u = i / (step * sr).round(), j = math.min(u.toInt(), db.length - 1);
    final next = math.min(j + 1, db.length - 1);
    return math.exp((db[j] + (db[next] - db[j]) * (u - j)) * math.ln10 / 20);
  }

  /// Turns [x] (interleaved stereo at [sr]) up and down by it.
  void on(Float32List x, int sr) {
    final hop = (step * sr).round(), frames = x.length ~/ 2;
    final g = [for (final v in db) math.exp(v * math.ln10 / 20)];
    for (var i = 0; i < frames; i++) {
      final j = math.min(i ~/ hop, g.length - 1);
      final next = math.min(j + 1, g.length - 1);
      final m = g[j] + (g[next] - g[j]) * (i - j * hop) / hop;
      x[2 * i] *= m;
      x[2 * i + 1] *= m;
    }
  }
}
