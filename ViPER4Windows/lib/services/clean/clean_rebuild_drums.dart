// Repetition Rebuild for the drums: every hit set against the other hits
// of the same sound.
//
// The drums are split into low (kick), mid (snare, clap) and high (hats,
// cymbals) bands that add up to the stem exactly ([splitBands]). In each
// band:
//
// 1. Hits: onsets of the band ([bandOnsets]).
// 2. Sounds: hits grouped by their spectral shape over the first 46 ms
//    (1/3 octaves, level removed; [clusterShapes]). Each hit's
//    repetitions are the [maxRefs] hits of its sound nearest it in shape
//    (the same kick with the same tail note before another kick).
// 3. Lined up: each hit's onset moved to where its envelope (0.5 ms
//    steps) best matches its sound's average envelope, so the frames of
//    two hits show the same moment of the sound.
// 4. Rebuilt by the consensus ([consensusRebuild]): what is random in a
//    hit's spectrum, against its repetitions, is taken out.
//
// The time-domain templates of clean_rebuild_events.dart are kept for the
// few songs whose hits are true copies (their waveforms correlate over
// 0.9: a sampled kick): there the copies' average itself is cleaner.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';
import 'clean_rebuild_consensus.dart';
import 'clean_rebuild_events.dart';

/// The drums' consensus STFT size (23 ms at 44.1 kHz: a hit's attack).
const rbDrumN = 1024;

/// A band's hits as occurrences for [consensusRebuild] (frames of
/// [rbDrumN] / 4), with their sound (index; -1: none) in [sounds].
List<RbOcc> drumOccurrences(
  Float32List mono,
  int sr,
  RbBandSpec spec, {
  int maxRefs = 10,
  int minCopies = 6,
  List<int>? sounds,
  void Function(String)? log,
  int n = rbDrumN,
}) {
  final hop = n ~/ 4;
  final total = mono.length;
  final ons = bandOnsets(mono, sr, minGapMs: spec.minGapMs);
  if (ons.length < minCopies) return const [];
  final shapes = [for (final o in ons) _shapeAt(mono, o, sr, spec.lo, spec.hi)];
  final groups = clusterShapes(shapes, minCount: minCopies);
  // 3. Lined up, per sound: envelopes in 0.5 ms steps from 5 ms before
  // the onset to 35 ms after; each hit's best lag within +-4 ms against
  // the sound's mean envelope (twice).
  final step = math.max(1, (0.0005 * sr).round());
  final pre = (0.005 * sr).round(), span = (0.04 * sr).round();
  final steps = span ~/ step;
  final maxLag = (0.004 * sr / step).round();
  Float64List env(int at) {
    final e = Float64List(steps);
    for (var k = 0; k < steps; k++) {
      var s = 0.0;
      final a = at - pre + k * step;
      for (var i = a; i < a + step; i++) {
        if (i >= 0 && i < total) s += mono[i] * mono[i];
      }
      e[k] = math.sqrt(s / step);
    }
    return e;
  }

  final at = [...ons];
  final nGroups = groups.fold(-1, math.max) + 1;
  for (var g = 0; g < nGroups; g++) {
    final mem = [
      for (var i = 0; i < ons.length; i++)
        if (groups[i] == g) i,
    ];
    for (var pass = 0; pass < 2; pass++) {
      final mean = Float64List(steps + 2 * maxLag);
      for (final i in mem) {
        final e = env(at[i] - maxLag * step);
        // Normalised: every hit counts the same.
        var pk = 1e-12;
        for (final v in e) {
          pk = math.max(pk, v);
        }
        for (var k = 0; k < e.length && k < mean.length; k++) {
          mean[k] += e[k] / pk;
        }
      }
      final ref = Float64List.sublistView(
        mean,
        maxLag,
        maxLag + steps - 2 * maxLag,
      );
      for (final i in mem) {
        final e = env(at[i] - maxLag * step);
        var best = 0, bestC = -2.0;
        for (var lag = -maxLag; lag <= maxLag; lag++) {
          var xy = 0.0, xx = 0.0, yy = 0.0;
          for (var k = 0; k < ref.length; k++) {
            final v = e[k + maxLag + lag];
            xy += v * ref[k];
            xx += v * v;
            yy += ref[k] * ref[k];
          }
          final c = xx > 0 && yy > 0 ? xy / math.sqrt(xx * yy) : -1.0;
          if (c > bestC) {
            bestC = c;
            best = lag;
          }
        }
        at[i] += best * step;
      }
    }
  }
  // 2. Repetitions: the nearest in shape within the sound.
  final occ = <RbOcc>[];
  final maxLen = (spec.maxMs / 1000 * sr / hop).floor();
  final order = [for (var i = 0; i < ons.length; i++) i]
    ..sort((a, b) => at[a].compareTo(at[b]));
  final idxOf = List<int>.filled(ons.length, -1);
  for (var q = 0; q < order.length; q++) {
    final i = order[q];
    final start = at[i] - hop;
    final next = q + 1 < order.length ? at[order[q + 1]] - hop : total;
    final len = math.min(maxLen, ((next - start) / hop).floor());
    idxOf[i] = occ.length;
    occ.add(RbOcc(start, math.max(0, len)));
    sounds?.add(groups[i]);
  }
  var linked = 0;
  for (var i = 0; i < ons.length; i++) {
    final g = groups[i];
    if (g < 0) continue;
    final cand = <(double, int)>[
      for (var j = 0; j < ons.length; j++)
        if (j != i && groups[j] == g) (_dist(shapes[i], shapes[j]), j),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final c in cand.take(maxRefs)) {
      occ[idxOf[i]].refs.add((index: idxOf[c.$2], lag: 0));
    }
    if (occ[idxOf[i]].refs.length >= 2) linked++;
  }
  log?.call(
    'band ${spec.lo.round()}-${spec.hi.round()} Hz: ${ons.length} hits, '
    '$nGroups sounds ${[for (var g = 0; g < nGroups; g++) groups.where((v) => v == g).length]}, '
    '$linked with repetitions',
  );
  return occ;
}

double _dist(Float64List a, Float64List b) {
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    final d = (a[i] - b[i]).clamp(-30.0, 30.0);
    s += d * d;
  }
  return math.sqrt(s / math.max(1, a.length));
}

Float64List _shapeAt(Float32List mono, int at, int sr, double lo, double hi) =>
    shapeOf(mono, at, sr, lo, hi);

/// The drums ([x], interleaved stereo) rebuilt (see the top of this file)
/// at [amount]. [stats] gets each band's consensus figures.
Float32List rebuildDrums(
  Float32List x,
  int sr, {
  double amount = 1,
  List<RbConsensusStats>? stats,
  void Function(String)? log,
}) {
  final bands = splitBands(x, sr, rbDrumEdges);
  final specs = [rbLow, rbMid, rbHigh];
  final out = Float32List(x.length);
  for (var b = 0; b < bands.length; b++) {
    final occ = drumOccurrences(monoOf(bands[b]), sr, specs[b], log: log);
    final st = RbConsensusStats();
    final y = occ.isEmpty
        ? bands[b]
        : consensusRebuild(
            bands[b],
            occ,
            n: rbDrumN,
            amount: amount,
            stats: st,
          );
    finishStats(st);
    stats?.add(st);
    log?.call('band $b: $st');
    for (var i = 0; i < out.length; i++) {
      out[i] += y[i];
    }
  }
  return out;
}
