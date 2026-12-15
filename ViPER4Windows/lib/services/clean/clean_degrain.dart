// Cleanify Studio's de-grain: AI generators leave a grainy noise floor
// between the partials of everything pitched (their neural codec's
// quantisation noise): measured on the full mixes, the spectrum's local
// peak-to-valley depth (500 Hz-8 kHz, +-4 bins) is 15-16 dB on AI songs
// and 16.3-19.2 dB on human-made masters (18.1 on the pop control). That
// grain is much of what is heard as "crunch" in a loud AI mix.
//
// On the synths the valleys are deepened (not on the vocal: there it cost
// 2.6 dB of measured vocal clarity on Dream, its breath and consonants
// live between the harmonics):
// per frame and bin, the cell's level under the local peak envelope (the
// loudest of +-5 bins in this frame and the frames either side) is
// expanded downwards, [ratio] dB per dB past [knee], at most [maxCut].
// The partials (at the envelope) are untouched, and so is anything near
// a vocal harmonic when a vocal guard is given. The gains are smoothed
// over three bins and over time (released over ~35 ms), so the
// noise floor goes down without flickering ("musical noise"). Frames that
// are onsets (a broadband jump) keep their attack untouched.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';
import 'clean_spectral.dart' show stftSize;
import 'clean_studio.dart' show stftPass, applyMidSide, onHarmonic;
import 'clean_vocal.dart';

/// The peak-to-valley depth of [x] (dB): per loud frame and bin from
/// 500 Hz to 8 kHz, the loudest minus the quietest of the +-4 bins around
/// it, median (the measure the top of this file quotes).
double peakToValley(Float32List x, int sr) {
  final out = <double>[];
  final tot = <double>[];
  final cells = <Float32List>[];
  final binHz = sr / stftSize;
  final p0 = (500 / binHz).round(), p1 = (8000 / binHz).round();
  var k = 0;
  stftPass(x, 0, (kk, f, db) {
    if (k++ % 3 != 0) return;
    var t = 0.0;
    final c = Float32List(p1 + 6);
    for (var b = 0; b < c.length; b++) {
      final p = f.power(b);
      t += p;
      c[b] = dbOf(p);
    }
    tot.add(t);
    cells.add(c);
  });
  if (tot.isEmpty) return 0;
  final gate = percentile(tot, 0.9) * 0.03;
  for (var i = 0; i < cells.length; i++) {
    if (tot[i] < gate) continue;
    final c = cells[i];
    for (var b = p0; b <= p1; b += 3) {
      var mx = -400.0, mn = 400.0;
      for (var j = b - 4; j <= b + 4; j++) {
        mx = math.max(mx, c[j]);
        mn = math.min(mn, c[j]);
      }
      out.add(mx - mn);
    }
  }
  return out.isEmpty ? 0 : percentile(out, 0.5);
}

/// [x] (interleaved stereo at [sr]) with its valleys deepened (see the
/// top of this file); [amount] 0..1 scales the expansion.
Float32List degrain(
  Float32List x,
  int sr, {
  required double amount,
  double lowHz = 400,
  double highHz = 14000,
  double knee = 6,
  double ratio = 1.0,
  double maxCut = 9,
  VocalTrack? vocal,
}) {
  if (amount <= 0) return x;
  final bins = stftSize ~/ 2 + 1;
  final binHz = sr / stftSize;
  final b0 = math.max(6, (lowHz / binHz).round());
  final b1 = math.min(bins - 7, (highHz / binHz).round());
  final cut = Float64List(bins);
  final state = Float64List(bins);
  final g = Float64List(bins);
  final rel = math.exp(-1 / 3); // ~35 ms at hop 512 / 44.1 kHz
  var prevTot = 0.0;
  return stftPass(x, 1, (k, f, db) {
    final c = db[1];
    // Onset: this frame's 1-8 kHz power 6 dB over the last one's.
    var t = 0.0;
    for (var b = b0; b <= b1; b++) {
      t += f.power(b);
    }
    final onset = prevTot > 0 && t > prevTot * 4;
    prevTot = t;
    final v = vocal == null
        ? 0.0
        : vocal.presence[math.min(math.max(0, k), vocal.frames - 1)].toDouble();
    final f0 = vocal == null
        ? 0.0
        : vocal.f0[math.min(math.max(0, k), vocal.frames - 1)].toDouble();
    for (var b = b0; b <= b1; b++) {
      var env = -400.0;
      for (var j = b - 5; j <= b + 5; j++) {
        env = math.max(env, math.max(c[j], math.max(db[0][j], db[2][j])));
      }
      final depth = env - c[b];
      var want = depth > knee
          ? math.min(maxCut, (depth - knee) * ratio) * amount
          : 0.0;
      if (onset) want = 0;
      if (want > 0 && v > 0.3 && onHarmonic(b * binHz, f0, v)) want = 0;
      cut[b] = want;
    }
    for (var b = b0; b <= b1; b++) {
      final s = (cut[b - 1] + 2 * cut[b] + cut[b + 1]) / 4;
      // Cuts come in at once (the valley is there now) and go over ~35 ms.
      state[b] = s > state[b] ? s : s + (state[b] - s) * rel;
    }
    for (var b = 0; b < bins; b++) {
      g[b] = b < b0 || b > b1 ? 1 : fromDb(-state[b]);
    }
    applyMidSide(f, g, g);
  });
}

/// How much de-grain a stem with [pv] (its [peakToValley], dB) needs,
/// 0..1: none at [clean] (a human-made stem's depth: 16.7 dB on the pop
/// control's synths, 17.5 on its vocal), all of it 2.5 dB under that (AI
/// stems measure 12.3-14.0).
double grainNeed(double pv, {double clean = 16.0}) =>
    ((clean - pv) / 2.5).clamp(0.0, 1.0);
