// Repetition Rebuild for tonal stems (bass, synths): every bar set against
// the bars that repeat it.
//
// 1. Bars: from the song's beat grid (four beats each).
// 2. Repetitions: each bar's fingerprint is its log spectrum in semitone
//    bands (30 Hz - 8 kHz) over its 16 sixteenths, level removed; a bar's
//    repetitions are the bars whose fingerprints correlate with its own by
//    [minSimilarity] or more (the [maxRefs] closest). Semitone bands make
//    a bar with other notes a different bar.
// 3. Lined up: each bar's start moved (within 15 ms) to where its 2 ms
//    energy envelope best matches its repetitions' mean envelope.
// 4. Rebuilt by the consensus ([consensusRebuild], 2048-point frames: 46
//    ms, fine enough for the bass's harmonics).

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_rebuild_consensus.dart';
import 'clean_rebuild_events.dart' show RbFft;

/// The consensus STFT size for bars.
const rbBarN = 2048;

/// What [barOccurrences] found.
class RbBars {
  final List<RbOcc> occ;

  /// Bars with at least two repetitions, of [occ].
  final int linked;

  /// The mean similarity of each linked bar to its repetitions.
  final double similarity;
  const RbBars(this.occ, this.linked, this.similarity);
}

/// The bars of [mono] (at [sr]) starting at [barStarts] (frames, sorted)
/// as occurrences for [consensusRebuild] (frames of [n] / 4).
RbBars barOccurrences(
  Float32List mono,
  int sr,
  List<int> barStarts, {
  int n = rbBarN,
  int maxRefs = 8,
  double minSimilarity = 0.8,
  double loHz = 30,
  double hiHz = 8000,
}) {
  final hop = n ~/ 4;
  final len = mono.length;
  final nb = barStarts.length;
  if (nb < 4) return const RbBars([], 0, 0);
  // 2. Fingerprints: 16 frames per bar (4096-point FFT at each
  // sixteenth), semitone bands.
  const fn = 4096;
  final fft = RbFft.of(fn);
  final win = Float64List(fn);
  for (var i = 0; i < fn; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / fn);
  }
  final edges = <int>[];
  for (var f = loHz; f < hiHz; f *= math.pow(2, 1 / 12)) {
    edges.add((f * fn / sr).round());
  }
  final nBands = edges.length - 1;
  final re = Float64List(fn), im = Float64List(fn);
  final prints = <Float64List>[];
  for (var b = 0; b < nb; b++) {
    final s0 = barStarts[b];
    final s1 = b + 1 < nb
        ? barStarts[b + 1]
        : math.min(len, s0 + (barStarts[b] - barStarts[math.max(0, b - 1)]));
    final v = Float64List(16 * nBands);
    for (var k = 0; k < 16; k++) {
      final c = s0 + ((s1 - s0) * (k + 0.5) / 16).round();
      for (var i = 0; i < fn; i++) {
        final p = c - fn ~/ 2 + i;
        re[i] = p >= 0 && p < len ? mono[p] * win[i] : 0;
        im[i] = 0;
      }
      fft.run(re, im);
      for (var q = 0; q < nBands; q++) {
        var s = 0.0;
        final a = edges[q], z = math.max(a + 1, edges[q + 1]);
        for (var j = a; j < z; j++) {
          s += re[j] * re[j] + im[j] * im[j];
        }
        v[k * nBands + q] = math.log(s / (z - a) + 1e-9);
      }
    }
    // Level removed, and a floor 50 dB (in natural log: 11.5) under the
    // bar's loudest, so silence does not decide.
    var mx = -1e9;
    for (final e in v) {
      mx = math.max(mx, e);
    }
    var mean = 0.0;
    for (var i = 0; i < v.length; i++) {
      v[i] = math.max(v[i], mx - 11.5);
      mean += v[i];
    }
    mean /= v.length;
    var norm = 0.0;
    for (var i = 0; i < v.length; i++) {
      v[i] -= mean;
      norm += v[i] * v[i];
    }
    norm = math.sqrt(norm);
    for (var i = 0; i < v.length; i++) {
      v[i] = norm > 0 ? v[i] / norm : 0;
    }
    // A silent bar has no fingerprint.
    prints.add(mx > math.log(1e-6) ? v : Float64List(v.length));
  }
  final refs = <List<int>>[];
  var linked = 0;
  var simSum = 0.0, simN = 0;
  for (var b = 0; b < nb; b++) {
    final cand = <(double, int)>[];
    for (var c = 0; c < nb; c++) {
      if (c == b) continue;
      var s = 0.0;
      for (var i = 0; i < prints[b].length; i++) {
        s += prints[b][i] * prints[c][i];
      }
      if (s >= minSimilarity) cand.add((s, c));
    }
    cand.sort((a, z) => z.$1.compareTo(a.$1));
    final r = [for (final c in cand.take(maxRefs)) c.$2];
    refs.add(r);
    if (r.length >= 2) {
      linked++;
      for (final c in cand.take(maxRefs)) {
        simSum += c.$1;
        simN++;
      }
    }
  }
  // 3. Lined up: 2 ms energy envelopes over the bar, +-15 ms (twice).
  final blk = math.max(1, (0.002 * sr).round());
  final maxLag = (0.015 * sr / blk).round();
  final starts = [...barStarts];
  List<double> env(int at, int steps) => [
    for (var k = 0; k < steps; k++)
      () {
        var s = 0.0;
        final a = at + k * blk;
        for (var i = a; i < a + blk; i++) {
          if (i >= 0 && i < len) s += mono[i] * mono[i];
        }
        return math.sqrt(s / blk);
      }(),
  ];
  for (var pass = 0; pass < 2; pass++) {
    final moved = [...starts];
    for (var b = 0; b < nb; b++) {
      if (refs[b].length < 2) continue;
      final barLen = (b + 1 < nb ? starts[b + 1] : len) - starts[b];
      final steps = math.max(8, barLen ~/ blk - 2 * maxLag);
      final mean = Float64List(steps);
      for (final c in refs[b]) {
        final e = env(starts[c], steps);
        for (var k = 0; k < steps; k++) {
          mean[k] += e[k];
        }
      }
      final own = env(starts[b] - maxLag * blk, steps + 2 * maxLag);
      var best = 0, bestC = -2.0;
      for (var lag = -maxLag; lag <= maxLag; lag++) {
        var xy = 0.0, xx = 0.0, yy = 0.0;
        for (var k = 0; k < steps; k++) {
          final v = own[k + maxLag + lag];
          xy += v * mean[k];
          xx += v * v;
          yy += mean[k] * mean[k];
        }
        final c = xx > 0 && yy > 0 ? xy / math.sqrt(xx * yy) : -1.0;
        if (c > bestC) {
          bestC = c;
          best = lag;
        }
      }
      // A lag at the edge is no match: left as it is.
      if (best.abs() < maxLag) moved[b] = starts[b] + best * blk;
    }
    starts.setAll(0, moved);
  }
  final occ = <RbOcc>[];
  for (var b = 0; b < nb; b++) {
    final next = b + 1 < nb ? starts[b + 1] : len;
    occ.add(RbOcc(starts[b], math.max(0, ((next - starts[b]) / hop).floor())));
  }
  for (var b = 0; b < nb; b++) {
    if (refs[b].length < 2) continue;
    for (final c in refs[b]) {
      occ[b].refs.add((index: c, lag: 0));
    }
  }
  return RbBars(occ, linked, simN > 0 ? simSum / simN : 0);
}
