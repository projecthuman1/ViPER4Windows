// Cleanify Studio's kick shape: every hit of the kick measured on the
// drums and bass stems, set against a reference for the song's kind of
// kick, and corrected kick by kick only where it falls short.
//
// The shape (averaged over the hits, [measureKickShape]):
// - the head (the first 60 ms from the hit's start): its "tok", the
//   450 Hz-1.8 kHz punch over its 35-110 Hz low end (a hard-dance kick's
//   attack peaks there: its pitch sweeps down through it in the first
//   30-60 ms; an AI kick often swells in without it, a dull "to to to");
// - the tail (100-300 ms, up to the next hit): its boom (80-200 Hz) and
//   its low-mid ring (300-800 Hz), both over its sub (35-80 Hz: the
//   pitched tail that stays).
//
// The references ([KickRef]) are read the same way off mixes whose kick
// is right for their kind: hard dance (hardstyle, hardcore, uptempo,
// rawstyle: four on the floor at 135-210 BPM) off mixes built on the
// app's own kick library (their median: a kick in a mix reads duller and
// fuller than the bare sample, so the bare library is not the yardstick);
// the four-on-the-floor dance under that (house, techno, trance) off a
// pro dance master; everything else (pop, hip-hop, acoustic, broken
// beats) has none: its kick is its own.
//
// The correction ([shapeKicks]), per hit, only where the song falls short
// of its reference by more than a tolerance, part of the way and within
// limits: the head's punch band raised over the attack window, the
// tail's boom and ring eased from 50 ms on until the next hit (a
// kick-synchronous dynamic EQ); the sub tail is never touched. A kick
// that meets its reference is left as it is, sample for sample.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_analysis.dart' show Fft;
import 'clean_dsp.dart';
import 'clean_spectral.dart' show stftSize, stftHop;
import 'clean_studio.dart' show stftPass, applyMidSide;

/// A kick's shape (dB), averaged over its hits; see the top of the file.
class KickShape {
  /// Hits measured (for the tail: those with 160 ms or more to the next).
  final int hits, tails;

  /// Head: 450-1800 Hz over 35-110 Hz.
  final double tok;

  /// Tail: 80-200 Hz and 300-800 Hz over 35-80 Hz.
  final double boom, ring;

  const KickShape(this.hits, this.tails, this.tok, this.boom, this.ring);

  static const none = KickShape(0, 0, 0, 0, 0);

  bool get valid => hits >= 16 && tails >= 8;

  @override
  String toString() =>
      'tok ${tok.toStringAsFixed(1)}, boom ${boom.toStringAsFixed(1)}, '
      'ring ${ring.toStringAsFixed(1)} dB ($hits hits)';
}

/// What a kick of a kind should be (as [KickShape] reads it); a song
/// falling short of it by more than [tolerance] dB is corrected.
class KickRef {
  final String name;
  final double tok, boom, ring;
  const KickRef(this.name, this.tok, this.boom, this.ring);

  static const tolerance = 3.0;

  /// Hard dance: the median of six mixes built on the app's kick library
  /// (rawstyle, hardstyle, hardtekk, terror, uptempo, zaag edits; each
  /// within 3-6 dB of it), as their drums and bass stems read.
  static const hardDance = KickRef('hard dance', -17.5, -7.3, -16.8);

  /// Four-on-the-floor dance under hard-dance tempo (house, techno,
  /// trance): a pro house master (its kick a short, round one: little
  /// punch over a full low end).
  static const dance = KickRef('dance', -16.5, 0.9, -7.0);
}

/// The kind of a song's kick: [KickRef.hardDance]'s for confident hard
/// dance, [KickRef.dance]'s for four-on-the-floor at 110-135 BPM (most
/// gaps on the grid), none for anything else.
KickRef? kickRefFor({
  required double bpm,
  required double regularity,
  required int hits,
}) {
  if (hits < 32 || regularity < 0.5) return null;
  if (bpm >= 135 && bpm <= 210 && regularity >= 0.55) return KickRef.hardDance;
  if (bpm >= 110 && bpm < 135) return KickRef.dance;
  return null;
}

/// How regular [hits] (sample frames, in order) are on the grid of [bpm]:
/// the share of the gaps between neighbouring hits (up to four beats) that
/// are one or two beats, within 6%.
double hitRegularity(List<int> hits, int sr, double bpm) {
  if (bpm <= 0) return 0;
  var fit = 0, gaps = 0;
  for (var i = 1; i < hits.length; i++) {
    final g = (hits[i] - hits[i - 1]) / sr * bpm / 60;
    if (g > 4.5) continue;
    gaps++;
    final r = g.roundToDouble();
    if ((g - r).abs() < 0.06 && r >= 1 && r <= 2) fit++;
  }
  return gaps < 16 ? 0 : fit / gaps;
}

/// Where each of [hits] (sample frames, near the kick) really starts on
/// [mono]: where its 40-150 Hz energy (8 ms windows, 0.5 ms steps, 30 ms
/// before to 40 ms after) first rises a quarter of the way from its least
/// before the peak to the peak.
List<int> kickStarts(Float32List mono, int sr, List<int> hits) {
  final lo = filterMono(mono, [
    Biquad.highpass(40, sr),
    Biquad.highpass(40, sr),
    Biquad.lowpass(150, sr),
    Biquad.lowpass(150, sr),
  ]);
  final n = lo.length;
  final cum = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    cum[i + 1] = cum[i] + lo[i] * lo[i];
  }
  double e(int c, int half) {
    final a = (c - half).clamp(0, n), b = (c + half).clamp(0, n);
    return cum[b] - cum[a];
  }

  final step = math.max(1, (0.0005 * sr).round());
  final half = (0.004 * sr).round();
  final before = (0.03 * sr).round(), after = (0.04 * sr).round();
  return [
    for (final h in hits)
      () {
        final env = <double>[
          for (var c = h - before; c < h + after; c += step) e(c, half),
        ];
        if (env.isEmpty) return h;
        var pi = 0;
        for (var i = 1; i < env.length; i++) {
          if (env[i] > env[pi]) pi = i;
        }
        var mn = env[pi], mi = 0;
        for (var i = 0; i < pi; i++) {
          if (env[i] < mn) {
            mn = env[i];
            mi = i;
          }
        }
        for (var i = mi; i <= pi; i++) {
          if (env[i] >= mn + 0.25 * (env[pi] - mn)) {
            return h - before + i * step;
          }
        }
        return h;
      }(),
  ];
}

/// The shape of the kick at [starts] (sample frames: where each hit
/// starts, see [kickStarts]) in [stereo] (the drums and bass stems added,
/// interleaved at [sr]).
KickShape measureKickShape(Float32List stereo, int sr, List<int> starts) =>
    _shapeOf(monoOf(stereo), sr, starts);

KickShape _shapeOf(Float32List m, int sr, List<int> starts) {
  final n = m.length;
  var size = 1024;
  while (size < 0.2 * sr) {
    size *= 2;
  }
  final fft = Fft(size);
  final re = Float64List(size), im = Float64List(size);
  final binHz = sr / size;
  final head = Float64List(size ~/ 2), tail = Float64List(size ~/ 2);
  // The power spectrum of m[a, b) (Hann over it, per unit window energy)
  // added into [into].
  void add(int a, int b, Float64List into) {
    final l = b - a;
    var w2 = 0.0;
    for (var i = 0; i < size; i++) {
      if (i < l) {
        final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / (l - 1));
        re[i] = m[a + i] * w;
        w2 += w * w;
      } else {
        re[i] = 0;
      }
      im[i] = 0;
    }
    fft.run(re, im);
    for (var k = 0; k < size ~/ 2; k++) {
      into[k] += (re[k] * re[k] + im[k] * im[k]) / w2;
    }
  }

  final h0 = (0.06 * sr).round();
  final t0 = (0.1 * sr).round(), t1 = (0.3 * sr).round();
  final minTail = (0.06 * sr).round();
  var hits = 0, tails = 0;
  for (var q = 0; q < starts.length; q++) {
    final o = starts[q];
    if (o < 0 || o + h0 > n) continue;
    add(o, o + h0, head);
    hits++;
    final next = q + 1 < starts.length
        ? starts[q + 1] - (0.01 * sr).round()
        : n;
    final end = math.min(math.min(o + t1, next), n);
    if (end - (o + t0) >= minTail) {
      add(o + t0, end, tail);
      tails++;
    }
  }
  if (hits == 0) return KickShape.none;
  double band(Float64List p, double lo, double hi) {
    var s = 1e-30;
    for (var k = (lo / binHz).ceil(); k <= (hi / binHz).floor(); k++) {
      s += p[k];
    }
    return dbOf(s);
  }

  final sub = band(tail, 35, 80);
  return KickShape(
    hits,
    tails,
    band(head, 450, 1800) - band(head, 35, 110),
    tails == 0 ? 0 : band(tail, 80, 200) - sub,
    tails == 0 ? 0 : band(tail, 300, 800) - sub,
  );
}

/// What [planKickShape] decided: the head's punch boost and the tail's
/// boom and ring cuts (dB, >= 0).
class KickShapePlan {
  final double tokDb, boomDb, ringDb;
  const KickShapePlan(this.tokDb, this.boomDb, this.ringDb);
  static const none = KickShapePlan(0, 0, 0);
  bool get any => tokDb >= 0.5 || boomDb >= 0.5 || ringDb >= 0.5;
}

/// How [shape] is brought towards [ref]: only past [KickRef.tolerance],
/// part of the way ([amount], Auto = 1), at most 6 dB each.
KickShapePlan planKickShape(KickShape shape, KickRef ref, double amount) {
  if (!shape.valid) return KickShapePlan.none;
  const tol = KickRef.tolerance;
  double part(double short, double k) =>
      (math.max(0.0, short - tol) * k * amount).clamp(0.0, 6.0);
  return KickShapePlan(
    part(ref.tok - shape.tok, 0.6),
    part(shape.boom - ref.boom, 0.7),
    part(shape.ring - ref.ring, 0.7),
  );
}

/// [plan] applied to [x] (a stem, interleaved stereo at [sr]) at [starts]
/// (see [kickStarts]), in place: the 450-1800 Hz band raised over each
/// hit's first 45 ms ([head]), the 80-200 and 300-800 Hz bands eased
/// from 50 ms after it (in over 30 ms) until 8 ms before the next hit, at
/// most 450 ms ([tail]). The head band is added as a scaled copy of
/// itself; the tail cuts are a spectral gain (bin by bin, the bands'
/// edges tapered over a third of an octave) faded in and out with the
/// window. Between the windows the stem is untouched.
void shapeKicks(
  Float32List x,
  int sr,
  List<int> starts,
  KickShapePlan plan, {
  bool head = true,
  bool tail = true,
}) {
  final n = x.length ~/ 2;
  if (n == 0 || starts.isEmpty) return;
  final gHead = Float32List(n), gTail = Float32List(n);
  final ms = sr / 1000;
  final sorted = [...starts]..sort();
  for (var q = 0; q < sorted.length; q++) {
    final o = sorted[q];
    final next = q + 1 < sorted.length ? sorted[q + 1] : n;
    // Head: in over 3 ms before the start, flat to 35 ms, out by 45 ms.
    final ha = (o - 3 * ms).round(), hb = (o + 35 * ms).round();
    final hc = math.min((o + 45 * ms).round(), next);
    for (var i = math.max(0, ha); i < math.min(n, hc); i++) {
      double w;
      if (i < o) {
        w = 0.5 - 0.5 * math.cos(math.pi * (i - ha) / (o - ha));
      } else if (i < hb) {
        w = 1;
      } else {
        w = 0.5 + 0.5 * math.cos(math.pi * (i - hb) / math.max(1, hc - hb));
      }
      if (w > gHead[i]) gHead[i] = w;
    }
    // Tail: in from 50 ms over 30 ms, out over 8 ms before the next hit
    // (or by 450 ms).
    final ta = (o + 50 * ms).round(), tb = (o + 80 * ms).round();
    final te = math.min(next - (8 * ms).round(), (o + 450 * ms).round());
    final out = (8 * ms).round();
    for (var i = math.max(0, ta); i < math.min(n, te + out); i++) {
      var w = i < tb
          ? 0.5 - 0.5 * math.cos(math.pi * (i - ta) / (tb - ta))
          : 1.0;
      if (i >= te) w *= 0.5 + 0.5 * math.cos(math.pi * (i - te) / out);
      if (w > gTail[i]) gTail[i] = w;
    }
  }
  void bandAdd(double lo, double hi, double db, Float32List gate) {
    if (db.abs() < 0.1) return;
    final b = filterStereo(x, [
      Biquad.highpass(lo, sr),
      Biquad.highpass(lo, sr),
      Biquad.lowpass(hi, sr),
      Biquad.lowpass(hi, sr),
    ]);
    final a = fromDb(db) - 1;
    for (var i = 0; i < n; i++) {
      final g = gate[i];
      if (g <= 0) continue;
      x[2 * i] += a * g * b[2 * i];
      x[2 * i + 1] += a * g * b[2 * i + 1];
    }
  }

  if (head) bandAdd(450, 1800, plan.tokDb, gHead);
  if (!tail || (plan.boomDb < 0.1 && plan.ringDb < 0.1)) return;
  // The tail's cuts in the spectrum (a band copy subtracted would not cut
  // where its phase turns): per bin, the bands' weights (flat inside,
  // tapering over a third of an octave outside), per frame the gate.
  final bins = stftSize ~/ 2 + 1;
  final binHz = sr / stftSize;
  double weight(double f, double lo, double hi) {
    if (f >= lo && f <= hi) return 1;
    final o = f < lo ? math.log(lo / f) : math.log(f / hi);
    final t = o / (math.ln2 / 3);
    return t >= 1 ? 0 : 0.5 + 0.5 * math.cos(math.pi * t);
  }

  final cut = Float64List.fromList([
    for (var b = 0; b < bins; b++)
      plan.boomDb * weight(b * binHz, 80, 200) +
          plan.ringDb * weight(b * binHz, 300, 800),
  ]);
  final gain = Float64List(bins);
  final y = stftPass(x, 0, (k, fr, _) {
    final g = gTail[(k * stftHop).clamp(0, n - 1)];
    for (var b = 0; b < bins; b++) {
      gain[b] = g <= 0 || cut[b] <= 0 ? 1 : fromDb(-cut[b] * g);
    }
    applyMidSide(fr, gain, gain);
  });
  x.setAll(0, y);
}
