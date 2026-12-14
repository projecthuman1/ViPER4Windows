// Cleanify's tuning fix: the song's tuning offset from A440, read over
// time, and a pitch shift that follows it so the whole song lands on A440
// while every hit stays at its time.
//
// Reading: Zaagify's [estimateTuning] (the energy-weighted circular mean
// of where spectral peaks sit between the A440 notes) on 12 s windows every
// 4 s. Windows whose peaks don't agree (strength under 0.3: drums, noise,
// detuned supersaws) say nothing; the curve is the song's global offset
// plus the reliable windows' drift, median-filtered and smoothed over ~20 s,
// so a slow drift is followed and a single odd window is not.
//
// Shifting by c(t) cents: a varying resample (rate 2^(c/1200): pitch and
// speed change together), then Zaagify's phase vocoder ([timeWarp]) plays
// it back on the original timeline (pitch kept): the length is exact and
// every input time t comes out at t. Shifts are a fraction of a semitone,
// so formants move under 3% (inaudible) and need no extra care.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_analysis.dart' show estimateTuning;
import '../zaag/zaag_stretch.dart' show timeWarp;
import 'clean_dsp.dart';

/// The song's tuning over time.
class TuningCurve {
  /// The whole song's offset from A440 (cents, -50..50) and how clearly
  /// its partials agree on it (0..1).
  final double globalCents, strength;

  /// Window centres (s) and their offset (cents, near [globalCents]).
  final List<double> times, cents;

  /// Windows that were clear enough to count.
  final int reliable;

  const TuningCurve(
    this.globalCents,
    this.strength,
    this.times,
    this.cents,
    this.reliable,
  );

  /// The offset at [sec] (linear between window centres).
  double at(double sec) {
    if (times.isEmpty) return globalCents;
    if (sec <= times.first) return cents.first;
    if (sec >= times.last) return cents.last;
    var i = 0;
    while (times[i + 1] < sec) {
      i++;
    }
    final f = (sec - times[i]) / (times[i + 1] - times[i]);
    return cents[i] + (cents[i + 1] - cents[i]) * f;
  }

  double get minCents => cents.isEmpty ? globalCents : cents.reduce(math.min);
  double get maxCents => cents.isEmpty ? globalCents : cents.reduce(math.max);

  /// How far the tuning wanders (cents, max - min of the curve).
  double get drift => maxCents - minCents;
}

/// Least strength for a song's (or a window's) tuning to count.
const tuningMinStrengthClean = 0.3;

/// Reads the tuning of [mono] at [sr] (see the top of this file).
TuningCurve readTuning(Float32List mono, int sr) {
  final g = estimateTuning(mono, sr);
  const win = 12.0, step = 4.0;
  final len = mono.length / sr;
  final t = <double>[], c = <double>[];
  final ok = <bool>[];
  for (var s = 0.0; s + win <= len + step / 2; s += step) {
    final a = (s * sr).round();
    final b = math.min(mono.length, ((s + win) * sr).round());
    if (b - a < sr * 6) break;
    final w = estimateTuning(Float32List.sublistView(mono, a, b), sr);
    // Unwrap next to the global offset (the circle is 100 cents round).
    var d = w.cents - g.cents;
    d -= 100 * (d / 100).roundToDouble();
    t.add(s + (b - a) / sr / 2);
    c.add(g.cents + d);
    ok.add(w.strength >= tuningMinStrengthClean);
  }
  final reliable = ok.where((v) => v).length;
  if (t.isEmpty || reliable < 2) {
    return TuningCurve(g.cents, g.strength, const [], const [], reliable);
  }
  // Unreliable windows take their nearest reliable neighbours' values.
  final filled = List<double>.from(c);
  for (var i = 0; i < t.length; i++) {
    if (ok[i]) continue;
    int? l, r;
    for (var j = i - 1; j >= 0; j--) {
      if (ok[j]) {
        l = j;
        break;
      }
    }
    for (var j = i + 1; j < t.length; j++) {
      if (ok[j]) {
        r = j;
        break;
      }
    }
    if (l != null && r != null) {
      final f = (i - l) / (r - l);
      filled[i] = c[l] + (c[r] - c[l]) * f;
    } else {
      filled[i] = c[l ?? r!];
    }
  }
  // Median of 5, then a 5-window moving average (~20 s).
  final med = <double>[];
  for (var i = 0; i < filled.length; i++) {
    final w = [
      for (var j = i - 2; j <= i + 2; j++)
        filled[j.clamp(0, filled.length - 1)],
    ]..sort();
    med.add(w[2]);
  }
  final sm = <double>[];
  for (var i = 0; i < med.length; i++) {
    var s = 0.0, k = 0;
    for (var j = i - 2; j <= i + 2; j++) {
      if (j < 0 || j >= med.length) continue;
      s += med[j];
      k++;
    }
    // Never more than 30 cents from the global offset.
    sm.add((s / k).clamp(g.cents - 30, g.cents + 30));
  }
  return TuningCurve(g.cents, g.strength, t, sm, reliable);
}

/// The correction (cents to shift by) over time for [curve], or null when
/// the song needs none: its tuning is unclear, or within [minCents] of
/// A440 everywhere. A drift under [minDrift] cents is corrected as one
/// constant shift (the global offset).
double Function(double sec)? tuningCorrection(
  TuningCurve curve, {
  double minCents = 7,
  double minDrift = 6,
}) {
  if (curve.strength < tuningMinStrengthClean) return null;
  final far = math.max(curve.maxCents.abs(), curve.minCents.abs());
  if (curve.globalCents.abs() < minCents && far < minCents * 1.5) return null;
  if (curve.times.isEmpty || curve.drift < minDrift) {
    final c = -curve.globalCents;
    return (_) => c;
  }
  return (s) => -curve.at(s);
}

/// [stereo] (interleaved, at [sr]) with its pitch moved by [cents](t) at
/// every moment, the timeline unchanged (see the top of this file).
Float32List shiftPitch(
  Float32List stereo,
  int sr,
  double Function(double sec) cents,
) {
  final n = stereo.length ~/ 2;
  if (n == 0) return Float32List(0);
  double rate(double inputSample) =>
      math.pow(2, cents(inputSample / sr) / 1200).toDouble();
  final r = resampleVarying(stereo, rate);
  final tau = r.tau;
  // Output time t (= input time) plays the resampled sound at u, where
  // tau(u) = t: tau rises, so it is found by bisection, then interpolated.
  double inputAt(double t) {
    if (t <= 0) return t / rate(0);
    if (t >= tau.last) return tau.length - 1 + (t - tau.last) / rate(t);
    var lo = 0, hi = tau.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (tau[mid] <= t) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo + (t - tau[lo]) / (tau[hi] - tau[lo]);
  }

  return timeWarp(r.audio, sr, n, inputAt);
}
