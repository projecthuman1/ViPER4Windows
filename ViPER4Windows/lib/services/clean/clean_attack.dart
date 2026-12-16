// Cleanify Studio: the attacks of the drums' snares, claps and hats and
// of the synths' plucks and stabs, measured hit by hit and restored where
// an AI render smeared them.
//
// An AI render's hits swell in: the snap of a snare or a clap, the pick of
// a pluck, is spread over 10-20 ms where a played or sampled one is there
// in 1-5. Per stem and band, every hit (an onset away from the kick) is
// read for:
// - its rise: 10% to 90% of its 1 ms envelope's peak (ms);
// - its crest: its loudest 5 ms over the 20 ms that follow (dB): how much
//   the attack stands out of the body.
// Their medians are set against pro mixes (a pro hardstyle master and
// human-made songs, separated the same way). Where a band's hits are
// measured smeared, a transient shaper lifts each rise (its gain follows
// a fast envelope over a slow one: it moves only while the sound rises,
// sample by sample, so there is no pre-echo; smoothed over 1.5 ms, so no
// click), as far as the crest is short, at most a few dB. Around the kick
// nothing changes: the kick is the kick stages' (clean_kickshape.dart,
// clean_kicksynth.dart). The hits are measured again afterwards (the
// self-check): a lift that did not sharpen them, or that made the band
// louder overall (harsher), is taken back.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';

/// Pro attacks, per band (median over the hits, from pro mixes' stems).
class AttackRef {
  /// Drums 1.5-6 kHz (snares, claps), the loudest third of the hits:
  /// crest (dB) and rise (ms). Pro electronic masters read 3.6-5.7 dB and
  /// 3.4-6.3 ms (a pro hardstyle master: 5.7 dB, 3.4 ms); AI dance
  /// renders 2.8-3.6 dB, their rises up to 16 ms.
  static const snapCrest = 5.5, snapRise = 4.0;
}

/// A band's hits: their count and median rise (ms) and crest (dB).
class AttackMeasure {
  final int hits;
  final double riseMs, crestDb;
  const AttackMeasure(this.hits, this.riseMs, this.crestDb);
  static const none = AttackMeasure(0, 0, 0);

  @override
  String toString() =>
      '$hits hits, rise ${riseMs.toStringAsFixed(1)} ms, crest '
      '${crestDb.toStringAsFixed(1)} dB';
}

/// The 1 ms RMS envelope of mono [x] (one value per ms).
Float32List _env(Float32List x, int sr) {
  final blk = math.max(1, sr ~/ 1000);
  final n = x.length ~/ blk;
  final e = Float32List(n);
  for (var j = 0; j < n; j++) {
    var s = 0.0;
    for (var i = j * blk; i < (j + 1) * blk; i++) {
      s += x[i] * x[i];
    }
    e[j] = math.sqrt(s / blk);
  }
  return e;
}

/// Whether ms [j] is within [ms] of a kick hit in [kicks] (sample frames,
/// sorted).
bool _nearKick(List<int> kicks, int j, int sr, double before, double after) {
  if (kicks.isEmpty) return false;
  final s = j * math.max(1, sr ~/ 1000); // the envelope's ms, in samples
  var lo = 0, hi = kicks.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (kicks[mid] < s) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  for (final i in [lo - 1, lo]) {
    if (i < 0 || i >= kicks.length) continue;
    final d = (s - kicks[i]) / sr * 1000;
    if (d >= -before && d <= after) return true;
  }
  return false;
}

/// The hits (onsets, ms) of a band's 1 ms envelope [e]: rises of 8 dB or
/// more over 15 ms, within 30 dB of the band's loud level, 60 ms apart,
/// away from the [kicks].
List<int> _onsets(Float32List e, int sr, List<int> kicks) {
  final n = e.length;
  if (n < 100) return const [];
  final sorted = Float32List.fromList(e)..sort();
  final loud = sorted[(n * 0.99).floor()];
  final gate = loud * 0.0316; // -30 dB
  final out = <int>[];
  var last = -1000;
  for (var j = 15; j < n - 30; j++) {
    if (j - last < 60) continue;
    final before = math.max(e[j - 15], loud * 1e-4);
    if (e[j] < gate || e[j] < before * 2.5) continue;
    // The onset: back to where the rise starts (first ms over 2x before).
    var o = j;
    while (o > j - 14 && e[o - 1] > before * 1.4) {
      o--;
    }
    if (_nearKick(kicks, o, sr, 25, 60)) {
      last = j;
      continue;
    }
    out.add(o);
    last = j;
  }
  return out;
}

/// The hits of mono [x] (one band of a stem at [sr]) away from [kicks]
/// (sample frames, sorted): see the top of this file.
AttackMeasure measureAttacks(
  Float32List x,
  int sr, {
  List<int> kicks = const [],
}) => _measure(_hits(x, sr, kicks));

/// A hit: its 10% point and its peak (ms), its peak level, its rise (ms)
/// and its crest (dB).
typedef _Hit = ({int t10, int pk, double top, double rise, double crest});

/// The hits of mono [x] away from [kicks] (see [measureAttacks]).
List<_Hit> _hits(Float32List x, int sr, List<int> kicks) {
  final e = _env(x, sr);
  final on = _onsets(e, sr, kicks);
  final out = <_Hit>[];
  for (final o in on) {
    // Its peak within 40 ms.
    var pk = o;
    for (var j = o; j < math.min(e.length, o + 40); j++) {
      if (e[j] > e[pk]) pk = j;
    }
    final base = e[math.max(0, o - 1)];
    final top = e[pk];
    if (top <= base * 1.5) continue;
    final a10 = base + 0.1 * (top - base), a90 = base + 0.9 * (top - base);
    var t10 = o, t90 = pk;
    while (t10 < pk && e[t10] < a10) {
      t10++;
    }
    for (var j = t10; j <= pk; j++) {
      if (e[j] >= a90) {
        t90 = j;
        break;
      }
    }
    // Sub-ms: where the envelope crosses, linearly.
    double cross(int j, double lv) {
      if (j <= 0) return j.toDouble();
      final d = e[j] - e[j - 1];
      return d > 0
          ? j - 1 + ((lv - e[j - 1]) / d).clamp(0.0, 1.0)
          : j.toDouble();
    }

    final rise = math.max(0.0, cross(t90, a90) - cross(t10, a10));
    // Crest: the loudest 5 ms (centred on the peak) over the next 20.
    var p5 = 0.0, b20 = 0.0;
    for (var j = pk - 2; j <= pk + 2; j++) {
      if (j >= 0 && j < e.length) p5 += e[j] * e[j];
    }
    for (var j = pk + 3; j < pk + 23 && j < e.length; j++) {
      b20 += e[j] * e[j];
    }
    out.add((
      t10: t10,
      pk: pk,
      top: top,
      rise: rise,
      crest: dbOf(p5 / 5) - dbOf(b20 / 20),
    ));
  }
  return out;
}

/// The loudest third of [hits]: the snares and claps themselves, not the
/// ghost notes and fills under them.
List<_Hit> _loudest(List<_Hit> hits) {
  if (hits.length < 48) return const [];
  final cut = percentile([for (final h in hits) h.top], 2 / 3);
  return [
    for (final h in hits)
      if (h.top >= cut) h,
  ];
}

AttackMeasure _measure(List<_Hit> hits) {
  final l = _loudest(hits);
  if (l.isEmpty) return AttackMeasure(hits.length, 0, 0);
  return AttackMeasure(
    l.length,
    percentile([for (final h in l) h.rise], 0.5),
    percentile([for (final h in l) h.crest], 0.5),
  );
}

/// What [restoreAttacks] did to one band.
class AttackResult {
  final Float32List audio;
  final AttackMeasure before, after;

  /// The largest lift (dB) and whether the self-check took it back.
  final double liftDb;
  final bool undone;
  const AttackResult(
    this.audio,
    this.before,
    this.after,
    this.liftDb, {
    this.undone = false,
  });
  bool get changed => liftDb > 0 && !undone;
}

/// The gain (dB) per sample that sharpens [hits] (of a band at [sr], its
/// 1 ms envelope [e], [n] sample frames long) at [scale]: per hit whose
/// rise is over [refRise], the rise reshaped to one of [refRise] ms ending
/// at its peak (the envelope held under a quadratic rise to the peak:
/// only the smear before the peak is taken down, at most [maxCut] dB; the
/// peak and the hit itself stay); where its crest is short of
/// [refCrest] too, the smear after the peak (4-28 ms) eased as far, at
/// most half of [maxCut]. Nothing is added: no harshness, no pre-echo.
Float32List _hitGains(
  List<_Hit> hits,
  Float32List e,
  int sr,
  int n,
  double refCrest,
  double refRise,
  double scale,
  double maxCut,
) {
  final g = Float32List(n);
  final blk = math.max(1, sr ~/ 1000);
  final most = maxCut * scale;
  // Per ms first, then to samples (linear between ms centres).
  final gm = Float32List(e.length);
  for (final h in hits) {
    if (h.rise > refRise * 1.25) {
      final r = refRise;
      for (var j = math.max(0, h.t10 - 4); j < h.pk; j++) {
        final u = ((j - (h.pk - r)) / r).clamp(0.0, 1.0);
        final tgt = e[h.pk] * math.max(u * u, 0.01);
        if (e[j] <= tgt) continue;
        final d = math.max(-most, ampDb(tgt / e[j]));
        if (d < gm[j]) gm[j] = d;
      }
    }
    final short = refCrest - h.crest;
    if (short > 0.5 && h.rise > refRise) {
      final d = math.min(0.5 * most, short * scale);
      for (var j = h.pk + 4; j < math.min(e.length, h.pk + 29); j++) {
        final x = (j - (h.pk + 4)) / 25;
        final w = x < 0.2 ? x / 0.2 : 1 - (x - 0.2) / 0.8;
        final v = -d * w;
        if (v < gm[j]) gm[j] = v;
      }
    }
  }
  for (var i = 0; i < n; i++) {
    final p = i / blk - 0.5;
    final j = p.floor();
    if (j < -1 || j >= e.length) continue;
    final a = j < 0 ? 0.0 : gm[j], b = j + 1 < e.length ? gm[j + 1] : 0.0;
    if (a == 0 && b == 0) continue;
    g[i] = a + (b - a) * (p - j);
  }
  // Smoothed over ~1 ms, both ways (no click, no shift).
  final c = math.exp(-1 / (0.5 * blk));
  var s = 0.0;
  for (var i = 0; i < n; i++) {
    s = g[i] + (s - g[i]) * c;
    g[i] = s;
  }
  s = 0;
  for (var i = n - 1; i >= 0; i--) {
    s = g[i] + (s - g[i]) * c;
    g[i] = s;
  }
  return g;
}

/// [x] (a stem, interleaved stereo at [sr]) with the attacks of its
/// [lo]-[hi] Hz band restored (see the top of this file) towards
/// [refCrest] dB and [refRise] ms, at [amount] (0..1); hits near the
/// [kicks] (sample frames, sorted) are left alone.
AttackResult restoreAttacks(
  Float32List x,
  int sr, {
  required double lo,
  required double hi,
  required double refCrest,
  required double refRise,
  required double amount,
  List<int> kicks = const [],
  double maxDb = 12,
}) {
  List<Biquad> split() => [
    Biquad.highpass(lo, sr),
    Biquad.highpass(lo, sr),
    if (hi > 0) ...[Biquad.lowpass(hi, sr), Biquad.lowpass(hi, sr)],
  ];
  final band = _zeroPhase(x, split);
  final env = _env(monoOf(band), sr);
  final hits = _hits(monoOf(band), sr, kicks);
  final m0 = _measure(hits);
  // Smeared: the hits rise slower than the reference's, by a quarter.
  final short = m0.riseMs - refRise * 1.25;
  if (m0.crestDb == 0 || short <= 0 || amount <= 0) {
    return AttackResult(x, m0, m0, 0);
  }
  Float32List apply(double scale) {
    final g = _hitGains(
      hits,
      env,
      sr,
      x.length ~/ 2,
      refCrest,
      refRise,
      amount * scale,
      maxDb,
    );
    final out = Float32List.fromList(x);
    for (var i = 0; i < g.length; i++) {
      if (g[i] == 0) continue;
      final a = fromDb(g[i]) - 1;
      out[2 * i] += a * band[2 * i];
      out[2 * i + 1] += a * band[2 * i + 1];
    }
    return out;
  }

  double energy(Float32List y) {
    var s = 0.0;
    for (final v in y) {
      s += v * v;
    }
    return dbOf(s);
  }

  // Self-check: the band measured again; a lift that did not sharpen the
  // hits (a crest 0.3 dB up or a rise 1 ms shorter), took from their
  // punch (the crest down) or raised the band's level over 1 dB
  // (harsher), is halved once, then taken back.
  final e0 = energy(band);
  for (final scale in [1.0, 0.5]) {
    final y = apply(scale);
    final yb = _zeroPhase(y, split);
    final m1 = measureAttacks(monoOf(yb), sr, kicks: kicks);
    final sharper =
        m1.crestDb >= m0.crestDb + 0.3 || m1.riseMs <= m0.riseMs - 1;
    // (and its hits no less over their body: a crest no more than
    // 0.25 dB down)
    final punchy = m1.crestDb >= m0.crestDb - 0.25;
    if (sharper && punchy && energy(yb) - e0 <= 1.0) {
      return AttackResult(y, m0, m1, maxDb * amount * scale);
    }
  }
  return AttackResult(x, m0, m0, short, undone: true);
}

/// [x] (interleaved stereo) through [filters] forwards and then backwards:
/// zero phase, so x less it holds none of its band (a gain on the band
/// is a gain on that part of [x], not a phase-shifted copy of it).
Float32List _zeroPhase(Float32List x, List<Biquad> Function() filters) {
  final a = filterStereo(x, filters());
  final n = a.length ~/ 2;
  final r = Float32List(a.length);
  for (var i = 0; i < n; i++) {
    r[2 * i] = a[2 * (n - 1 - i)];
    r[2 * i + 1] = a[2 * (n - 1 - i) + 1];
  }
  final b = filterStereo(r, filters());
  for (var i = 0; i < n; i++) {
    r[2 * i] = b[2 * (n - 1 - i)];
    r[2 * i + 1] = b[2 * (n - 1 - i) + 1];
  }
  return r;
}

/// The snares' and claps' attacks of stereo [drums] (1.5-6 kHz, away
/// from the [kicks]): what [restoreAttacks] measures.
AttackMeasure measureSnaps(
  Float32List drums,
  int sr, {
  List<int> kicks = const [],
}) {
  final band = _zeroPhase(
    drums,
    () => [
      Biquad.highpass(1500, sr),
      Biquad.highpass(1500, sr),
      Biquad.lowpass(6000, sr),
      Biquad.lowpass(6000, sr),
    ],
  );
  return measureAttacks(monoOf(band), sr, kicks: kicks);
}
