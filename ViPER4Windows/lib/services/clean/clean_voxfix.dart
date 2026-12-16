// Cleanify Studio: the AI vocal's own artifacts, measured on the vocal
// stem and taken out where they are measured, before the vocal repair
// (clean_studio.dart):
//
// - Warble: an AI voice's partials jitter in pitch and level many times a
//   second, at random (a codec's resynthesis: the "metallic", phasey
//   sound on held notes). Every harmonic of a held note is followed from
//   frame to frame; its phase, unwrapped, is smoothed over ~100 ms (a
//   quadratic fit: vibrato at 4-7 Hz and scoops pass through, a wobble
//   faster than ~15 Hz does not) and its level too. Where the jitter is
//   over what a human voice shows (measured on a human pop vocal through
//   the same separation), the partial is pulled that far towards its
//   smooth path: its main lobe turned and scaled, nothing else.
// - Grain: noise between the harmonics of a held note (the valleys
//   filled in), over a human voice's depth: the valleys taken down.
// - Bleed: the synths heard in the vocal stem, off the voice's harmonics.
//   How much of the synths leaks in is read where the voice is silent and
//   between its partials; that much of the synths' own spectrum is moved
//   from the vocal to the synths' stem (the mix keeps it; the vocal's own
//   processing and lift no longer act on it).
//
// Each fix is measured again afterwards (the self-check): a fix that did
// not lower what it is for is taken back.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';
import 'clean_spectral.dart' show stftSize;
import 'clean_vocal.dart';

/// References: a human pop vocal through the same separation.
class VoxRef {
  /// Held partials' pitch jitter over their smooth path (cents RMS).
  static const warbleCents = 4.5;

  /// Held partials' level jitter over their smooth path (dB RMS).
  static const swirlDb = 0.7;

  /// Valleys between the harmonics of held notes under their peaks (dB,
  /// median; more negative is cleaner).
  static const valleyDb = -12.0;
}

/// Savitzky-Golay smoothing weights (quartic, 13 points: flat through
/// vibrato, ~15 Hz cutoff at the 86 Hz frame rate).
const _sgHalf = 6;
final _sg = _sgWeights(_sgHalf, 4);
const _sgNorm = 1.0;

/// The centre weights of a Savitzky-Golay fit of [order] over
/// 2 * [half] + 1 points.
List<double> _sgWeights(int half, int order) {
  final m = order + 1;
  // Normal equations A^T A c = A^T e0 for the value at 0.
  final ata = List.generate(m, (_) => Float64List(m));
  for (var t = -half; t <= half; t++) {
    for (var i = 0; i < m; i++) {
      for (var j = 0; j < m; j++) {
        ata[i][j] += math.pow(t, i + j).toDouble();
      }
    }
  }
  // Solve for the first row of the inverse (Gauss-Jordan).
  final inv = List.generate(m, (i) => Float64List(m)..[i] = 1);
  for (var c = 0; c < m; c++) {
    var p = c;
    for (var r = c + 1; r < m; r++) {
      if (ata[r][c].abs() > ata[p][c].abs()) p = r;
    }
    final ta = ata[c], ti = inv[c];
    ata[c] = ata[p];
    ata[p] = ta;
    inv[c] = inv[p];
    inv[p] = ti;
    final d = ata[c][c];
    for (var j = 0; j < m; j++) {
      ata[c][j] /= d;
      inv[c][j] /= d;
    }
    for (var r = 0; r < m; r++) {
      if (r == c) continue;
      final f = ata[r][c];
      for (var j = 0; j < m; j++) {
        ata[r][j] -= f * ata[c][j];
        inv[r][j] -= f * inv[c][j];
      }
    }
  }
  return [
    for (var t = -half; t <= half; t++)
      () {
        var s = 0.0;
        for (var j = 0; j < m; j++) {
          s += inv[0][j] * math.pow(t, j);
        }
        return s;
      }(),
  ];
}

/// The partials of the voice's held notes, frame by frame (frame k of a
/// [stftSize] STFT, hop / 4, centred on k * hop), harmonic h (1-based) at
/// index k * [maxH] + h - 1.
class VoxPartials {
  final int frames, maxH, hop, sr;

  /// Peak bin (-1: none), interpolated frequency (Hz), level (dB),
  /// phase at the frame's centre (radians) of each partial.
  final Int32List bin;
  final Float32List freq, mag;
  final Float64List phase;

  /// Per partial: its phase residual off the smooth path (radians), its
  /// level residual (dB), and where it is inside a held note (else NaN).
  final Float64List resid;
  final Float32List magResid;
  VoxPartials(this.frames, this.maxH, this.hop, this.sr)
    : bin = Int32List(frames * maxH)..fillRange(0, frames * maxH, -1),
      freq = Float32List(frames * maxH),
      mag = Float32List(frames * maxH),
      phase = Float64List(frames * maxH),
      resid = Float64List(frames * maxH)
        ..fillRange(0, frames * maxH, double.nan),
      magResid = Float32List(frames * maxH);
}

double _princ(double a) {
  a = (a + math.pi) % (2 * math.pi);
  if (a < 0) a += 2 * math.pi;
  return a - math.pi;
}

/// The voice's partials in [v] (interleaved stereo at [sr]) where [t]
/// hears it, up to [hiHz], with their residuals off their smooth paths
/// along every held stretch (at least [minFrames] frames).
VoxPartials readPartials(
  Float32List v,
  int sr,
  VocalTrack t, {
  int maxH = 24,
  double hiHz = 6000,
  int minFrames = 12,
}) {
  final stft = Stft(stftSize);
  final len = v.length ~/ 2;
  final frames = stft.frameCount(len);
  final p = VoxPartials(frames, maxH, stft.hop, sr);
  final binHz = sr / stftSize;
  final bins = stft.bins;
  final f = StftFrame(bins);
  final pw = Float64List(bins);
  // The fundamental followed from frame to frame on the partials found
  // (the guard's own reading can drop out or jump an octave): the guard's,
  // but the last frame's where it hears none or one an octave off it.
  var last = 0.0;
  for (var k = 0; k < frames; k++) {
    final kt = math.min(k, t.frames - 1);
    final heard = t.f0[kt].toDouble();
    if (t.presence[kt] < (last > 0 ? 0.3 : 0.5)) {
      last = 0;
      continue;
    }
    // (An octave jump of the guard's is its error, not the voice's.)
    final octave =
        heard > 0 &&
        last > 0 &&
        ((heard / last - 2).abs() < 0.12 || (heard / last - 0.5).abs() < 0.03);
    final first = last > 0 && (heard <= 0 || octave) ? last : heard;
    // The other reading, if the first finds no comb.
    final second = first == heard && last > 0 ? last : 0.0;
    last = 0;
    if (first <= 0) continue;
    stft.analyse(v, k, f);
    var top = 0.0;
    for (var b = 0; b < bins; b++) {
      final pm = f.midPower(b);
      pw[b] = pm;
      if (pm > top) top = pm;
    }
    final floor = top * 1e-6; // 60 dB under the frame's loudest
    for (final f0 in [first, second]) {
      if (f0 <= 0) break;
      p.bin.fillRange(k * maxH, (k + 1) * maxH, -1);
      var fw = 0.0, fs = 0.0, found = 0;
      for (var h = 1; h <= maxH; h++) {
        final fe = h * f0;
        if (fe > hiHz) break;
        final e = fe / binHz;
        final w = math.max(1.0, 0.03 * e);
        final a = math.max(2, (e - w).floor()),
            z = math.min(bins - 3, (e + w).ceil());
        var pk = -1;
        var pv = floor;
        for (var b = a; b <= z; b++) {
          if (pw[b] > pv && pw[b] >= pw[b - 1] && pw[b] >= pw[b + 1]) {
            pv = pw[b];
            pk = b;
          }
        }
        if (pk < 0) continue;
        final la = math.log(pw[pk - 1] + 1e-30), lb = math.log(pv + 1e-30);
        final lc = math.log(pw[pk + 1] + 1e-30);
        final den = la - 2 * lb + lc;
        final d = den < 0 ? (0.5 * (la - lc) / den).clamp(-0.5, 0.5) : 0.0;
        final i = k * maxH + h - 1;
        p.bin[i] = pk;
        p.freq[i] = (pk + d) * binHz;
        p.mag[i] = dbOf(pv);
        final mr = 0.5 * (f.lr[pk] + f.rr[pk]),
            mi = 0.5 * (f.li[pk] + f.ri[pk]);
        p.phase[i] = math.atan2(mi, mr) + math.pi * pk;
        fw += pv;
        fs += pv * p.freq[i] / h;
        found++;
      }
      if (found >= 3) {
        last = fs / fw;
        break;
      }
      if (f0 == second) p.bin.fillRange(k * maxH, (k + 1) * maxH, -1);
    }
  }
  // Held stretches per harmonic: consecutive frames, the partial within
  // 4% of where it was.
  final hopSec = stft.hop / sr;
  for (var h = 0; h < maxH; h++) {
    var k = 0;
    while (k < frames) {
      if (p.bin[k * maxH + h] < 0) {
        k++;
        continue;
      }
      var e = k + 1;
      while (e < frames) {
        final a = p.freq[(e - 1) * maxH + h], b = p.freq[e * maxH + h];
        if (p.bin[e * maxH + h] < 0 || (b / a - 1).abs() > 0.04) break;
        e++;
      }
      if (e - k >= minFrames) _residuals(p, h, k, e, hopSec);
      k = e;
    }
  }
  return p;
}

/// The residuals of harmonic index [h] over frames [k0, k1).
void _residuals(VoxPartials p, int h, int k0, int k1, double hopSec) {
  final m = p.maxH;
  final n = k1 - k0;
  final th = Float64List(n), lv = Float64List(n);
  th[0] = p.phase[k0 * m + h];
  lv[0] = p.mag[k0 * m + h];
  for (var j = 1; j < n; j++) {
    final i = (k0 + j) * m + h, i1 = (k0 + j - 1) * m + h;
    final adv = math.pi * (p.freq[i] + p.freq[i1]) * hopSec;
    th[j] = th[j - 1] + adv + _princ(p.phase[i] - p.phase[i1] - adv);
    lv[j] = p.mag[i];
  }
  for (var j = _sgHalf; j < n - _sgHalf; j++) {
    var s = 0.0, l = 0.0;
    for (var d = -_sgHalf; d <= _sgHalf; d++) {
      s += _sg[d + _sgHalf] * th[j + d];
      l += _sg[d + _sgHalf] * lv[j + d];
    }
    final i = (k0 + j) * m + h;
    p.resid[i] = th[j] - s / _sgNorm;
    p.magResid[i] = lv[j] - l / _sgNorm;
  }
}

/// What [measureVox] read.
class VoxMeasure {
  /// Held partials' pitch jitter (cents RMS) and level jitter (dB RMS),
  /// weighted by level; the share of sung frames in held notes.
  final double warbleCents, swirlDb, held;

  /// Valleys between the harmonics of held notes (dB under the peaks,
  /// median).
  final double valleyDb;
  const VoxMeasure(this.warbleCents, this.swirlDb, this.held, this.valleyDb);

  @override
  String toString() =>
      'warble ${warbleCents.toStringAsFixed(2)} c, swirl '
      '${swirlDb.toStringAsFixed(2)} dB, valleys '
      '${valleyDb.toStringAsFixed(1)} dB, held ${(held * 100).toStringAsFixed(0)}%';
}

/// Pitch jitter (cents) of partial [i] at frame k from its residuals.
double _jitterCents(VoxPartials p, int k, int h) {
  final m = p.maxH;
  final i = k * m + h, i1 = (k - 1) * m + h;
  if (k < 1 || p.resid[i].isNaN || p.resid[i1].isNaN) return double.nan;
  final hz = (p.resid[i] - p.resid[i1]) / (2 * math.pi * p.hop / p.sr);
  return 1200 / math.ln2 * hz / p.freq[i];
}

/// The vocal's warble and grain (see [VoxMeasure]).
VoxMeasure measureVox(Float32List v, int sr, VocalTrack t, [VoxPartials? p]) {
  final pp = p ?? readPartials(v, sr, t);
  final m = pp.maxH;
  var sw = 0.0, sj = 0.0, sl = 0.0;
  var heldF = 0, sungF = 0;
  for (var k = 1; k < pp.frames; k++) {
    var any = false, sung = false;
    for (var h = 0; h < m; h++) {
      final i = k * m + h;
      if (pp.bin[i] >= 0) sung = true;
      final j = _jitterCents(pp, k, h);
      if (j.isNaN) continue;
      any = true;
      final w = math.pow(10, pp.mag[i] / 10).toDouble();
      sw += w;
      sj += w * j * j;
      sl += w * pp.magResid[i] * pp.magResid[i];
    }
    if (sung) sungF++;
    if (any) heldF++;
  }
  final valleys = _valleys(v, sr, pp);
  return VoxMeasure(
    sw > 0 ? math.sqrt(sj / sw) : 0,
    sw > 0 ? math.sqrt(sl / sw) : 0,
    sungF > 0 ? heldF / sungF : 0,
    valleys.isEmpty ? VoxRef.valleyDb : percentile(valleys, 0.5),
  );
}

/// Per held frame, the valleys between its harmonics in 1-5 kHz under
/// the peaks around them (dB, median over the frame's gaps).
List<double> _valleys(Float32List v, int sr, VoxPartials p) {
  final stft = Stft(stftSize);
  final f = StftFrame(stft.bins);
  final m = p.maxH;
  final binHz = sr / stftSize;
  final out = <double>[];
  final gaps = <double>[];
  for (var k = 0; k < p.frames; k += 2) {
    var held = 0;
    for (var h = 0; h < m; h++) {
      if (!p.resid[k * m + h].isNaN) held++;
    }
    if (held < 4) continue;
    stft.analyse(v, k, f);
    gaps.clear();
    for (var h = 0; h + 1 < m; h++) {
      final a = p.bin[k * m + h], b = p.bin[k * m + h + 1];
      if (a < 0 || b < 0 || a * binHz < 1000 || b * binHz > 5000) continue;
      if (b - a < 5) continue;
      final pk = 0.5 * (dbOf(f.midPower(a)) + dbOf(f.midPower(b)));
      final lo = a + ((b - a) * 0.3).ceil(), hi = b - ((b - a) * 0.3).ceil();
      var s = 0.0, c = 0;
      for (var j = lo; j <= hi; j++) {
        s += f.midPower(j);
        c++;
      }
      if (c > 0) gaps.add(dbOf(s / c) - pk);
    }
    if (gaps.length >= 2) out.add(percentile(gaps, 0.5));
  }
  return out;
}

/// Local RMS over +-6 frames of partial [h]'s pitch jitter (cents) and
/// level residual (dB) at frame [k] (NaN outside a held stretch).
(double, double) _local(VoxPartials p, int k, int h) {
  var sj = 0.0, sl = 0.0, c = 0;
  for (var j = math.max(1, k - 6); j <= math.min(p.frames - 1, k + 6); j++) {
    final v = _jitterCents(p, j, h);
    if (v.isNaN) continue;
    sj += v * v;
    final l = p.magResid[j * p.maxH + h];
    sl += l * l;
    c++;
  }
  if (c < 4) return (double.nan, double.nan);
  return (math.sqrt(sj / c), math.sqrt(sl / c));
}

/// [v] with its held partials pulled towards their smooth paths (see the
/// top of this file) by [amount] (0..1) of their jitter over a human
/// voice's. Returns the vocal (itself when nothing was off) and the share
/// of the held partials changed.
({Float32List audio, double share}) smoothWarble(
  Float32List v,
  int sr,
  VoxPartials p,
  double amount,
) {
  final m = p.maxH;
  final rot = Float64List(p.frames * m), gain = Float64List(p.frames * m);
  var held = 0, moved = 0;
  for (var h = 0; h < m; h++) {
    for (var k = 1; k < p.frames; k++) {
      final i = k * m + h;
      if (p.resid[i].isNaN) continue;
      held++;
      final (j, l) = _local(p, k, h);
      if (j.isNaN) continue;
      // The share of the jitter to take out: what brings it down to a
      // human voice's.
      final aj = j > VoxRef.warbleCents ? 1 - VoxRef.warbleCents / j : 0.0;
      final al = l > VoxRef.swirlDb ? 1 - VoxRef.swirlDb / l : 0.0;
      if (aj <= 0 && al <= 0) continue;
      // Eased in from the stretch's ends (3 frames).
      var edge = 1.0;
      for (var d = 1; d <= 3; d++) {
        final a = k - d, b = k + d;
        if (a < 0 ||
            p.resid[a * m + h].isNaN ||
            b >= p.frames ||
            p.resid[b * m + h].isNaN) {
          edge = math.min(edge, (d - 1) / 3 + 0.25);
        }
      }
      rot[i] = -amount * aj * edge * p.resid[i];
      gain[i] = (-amount * al * edge * p.magResid[i]).clamp(-4.0, 4.0);
      moved++;
    }
  }
  if (moved == 0) return (audio: v, share: 0.0);
  final stft = Stft(stftSize);
  final len = v.length ~/ 2;
  final frames = stft.frameCount(len);
  final f = StftFrame(stft.bins);
  final out = Float32List(v.length);
  for (var k = stft.first; k < frames; k++) {
    stft.analyse(v, k, f);
    if (k >= 0 && k < p.frames) {
      for (var h = 0; h < m; h++) {
        final i = k * m + h;
        if (rot[i] == 0 && gain[i] == 0) continue;
        final b0 = p.bin[i];
        // The partial's main lobe: +-2 bins, +-1 where the harmonics sit
        // close.
        final sp = p.freq[i] / (h + 1) / (sr / stftSize);
        final w = sp >= 5.5 ? 2 : 1;
        final g = fromDb(gain[i]);
        final c = math.cos(rot[i]) * g, s = math.sin(rot[i]) * g;
        for (
          var b = math.max(1, b0 - w);
          b <= math.min(stft.bins - 2, b0 + w);
          b++
        ) {
          final lr = f.lr[b], li = f.li[b], rr = f.rr[b], ri = f.ri[b];
          f.lr[b] = lr * c - li * s;
          f.li[b] = lr * s + li * c;
          f.rr[b] = rr * c - ri * s;
          f.ri[b] = rr * s + ri * c;
        }
      }
    }
    stft.synthesise(f, out);
  }
  return (audio: out, share: held > 0 ? moved / held : 0.0);
}

// ------------------------------------------------------------------ bleed

/// The bleed bands: 1/3 octaves, 150 Hz - 8 kHz.
List<int> _bleedEdges(int sr) {
  final binHz = sr / stftSize;
  final e = <int>[];
  for (var f = 150.0; f < 8000; f *= math.pow(2, 1 / 3)) {
    final b = (f / binHz).round();
    if (e.isEmpty || b > e.last) e.add(b);
  }
  return e;
}

/// What [readBleed] found.
class VoxBleed {
  /// Per band: how much of the synths' power leaks into the vocal stem
  /// (power ratio), and the correlation of the vocal's off-harmonic level
  /// with the synths' (their fast changes, over sung frames).
  final Float64List leak, corr;
  const VoxBleed(this.leak, this.corr);

  /// The correlation, averaged over the bands.
  double get meanCorr {
    var s = 0.0;
    for (final c in corr) {
      s += c;
    }
    return corr.isEmpty ? 0 : s / corr.length;
  }
}

/// Bins of frame [k] on the voice's partials (+-2 bins) in [p].
void _onPartials(VoxPartials p, int k, Uint8List into) {
  into.fillRange(0, into.length, 0);
  if (k < 0 || k >= p.frames) return;
  for (var h = 0; h < p.maxH; h++) {
    final b = p.bin[k * p.maxH + h];
    if (b < 0) continue;
    for (
      var j = math.max(0, b - 2);
      j <= math.min(into.length - 1, b + 2);
      j++
    ) {
      into[j] = 1;
    }
  }
}

/// The synths' bleed into vocal stem [v] (see the top of this file):
/// read where the voice sings ([t]), between its partials ([p]).
VoxBleed readBleed(
  Float32List v,
  Float32List other,
  int sr,
  VocalTrack t,
  VoxPartials p,
) {
  final edges = _bleedEdges(sr);
  final nb = edges.length - 1;
  final stft = Stft(stftSize);
  final len = v.length ~/ 2;
  final frames = stft.frameCount(len);
  final fv = StftFrame(stft.bins), fo = StftFrame(stft.bins);
  final on = Uint8List(stft.bins);
  final lv = <Float32List>[], lo = <Float32List>[];
  final ratios = List.generate(nb, (_) => <double>[]);
  for (var k = 0; k < frames; k += 2) {
    final pk = t.presence[math.min(k, t.frames - 1)];
    if (pk < 0.5) continue;
    stft.analyse(v, k, fv);
    stft.analyse(other, k, fo);
    _onPartials(p, k, on);
    final a = Float32List(nb), b = Float32List(nb);
    for (var q = 0; q < nb; q++) {
      var sv = 0.0, so = 0.0;
      for (var j = edges[q]; j < edges[q + 1]; j++) {
        if (on[j] != 0) continue;
        sv += fv.power(j);
        so += fo.power(j);
      }
      a[q] = dbOf(sv);
      b[q] = dbOf(so);
      if (so > 0 && sv > 0) ratios[q].add(sv / so);
    }
    lv.add(a);
    lo.add(b);
  }
  final leak = Float64List(nb), corr = Float64List(nb);
  final n = lv.length;
  if (n < 100) return VoxBleed(leak, corr);
  // Fast changes: each band's level less its 1 s (43 read frames) mean.
  Float64List fast(List<Float32List> l, int q) {
    final out = Float64List(n);
    final cum = Float64List(n + 1);
    for (var i = 0; i < n; i++) {
      cum[i + 1] = cum[i] + l[i][q];
    }
    for (var i = 0; i < n; i++) {
      final a = math.max(0, i - 21), b = math.min(n, i + 22);
      out[i] = l[i][q] - (cum[b] - cum[a]) / (b - a);
    }
    return out;
  }

  // Silence does not decide: each band floored 50 dB under its loud end.
  for (final l in [lv, lo]) {
    for (var q = 0; q < nb; q++) {
      final top = percentile([for (final f in l) f[q].toDouble()], 0.95);
      for (final f in l) {
        if (f[q] < top - 50) f[q] = top - 50;
      }
    }
  }
  for (var q = 0; q < nb; q++) {
    final x = fast(lv, q), y = fast(lo, q);
    var xy = 0.0, xx = 0.0, yy = 0.0;
    for (var i = 0; i < n; i++) {
      xy += x[i] * y[i];
      xx += x[i] * x[i];
      yy += y[i] * y[i];
    }
    corr[q] = xx > 0 && yy > 0 ? xy / math.sqrt(xx * yy) : 0;
    // The leak: the low fifth of the vocal-over-synths ratio (the vocal's
    // own breath and consonants are over it; the leak is the floor).
    leak[q] = ratios[q].length >= 50 ? percentile(ratios[q], 0.2) : 0;
  }
  return VoxBleed(leak, corr);
}

/// The synths' bleed taken out of vocal [v] where it sings, off its
/// partials: per bin, the leak times the synths' power ([b]'s leak per
/// band, at [amount] 0..1), at most [maxDb] down. Returns the vocal and
/// what was taken (to go to the synths' stem; the two sum to [v]).
({Float32List vocal, Float32List taken}) takeBleed(
  Float32List v,
  Float32List other,
  int sr,
  VocalTrack t,
  VoxPartials p,
  VoxBleed b,
  double amount, {
  double maxDb = 12,
}) {
  final edges = _bleedEdges(sr);
  final nb = edges.length - 1;
  final stft = Stft(stftSize);
  final bins = stft.bins;
  final len = v.length ~/ 2;
  final frames = stft.frameCount(len);
  final fv = StftFrame(bins), fo = StftFrame(bins);
  final on = Uint8List(bins);
  final leakBin = Float64List(bins);
  for (var q = 0; q < nb; q++) {
    for (var j = edges[q]; j < edges[q + 1]; j++) {
      // Only bands where the vocal's level follows the synths'.
      final c = ((b.corr[q] - 0.15) / 0.25).clamp(0.0, 1.0);
      leakBin[j] = b.leak[q] * c;
    }
  }
  final floor = fromDb(-maxDb * amount);
  final prev = Float64List(bins)..fillRange(0, bins, 1);
  final out = Float32List(v.length);
  for (var k = stft.first; k < frames; k++) {
    stft.analyse(v, k, fv);
    final pk = t.presence[math.max(0, math.min(k, t.frames - 1))];
    final w = ((pk - 0.3) / 0.3).clamp(0.0, 1.0) * amount;
    if (w > 0) {
      stft.analyse(other, k, fo);
      _onPartials(p, k, on);
      for (var j = edges.first; j < edges.last; j++) {
        var g = 1.0;
        if (on[j] == 0 && leakBin[j] > 0) {
          final pv = fv.power(j);
          final rest = pv - leakBin[j] * fo.power(j) * w;
          g = pv > 0 ? math.sqrt(math.max(0.0, rest) / pv) : 1.0;
          if (g < floor) g = floor;
        }
        // Released over ~3 frames (no flutter).
        if (g > prev[j]) g = prev[j] + (g - prev[j]) * 0.4;
        prev[j] = g;
        if (g < 1) {
          fv.lr[j] *= g;
          fv.li[j] *= g;
          fv.rr[j] *= g;
          fv.ri[j] *= g;
        }
      }
    } else {
      prev.fillRange(0, bins, 1);
    }
    stft.synthesise(fv, out);
  }
  final taken = Float32List(v.length);
  for (var i = 0; i < v.length; i++) {
    taken[i] = v[i] - out[i];
  }
  return (vocal: out, taken: taken);
}

// ------------------------------------------------------------------ grain

/// [v] with the valleys between the harmonics of its held notes (700 Hz -
/// 8 kHz) taken down towards [targetDb] under the peaks around them, at
/// most [maxDb], by [amount] (0..1). Only frames in held notes (four
/// partials or more held) change, and only between partials: the
/// partials, the consonants and the breaths between notes are left.
Float32List deepenValleys(
  Float32List v,
  int sr,
  VoxPartials p, {
  required double amount,
  double targetDb = VoxRef.valleyDb,
  double maxDb = 6,
}) {
  if (amount <= 0) return v;
  final m = p.maxH;
  final binHz = sr / stftSize;
  final bins = stftSize ~/ 2 + 1;
  final cut = Float64List(bins), state = Float64List(bins);
  final g = Float64List(bins);
  final rel = math.exp(-1 / 3);
  return _pass(v, (k, f) {
    cut.fillRange(0, bins, 0);
    if (k >= 0 && k < p.frames) {
      var held = 0;
      for (var h = 0; h < m; h++) {
        if (!p.resid[k * m + h].isNaN) held++;
      }
      if (held >= 4) {
        for (var h = 0; h + 1 < m; h++) {
          final a = p.bin[k * m + h], b = p.bin[k * m + h + 1];
          if (a < 0 || b < 0 || a * binHz < 700 || b * binHz > 8000) continue;
          if (b - a < 6) continue;
          final pk = 0.5 * (dbOf(f.midPower(a)) + dbOf(f.midPower(b)));
          final lo = a + 3, hi = b - 3;
          var s = 0.0;
          for (var j = lo; j <= hi; j++) {
            s += f.midPower(j);
          }
          final gap = dbOf(s / (hi - lo + 1)) - pk;
          final want = math.min(maxDb, gap - targetDb) * amount;
          if (want <= 0) continue;
          // The valley down, clear of the partials' lobes (+-2 bins).
          for (var j = lo; j <= hi; j++) {
            cut[j] = math.max(cut[j], want);
          }
        }
      }
    }
    for (var b = 0; b < bins; b++) {
      // In at once, out over ~35 ms (no flutter).
      state[b] = cut[b] > state[b]
          ? cut[b]
          : cut[b] + (state[b] - cut[b]) * rel;
      g[b] = state[b] > 0.01 ? fromDb(-state[b]) : 1;
    }
    // Never on a partial of this frame (a cut held from the last note).
    if (k >= 0 && k < p.frames) {
      for (var h = 0; h < m; h++) {
        final b0 = p.bin[k * m + h];
        if (b0 < 0) continue;
        for (
          var j = math.max(0, b0 - 2);
          j <= math.min(bins - 1, b0 + 2);
          j++
        ) {
          g[j] = 1;
        }
      }
    }
    for (var b = 0; b < bins; b++) {
      if (g[b] == 1) continue;
      f.lr[b] *= g[b];
      f.li[b] *= g[b];
      f.rr[b] *= g[b];
      f.ri[b] *= g[b];
    }
  });
}

/// One STFT pass of [x] ([stftSize], hop / 4): [fn] changes frame k.
Float32List _pass(Float32List x, void Function(int k, StftFrame f) fn) {
  final stft = Stft(stftSize);
  final len = x.length ~/ 2;
  final frames = stft.frameCount(len);
  final f = StftFrame(stft.bins);
  final out = Float32List(x.length);
  for (var k = stft.first; k < frames; k++) {
    stft.analyse(x, k, f);
    fn(k, f);
    stft.synthesise(f, out);
  }
  return out;
}

// ------------------------------------------------------------------ all

/// How much a song sounds like an AI render, 0..1, from two marks of an AI
/// codec: its synths' stem's [peakToValley] (dB: the codec's grain fills
/// the spectrum between the partials; AI stems read 11-13.5, human-made
/// and most pro ones 15.5-22) and its snares' and claps' [snapCrest]
/// (dB, [measureSnaps]: the codec softens them; AI renders read 1.9-3.6,
/// a crisp pro master 5.5 or more, where a dense pro mix can read AI-like
/// on its synths alone). 0 for [snapCrest]: no hits to read, the synths
/// decide. The vocal and attack repairs act only that far: a human or pro
/// track is left as it is.
double aiRender(double otherPeakToValley, [double snapCrest = 0]) {
  final grain = ((15.0 - otherPeakToValley) / 1.5).clamp(0.0, 1.0);
  final soft = snapCrest <= 0 ? 1.0 : (5.5 - snapCrest).clamp(0.0, 1.0);
  return grain * soft;
}

/// What [refineVocals] did.
class VoxReport {
  VoxMeasure? before, after;
  double bleedCorrBefore = 0, bleedCorrAfter = 0, bleedTakenDb = -120;
  double warbleShare = 0;
  final notes = <String>[];
  final log = <String>[];
}

/// The vocal stem [v] with its AI artifacts taken out (see the top of
/// this file): [amount] 0..1 (the song's AI-ness times the strength's
/// share). Returns the vocal, the synth bleed taken out of it (for the
/// synths' stem; null when none) and the report.
({Float32List vocal, Float32List? toOther, VoxReport report}) refineVocals(
  Float32List v,
  Float32List other,
  int sr,
  VocalTrack t,
  double amount,
) {
  final rep = VoxReport();
  if (amount < 0.05) return (vocal: v, toOther: null, report: rep);
  var p = readPartials(v, sr, t);
  final m0 = rep.before = measureVox(v, sr, t, p);
  rep.log.add('vox before: $m0');
  // Too little held singing to read: left alone.
  if (m0.held < 0.15 || t.share(0, t.frames) < 0.04) {
    rep.after = m0;
    if (t.share(0, t.frames) >= 0.04) {
      rep.notes.add(
        'Vocals: too few held notes could be read for sure '
        '(${(100 * m0.held).round()}% of the sung frames), so their warble '
        'and grain were left as they were',
      );
    }
    return (vocal: v, toOther: null, report: rep);
  }
  var x = v;
  Float32List? taken;
  // ---- bleed
  {
    final b = readBleed(x, other, sr, t, p);
    rep.bleedCorrBefore = rep.bleedCorrAfter = b.meanCorr;
    final r = takeBleed(x, other, sr, t, p, b, amount);
    var e0 = 0.0, e1 = 0.0;
    for (var i = 0; i < x.length; i++) {
      e0 += x[i] * x[i];
      e1 += r.taken[i] * r.taken[i];
    }
    final takenDb = dbOf(e1) - dbOf(e0);
    if (takenDb > -40) {
      final b2 = readBleed(r.vocal, other, sr, t, p);
      rep.log.add(
        'vox bleed: corr ${b.meanCorr.toStringAsFixed(3)} -> '
        '${b2.meanCorr.toStringAsFixed(3)}, taken ${takenDb.toStringAsFixed(1)} dB',
      );
      // Self-check: the vocal follows the synths less than it did.
      if (b2.meanCorr < b.meanCorr - 0.01) {
        x = r.vocal;
        taken = r.taken;
        rep.bleedCorrAfter = b2.meanCorr;
        rep.bleedTakenDb = takenDb;
      } else {
        rep.notes.add(
          'Self-check: taking the synths\' bleed out of the vocal did not '
          'separate them better, so it was left in',
        );
      }
    }
  }
  // ---- warble (pitch and level jitter of held partials)
  final wNeed = math.max(
    ((m0.warbleCents - VoxRef.warbleCents - 0.5) / 2).clamp(0.0, 1.0),
    ((m0.swirlDb - VoxRef.swirlDb - 0.1) / 0.5).clamp(0.0, 1.0),
  );
  if (wNeed > 0) {
    final w = smoothWarble(x, sr, p, amount * wNeed);
    if (w.share > 0) {
      final p2 = readPartials(w.audio, sr, t);
      final m2 = measureVox(w.audio, sr, t, p2);
      rep.log.add(
        'vox warble: ${(w.share * 100).toStringAsFixed(0)}% of held '
        'partials, after: $m2',
      );
      // Steadier in pitch or level, and no less steady in the other.
      final better =
          m2.warbleCents < m0.warbleCents - 0.1 ||
          m2.swirlDb < m0.swirlDb - 0.03;
      final worse =
          m2.warbleCents > m0.warbleCents + 0.1 ||
          m2.swirlDb > m0.swirlDb + 0.03;
      if (better && !worse) {
        x = w.audio;
        p = p2;
        rep.warbleShare = w.share;
      } else {
        rep.notes.add(
          'Self-check: smoothing the vocal\'s warble did not steady it, so '
          'it was left as it was',
        );
      }
    }
  }
  // ---- grain between the harmonics
  final mNow = measureVox(x, sr, t, p);
  final gNeed = ((mNow.valleyDb - VoxRef.valleyDb) / 3).clamp(0.0, 1.0);
  if (gNeed > 0) {
    final y = deepenValleys(x, sr, p, amount: amount * gNeed);
    final p3 = readPartials(y, sr, t);
    final m3 = measureVox(y, sr, t, p3);
    rep.log.add('vox valleys: after $m3');
    if (m3.valleyDb < mNow.valleyDb - 0.3) {
      x = y;
      p = p3;
    } else {
      rep.notes.add(
        'Self-check: cleaning the grain between the vocal\'s harmonics did '
        'not deepen them, so it was left as it was',
      );
    }
  }
  rep.after = measureVox(x, sr, t, p);
  rep.log.add('vox after: ${rep.after}');
  final a = rep.before!, z = rep.after!;
  final steadier =
      a.warbleCents - z.warbleCents >= 0.2 || a.swirlDb - z.swirlDb >= 0.05;
  final said = <String>[
    if (a.warbleCents - z.warbleCents >= 0.2)
      'pitch wobble on held notes ${a.warbleCents.toStringAsFixed(1)} -> '
          '${z.warbleCents.toStringAsFixed(1)} cents',
    if (a.swirlDb - z.swirlDb >= 0.05)
      'level flutter ${a.swirlDb.toStringAsFixed(2)} -> '
          '${z.swirlDb.toStringAsFixed(2)} dB',
    if (a.valleyDb - z.valleyDb >= 0.5)
      'grain between the harmonics ${a.valleyDb.toStringAsFixed(1)} -> '
          '${z.valleyDb.toStringAsFixed(1)} dB under them',
  ];
  if (said.isNotEmpty) {
    rep.notes.insert(
      0,
      steadier
          ? 'Vocals: the AI warble steadied (${said.join('; ')}); vibrato '
                'and slides kept'
          : 'Vocals: the AI grain between the voice\'s harmonics taken down '
                '(${said.join('; ')}); the harmonics themselves kept',
    );
  }
  if (taken != null) {
    rep.notes.insert(
      0,
      'Vocals: synth bleed between the voice\'s harmonics moved back to '
      'the synths (${(-rep.bleedTakenDb).toStringAsFixed(0)} dB under the '
      'vocal; how closely the vocal follows the synths '
      '${rep.bleedCorrBefore.toStringAsFixed(2)} -> '
      '${rep.bleedCorrAfter.toStringAsFixed(2)}; the mix keeps it)',
    );
  }
  return (vocal: x, toOther: taken, report: rep);
}
