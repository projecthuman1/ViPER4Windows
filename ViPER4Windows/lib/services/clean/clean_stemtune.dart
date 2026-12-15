// Cleanify Studio's per-stem tuning: AI songs often have a part that sits
// off the others (a vocal a fifth of a semitone flat in the chorus, a bass
// that sags in the outro) while the song as a whole is on pitch, so the
// whole-song fix (clean_pitch.dart) cannot reach it.
//
// Reading, per stem (drums are left out), on 6 s windows every 3 s:
// - the vocal from its own pitch track (clean_vocal.dart): where the voice
//   holds a note (frame-to-frame under 20 cents), the circular mean of
//   where its fundamental sits between the A440 notes; its strength is the
//   mean's length (1: every frame agrees);
// - the bass and the synths from their spectral peaks (Zaagify's
//   [estimateTuning]).
// The song's reference is the strength-weighted circular mean of all the
// stems' reliable windows. A stem is corrected only where it sits more
// than [StemTuneRef.minCents] off the reference in at least two windows
// in a row (a single odd window is a slide or a riser, not a detuned
// part), by the whole deviation, eased in and out over a second or so.
// Windows near half a semitone off are ambiguous (sharp or flat?) and are
// left alone. Shifting uses the whole-song fix's resample plus phase
// vocoder ([shiftPitch]: the timeline is exact), and the shifted stem is
// cross-faded with the original so the parts that need nothing stay
// untouched, sample for sample.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_analysis.dart' show Fft, estimateTuning;
import 'clean_dsp.dart';
import 'clean_pitch.dart' show shiftPitch;

/// Thresholds of the per-stem tuning.
class StemTuneRef {
  /// Least deviation that is corrected (cents).
  static const minCents = 10.0;

  /// The same for a vocal (a singer's own drift is left a little more).
  static const vocalMinCents = 15.0;

  /// A stem offset over this is ambiguous (near half a semitone).
  static const maxCents = 25.0;

  /// Least strength for a window to count (vocal: its mean's length;
  /// others: [estimateTuning]'s).
  static const vocalStrength = 0.5;
  static const otherStrength = 0.3;
}

/// One stem's tuning over time.
class StemTuning {
  /// Window centres (s), offsets from A440 (cents, -50..50) and strengths
  /// (0 for a window that says nothing).
  final List<double> times, cents, strength;
  const StemTuning(this.times, this.cents, this.strength);

  static const empty = StemTuning([], [], []);
}

const _win = 6.0, _hop = 3.0;

double _wrap(double c) => c - 100 * (c / 100).roundToDouble();

/// The circular mean (cents, -50..50) and its length (0..1) of [cents]
/// weighted by [w].
({double cents, double strength}) circularMean(
  List<double> cents,
  List<double> w,
) {
  var x = 0.0, y = 0.0, t = 0.0;
  for (var i = 0; i < cents.length; i++) {
    final a = 2 * math.pi * cents[i] / 100;
    x += w[i] * math.cos(a);
    y += w[i] * math.sin(a);
    t += w[i];
  }
  if (t <= 0) return (cents: 0, strength: 0);
  return (
    cents: 100 * math.atan2(y, x) / (2 * math.pi),
    strength: math.sqrt(x * x + y * y) / t,
  );
}

/// A monophonic pitch track: per frame (every [hopSec]), the pitch in
/// cents from A440 (NaN where nothing is sung clearly).
class PitchTrack {
  final double hopSec;
  final Float32List cents;
  const PitchTrack(this.hopSec, this.cents);
}

/// The pitch of a lone voice ([stereo], interleaved at [sr]: the vocal
/// stem) by McLeod's normalised square difference (NSDF) on the mono sum
/// brought down to about 11 kHz: 46 ms frames every 5.8 ms, the first
/// peak within 10% of the highest, interpolated (a cent or so on a held
/// note). Frames whose peak is under 0.8 or far under the voice's loud
/// level are left out.
PitchTrack trackPitch(
  Float32List stereo,
  int sr, {
  double minHz = 70,
  double maxHz = 1100,
}) {
  final d = math.max(1, sr ~/ 11025);
  final fs = sr / d;
  final lp = filterMono(monoOf(stereo), [
    Biquad.lowpass(0.4 * fs, sr),
    Biquad.lowpass(0.4 * fs, sr),
  ]);
  final m = Float64List(lp.length ~/ d);
  for (var i = 0; i < m.length; i++) {
    m[i] = lp[i * d];
  }
  const w = 512, hop = 64, nf = 1024;
  final frames = m.length < w ? 0 : (m.length - w) ~/ hop + 1;
  final out = Float32List(frames)..fillRange(0, frames, double.nan);
  final fft = Fft(nf);
  final re = Float64List(nf), im = Float64List(nf);
  final e = Float64List(frames);
  for (var k = 0; k < frames; k++) {
    var s = 0.0;
    for (var i = 0; i < w; i++) {
      final v = m[k * hop + i];
      s += v * v;
    }
    e[k] = s / w;
  }
  final loud = frames == 0 ? 0.0 : percentile([...e], 0.95);
  final tMin = (fs / maxHz).floor(),
      tMax = math.min(w ~/ 2, (fs / minHz).ceil());
  final nsdf = Float64List(tMax + 2);
  for (var k = 0; k < frames; k++) {
    if (e[k] < loud * 3e-4) continue; // 35 dB under the loud level
    final o = k * hop;
    for (var i = 0; i < nf; i++) {
      re[i] = i < w ? m[o + i] : 0;
      im[i] = 0;
    }
    fft.run(re, im);
    for (var i = 0; i < nf; i++) {
      re[i] = re[i] * re[i] + im[i] * im[i];
      im[i] = 0;
    }
    fft.run(re, im); // the autocorrelation (times nf: real, symmetric)
    var mm = 0.0;
    for (var i = 0; i < w; i++) {
      mm += 2 * m[o + i] * m[o + i];
    }
    for (var t = 0; t <= tMax + 1; t++) {
      if (t > 0) {
        mm -= m[o + t - 1] * m[o + t - 1] + m[o + w - t] * m[o + w - t];
      }
      nsdf[t] = mm > 1e-12 ? 2 * re[t] / nf / mm : 0;
    }
    // Key maxima: the highest point of each positive lobe.
    var best = 0.0;
    final keys = <int>[];
    var t = 1;
    while (t <= tMax && nsdf[t] > 0) {
      t++; // past the zero-lag lobe
    }
    while (t <= tMax) {
      while (t <= tMax && nsdf[t] <= 0) {
        t++;
      }
      var pk = -1;
      while (t <= tMax && nsdf[t] > 0) {
        if (t >= tMin && (pk < 0 || nsdf[t] > nsdf[pk])) pk = t;
        t++;
      }
      if (pk > 0) {
        keys.add(pk);
        if (nsdf[pk] > best) best = nsdf[pk];
      }
    }
    if (best < 0.8) continue;
    final pk = keys.firstWhere((p) => nsdf[p] >= 0.9 * best);
    final a = nsdf[pk - 1], b = nsdf[pk], c = nsdf[pk + 1];
    final den = a - 2 * b + c;
    final off = den < 0 ? 0.5 * (a - c) / den : 0.0;
    final hz = fs / (pk + off);
    out[k] = 1200 * math.log(hz / 440) / math.ln2;
  }
  return PitchTrack(hop / fs, out);
}

/// A held note of a [PitchTrack]: its start and end (s) and where it sits
/// (cents from A440, the median of its middle).
class HeldNote {
  final double start, end, cents;
  const HeldNote(this.start, this.end, this.cents);
  double get offset => _wrap(cents);
}

/// The held notes of [p]: runs of frames that move under 25 cents a
/// frame, at least 100 ms long.
List<HeldNote> heldNotes(PitchTrack p) {
  final c = p.cents;
  final out = <HeldNote>[];
  var k = 0;
  while (k < c.length) {
    if (!c[k].isFinite) {
      k++;
      continue;
    }
    var e = k + 1;
    while (e < c.length && c[e].isFinite && (c[e] - c[e - 1]).abs() < 25) {
      e++;
    }
    if ((e - k) * p.hopSec >= 0.1) {
      final a = k + (e - k) ~/ 5, b = e - (e - k) ~/ 5;
      final mid = [for (var j = a; j < b; j++) c[j].toDouble()]..sort();
      out.add(HeldNote(k * p.hopSec, e * p.hopSec, mid[mid.length ~/ 2]));
    }
    k = e;
  }
  return out;
}

/// The tuning of a vocal stem over time from its held [notes]: per window
/// the duration-weighted circular mean of where they sit.
StemTuning vocalTuning(List<HeldNote> notes, double seconds) {
  final t = <double>[], c = <double>[], s = <double>[];
  for (var a = 0.0; a + _win <= seconds + _hop / 2; a += _hop) {
    final cs = <double>[], ws = <double>[];
    for (final n in notes) {
      final ov = math.min(n.end, a + _win) - math.max(n.start, a);
      if (ov <= 0) continue;
      cs.add(n.cents);
      ws.add(ov);
    }
    t.add(a + _win / 2);
    if (cs.length < 4) {
      c.add(0);
      s.add(0);
      continue;
    }
    final m = circularMean(cs, ws);
    c.add(m.cents);
    s.add(m.strength >= StemTuneRef.vocalStrength ? m.strength : 0);
  }
  return StemTuning(t, c, s);
}

/// The tuning of a pitched stem ([stereo], interleaved at [sr]) over time
/// from its spectral peaks; windows far under the stem's loud level say
/// nothing.
StemTuning peakTuning(Float32List stereo, int sr) {
  final m = monoOf(stereo);
  final len = m.length / sr;
  final t = <double>[], c = <double>[], s = <double>[], e = <double>[];
  for (var a = 0.0; a + _win <= len + _hop / 2; a += _hop) {
    final i0 = (a * sr).round();
    final i1 = math.min(m.length, ((a + _win) * sr).round());
    if (i1 - i0 < sr * 3) break;
    final seg = Float32List.sublistView(m, i0, i1);
    var p = 0.0;
    for (final v in seg) {
      p += v * v;
    }
    final w = estimateTuning(seg, sr);
    t.add(a + _win / 2);
    c.add(w.cents);
    s.add(w.strength >= StemTuneRef.otherStrength ? w.strength : 0);
    e.add(dbOf(p / seg.length));
  }
  if (e.isNotEmpty) {
    final loud = percentile(e, 0.9);
    for (var i = 0; i < e.length; i++) {
      if (e[i] < loud - 20) s[i] = 0;
    }
  }
  return StemTuning(t, c, s);
}

/// Where a bass stem is split for its tuning (Hz): its sub under it is
/// read note by note (Repetition Rebuild), its partials over it by their
/// spectral peaks ([peakTuning] reads 150 Hz up). Each part is moved by
/// its own reading only: an AI bass can hold a sub a fifth of a semitone
/// off its own upper partials, and moving the whole stem by one reading
/// puts the other part out of tune.
const bassSplitHz = 150.0;

/// [stereo]'s part under [bassSplitHz]: a Butterworth low-pass run
/// forwards and backwards (zero phase, -6 dB at the split), so the stem
/// less it is the rest with nothing of the sub left in it (a one-way
/// filter's phase turn would leave the sub there), and the two add back
/// up to the stem exactly.
Float32List bassSub(Float32List stereo, int sr) {
  Float32List reversed(Float32List x) {
    final n = x.length ~/ 2;
    final y = Float32List(x.length);
    for (var i = 0; i < n; i++) {
      y[2 * i] = x[2 * (n - 1 - i)];
      y[2 * i + 1] = x[2 * (n - 1 - i) + 1];
    }
    return y;
  }

  final f = filterStereo(stereo, [Biquad.lowpass(bassSplitHz, sr)]);
  return reversed(filterStereo(reversed(f), [Biquad.lowpass(bassSplitHz, sr)]));
}

/// The song's reference tuning: the strength-weighted circular mean of
/// every stem's reliable windows (cents), or null when too few count.
double? referenceTuning(List<StemTuning> stems) {
  final c = <double>[], w = <double>[];
  for (final st in stems) {
    for (var i = 0; i < st.cents.length; i++) {
      if (st.strength[i] > 0) {
        c.add(st.cents[i]);
        w.add(st.strength[i]);
      }
    }
  }
  if (c.length < 6) return null;
  final m = circularMean(c, w);
  return m.strength < 0.3 ? null : m.cents;
}

/// Per window of [stems] (on one window grid): where the stems other than
/// [s] play (the strength-weighted circular mean of their reliable
/// windows), the song's reference [ref] voting along at [refWeight] (it
/// settles a window where the others disagree, and stands alone where
/// none of them is heard). When the whole song bends (a pitch dive, every
/// part with it) the window follows the bend: a part is never pulled off
/// the parts it plays with towards the song's average. [s] -1: every stem
/// votes (over the longest of their grids). A stem whose whole song sits
/// past [StemTuneRef.maxCents] off [ref] does not vote: it is not moved
/// itself (sharp or flat cannot be told), so it is no yardstick either.
List<double> localReference(
  List<StemTuning> stems,
  int s,
  double ref, {
  double refWeight = 0.3,
}) {
  final n = s >= 0
      ? stems[s].cents.length
      : stems.fold(0, (m, t) => math.max(m, t.cents.length));
  final votes = [
    for (final t in stems)
      () {
        final c = <double>[], w = <double>[];
        for (var i = 0; i < t.cents.length; i++) {
          if (t.strength[i] <= 0) continue;
          c.add(_wrap(t.cents[i] - ref));
          w.add(t.strength[i]);
        }
        return c.length < 2 ||
            circularMean(c, w).cents.abs() <= StemTuneRef.maxCents;
      }(),
  ];
  return [
    for (var i = 0; i < n; i++)
      () {
        final c = <double>[ref], w = <double>[refWeight];
        for (var o = 0; o < stems.length; o++) {
          if (!votes[o]) continue;
          if (o == s || i >= stems[o].cents.length) continue;
          if (stems[o].strength[i] <= 0) continue;
          c.add(stems[o].cents[i]);
          w.add(stems[o].strength[i]);
        }
        return ref + _wrap(circularMean(c, w).cents - ref);
      }(),
  ];
}

/// Of a stem's correction [corr] (per window of [before], its tuning
/// before), the windows that brought it closer to the other stems: a
/// window whose reading [after] the shift sits further off [localAfter]
/// (the others' tuning there, after their own corrections) than it sat
/// off [localBefore] by more than [slack] cents is given back (its
/// correction set to 0). Returns the corrected correction and how many
/// windows were given back.
({List<double> corr, int undone}) keepConsistent(
  List<double> corr,
  StemTuning before,
  StemTuning after,
  List<double> localBefore,
  List<double> localAfter, {
  double slack = 2,
}) {
  final out = [...corr];
  var undone = 0;
  for (var i = 0; i < corr.length; i++) {
    if (corr[i] == 0 || i >= after.cents.length) continue;
    if (before.strength[i] <= 0 || after.strength[i] <= 0) continue;
    final b = _wrap(before.cents[i] - localBefore[i]).abs();
    final a = _wrap(after.cents[i] - localAfter[i]).abs();
    if (a > b + slack) {
      out[i] = 0;
      undone++;
    }
  }
  return (corr: out, undone: undone);
}

/// The correction (cents) per window of [st] against [ref]:
/// 1. the stem's own offset from the reference (the circular mean of its
///    reliable windows); a stem whose offset is near half a semitone
///    ([StemTuneRef.maxCents]: sharp or flat?) is left alone;
/// 2. every reliable window's deviation, unwrapped next to that offset
///    (so -47 and +53 read alike);
/// 3. smoothed over the reliable windows (a median of three: a single odd
///    reading is not corrected);
/// 4. corrected by the whole deviation where it is at least [minCents]
///    on two reliable windows in a row, at most 45 cents; a short gap
///    (up to three windows) between corrected windows is bridged.
///
/// With [local] (per window: where the other stems play there, see
/// [localReference]) each window is measured against that instead of
/// [ref]: a part is brought to the parts it plays with.
List<double> stemCorrection(
  StemTuning st,
  double ref, {
  double minCents = StemTuneRef.minCents,
  List<double>? local,
}) {
  final n = st.cents.length;
  final out = List.filled(n, 0.0);
  double refAt(int i) => local != null && i < local.length ? local[i] : ref;
  final rel = [
    for (var i = 0; i < n; i++)
      if (st.strength[i] > 0) i,
  ];
  if (rel.length < 2) return out;
  final g = circularMean(
    [for (final i in rel) _wrap(st.cents[i] - refAt(i))],
    [for (final i in rel) st.strength[i]],
  );
  if (g.strength < 0.5 || g.cents.abs() > StemTuneRef.maxCents) return out;
  final d = [
    for (final i in rel)
      g.cents + _wrap(_wrap(st.cents[i] - refAt(i)) - g.cents),
  ];
  final m = rel.length;
  final sm = [
    for (var j = 0; j < m; j++)
      percentile([
        for (var k = j - 1; k <= j + 1; k++) d[k.clamp(0, m - 1)],
      ], 0.5),
  ];
  bool off(int j) => j >= 0 && j < m && sm[j].abs() >= minCents;
  for (var j = 0; j < m; j++) {
    if (!off(j)) continue;
    final run =
        (off(j - 1) && sm[j - 1].sign == sm[j].sign) ||
        (off(j + 1) && sm[j + 1].sign == sm[j].sign);
    if (run) out[rel[j]] = (-sm[j]).clamp(-45.0, 45.0);
  }
  // Bridge short gaps between corrected windows.
  for (var j = 0; j + 1 < m; j++) {
    final a = rel[j], b = rel[j + 1];
    if (b - a < 2 || b - a > 4 || out[a] == 0 || out[b] == 0) continue;
    for (var i = a + 1; i < b; i++) {
      out[i] = out[a] + (out[b] - out[a]) * (i - a) / (b - a);
    }
  }
  return out;
}

/// [stereo] (interleaved at [sr]) shifted by [corr] (cents per window of
/// [st]: linear between the window centres, eased to 0 where a window
/// needs nothing) and cross-faded with the original where nothing is
/// shifted. Returns [stereo] itself when nothing is.
Float32List applyStemTuning(
  Float32List stereo,
  int sr,
  StemTuning st,
  List<double> corr,
) {
  if (corr.every((c) => c.abs() < 0.5)) return stereo;
  final times = st.times;
  double at(double sec) {
    if (sec <= times.first) return corr.first;
    if (sec >= times.last) return corr.last;
    var i = 0;
    while (times[i + 1] < sec) {
      i++;
    }
    final f = (sec - times[i]) / (times[i + 1] - times[i]);
    return corr[i] + (corr[i + 1] - corr[i]) * f;
  }

  final shifted = shiftPitch(stereo, sr, at);
  final n = stereo.length ~/ 2;
  // The mix weight: 1 wherever the correction is under way, cross-faded
  // over 0.3 s where it is not.
  final blk = (0.05 * sr).round();
  final nb = n ~/ blk + 1;
  final on = Float32List(nb);
  for (var b = 0; b < nb; b++) {
    on[b] = at(b * blk / sr).abs() >= 0.5 ? 1 : 0;
  }
  final held = Float32List(nb);
  for (var b = 0; b < nb; b++) {
    var m = 0.0;
    for (var j = math.max(0, b - 6); j <= math.min(nb - 1, b + 6); j++) {
      m = math.max(m, on[j]);
    }
    held[b] = m;
  }
  final out = Float32List(stereo.length);
  for (var i = 0; i < n; i++) {
    final p = i / blk;
    final b0 = p.floor(), b1 = math.min(nb - 1, b0 + 1);
    final w = held[b0] + (held[b1] - held[b0]) * (p - b0);
    for (var ch = 0; ch < 2; ch++) {
      final j = 2 * i + ch;
      out[j] = stereo[j] + (shifted[j] - stereo[j]) * w;
    }
  }
  return out;
}

/// The stretches of [corr] (per window of [st]) that move: start and end
/// (s, window edges) and the mean correction (cents).
List<({double start, double end, double cents})> correctedSpans(
  StemTuning st,
  List<double> corr,
) {
  final out = <({double start, double end, double cents})>[];
  var i = 0;
  while (i < corr.length) {
    if (corr[i] == 0) {
      i++;
      continue;
    }
    var j = i, s = 0.0;
    while (j < corr.length && corr[j] != 0 && corr[j].sign == corr[i].sign) {
      s += corr[j];
      j++;
    }
    out.add((
      start: math.max(0.0, st.times[i] - _hop / 2),
      end: st.times[j - 1] + _hop / 2,
      cents: s / (j - i),
    ));
    i = j;
  }
  return out;
}

/// m:ss of [sec].
String clockOf(double sec) {
  final s = sec.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Of the stems' corrections [corr] (per stem, per window of one grid),
/// in each window only the largest stays: the part furthest off the
/// others is the one that moves (two parts each measured against the
/// other would otherwise both move, and cross).
List<List<double>> oneMovesPerWindow(List<List<double>> corr) {
  final out = [for (final c in corr) List<double>.from(c)];
  final n = corr.fold(0, (m, c) => math.max(m, c.length));
  for (var i = 0; i < n; i++) {
    var best = -1;
    for (var s = 0; s < corr.length; s++) {
      if (i >= corr[s].length || corr[s][i] == 0) continue;
      if (best < 0 || corr[s][i].abs() > corr[best][i].abs()) best = s;
    }
    for (var s = 0; s < corr.length; s++) {
      if (s != best && i < out[s].length) out[s][i] = 0;
    }
  }
  return out;
}
