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
//
// Section by section: the song is cut where its level or balance turns
// (a drop, a break, a build); a full section whose own balance is off
// (an AI second drop that lost the punch the first one has) gets its own
// correction by the same rules, its loudness kept, changing over ~0.6 s
// at its edges. After it is applied the stems are measured again
// ([checkTone]); a section that came out further off its target keeps
// the song's correction.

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

  /// Per stem, per band, per frame: the gain (dB, at a full section) where
  /// a section has its own correction ([sections]); empty when none has.
  final List<List<Float32List>> sectionDb;

  /// Per frame: the level made up in a section corrected on its own (dB,
  /// every band of every stem).
  final Float32List? sectionLevel;

  /// The sections corrected on their own.
  final List<ToneSection> sections;

  const TonePlan(
    this.target,
    this.measured,
    this.correction,
    this.stemDb,
    this.active,
    this.full,
    this.hopSec, {
    this.sectionDb = const [],
    this.sectionLevel,
    this.sections = const [],
  });

  bool get any =>
      stemDb.any((s) => s.any((g) => g.abs() >= 0.2)) || sections.isNotEmpty;
}

/// A section of the song (tone frames [start, end)) with its own balance
/// and correction.
class ToneSection {
  final int start, end;
  final List<double> measured, correction;

  /// The level made up over it (dB).
  final double levelDb;
  const ToneSection(
    this.start,
    this.end,
    this.measured,
    this.correction, [
    this.levelDb = 0,
  ]);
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
/// boost (a synthesized kick's low end is as it was made). [skipSections]: the
/// sections (by their first frame) that keep the song's correction.
TonePlan planTone(
  List<Float32List> stems,
  int sr, {
  required bool dance,
  bool hardDance = false,
  double amount = 1,
  bool vocalOk = true,
  double maxPunchDb = double.infinity,
  Set<int> skipSections = const {},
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
  final corr =
      (pick.length >= 20
          ? _correction(measured, target, dance, amount, maxPunchDb)
          : null) ??
      List.filled(nb, 0.0);
  final stemDb = _stemGains(corr, mixP, stemP, vocalOk);
  // Section by section (clean_tone.dart, [toneSections]): a full section
  // whose own balance is off (an AI drop that lost its punch while the
  // first drop kept it) gets its own correction, by the same rules; the
  // rest keeps the song's. Only where the section differs from the song.
  final secDb = <List<Float32List>>[];
  final secNotes = <ToneSection>[];
  final secRefs = <({int start, int end, List<List<double>> level})>[];
  final secLevel = Float32List(frames);
  if (pick.length >= 20) {
    // Neighbours that sound alike (balance within 2.5 dB RMS over their
    // loud frames) are one section: a drop cut in two by a fill stays one.
    List<double> shapeOf(ToneSpan sc) {
      var ks = [
        for (var k = sc.start; k < sc.end; k++)
          if (sec[k] >= loud - 4) k,
      ];
      if (ks.isEmpty) ks = [for (var k = sc.start; k < sc.end; k++) k];
      return toneShape([
        for (var b = 0; b < nb; b++)
          ks.fold<double>(0, (a, k) => a + mix[b][k]),
      ]);
    }

    final secs = <ToneSpan>[];
    for (final sc in toneSections(mix, hopSec)) {
      if (secs.isNotEmpty) {
        final a = shapeOf(secs.last), b2 = shapeOf(sc);
        var d = 0.0;
        for (var b = 0; b < nb; b++) {
          d += (a[b] - b2[b]) * (a[b] - b2[b]);
        }
        if (math.sqrt(d / nb) < 2.5) {
          secs.last = ToneSpan(secs.last.start, sc.end);
          continue;
        }
      }
      secs.add(sc);
    }
    List<List<double>>? perFrame;
    for (final sc in secs) {
      final sPick = [
        for (var k = sc.start; k < sc.end; k++)
          if (sec[k] >= loud - 4) k,
      ];
      if (sPick.length < (4 / hopSec) || sPick.length < 0.7 * sc.length) {
        continue;
      }
      List<double> over(List<Float32List> bands) => [
        for (var b = 0; b < nb; b++)
          sPick.fold<double>(0, (a, k) => a + bands[b][k]),
      ];
      final sMix = over(mix);
      final sMeasured = toneShape(sMix);
      final c = _correction(sMeasured, target, dance, amount, maxPunchDb);
      if (c == null || skipSections.contains(sc.start)) continue;
      // Only a section that stands out from the song: one that is most of
      // its full part, or sounds like the song as a whole (within 2 dB RMS
      // over the bands), is the song's own character (a pro track left
      // alone keeps it).
      if (sPick.length > 0.6 * pick.length) continue;
      // Only a section well off its target (2 dB RMS past the tolerance
      // over the bands; a pro track's builds and breaks sit near it).
      if (toneOff(sMeasured, target) < 2) continue;
      // Nor an intro or outro (how the song begins and ends is its own), nor
      // a section where the bass or the synths sit out (a break): only a
      // full arrangement is held to the target.
      if (sc.start == 0 || sc.end >= frames) continue;
      var thin = false;
      final mixAll = mixP.fold<double>(0, (a, v) => a + v);
      for (final s in const [1, 2]) {
        if (s >= stems.length) continue;
        final song = stemP[s].fold<double>(0, (a, v) => a + v) / pick.length;
        if (song < mixAll / pick.length * 1e-3) continue;
        var here = 0.0;
        for (var b = 0; b < nb; b++) {
          for (final k in sPick) {
            here += p[s][b][k];
          }
        }
        if (dbOf(here / sPick.length) < dbOf(song) - 6) thin = true;
      }
      if (thin) continue;
      var dev = 0.0;
      for (var b = 0; b < nb; b++) {
        dev += (sMeasured[b] - measured[b]) * (sMeasured[b] - measured[b]);
      }
      if (math.sqrt(dev / nb) < 2) continue;
      // Only a section that needs something else than the song (a band
      // at least 1.5 dB apart).
      var apart = 0.0;
      for (var b = 0; b < nb; b++) {
        apart = math.max(apart, (c[b] - corr[b]).abs());
      }
      if (apart < 1.5) continue;
      final sStem = [for (final s in p) over(s)];
      final g = _stemGains(c, sMix, sStem, vocalOk);
      secRefs.add((
        start: sc.start,
        end: sc.end,
        level: [
          for (final s in sStem) [for (final v in s) dbOf(v / sPick.length)],
        ],
      ));
      perFrame ??= List.generate(
        stems.length * nb,
        (i) => List.filled(frames, stemDb[i ~/ nb][i % nb]),
      );
      for (var s = 0; s < stems.length; s++) {
        for (var b = 0; b < nb; b++) {
          for (var k = sc.start; k < sc.end; k++) {
            perFrame[s * nb + b][k] = g[s][b];
          }
        }
      }
      // Its loudness kept: the fix changes its balance, not its level (a
      // drop whose sub comes down would end quieter than the song's other
      // drops); the change read through the loudness weighting, made up
      // in every band, at most 1.5 dB.
      var was = 0.0, now = 0.0;
      for (var b = 0; b < nb; b++) {
        final w = sMix[b] * math.pow(10, _kWeightDb[b] / 10);
        was += w;
        now += w * math.pow(10, c[b] / 10);
      }
      final make = (dbOf(was) - dbOf(now)).clamp(-1.5, 1.5);
      for (var k = sc.start; k < sc.end; k++) {
        secLevel[k] = make;
      }
      secNotes.add(ToneSection(sc.start, sc.end, sMeasured, c, make));
    }
    if (perFrame != null) {
      for (var s = 0; s < stems.length; s++) {
        secDb.add([
          for (var b = 0; b < nb; b++)
            Float32List.fromList(perFrame[s * nb + b]),
        ]);
      }
    }
  }
  // A stem plays in a band when its level there (~2 s) is within 12 dB of
  // its level there in the full sections (in a section corrected on its
  // own, in that section's full part).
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
      for (final sc in secRefs) {
        final r = sc.level[s][b];
        for (var k = sc.start; k < sc.end; k++) {
          a[k] = ((lv[k] - (r - 12)) / 6).clamp(0.0, 1.0);
        }
      }
      per.add(a);
    }
    active.add(per);
  }
  return TonePlan(
    target,
    measured,
    corr,
    stemDb,
    active,
    full,
    hopSec,
    sectionDb: secDb,
    sectionLevel: secLevel,
    sections: secNotes,
  );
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
  final bySection = plan.sectionDb.isNotEmpty;
  if (!bySection && g.every((v) => v.abs() < 0.2)) return x;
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
    if (bySection) return _sectionGain(plan, s, b);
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

/// The correction (dB per band) that brings [measured] toward [target]
/// (see [planTone]); null when the balance is the mix's own character
/// (off in fewer than two bands).
List<double>? _correction(
  List<double> measured,
  ToneTarget target,
  bool dance,
  double amount,
  double maxPunchDb,
) {
  final nb = toneBands.length;
  // A balance off its target in one band only is the mix's own character
  // (a chiptune's 80 Hz, a pro master's heavy sub); an imbalance (an AI
  // render's) is off in two bands or more, each by 1 dB past the
  // tolerance. Only an imbalance is corrected.
  var off = 0;
  for (var b = 0; b < nb; b++) {
    final d = measured[b] - target.level[b];
    if (d > target.above[b] + 1 || d < -target.below[b] - 1) off++;
  }
  if (off < 2) return null;
  final corr = List.filled(nb, 0.0);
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
  return corr;
}

/// Per stem, per band: the gain (dB) that moves the mix's band ([mixP],
/// summed powers) by [corr] when only the stems that take it ([stemP])
/// change.
List<List<double>> _stemGains(
  List<double> corr,
  List<double> mixP,
  List<List<double>> stemP,
  bool vocalOk,
) {
  final nb = toneBands.length;
  final stemDb = List.generate(stemP.length, (_) => List.filled(nb, 0.0));
  for (var b = 0; b < nb; b++) {
    final c = corr[b];
    if (c.abs() < 0.2) continue;
    final who = c > 0 ? _boostStems[b] : _cutStems[b];
    var inS = 0.0;
    for (var s = 0; s < stemP.length; s++) {
      if (who[s]) inS += stemP[s][b] * (s == 3 ? 0.5 : 1);
    }
    if (inS <= mixP[b] * 0.05) continue; // nothing there to move
    final want = fromDb(c) * fromDb(c); // power ratio
    final g = 1 + (want - 1) * mixP[b] / inS;
    var gDb = g <= 0.01 ? -_maxStemCut : dbOf(g);
    gDb = gDb.clamp(-_maxStemCut, _maxStemBoost);
    for (var s = 0; s < stemP.length; s++) {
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
  return stemDb;
}

/// A stretch of tone frames, [start, end).
class ToneSpan {
  final int start, end;
  const ToneSpan(this.start, this.end);
  int get length => end - start;
}

/// The song's sections in [mix] (powers per band, per frame of [hopSec]):
/// cut where its level or balance turns (a drop, a breakdown, a build),
/// each at least 6 s long. The turn is read as the RMS (over the bands)
/// of the change in level between the 2 s before and the 2 s after; a
/// turn of 3 dB or more cuts, the strongest first.
List<ToneSpan> toneSections(List<Float32List> mix, double hopSec) {
  final nb = mix.length;
  final frames = nb == 0 ? 0 : mix[0].length;
  if (frames == 0) return const [];
  final minLen = (6 / hopSec).round();
  final win = (2 / hopSec).round();
  if (frames < 2 * minLen) return [ToneSpan(0, frames)];
  // Per band level (dB, ~1 s), floored 50 dB under its loud level (a band
  // that falls silent counts as a 50 dB turn, not 200).
  final cum = <Float64List>[];
  for (var b = 0; b < nb; b++) {
    final d = _smoothDb(mix[b], (0.5 / hopSec).round());
    final top = percentile([...d], 0.95);
    final c = Float64List(frames + 1);
    for (var k = 0; k < frames; k++) {
      c[k + 1] = c[k] + math.max(d[k], top - 50);
    }
    cum.add(c);
  }
  final turn = Float64List(frames);
  for (var k = win; k + win <= frames; k++) {
    var s = 0.0;
    for (var b = 0; b < nb; b++) {
      final before = (cum[b][k] - cum[b][k - win]) / win;
      final after = (cum[b][k + win] - cum[b][k]) / win;
      s += (after - before) * (after - before);
    }
    turn[k] = math.sqrt(s / nb);
  }
  // The turns, strongest first, each a local peak, kept apart.
  final cand = <int>[
    for (var k = math.max(1, minLen); k < frames - minLen; k++)
      if (turn[k] >= 3 && turn[k] >= turn[k - 1] && turn[k] >= turn[k + 1]) k,
  ]..sort((a, b) => turn[b].compareTo(turn[a]));
  final cuts = <int>[];
  for (final k in cand) {
    if (cuts.every((c) => (c - k).abs() >= minLen)) cuts.add(k);
  }
  cuts.sort();
  final out = <ToneSpan>[];
  var a = 0;
  for (final c in cuts) {
    out.add(ToneSpan(a, c));
    a = c;
  }
  out.add(ToneSpan(a, frames));
  return out;
}

/// Stem [s]'s gain (dB) in band [b] per tone frame where sections have
/// their own correction: the section's gain, changing over ~0.6 s at a
/// section's edge (on the turn, not a second before it), times how much
/// of it applies (as in [applyTone], smoothed ~1 s each way).
Float32List _sectionGain(TonePlan plan, int s, int b) {
  final frames = plan.full.length;
  final g = _smoothLin(plan.sectionDb[s][b], (0.3 / plan.hopSec).round());
  final up = Float32List(math.max(1, frames)), cut = Float32List(frames);
  for (var k = 0; k < frames; k++) {
    up[k] = math.min(plan.active[s][b][k], plan.full[k] + 0.3);
    cut[k] = plan.full[k];
  }
  final half = (1 / plan.hopSec).round();
  final upS = _smoothLin(up, half), cutS = _smoothLin(cut, half);
  final lv = plan.sectionLevel == null
      ? null
      : _smoothLin(plan.sectionLevel!, (0.3 / plan.hopSec).round());
  final out = Float32List(math.max(1, frames));
  for (var k = 0; k < frames; k++) {
    out[k] = g[k] * (g[k] >= 0 ? upS[k] : cutS[k]) + (lv?[k] ?? 0);
  }
  return out;
}

/// How far [measured] (as [ToneTarget.level]) sits outside [t]'s
/// tolerance: the RMS over the bands of what lies past it (dB).
double toneOff(List<double> measured, ToneTarget t) {
  var s = 0.0;
  for (var b = 0; b < measured.length; b++) {
    final d = measured[b] - t.level[b];
    final o = d > t.above[b]
        ? d - t.above[b]
        : d < -t.below[b]
        ? -t.below[b] - d
        : 0.0;
    s += o * o;
  }
  return math.sqrt(s / measured.length);
}

/// The self-check of [plan] once applied: [stems] (as given to
/// [planTone], after [applyTone]) measured again over the same frames.
/// The song's balance before and after (off its target, [toneOff]), and
/// the sections corrected on their own that came out further off their
/// target than they were (by their first frame).
({double before, double after, Set<int> worse}) checkTone(
  TonePlan plan,
  List<Float32List> stems,
  int sr,
) {
  final nb = toneBands.length;
  final p = [for (final s in stems) bandPowers(s, sr)];
  final frames = p[0][0].length;
  final mix = List.generate(nb, (b) {
    final m = Float32List(frames);
    for (final s in p) {
      for (var k = 0; k < frames; k++) {
        m[k] += s[b][k];
      }
    }
    return m;
  });
  final tot = Float32List(frames);
  for (var k = 0; k < frames; k++) {
    for (var b = 0; b < nb; b++) {
      tot[k] += mix[b][k];
    }
  }
  final sec = _smoothDb(tot, (3 / plan.hopSec).round());
  final loud = frames == 0 ? 0.0 : percentile([...sec], 0.9);
  List<double> over(int a, int e) {
    final ks = [
      for (var k = a; k < e && k < frames; k++)
        if (sec[k] >= loud - 4) k,
    ];
    return toneShape([
      for (var b = 0; b < nb; b++) ks.fold<double>(0, (s, k) => s + mix[b][k]),
    ]);
  }

  final worse = <int>{};
  for (final sc in plan.sections) {
    final now = toneOff(over(sc.start, sc.end), plan.target);
    if (now > toneOff(sc.measured, plan.target) + 0.1) worse.add(sc.start);
  }
  return (
    before: toneOff(plan.measured, plan.target),
    after: frames == 0 ? 0.0 : toneOff(over(0, frames), plan.target),
    worse: worse,
  );
}

/// The loudness weighting (BS.1770's K filter) at [toneBands] (dB).
const _kWeightDb = [-3.0, -0.8, -0.2, 0.0, 0.0, 0.7, 2.6, 3.8, 4.0];
