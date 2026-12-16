// Cleanify Studio's tonal balance: the remix's octave bands measured
// against a genre target (dance or pop: band levels over the mean of the
// 315 Hz-5 kHz bands, read off pro mixes), and only what lies outside a
// tolerance around the target corrected, part of the way, within limits.
//
// Per stem: every band's correction goes to the stems that should carry
// it, in proportion to what they hold there: the low-mid cut to the
// synths, bass and drums (the vocal's body is left alone), the 70-200 Hz
// punch to the drums and bass (dance music only), the 4-8 kHz presence to
// the synths and drums (the vocal only a little, and only when it is not
// harsh).
//
// Over time: the plan comes from the song's full sections (within a few
// dB of its loud level); a quieter section gets less of the cuts, and a
// boost only goes where its stem is playing in that band (a breakdown
// without a kick gets no kick body). The gains change slowly (seconds), so
// nothing pumps.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_analysis.dart' show Fft;
import 'clean_dsp.dart';
import 'clean_spectral.dart' show stftSize;
import 'clean_studio.dart' show stftPass, applyMidSide;

/// The bands' centres (Hz): octaves, 40 Hz to 10 kHz.
const toneBands = [40.0, 80, 160, 315, 630, 1250, 2500, 5000, 10000];

/// A genre's target: band levels (dB) over the mean of the 315 Hz-5 kHz
/// bands, and how far a mix may sit off it (dB, below and above).
class ToneTarget {
  final String name;
  final List<double> level, below, above;
  const ToneTarget(this.name, this.level, this.below, this.above);

  /// Dance (house, trance, hard dance): the median of pro EDM masters.
  /// A strong sub is the genre's own (a wide tolerance up); the 80-160 Hz
  /// punch is not optional.
  static const dance = ToneTarget(
    'dance',
    [3.0, 6.4, 5.3, 3.0, 2.0, -0.4, -2.4, -2.4, -5.7],
    [4.0, 2.0, 2.0, 2.5, 2.5, 2.5, 2.5, 1.5, 3.0],
    [5.0, 4.0, 3.0, 1.5, 1.5, 2.5, 2.5, 3.0, 3.5],
  );

  /// Hard dance (hardstyle, hardcore, uptempo: four on the floor at
  /// 135-210 BPM): a pro classic hardstyle master (its drops and the whole
  /// song read alike: 12 dB of sub from the kick's long tonal tail, a
  /// clean 160-315 Hz, the kick's tok at 630 Hz) weighed two to one with
  /// [dance]. Its low mids sit 1.5-2 dB under dance's, its sub 6 over.
  static const hardDance = ToneTarget(
    'hard dance',
    [9.0, 7.6, 3.3, 1.2, 3.3, 0.0, -1.9, -2.6, -4.6],
    [4.0, 2.0, 2.0, 2.5, 2.5, 2.5, 2.5, 1.5, 3.0],
    [4.0, 3.0, 2.0, 1.5, 1.5, 2.5, 2.5, 3.0, 3.5],
  );

  /// Pop and everything else: a pink-ish slope with a natural vocal
  /// body (a human-mixed pop master sits inside it).
  static const pop = ToneTarget(
    'pop',
    [0.0, 3.0, 2.0, 2.5, 2.5, 0.5, -2.5, -3.5, -6.0],
    [5.0, 4.0, 3.0, 3.0, 3.0, 3.0, 3.0, 3.0, 4.0],
    [4.0, 3.5, 3.0, 2.5, 2.5, 3.0, 3.0, 3.0, 3.5],
  );
}

/// What [planTone] decided (for the report and the log).
class TonePlan {
  final ToneTarget target;

  /// The mix's band levels (as [ToneTarget.level]) and the correction per
  /// band (dB).
  final List<double> measured, correction;

  /// Per stem (drums, bass, other, vocals), per band: its gain (dB, at a
  /// full section).
  final List<List<double>> stemDb;

  /// Per stem, per band, per frame of [hopSec]: how much of the boost
  /// applies (0..1, the stem playing in the band); per frame: how much of
  /// the cuts applies (the section's fullness).
  final List<List<Float32List>> active;
  final Float32List full;
  final double hopSec;

  const TonePlan(
    this.target,
    this.measured,
    this.correction,
    this.stemDb,
    this.active,
    this.full,
    this.hopSec,
  );

  bool get any => stemDb.any((s) => s.any((g) => g.abs() >= 0.2));
}

const _n = 8192;

/// Per frame (8192 samples, hop 4096) and band: the power of [x]'s mono
/// sum in each of [toneBands] (an octave around its centre).
List<Float32List> bandPowers(Float32List x, int sr) {
  final len = x.length ~/ 2;
  const hop = _n ~/ 2;
  final frames = len < _n ? 0 : (len - _n) ~/ hop + 1;
  final fft = Fft(_n);
  final re = Float64List(_n), im = Float64List(_n);
  final win = Float64List(_n);
  for (var i = 0; i < _n; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / _n);
  }
  final binHz = sr / _n;
  final lo = [for (final c in toneBands) (c / math.sqrt2 / binHz).ceil()];
  final hi = [for (final c in toneBands) (c * math.sqrt2 / binHz).floor()];
  final out = List.generate(toneBands.length, (_) => Float32List(frames));
  for (var k = 0; k < frames; k++) {
    final o = k * hop;
    for (var i = 0; i < _n; i++) {
      re[i] = win[i] * 0.5 * (x[2 * (o + i)] + x[2 * (o + i) + 1]);
      im[i] = 0;
    }
    fft.run(re, im);
    for (var b = 0; b < toneBands.length; b++) {
      var s = 0.0;
      for (var j = lo[b]; j <= hi[b]; j++) {
        s += re[j] * re[j] + im[j] * im[j];
      }
      out[b][k] = s;
    }
  }
  return out;
}

/// Levels (dB) of [p] (powers per band) as [ToneTarget.level] reads them.
List<double> toneShape(List<double> p) {
  final db = [for (final v in p) dbOf(v)];
  var mid = 0.0;
  for (var b = 3; b <= 7; b++) {
    mid += db[b];
  }
  mid /= 5;
  return [for (final v in db) v - mid];
}

/// Which stems carry a band's cut (c) and boost (b): drums, bass, other,
/// vocals; the vocal's weight is applied in [planTone].
const _cutStems = [
  [true, true, false, false], // 40
  [true, true, true, false], // 80
  [true, true, true, false], // 160
  [true, true, true, false], // 315
  [true, true, true, false], // 630
  [true, false, true, false], // 1250
  [true, false, true, true], // 2500
  [true, false, true, true], // 5000
  [true, false, true, true], // 10000
];
const _boostStems = [
  [true, true, false, false],
  [true, true, false, false],
  [true, true, false, false],
  [false, false, true, false],
  [false, false, true, false],
  [false, false, true, true],
  [false, false, true, true],
  [true, false, true, true],
  [true, false, true, true],
];

/// Most correction per band (dB): boosts, cuts; and the most one stem's
/// band may move.
const _maxBoost = [0.0, 5.0, 4.0, 1.5, 1.5, 1.5, 2.0, 3.0, 2.5];
const _maxCut = [5.0, 2.0, 2.5, 3.0, 3.0, 2.0, 2.0, 2.0, 2.0];
const _maxStemBoost = 8.0, _maxStemCut = 6.0;

/// The tonal-balance plan for [stems] (drums, bass, other, vocals:
/// interleaved stereo at [sr]): [dance] picks the target ([hardDance]: the
/// hard-dance one); [amount] scales it (Auto = 1); [vocalOk] lets the
/// vocal take a share of the presence boost; [maxPunchDb] caps the 70-200 Hz
/// boost (a synthesized kick's low end is as it was made).
TonePlan planTone(
  List<Float32List> stems,
  int sr, {
  required bool dance,
  bool hardDance = false,
  double amount = 1,
  bool vocalOk = true,
  double maxPunchDb = double.infinity,
}) {
  final target = !dance
      ? ToneTarget.pop
      : hardDance
      ? ToneTarget.hardDance
      : ToneTarget.dance;
  final nb = toneBands.length;
  final p = [for (final s in stems) bandPowers(s, sr)];
  final frames = p[0][0].length;
  final hopSec = (_n ~/ 2) / sr;
  // The mix's band powers per frame (the stems add up, near enough).
  final mix = List.generate(nb, (b) {
    final m = Float32List(frames);
    for (final s in p) {
      for (var k = 0; k < frames; k++) {
        m[k] += s[b][k];
      }
    }
    return m;
  });
  // Section level (~3 s) and the full sections: within 4 dB of the loud
  // level (its 90th percentile).
  final tot = Float32List(frames);
  for (var k = 0; k < frames; k++) {
    for (var b = 0; b < nb; b++) {
      tot[k] += mix[b][k];
    }
  }
  final sec = _smoothDb(tot, (3 / hopSec).round());
  final loud = frames == 0 ? 0.0 : percentile([...sec], 0.9);
  final full = Float32List(frames);
  for (var k = 0; k < frames; k++) {
    full[k] = ((sec[k] - (loud - 9)) / 5).clamp(0.0, 1.0);
  }
  final pick = [
    for (var k = 0; k < frames; k++)
      if (sec[k] >= loud - 4) k,
  ];
  List<double> sumOver(List<Float32List> bands) => [
    for (var b = 0; b < nb; b++)
      pick.fold<double>(0, (a, k) => a + bands[b][k]),
  ];
  final mixP = sumOver(mix);
  final stemP = [for (final s in p) sumOver(s)];
  final measured = frames == 0 ? List.filled(nb, 0.0) : toneShape(mixP);
  final corr = List.filled(nb, 0.0);
  final stemDb = List.generate(stems.length, (_) => List.filled(nb, 0.0));
  // A balance off its target in one band only is the mix's own character
  // (a chiptune's 80 Hz, a pro master's heavy sub); an imbalance (an AI
  // render's) is off in two bands or more, each by 1 dB past the
  // tolerance. Only an imbalance is corrected.
  var off = 0;
  for (var b = 0; b < nb && pick.length >= 20; b++) {
    final d = measured[b] - target.level[b];
    if (d > target.above[b] + 1 || d < -target.below[b] - 1) off++;
  }
  if (pick.length >= 20 && off >= 2) {
    for (var b = 0; b < nb; b++) {
      final d = measured[b] - target.level[b];
      var c = 0.0;
      final k = b <= 2 || b == 7 ? 0.85 : 0.7;
      if (d > target.above[b]) c = -(d - target.above[b]) * k;
      if (d < -target.below[b]) c = (-target.below[b] - d) * k;
      // Punch under 200 Hz is added for dance only (a ballad's low end is
      // its own).
      if (!dance && b <= 2 && c > 0) c = 0;
      // Nor is a heavy sub taken far down outside dance (an 808 is a
      // style, a mud it is not).
      if (!dance && b <= 1 && c < 0) c = math.max(c, b == 0 ? -3.0 : -1.5);
      c = c.clamp(-_maxCut[b], _maxBoost[b]) * amount;
      c = c.clamp(-_maxCut[b] * 1.25, _maxBoost[b] * 1.25);
      if (b >= 1 && b <= 2) c = math.min(c, maxPunchDb);
      corr[b] = c;
    }
    // A low-end boost spills half way into the band under it (the gains
    // are interpolated between band centres): where that band has no room
    // left over its target, it is lowered by the spill (an AI hard-dance
    // mix, all 40 Hz sub and no 80 Hz punch, gets the punch without more
    // sub).
    for (var b = 1; b <= 2; b++) {
      if (corr[b] <= 0) continue;
      final room =
          target.level[b - 1] +
          target.above[b - 1] -
          (measured[b - 1] + corr[b - 1]);
      final spill = 0.5 * corr[b];
      if (spill > room) {
        corr[b - 1] = math.max(
          -_maxCut[b - 1] * 1.25,
          corr[b - 1] - (spill - math.max(0.0, room)),
        );
      }
    }
    for (var b = 0; b < nb; b++) {
      final c = corr[b];
      if (c.abs() < 0.2) continue;
      // The stems that take it, and the gain that moves the mix's band by
      // c when only they change.
      final who = c > 0 ? _boostStems[b] : _cutStems[b];
      var inS = 0.0;
      for (var s = 0; s < stems.length; s++) {
        if (who[s]) inS += stemP[s][b] * (s == 3 ? 0.5 : 1);
      }
      if (inS <= mixP[b] * 0.05) continue; // nothing there to move
      final want = fromDb(c) * fromDb(c); // power ratio
      final g = 1 + (want - 1) * mixP[b] / inS;
      var gDb = g <= 0.01 ? -_maxStemCut : dbOf(g);
      gDb = gDb.clamp(-_maxStemCut, _maxStemBoost);
      for (var s = 0; s < stems.length; s++) {
        if (!who[s]) continue;
        var v = gDb;
        if (s == 3) {
          // The vocal: half, and its presence only when allowed.
          v = c > 0 && !vocalOk ? 0 : gDb * 0.5;
          v = v.clamp(-1.5, 1.5);
        }
        stemDb[s][b] = v;
      }
    }
  }
  // A stem plays in a band when its level there (~2 s) is within 12 dB of
  // its level there in the full sections.
  final active = <List<Float32List>>[];
  for (var s = 0; s < stems.length; s++) {
    final per = <Float32List>[];
    for (var b = 0; b < nb; b++) {
      final lv = _smoothDb(p[s][b], (2 / hopSec).round());
      final ref = pick.isEmpty ? 0.0 : dbOf(stemP[s][b] / pick.length);
      final a = Float32List(frames);
      for (var k = 0; k < frames; k++) {
        a[k] = ((lv[k] - (ref - 12)) / 6).clamp(0.0, 1.0);
      }
      per.add(a);
    }
    active.add(per);
  }
  return TonePlan(target, measured, corr, stemDb, active, full, hopSec);
}

/// Per-frame dB of [p] averaged over 2 * [half] + 1 frames.
Float32List _smoothDb(Float32List p, int half) {
  final n = p.length;
  final cum = Float64List(n + 1);
  for (var k = 0; k < n; k++) {
    cum[k + 1] = cum[k] + p[k];
  }
  final out = Float32List(n);
  for (var k = 0; k < n; k++) {
    final a = math.max(0, k - half), b = math.min(n, k + half + 1);
    out[k] = dbOf((cum[b] - cum[a]) / (b - a));
  }
  return out;
}

/// Gain (dB) at [f] Hz from per-band gains [g] (linear in log frequency
/// between the band centres, held past the ends; nothing under 20 Hz
/// moves more than the 40 Hz band).
double toneCurveAt(List<double> g, double f) {
  if (f <= toneBands.first) return g.first;
  if (f >= toneBands.last) return g.last;
  var i = 0;
  while (toneBands[i + 1] < f) {
    i++;
  }
  final t =
      math.log(f / toneBands[i]) / math.log(toneBands[i + 1] / toneBands[i]);
  return g[i] + (g[i + 1] - g[i]) * t;
}

/// Stem [s] of [plan] applied to [x] (interleaved stereo at [sr]): each
/// band's gain, the cuts scaled by the section's fullness and the boosts
/// by the stem playing there, smoothed over ~1 s.
Float32List applyTone(Float32List x, int sr, TonePlan plan, int s) {
  final g = plan.stemDb[s];
  if (g.every((v) => v.abs() < 0.2)) return x;
  final nb = toneBands.length;
  final bins = stftSize ~/ 2 + 1;
  final binHz = sr / stftSize;
  // Per-bin weight of each band (the curve's hat functions).
  final w = List.generate(nb, (b) {
    final one = List.filled(nb, 0.0)..[b] = 1;
    return Float64List.fromList([
      for (var k = 0; k < bins; k++) toneCurveAt(one, math.max(1, k * binHz)),
    ]);
  });
  final frames = plan.full.length;
  // Per tone frame, band gain (dB) now, smoothed (~1 s each way).
  final now = List.generate(nb, (b) {
    final v = Float32List(math.max(1, frames));
    for (var k = 0; k < frames; k++) {
      final a = g[b] >= 0 ? plan.active[s][b][k] : plan.full[k];
      v[k] = g[b] * math.min(a, g[b] >= 0 ? plan.full[k] + 0.3 : 1.0);
    }
    return _smoothLin(v, (1 / plan.hopSec).round());
  });
  final gain = Float64List(bins);
  final cur = Float64List(nb);
  return stftPass(x, 0, (k, f, db) {
    // STFT frame k is centred on k * hop; the tone frame t covers
    // [t * hop2, t * hop2 + 8192).
    final sec = k * (stftSize ~/ 4) / sr;
    final tf = ((sec - _n / 2 / sr) / plan.hopSec).clamp(
      0.0,
      math.max(0, frames - 1).toDouble(),
    );
    final i0 = tf.floor(), i1 = math.min(i0 + 1, math.max(0, frames - 1));
    final fr = tf - i0;
    for (var b = 0; b < nb; b++) {
      cur[b] = frames == 0 ? g[b] : now[b][i0] + (now[b][i1] - now[b][i0]) * fr;
    }
    for (var k2 = 0; k2 < bins; k2++) {
      var d = 0.0;
      for (var b = 0; b < nb; b++) {
        d += cur[b] * w[b][k2];
      }
      gain[k2] = fromDb(d);
    }
    applyMidSide(f, gain, gain);
  });
}

Float32List _smoothLin(Float32List v, int half) {
  final n = v.length;
  final cum = Float64List(n + 1);
  for (var k = 0; k < n; k++) {
    cum[k + 1] = cum[k] + v[k];
  }
  final out = Float32List(n);
  for (var k = 0; k < n; k++) {
    final a = math.max(0, k - half), b = math.min(n, k + half + 1);
    out[k] = (cum[b] - cum[a]) / (b - a);
  }
  return out;
}

/// The harmonics of [stereo]'s sub (25-90 Hz: the bass or the kick's
/// boom), 65-220 Hz only: what a sub that is all fundamental lacks to be
/// heard as punch (on small speakers above all). The sub, divided by its
/// own envelope (so every note makes the same harmonics whatever its
/// level), is rectified (the even harmonics) and soft-clipped (the odd),
/// band-passed and put back at the envelope's level. Mono (the low end
/// is). A sub that plays nothing makes nothing.
Float32List subHarmonics(
  Float32List stereo,
  int sr, {
  List<int> kicks = const [],
}) {
  final n = stereo.length ~/ 2;
  final sub = filterMono(monoOf(stereo), [
    Biquad.highpass(25, sr),
    Biquad.lowpass(90, sr),
    Biquad.lowpass(90, sr),
  ]);
  final att = math.exp(-1 / (0.005 * sr)), rel = math.exp(-1 / (0.06 * sr));
  final raw = Float32List(n);
  final env = Float32List(n);
  var e = 0.0;
  for (var i = 0; i < n; i++) {
    final v = sub[i].abs();
    e = v > e ? v + (e - v) * att : v + (e - v) * rel;
    env[i] = e;
  }
  final top = n == 0
      ? 0.0
      : percentile([for (var i = 0; i < n; i += 64) env[i]], 0.99);
  final floor = top * 1e-3;
  for (var i = 0; i < n; i++) {
    if (env[i] <= floor) continue;
    final xn = (sub[i] / env[i]).clamp(-1.5, 1.5);
    raw[i] = 0.7 * xn.abs() + _tanh(2.5 * xn) - 0.85 * xn;
  }
  final h = filterMono(raw, [
    Biquad.highpass(65, sr),
    Biquad.highpass(65, sr),
    Biquad.lowpass(220, sr),
    Biquad.lowpass(220, sr),
  ]);
  // Out of the kick's way: none for 50 ms from each kick, back over
  // 100 ms (the kick's own punch stays clean; added under it, the
  // harmonics beat with its body and the hit reads as a flam).
  final duck = Float32List(n)..fillRange(0, n, 1);
  final hold = (0.05 * sr).round(), back = (0.1 * sr).round();
  for (final k in kicks) {
    for (
      var i = math.max(0, k - (0.005 * sr).round());
      i < math.min(n, k + hold + back);
      i++
    ) {
      final d = i - k - hold;
      final g = d <= 0 ? 0.0 : 0.5 - 0.5 * math.cos(math.pi * d / back);
      if (g < duck[i]) duck[i] = g;
    }
  }
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final v = h[i] * env[i] * duck[i];
    out[2 * i] = v;
    out[2 * i + 1] = v;
  }
  return out;
}

double _tanh(double x) {
  final e2 = math.exp(2 * x);
  return (e2 - 1) / (e2 + 1);
}

/// How much (power ratio, linear amplitude) of [h] to add so that the
/// stems' 80 and 160 Hz bands over the full sections of [plan] rise by
/// [wantDb]; never louder there than [stems]' bass stem's sub less 6 dB.
double harmonicsGain(
  List<Float32List> stems,
  Float32List h,
  int sr,
  TonePlan plan,
  double wantDb,
) {
  if (wantDb <= 0) return 0;
  final hp = bandPowers(h, sr);
  final p = [for (final s in stems) bandPowers(s, sr)];
  final frames = plan.full.length;
  var mix = 0.0, hh = 0.0, sub = 0.0;
  for (var k = 0; k < frames && k < hp[0].length; k++) {
    if (plan.full[k] < 1) continue;
    for (var b = 1; b <= 2; b++) {
      hh += hp[b][k];
      for (final s in p) {
        mix += s[b][k];
      }
    }
    sub += p[1][0][k];
  }
  if (hh <= 0 || mix <= 0) return 0;
  var g2 = mix * (math.pow(10, wantDb / 10) - 1) / hh;
  g2 = math.min(g2, sub * 0.25 / hh);
  return math.sqrt(math.max(0, g2));
}
