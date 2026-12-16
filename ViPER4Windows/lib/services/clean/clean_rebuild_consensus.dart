// Repetition Rebuild, the core: consensus across repetitions.
//
// An AI song repeats itself (the same hits, the same bars), but it does
// not copy: every repetition is generated again, with its own random
// damage. Its phases differ from copy to copy (the copies of a hit in an
// AI drum stem correlate 0.1-0.4 as waveforms), so averaging waveforms
// would cancel the sound; their spectra agree. So the repair works on the
// spectrum of each occurrence against the spectra of its repetitions (in
// image denoising terms: block matching and collaborative filtering):
//
// 1. Occurrences: places where something repeats (a drum hit, a bar),
//    each with the places that repeat it ([RbOcc.refs]) and the lag that
//    lines each one up with it.
// 2. Frames anchored to each occurrence (its start, then every hop), so
//    frame s of an occurrence and frame s of its repetitions show the same
//    moment of the sound, to the sample. Each frame's power spectrum
//    (dB) is set against the median of its repetitions' (the consensus).
// 3. The difference from the consensus is split in two: its smooth part
//    (over 1/6 octave and three frames) is the occurrence's own expression
//    (it is louder, brighter, its filter is more open) and is kept; what
//    is left, bin by bin, is random: holes a codec dug, spikes, swirl.
//    That part is shrunk towards the consensus (soft: a deviation far over
//    the repetitions' own spread is kept, it is likely music).
// 4. The changed spectra (each bin's gain on both channels, its phase
//    kept) are resynthesised by weighted overlap-add, normalised by the
//    windows' sum: untouched frames give the input back exactly.
//
// The changes are limited (at most [maxCutDb] down, [maxFillDb] up per
// bin) and only made where the consensus has sound (within 60 dB of the
// frame's loudest bin).

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart' show dbOf;
import 'clean_rebuild_events.dart' show RbFft;

/// An occurrence: frames [at] (first frame centre) for [len] frames, and
/// the occurrences that repeat it with their lags (frames to add to their
/// own [at] to line them up with this one).
class RbOcc {
  final int at;
  int len;
  final List<({int index, int lag})> refs = [];
  RbOcc(this.at, this.len);
}

/// What the consensus did.
class RbConsensusStats {
  /// Frames changed, of [frames].
  int changed = 0, frames = 0;

  /// Occurrences left as they were: their repetitions were too far off.
  int fallbacks = 0;

  /// The random part (dB, mean absolute over the bins with sound) before
  /// and after.
  double randomBefore = 0, randomAfter = 0;

  /// Bins 10 dB or more under the consensus (holes) before and after, per
  /// changed frame.
  double holesBefore = 0, holesAfter = 0;

  /// Mean absolute change (dB) over the bins with sound.
  double meanChangeDb = 0;
  double _w = 0;

  @override
  String toString() =>
      'frames $changed/$frames ($fallbacks fell back), band random ${randomBefore.toStringAsFixed(2)}'
      '->${randomAfter.toStringAsFixed(2)} dB, dips '
      '${holesBefore.toStringAsFixed(2)}->${holesAfter.toStringAsFixed(2)} '
      'per frame, change ${meanChangeDb.toStringAsFixed(2)} dB';
}

/// [x] (interleaved stereo) with every occurrence's spectrum pulled
/// towards its repetitions' (see the top of this file), in bins
/// [binLo]..[binHi) of an [n]-point STFT (hop n / 4). [amount] (0..1)
/// scales every change. [spread]: the deviation (dB) under which a random
/// difference counts as damage. An occurrence needs [minRefs] repetitions
/// (with one, the two takes' mean is the consensus: use [cutPeaks] 0 so
/// only holes are filled), and falls back to itself where its typical
/// band is [maxTypicalDb] or more off theirs.
Float32List consensusRebuild(
  Float32List x,
  List<RbOcc> occ, {
  int n = 2048,
  int binLo = 1,
  int binHi = -1,
  double amount = 1,
  int sampleRate = 44100,
  double spread = 2,
  double keepColour = 0.5,
  double cutPeaks = 1,
  bool bounded = false,
  int cutOnlyFrames = 0,
  double maxCutDb = 12,
  double maxFillDb = 12,
  double maxTypicalDb = 6,
  int minRefs = 2,
  RbConsensusStats? stats,
}) {
  final len = x.length ~/ 2;
  final hop = n ~/ 4;
  final bins = n ~/ 2 + 1;
  final hiBin = binHi < 0 ? bins : math.min(bins, binHi);
  final loBin = math.max(0, binLo);
  final fft = RbFft.of(n);
  final win = Float64List(n);
  for (var i = 0; i < n; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final out = Float64List(x.length);
  final norm = Float64List(len);
  final re = Float64List(n), im = Float64List(n);
  final st = stats ?? RbConsensusStats();

  // One frame of [x] centred on [c]: L and R spectra (into lr..ri).
  void analyse(
    int c,
    Float64List lr,
    Float64List li,
    Float64List rr,
    Float64List ri,
  ) {
    final s0 = c - n ~/ 2;
    for (var i = 0; i < n; i++) {
      final p = s0 + i;
      if (p >= 0 && p < len) {
        re[i] = win[i] * x[2 * p];
        im[i] = win[i] * x[2 * p + 1];
      } else {
        re[i] = 0;
        im[i] = 0;
      }
    }
    fft.run(re, im);
    for (var b = 0; b < bins; b++) {
      final nb = b == 0 ? 0 : n - b;
      final ar = re[b], ai = im[b], br = re[nb], bi = im[nb];
      lr[b] = 0.5 * (ar + br);
      li[b] = 0.5 * (ai - bi);
      rr[b] = 0.5 * (ai + bi);
      ri[b] = 0.5 * (br - ar);
    }
  }

  // Power (dB) of a frame centred on [c] into [db].
  final tlr = Float64List(bins), tli = Float64List(bins);
  final trr = Float64List(bins), tri = Float64List(bins);

  // Adds frame (L, R spectra) centred on [c] to the output, windowed.
  void synthesise(
    int c,
    Float64List lr,
    Float64List li,
    Float64List rr,
    Float64List ri,
  ) {
    final half = n ~/ 2;
    for (var b = 0; b <= half; b++) {
      var l1 = lr[b], l2 = li[b], r1 = rr[b], r2 = ri[b];
      if (b == 0 || b == half) {
        l2 = 0;
        r2 = 0;
      }
      re[b] = l1 - r2;
      im[b] = -(l2 + r1);
      if (b > 0 && b < half) {
        re[n - b] = l1 + r2;
        im[n - b] = l2 - r1;
      }
    }
    fft.run(re, im);
    final o0 = c - half;
    for (var i = 0; i < n; i++) {
      final p = o0 + i;
      if (p < 0 || p >= len) continue;
      final w = win[i];
      out[2 * p] += re[i] * w / n;
      out[2 * p + 1] -= im[i] * w / n;
      norm[p] += w * w;
    }
  }

  final lr = Float64List(bins), li = Float64List(bins);
  final rr = Float64List(bins), ri = Float64List(bins);
  // The frame plan: every occurrence's own frames, then the regular grid
  // where no occurrence is.
  final sorted = [...occ]..sort((a, b) => a.at.compareTo(b.at));
  final covered = <(int, int)>[
    for (final o in sorted) (o.at, o.at + o.len * hop),
  ];
  var ci = 0;
  for (var c = 0; c < len + n ~/ 2; c += hop) {
    while (ci < covered.length && covered[ci].$2 <= c) {
      ci++;
    }
    if (ci < covered.length && covered[ci].$1 <= c && c < covered[ci].$2) {
      continue;
    }
    analyse(c, lr, li, rr, ri);
    synthesise(c, lr, li, rr, ri);
  }
  // 1/3-octave bands (from 40 Hz) within loBin..hiBin: their bin ranges.
  final bandLo = <int>[], bandHi = <int>[];
  {
    const df = 1.0; // in bins
    var f = math.max(loBin.toDouble(), 40 * n / sampleRate);
    while (f < hiBin) {
      final a = f.round();
      var z = (f * math.pow(2, 1 / 3)).round();
      if (z <= a) z = a + 1;
      if (z > hiBin) z = hiBin;
      if (z > a) {
        bandLo.add(a);
        bandHi.add(z);
      }
      f = math.max(f * math.pow(2, 1 / 3), z.toDouble()) * df;
    }
  }
  final nb = bandLo.length;
  // Each band's centre (in bins, on a log scale) for the gains between.
  final centre = [
    for (var q = 0; q < nb; q++)
      math.sqrt(math.max(0.5, bandLo[q].toDouble()) * (bandHi[q] - 0.5)),
  ];
  // Band powers (dB) of the frame centred on [c].
  void bandsDb(int c, Float32List into) {
    analyse(c, tlr, tli, trr, tri);
    for (var q = 0; q < nb; q++) {
      var s = 0.0;
      for (var b = bandLo[q]; b < bandHi[q]; b++) {
        s +=
            tlr[b] * tlr[b] +
            tli[b] * tli[b] +
            trr[b] * trr[b] +
            tri[b] * tri[b];
      }
      into[q] = dbOf(s / (bandHi[q] - bandLo[q]));
    }
  }

  // Every occurrence's own frames' band powers, read once.
  final cache = List<List<Float32List?>?>.filled(occ.length, null);
  Float32List frameDb(int oi, int s, int lag) {
    final o = occ[oi];
    if (lag != 0 || s >= o.len) {
      final f = Float32List(nb);
      bandsDb(o.at + lag + s * hop, f);
      return f;
    }
    final c = cache[oi] ??= List<Float32List?>.filled(o.len, null);
    final got = c[s];
    if (got != null) return got;
    final f = Float32List(nb);
    bandsDb(o.at + s * hop, f);
    return c[s] = f;
  }

  final vals = Float64List(17);
  final gBin = Float64List(bins);
  final order = [for (var i = 0; i < occ.length; i++) i]
    ..sort((a, b) => occ[a].at.compareTo(occ[b].at));
  for (final oi in order) {
    final o = occ[oi];
    final rs = o.refs.take(16).toList();
    void passThrough() {
      for (var s = 0; s < o.len; s++) {
        final c = o.at + s * hop;
        analyse(c, lr, li, rr, ri);
        synthesise(c, lr, li, rr, ri);
      }
    }

    if (rs.length < minRefs || o.len <= 0) {
      passThrough();
      continue;
    }
    final own = [for (var s = 0; s < o.len; s++) frameDb(oi, s, 0)];
    // A repetition counts only within its own stretch (where [bounded]):
    // past it, the next thing in its place is not this sound.
    final refs = [
      for (final r in rs)
        [
          for (var s = 0; s < o.len; s++)
            bounded && s >= occ[r.index].len
                ? null
                : frameDb(r.index, s, r.lag),
        ],
    ];
    // Where there is sound: within 50 dB of the occurrence's loudest band.
    var top = -1e9;
    for (final f in own) {
      for (final v in f) {
        if (v > top) top = v;
      }
    }
    // Each repetition's level against this one (the median difference
    // where there is sound): a softer hit is the same sound.
    final off = <double>[];
    for (final rf in refs) {
      final d = <double>[];
      for (var s = 0; s < o.len; s++) {
        for (var q = 0; q < nb; q++) {
          final v = rf[s];
          if (v != null && own[s][q] > top - 50) d.add(v[q] - own[s][q]);
        }
      }
      off.add(d.isEmpty ? 0 : _medianList(d));
    }
    // The consensus, the deviation and the repetitions' spread.
    final dev = [for (var s = 0; s < o.len; s++) Float32List(nb)];
    final spr = [for (var s = 0; s < o.len; s++) Float32List(nb)];
    final live = [for (var s = 0; s < o.len; s++) List<bool>.filled(nb, false)];
    final stat = Float64List(nb), statW = Float64List(nb);
    var absDev = <double>[];
    for (var s = 0; s < o.len; s++) {
      for (var q = 0; q < nb; q++) {
        vals[0] = own[s][q];
        var m = 1;
        for (var k = 0; k < rs.length; k++) {
          final v = refs[k][s];
          if (v != null) vals[m++] = v[q] - off[k];
        }
        // Fewer than two repetitions here: nothing to go by.
        if (m < minRefs + 1) continue;
        final med = _median(vals, m);
        for (var k = 0; k < m; k++) {
          vals[k] = (vals[k] - med).abs();
        }
        spr[s][q] = 1.4826 * _median(vals, m);
        dev[s][q] = own[s][q] - med;
        if (med > top - 50 && own[s][q] > top - 50) {
          live[s][q] = true;
          stat[q] += dev[s][q];
          statW[q] += 1;
          absDev.add(dev[s][q].abs());
        }
      }
    }
    // Safety: repetitions that are not this sound (the typical band
    // [maxTypicalDb], 6 dB, or more off) leave it as it is.
    if (absDev.isEmpty || _medianList(absDev) > maxTypicalDb) {
      st.fallbacks++;
      passThrough();
      continue;
    }
    absDev = const [];
    for (var q = 0; q < nb; q++) {
      if (statW[q] > 0) stat[q] /= statW[q];
    }
    // The random part's gains, then each band's energy over the
    // occurrence put back as it was (taking out spikes and filling dips
    // moves energy in time, it does not add or take it), then the colour.
    final gs = [for (var s = 0; s < o.len; s++) Float64List(nb)];
    final eOwn = Float64List(nb), eNew = Float64List(nb);
    for (var s = 0; s < o.len; s++) {
      for (var q = 0; q < nb; q++) {
        if (!live[s][q]) continue;
        final r = dev[s][q] - stat[q];
        final k = math.max(spread, spr[s][q]);
        final z2 = r * r / (k * k);
        final keep = z2 / (z2 + 4);
        // Peaks (the occurrence over its repetitions) are cut by
        // [cutPeaks] of that: a hit sharper than its repetitions keeps
        // most of its edge; dips are filled all the way.
        final g = -(r - r * keep) * amount * (r > 0 ? cutPeaks : 1);
        gs[s][q] = g;
        final p = math.pow(10, own[s][q] / 10).toDouble();
        eOwn[q] += p;
        eNew[q] += p * math.pow(10, g / 10);
      }
    }
    for (var q = 0; q < nb; q++) {
      final corr = eNew[q] > 0 && eOwn[q] > 0
          ? (10 * math.log(eOwn[q] / eNew[q]) / math.ln10).clamp(-3.0, 3.0)
          : 0.0;
      for (var s = 0; s < o.len; s++) {
        if (live[s][q]) {
          gs[s][q] += corr - (1 - keepColour) * stat[q] * amount;
        }
      }
    }
    for (var s = 0; s < o.len; s++) {
      final c = o.at + s * hop;
      analyse(c, lr, li, rr, ri);
      final gq = Float64List(nb);
      var changed = false;
      for (var q = 0; q < nb; q++) {
        if (!live[s][q]) continue;
        final r = dev[s][q] - stat[q];
        var g = gs[s][q];
        if (g < -maxCutDb) g = -maxCutDb;
        // The first [cutOnlyFrames] frames (before a hit's onset) are
        // only turned down: filling them would smear the attack.
        if (s < cutOnlyFrames && g > 0) g = 0;
        if (g > maxFillDb) g = maxFillDb;
        gq[q] = g;
        changed = true;
        final colour = (1 - keepColour) * stat[q] * amount;
        st.randomBefore += r.abs();
        st.randomAfter += (r + g + colour).abs();
        st.meanChangeDb += g.abs();
        st._w += 1;
        if (r < -6) st.holesBefore++;
        if (r + g + colour < -6) st.holesAfter++;
      }
      if (changed) {
        st.changed++;
        // Band gains to bins: linear between band centres.
        var q = 0;
        for (var b = 0; b < bins; b++) {
          if (b < bandLo[0] || b >= bandHi[nb - 1]) {
            gBin[b] = 0;
            continue;
          }
          while (q + 1 < nb && centre[q + 1] <= b) {
            q++;
          }
          if (b <= centre[0]) {
            gBin[b] = gq[0];
          } else if (q + 1 >= nb) {
            gBin[b] = gq[nb - 1];
          } else {
            final t = (b - centre[q]) / (centre[q + 1] - centre[q]);
            gBin[b] = gq[q] + (gq[q + 1] - gq[q]) * t;
          }
        }
        for (var b = 0; b < bins; b++) {
          if (gBin[b] == 0) continue;
          final a = math.pow(10, gBin[b] / 20).toDouble();
          lr[b] *= a;
          li[b] *= a;
          rr[b] *= a;
          ri[b] *= a;
        }
      }
      synthesise(c, lr, li, rr, ri);
    }
  }
  st.frames += (len / hop).ceil();
  final res = Float32List(x.length);
  for (var p = 0; p < len; p++) {
    final w = norm[p];
    if (w > 1e-6) {
      res[2 * p] = out[2 * p] / w;
      res[2 * p + 1] = out[2 * p + 1] / w;
    }
  }
  return res;
}

/// Finishes [st]: sums into means.
void finishStats(RbConsensusStats st) {
  if (st._w > 0) {
    st.randomBefore /= st._w;
    st.randomAfter /= st._w;
    st.meanChangeDb /= st._w;
  }
  if (st.changed > 0) {
    st.holesBefore /= st.changed;
    st.holesAfter /= st.changed;
  }
}

/// The median of the first [m] of [v] (reorders them).
double _median(Float64List v, int m) {
  // Insertion sort: m is at most 17.
  for (var i = 1; i < m; i++) {
    final t = v[i];
    var j = i - 1;
    while (j >= 0 && v[j] > t) {
      v[j + 1] = v[j];
      j--;
    }
    v[j + 1] = t;
  }
  return m.isOdd ? v[m ~/ 2] : 0.5 * (v[m ~/ 2 - 1] + v[m ~/ 2]);
}

double _medianList(List<double> v) {
  final s = [...v]..sort();
  return s.length.isOdd
      ? s[s.length ~/ 2]
      : 0.5 * (s[s.length ~/ 2 - 1] + s[s.length ~/ 2]);
}
