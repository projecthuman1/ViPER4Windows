// Repetition Rebuild, part 1: repeated hits (drums).
//
// A song plays the same drum sound hundreds of times. In an AI song every
// copy carries its own random damage (codec crunch, smear, noise), but the
// sound itself is shared. So:
//
// 1. Bands: the stem is split into low (kick), mid (snare, clap) and high
//    (hats, cymbals) by complementary filters (low + mid + high is the
//    stem exactly), and each band is a stream of hits of its own.
// 2. Hits: onsets of the band's 3 ms energy (a 6 dB jump over what came
//    before), grouped into sounds by their spectral shape (1/3 octaves of
//    the first 60 ms, level removed): kick A and kick B, clap and snare.
// 3. Templates: a sound's copies lined up to a fraction of a sample (the
//    peak of their cross-correlation with the average), each one's level
//    fitted (least squares), and averaged with robust weights (a copy that
//    fits the average poorly, a hit with something else on it, counts
//    less). Random damage averages away; what is left is the sound.
// 4. Re-performed: every hit is the template, at the hit's time (to the
//    fraction of a sample) and level. What the template does not explain
//    (the residual) goes through a gate: where the copies agreed (their
//    complex spectra are coherent) the residual is the damage the average
//    took out, and is turned down by how far it stays within that damage's
//    measured level; where they did not (noise, hats' sizzle) or where the
//    residual is far over it (a fill, an FX, a different hit) it is kept.
// 5. Safety: a hit that matches its sound poorly (under 35% of its energy
//    explained, or a correlation under 0.6) is left as it was.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';

/// A hit: its place (fractional sample frame, the template's start, a
/// little before the onset), the sound it is (index into the band's
/// sounds; -1: none) and its fitted level.
class RbHit {
  double at;
  int sound = -1;
  double gain = 0;

  /// The share of its energy the template explains (0..1).
  double fit = 0;

  /// Frames of it the template covers (to the next hit, or the sound's
  /// length).
  int len = 0;
  RbHit(this.at);
}

/// A repeated sound: its template (interleaved stereo), its copies'
/// damage spectrum and coherence per template frame (see [RbBand]).
class RbSound {
  final Float32List template;
  final int copies;

  /// Effective copies (after robust weights).
  final double effective;

  /// Mean share of a copy's energy the template leaves unexplained.
  final double residualShare;

  /// Per template STFT frame, per bin: the copies' residual power
  /// (normalised to a gain of 1) and their coherence (0..1).
  final List<Float32List> damage, coherence;
  const RbSound(
    this.template,
    this.copies,
    this.effective,
    this.residualShare,
    this.damage,
    this.coherence,
  );
}

/// One band's result.
class RbBandResult {
  final List<RbHit> hits;
  final List<RbSound> sounds;

  /// Rebuilt (templates) and residual, interleaved stereo.
  final Float32List rebuilt, residual;
  const RbBandResult(this.hits, this.sounds, this.rebuilt, this.residual);

  int get placed => hits.where((h) => h.sound >= 0).length;
}

// ---------------------------------------------------------------- helpers

/// The band edges (Hz) of the drums: low < 150 <= mid < 4500 <= high.
const rbDrumEdges = [150.0, 4500.0];

/// [x] (interleaved stereo) split at [edges] into bands that add up to [x]
/// exactly: each band is a 4th-order low-pass of what is left.
List<Float32List> splitBands(Float32List x, int sr, List<double> edges) {
  final out = <Float32List>[];
  var rest = x;
  for (final f in edges) {
    final lo = filterStereo(rest, [
      Biquad.lowpass(f, sr),
      Biquad.lowpass(f, sr),
    ]);
    final r = Float32List(rest.length);
    for (var i = 0; i < r.length; i++) {
      r[i] = rest[i] - lo[i];
    }
    out.add(lo);
    rest = r;
  }
  out.add(rest);
  return out;
}

const _taps = 8;
const _phases = 64;

/// A windowed-sinc fractional-delay table (8 taps a side, 64 phases).
final Float32List _sinc = () {
  final t = Float32List((_phases + 1) * 2 * _taps);
  for (var p = 0; p <= _phases; p++) {
    final frac = p / _phases;
    var sum = 0.0;
    for (var k = 0; k < 2 * _taps; k++) {
      final d = (k - _taps + 1) - frac;
      final r = d / _taps;
      final w = r.abs() >= 1 ? 0.0 : 0.5 + 0.5 * math.cos(math.pi * r);
      final s = d == 0 ? 1.0 : math.sin(math.pi * d) / (math.pi * d);
      t[p * 2 * _taps + k] = s * w;
      sum += s * w;
    }
    for (var k = 0; k < 2 * _taps; k++) {
      t[p * 2 * _taps + k] /= sum;
    }
  }
  return t;
}();

/// [len] frames of [x] (interleaved stereo) from fractional frame [pos],
/// into [out] (interleaved).
void readFrac(Float32List x, double pos, int len, Float32List out) {
  final n = x.length ~/ 2;
  final i0 = pos.floor();
  final p = ((pos - i0) * _phases).round();
  final base = p * 2 * _taps;
  for (var t = 0; t < len; t++) {
    var l = 0.0, r = 0.0;
    final c = i0 + t;
    if (p == 0 && c >= 0 && c < n) {
      out[2 * t] = x[2 * c];
      out[2 * t + 1] = x[2 * c + 1];
      continue;
    }
    for (var k = 0; k < 2 * _taps; k++) {
      final j = c - _taps + 1 + k;
      if (j < 0 || j >= n) continue;
      final w = _sinc[base + k];
      l += w * x[2 * j];
      r += w * x[2 * j + 1];
    }
    out[2 * t] = l;
    out[2 * t + 1] = r;
  }
}

/// [len] frames of [x] (interleaved stereo) read from fractional frame
/// [pos] at [rate] frames per frame (a rate under 1 lowers the pitch),
/// into [out] (interleaved). Within a few percent of 1 the sinc needs no
/// extra low-pass.
void readVarying(
  Float32List x,
  double pos,
  double rate,
  int len,
  Float32List out,
) {
  final n = x.length ~/ 2;
  for (var t = 0; t < len; t++) {
    final p = pos + t * rate;
    final i0 = p.floor();
    final ph = ((p - i0) * _phases).round();
    final base = ph * 2 * _taps;
    var l = 0.0, r = 0.0;
    for (var k = 0; k < 2 * _taps; k++) {
      final j = i0 - _taps + 1 + k;
      if (j < 0 || j >= n) continue;
      final w = _sinc[base + k];
      l += w * x[2 * j];
      r += w * x[2 * j + 1];
    }
    out[2 * t] = l;
    out[2 * t + 1] = r;
  }
}

/// Adds [g] x [src] (interleaved, [len] frames) into [out] at fractional
/// frame [pos] (the sinc spreads it over the neighbours), each frame
/// weighted by [w] (null: 1).
void addFrac(
  Float32List out,
  double pos,
  Float32List src,
  int len,
  double g, [
  double Function(int t)? w,
]) {
  final n = out.length ~/ 2;
  final i0 = pos.floor();
  final frac = pos - i0;
  // Adding at pos is reading the source at (j - pos): a delay by frac.
  final p = (((1 - frac) % 1) * _phases).round() % (_phases + 1);
  final shift = frac == 0 ? 0 : 1;
  final base = p * 2 * _taps;
  for (var j = i0; j < i0 + len + shift; j++) {
    if (j < 0 || j >= n) continue;
    // Source position for output j: j - pos.
    final sp = j - i0 - shift; // integer part of (j - pos) + ...
    var l = 0.0, r = 0.0;
    if (frac == 0) {
      if (sp < 0 || sp >= len) continue;
      final ww = w == null ? 1.0 : w(sp);
      l = src[2 * sp] * ww;
      r = src[2 * sp + 1] * ww;
    } else {
      for (var k = 0; k < 2 * _taps; k++) {
        final s = sp - _taps + 1 + k;
        if (s < 0 || s >= len) continue;
        final ww = _sinc[base + k] * (w == null ? 1.0 : w(s));
        l += ww * src[2 * s];
        r += ww * src[2 * s + 1];
      }
    }
    out[2 * j] += g * l;
    out[2 * j + 1] += g * r;
  }
}

/// The fractional lag (within -[maxLag]..[maxLag]) at which [sig] (mono)
/// from [at] best matches [tmpl] (normalised cross-correlation, the peak
/// refined by a parabola), and that correlation (-1: the best lag is at
/// the edge of the range, no peak).
({double lag, double corr}) fracLag(
  Float32List sig,
  int at,
  Float32List tmpl,
  int maxLag,
) {
  var tt = 0.0;
  for (final v in tmpl) {
    tt += v * v;
  }
  final cs = Float64List(2 * maxLag + 1);
  var best = 0;
  for (var lag = -maxLag; lag <= maxLag; lag++) {
    var xy = 0.0, xx = 0.0;
    for (var i = 0; i < tmpl.length; i++) {
      final j = at + lag + i;
      if (j < 0 || j >= sig.length) continue;
      final s = sig[j];
      xy += s * tmpl[i];
      xx += s * s;
    }
    final c = xx > 0 && tt > 0 ? xy / math.sqrt(xx * tt) : -1.0;
    cs[lag + maxLag] = c;
    if (c > cs[best]) best = lag + maxLag;
  }
  var lag = (best - maxLag).toDouble();
  if (best > 0 && best < 2 * maxLag) {
    final a = cs[best - 1], b = cs[best], c = cs[best + 1];
    final d = a - 2 * b + c;
    if (d < 0) lag += (0.5 * (a - c) / d).clamp(-0.5, 0.5);
  }
  // A best lag at the edge of the range is no peak: the match is elsewhere.
  if (best == 0 || best == 2 * maxLag) return (lag: lag, corr: -1);
  return (lag: lag, corr: cs[best]);
}

/// Onsets (frames) of [mono]: where its 128-frame energy jumps [jumpDb] or
/// more over the mean of 3-6 blocks before, a local peak of that jump
/// within 30 ms, at least [minGapMs] apart, not under the band's loud
/// end less 40 dB.
List<int> bandOnsets(
  Float32List mono,
  int sr, {
  double jumpDb = 6,
  double minGapMs = 40,
}) {
  const blk = 128;
  final nb = mono.length ~/ blk;
  if (nb < 16) return const [];
  final db = Float64List(nb);
  for (var b = 0; b < nb; b++) {
    var s = 0.0;
    for (var i = b * blk; i < (b + 1) * blk; i++) {
      s += mono[i] * mono[i];
    }
    db[b] = dbOf(s / blk);
  }
  final top = percentile([for (final v in db) v], 0.98);
  final d = Float64List(nb);
  for (var b = 6; b < nb; b++) {
    final before = math.max(
      math.max(db[b - 3], db[b - 4]),
      math.max(db[b - 5], db[b - 6]),
    );
    d[b] = db[b] - before;
  }
  final win = (0.03 * sr / blk).round();
  final gap = (minGapMs / 1000 * sr / blk).round();
  final out = <int>[];
  var last = -gap;
  for (var b = 6; b < nb - 2; b++) {
    if (d[b] < jumpDb || db[b] < top - 40) continue;
    var peak = true;
    for (var j = math.max(0, b - win); j <= math.min(nb - 1, b + win); j++) {
      if (d[j] > d[b] || (d[j] == d[b] && j < b)) {
        peak = false;
        break;
      }
    }
    if (!peak || b - last < gap) continue;
    // The onset: the first block of the rise (back while it still climbs).
    var o = b;
    while (o > b - 3 && db[o - 1] < db[o] - 1) {
      o--;
    }
    out.add(o * blk);
    last = b;
  }
  return out;
}

/// The spectral shape of [mono] from [at] (2048 frames, Hann): log power
/// in 1/3 octaves within [lo]..[hi] Hz, its mean removed.
Float64List shapeOf(Float32List mono, int at, int sr, double lo, double hi) {
  const n = 2048;
  final fft = RbFft.of(n);
  final re = Float64List(n), im = Float64List(n);
  for (var i = 0; i < n; i++) {
    final j = at + i;
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    re[i] = j >= 0 && j < mono.length ? mono[j] * w : 0;
  }
  fft.run(re, im);
  final bands = <double>[];
  for (var f = lo; f < hi; f *= math.pow(2, 1 / 3).toDouble()) {
    final f2 = math.min(hi, f * math.pow(2, 1 / 3));
    final b0 = (f * n / sr).floor(),
        b1 = math.max(b0 + 1, (f2 * n / sr).ceil());
    var s = 0.0;
    for (var b = b0; b < b1 && b <= n ~/ 2; b++) {
      s += re[b] * re[b] + im[b] * im[b];
    }
    bands.add(dbOf(s / (b1 - b0)));
  }
  final m = bands.fold(0.0, (a, b) => a + b) / math.max(1, bands.length);
  return Float64List.fromList([for (final v in bands) v - m]);
}

double _dist(Float64List a, Float64List b) {
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    final d = (a[i] - b[i]).clamp(-30.0, 30.0);
    s += d * d;
  }
  return math.sqrt(s / math.max(1, a.length));
}

/// Groups [shapes] into sounds: leader clustering at [thr] dB, then 4
/// rounds of k-means. Returns each one's group (groups under [minCount]
/// members: -1).
List<int> clusterShapes(
  List<Float64List> shapes, {
  double thr = 3.5,
  int minCount = 6,
  int maxGroups = 6,
}) {
  final n = shapes.length;
  final groups = List<int>.filled(n, -1);
  if (n == 0) return groups;
  final cents = <Float64List>[];
  // Leaders in order of how typical they are: the shape nearest most
  // others first (sampled), so the main sound leads.
  for (var i = 0; i < n; i++) {
    var bi = -1;
    var bd = thr;
    for (var c = 0; c < cents.length; c++) {
      final d = _dist(shapes[i], cents[c]);
      if (d < bd) {
        bd = d;
        bi = c;
      }
    }
    if (bi < 0) {
      cents.add(Float64List.fromList(shapes[i]));
      bi = cents.length - 1;
    }
    groups[i] = bi;
  }
  for (var round = 0; round < 4; round++) {
    // Centroids.
    final dim = shapes[0].length;
    final sum = [for (final _ in cents) Float64List(dim)];
    final cnt = List<int>.filled(cents.length, 0);
    for (var i = 0; i < n; i++) {
      final g = groups[i];
      if (g < 0) continue;
      cnt[g]++;
      for (var k = 0; k < dim; k++) {
        sum[g][k] += shapes[i][k];
      }
    }
    // Keep the [maxGroups] biggest with at least [minCount].
    final order = [for (var c = 0; c < cents.length; c++) c]
      ..sort((a, b) => cnt[b].compareTo(cnt[a]));
    final keep = [
      for (final c in order.take(maxGroups))
        if (cnt[c] >= minCount) c,
    ];
    final newCents = [
      for (final c in keep)
        Float64List.fromList([for (final v in sum[c]) v / cnt[c]]),
    ];
    cents
      ..clear()
      ..addAll(newCents);
    for (var i = 0; i < n; i++) {
      var bi = -1;
      var bd = 1.6 * thr;
      for (var c = 0; c < cents.length; c++) {
        final d = _dist(shapes[i], cents[c]);
        if (d < bd) {
          bd = d;
          bi = c;
        }
      }
      groups[i] = bi;
    }
  }
  final cnt = List<int>.filled(cents.length, 0);
  for (final g in groups) {
    if (g >= 0) cnt[g]++;
  }
  // Renumber, biggest first.
  final order = [for (var c = 0; c < cents.length; c++) c]
    ..sort((a, b) => cnt[b].compareTo(cnt[a]));
  final map = List<int>.filled(cents.length, -1);
  var k = 0;
  for (final c in order) {
    if (cnt[c] >= minCount) map[c] = k++;
  }
  return [for (final g in groups) g < 0 ? -1 : map[g]];
}

/// A radix-2 complex FFT (local copy: this file stays free of Zaagify).
class RbFft {
  static final _cache = <int, RbFft>{};

  /// The FFT of size [n] (one per size, kept).
  static RbFft of(int n) => _cache.putIfAbsent(n, () => RbFft(n));

  final int n;
  final Float64List _cos, _sin;
  final Int32List _rev;
  RbFft(this.n)
    : _cos = Float64List(n ~/ 2),
      _sin = Float64List(n ~/ 2),
      _rev = Int32List(n) {
    for (var i = 0; i < n ~/ 2; i++) {
      _cos[i] = math.cos(-2 * math.pi * i / n);
      _sin[i] = math.sin(-2 * math.pi * i / n);
    }
    final bits = (math.log(n) / math.ln2).round();
    for (var i = 0; i < n; i++) {
      var r = 0;
      for (var b = 0; b < bits; b++) {
        if (i & (1 << b) != 0) r |= 1 << (bits - 1 - b);
      }
      _rev[i] = r;
    }
  }

  void run(Float64List re, Float64List im) {
    for (var i = 0; i < n; i++) {
      final j = _rev[i];
      if (j > i) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (var size = 2; size <= n; size <<= 1) {
      final half = size >> 1;
      final step = n ~/ size;
      for (var start = 0; start < n; start += size) {
        for (var k = 0; k < half; k++) {
          final c = _cos[k * step], s = _sin[k * step];
          final a = start + k, b = a + half;
          final xr = re[b] * c - im[b] * s;
          final xi = re[b] * s + im[b] * c;
          re[b] = re[a] - xr;
          im[b] = im[a] - xi;
          re[a] += xr;
          im[a] += xi;
        }
      }
    }
  }
}

// ---------------------------------------------------------------- a band

/// Settings of one band's hits.
class RbBandSpec {
  final double lo, hi; // the band (Hz), for the shapes
  final double maxMs; // longest template
  final double minGapMs; // closest onsets
  const RbBandSpec(this.lo, this.hi, this.maxMs, this.minGapMs);
}

const rbLow = RbBandSpec(30, 150, 450, 90);
const rbMid = RbBandSpec(150, 4500, 300, 50);
const rbHigh = RbBandSpec(4500, 16000, 200, 40);

/// The gate's STFT.
const rbGateN = 1024;
const rbGateHop = rbGateN ~/ 4;

/// Rebuilds one band ([x], interleaved stereo at [sr]) from its repeated
/// hits (see the top of this file). [minCopies]: fewest copies a sound
/// needs.
RbBandResult rebuildBand(
  Float32List x,
  int sr,
  RbBandSpec spec, {
  int minCopies = 8,
  List<int>? onsets,
  void Function(String)? log,
}) {
  final n = x.length ~/ 2;
  final mono = monoOf(x);
  final ons = onsets ?? bandOnsets(mono, sr, minGapMs: spec.minGapMs);
  final pre = (0.003 * sr).round();
  final hits = [for (final o in ons) RbHit((o - pre).toDouble())];
  final rebuilt = Float32List(x.length);
  if (hits.length < minCopies) {
    return RbBandResult(hits, const [], rebuilt, Float32List.fromList(x));
  }
  // Each hit's room: to the next onset.
  final maxLen = (spec.maxMs / 1000 * sr).round();
  for (var i = 0; i < hits.length; i++) {
    final next = i + 1 < hits.length ? hits[i + 1].at : n.toDouble();
    hits[i].len = math.min(maxLen, (next - hits[i].at).floor()).clamp(0, n);
  }
  // 2. Sounds by shape.
  final shapes = [
    for (final h in hits) shapeOf(mono, h.at.round(), sr, spec.lo, spec.hi),
  ];
  final groups = clusterShapes(shapes, minCount: minCopies);
  log?.call(
    'hits ${hits.length}, groups ${[for (var g = 0; g <= groups.fold(-1, math.max); g++) groups.where((v) => v == g).length]}, none ${groups.where((v) => v < 0).length}',
  );
  final sounds = <RbSound>[];
  final nGroups = groups.fold(-1, math.max) + 1;
  final origin = [for (final h in hits) h.at];
  for (var g = 0; g < nGroups; g++) {
    final mem = [
      for (var i = 0; i < hits.length; i++)
        if (groups[i] == g && hits[i].sound == -1 && hits[i].len > pre * 4)
          hits[i],
    ];
    if (mem.length < minCopies) continue;
    final s = _buildSound(x, mono, sr, mem, minCopies, pre, log);
    if (s == null) continue;
    final idx = sounds.length;
    var joined = 0;
    for (final h in mem) {
      if (h.sound == -2) h.sound = idx;
    }
    // Any other hit that is this sound joins it (the shapes only group
    // roughly: the waveform decides).
    final aLen = math.min(s.template.length ~/ 2, (0.04 * sr).round());
    final tm = Float32List(aLen);
    for (var i = 0; i < aLen; i++) {
      tm[i] = 0.5 * (s.template[2 * i] + s.template[2 * i + 1]);
    }
    final tl = s.template.length ~/ 2;
    final buf = Float32List(2 * tl);
    for (var i = 0; i < hits.length; i++) {
      final h = hits[i];
      if (h.sound != -1 || h.len <= pre * 4) continue;
      final r = fracLag(mono, origin[i].round(), tm, (0.004 * sr).round());
      if (r.corr < 0.8) continue;
      final at = origin[i].round() + r.lag;
      final l = math.min(tl, h.len);
      readFrac(x, at, l, buf);
      var xy = 0.0, xx = 0.0, tt = 0.0;
      for (var j = 0; j < 2 * l; j++) {
        xy += buf[j] * s.template[j];
        xx += buf[j] * buf[j];
        tt += s.template[j] * s.template[j];
      }
      final gn = tt > 0 ? xy / tt : 0.0;
      final fit = xx > 0 ? 1 - (xx - 2 * gn * xy + gn * gn * tt) / xx : 0.0;
      if (gn <= 0 || fit < 0.5) continue;
      h
        ..at = at
        ..gain = gn
        ..fit = fit
        ..sound = idx;
      joined++;
    }
    log?.call(
      'sound $idx: ${s.copies} copies (${s.effective.toStringAsFixed(1)} '
      'effective), $joined joined',
    );
    sounds.add(s);
  }
  for (final h in hits) {
    if (h.sound < 0) h.sound = -1;
  }
  // 4. Re-performed. The hits moved when they were lined up: each one's
  // room is to the next one's new place (none overlap, none leave a gap).
  hits.sort((a, b) => a.at.compareTo(b.at));
  for (var i = 0; i < hits.length; i++) {
    final next = i + 1 < hits.length ? hits[i + 1].at : n.toDouble();
    hits[i].len = math.max(0, math.min(maxLen, (next - hits[i].at).floor()));
  }
  // Hits meet with a 3 ms cross-fade just after the boundary: the one
  // ending fades out over it, the next fades in (the two add up to 1).
  final xf = math.max(2, (0.003 * sr).round());
  for (final h in hits) {
    if (h.sound < 0) continue;
    final t = sounds[h.sound].template;
    final hl = h.len;
    final len = math.min(hl + xf, t.length ~/ 2);
    addFrac(rebuilt, h.at, t, len, h.gain, (i) {
      if (i < xf) return 0.5 - 0.5 * math.cos(math.pi * i / xf);
      if (i >= hl) return 0.5 + 0.5 * math.cos(math.pi * (i - hl) / xf);
      return 1;
    });
  }
  final residual = Float32List(x.length);
  for (var i = 0; i < x.length; i++) {
    residual[i] = x[i] - rebuilt[i];
  }
  return RbBandResult(hits, sounds, rebuilt, residual);
}

/// One sound from its copies [mem] (their places refined, levels and fits
/// set; a copy that does not fit gets sound -1, the rest -2), or null.
RbSound? _buildSound(
  Float32List x,
  Float32List mono,
  int sr,
  List<RbHit> mem,
  int minCopies,
  int pre, [
  void Function(String)? log,
]) {
  final lens = [for (final h in mem) h.len.toDouble()]..sort();
  final len = lens[(lens.length * 0.75).floor().clamp(0, lens.length - 1)]
      .round();
  final aLen = math.min(len, (0.04 * sr).round());
  final maxLag = (0.002 * sr).round();
  final buf = Float32List(2 * len);
  // The average, from the copies as found.
  Float32List average(List<double> w) {
    final t = Float64List(2 * len);
    final cnt = Float64List(len);
    for (var q = 0; q < mem.length; q++) {
      if (w[q] <= 0) continue;
      final h = mem[q];
      final l = math.min(len, h.len);
      readFrac(x, h.at, l, buf);
      final g = h.gain > 0 ? h.gain : 1.0;
      for (var i = 0; i < l; i++) {
        t[2 * i] += w[q] * g * buf[2 * i];
        t[2 * i + 1] += w[q] * g * buf[2 * i + 1];
        cnt[i] += w[q] * g * g;
      }
    }
    final out = Float32List(2 * len);
    for (var i = 0; i < len; i++) {
      if (cnt[i] <= 0) continue;
      out[2 * i] = t[2 * i] / cnt[i];
      out[2 * i + 1] = t[2 * i + 1] / cnt[i];
    }
    return out;
  }

  var w = List<double>.filled(mem.length, 1);
  for (final h in mem) {
    h.gain = 1;
  }
  // The seed: of up to 16 copies spread over the song, the one that
  // matches the others best (the onsets are only good to a few ms, too
  // rough to average a low band as found).
  final pick = [
    for (var i = 0; i < math.min(16, mem.length); i++)
      (i * mem.length / math.min(16, mem.length)).floor(),
  ];
  var seed = pick.first, seedScore = -2.0;
  for (final i in pick) {
    final s = mem[i].at.round();
    if (s < 0 || s + aLen > mono.length) continue;
    final ti = Float32List.sublistView(mono, s, s + aLen);
    final cs = [
      for (final j in pick)
        if (j != i) fracLag(mono, mem[j].at.round(), ti, 2 * maxLag).corr,
    ];
    final m = cs.isEmpty ? -1.0 : percentile(cs, 0.5);
    if (m > seedScore) {
      seedScore = m;
      seed = i;
    }
  }
  var tmpl = Float32List(2 * len);
  readFrac(x, mem[seed].at, math.min(len, mem[seed].len), tmpl);
  final fits = List<double>.filled(mem.length, 0);
  final origin = [for (final h in mem) h.at];
  for (var round = 0; round < 3; round++) {
    final ok = List<bool>.filled(mem.length, true);
    // Line up (the attack, mono), always from where the hit was found.
    final tm = Float32List(aLen);
    for (var i = 0; i < aLen; i++) {
      tm[i] = 0.5 * (tmpl[2 * i] + tmpl[2 * i + 1]);
    }
    for (var q = 0; q < mem.length; q++) {
      final h = mem[q];
      final base = origin[q].round();
      final r = fracLag(mono, base, tm, 2 * maxLag);
      if (r.corr < 0.6) ok[q] = false;
      h.at = base + r.lag;
    }
    // Levels and fits.
    var tt = 0.0;
    for (var q = 0; q < mem.length; q++) {
      final h = mem[q];
      final l = math.min(len, h.len);
      readFrac(x, h.at, l, buf);
      var xy = 0.0, xx = 0.0;
      tt = 0;
      for (var i = 0; i < 2 * l; i++) {
        xy += buf[i] * tmpl[i];
        xx += buf[i] * buf[i];
        tt += tmpl[i] * tmpl[i];
      }
      final g = tt > 0 ? xy / tt : 0.0;
      h.gain = g;
      final res = xx - 2 * g * xy + g * g * tt;
      fits[q] = xx > 0 ? (1 - res / xx).clamp(0.0, 1.0) : 0;
      h.fit = fits[q];
      if (g <= 0 || fits[q] < 0.35) ok[q] = false;
    }
    // Robust weights: by how much of the copy is unexplained, against the
    // typical copy's.
    final un = [
      for (var q = 0; q < mem.length; q++)
        if (ok[q]) 1 - fits[q],
    ];
    if (un.length < minCopies) {
      for (final h in mem) {
        h.sound = -1;
      }
      return null;
    }
    final med = math.max(1e-4, percentile(un, 0.5));
    w = [
      for (var q = 0; q < mem.length; q++)
        ok[q] ? 1 / (1 + math.pow((1 - fits[q]) / (2 * med), 2)) : 0.0,
    ];
    tmpl = average(w);
  }
  // The template starts [pre] before the sound's own onset (where its
  // 1 ms envelope first reaches a tenth of its peak), whichever copy was
  // the seed: every copy moves by the same amount, and the average is
  // taken again there.
  {
    final blk = math.max(1, (0.001 * sr).round());
    final env = <double>[];
    for (var b = 0; b + blk <= len; b += blk) {
      var s = 0.0;
      for (var i = b; i < b + blk; i++) {
        final v = 0.5 * (tmpl[2 * i] + tmpl[2 * i + 1]);
        s += v * v;
      }
      env.add(s);
    }
    if (env.isNotEmpty) {
      final pk = env.reduce(math.max);
      var o = 0;
      while (o < env.length && env[o] < 0.01 * pk) {
        o++;
      }
      final delta = o * blk - pre;
      if (delta.abs() > blk) {
        for (final h in mem) {
          h.at += delta;
          h.len = math.max(0, h.len - delta);
        }
        tmpl = average(w);
      }
    }
  }
  final used = [
    for (var q = 0; q < mem.length; q++)
      if (w[q] > 0) q,
  ];
  if (used.length < minCopies) {
    for (final h in mem) {
      h.sound = -1;
    }
    return null;
  }
  // Final levels and fits against the final template.
  var unSum = 0.0;
  for (final q in used) {
    final h = mem[q];
    final l = math.min(len, h.len);
    readFrac(x, h.at, l, buf);
    var xy = 0.0, xx = 0.0, tt = 0.0;
    for (var i = 0; i < 2 * l; i++) {
      xy += buf[i] * tmpl[i];
      xx += buf[i] * buf[i];
      tt += tmpl[i] * tmpl[i];
    }
    h.gain = tt > 0 ? math.max(0.0, xy / tt) : 0;
    final res = xx - 2 * h.gain * xy + h.gain * h.gain * tt;
    h.fit = xx > 0 ? (1 - res / xx).clamp(0.0, 1.0) : 0;
    unSum += 1 - h.fit;
  }
  for (var q = 0; q < mem.length; q++) {
    mem[q].sound = w[q] > 0 && mem[q].fit >= 0.35 ? -2 : -1;
  }
  var sw = 0.0, sw2 = 0.0;
  for (final q in used) {
    final a = w[q] * mem[q].gain * mem[q].gain;
    sw += a;
    sw2 += a * a;
  }
  // 3b. The damage and coherence per template frame (STFT of the copies,
  // normalised to a gain of 1).
  final frames = (len + rbGateN ~/ 2) ~/ rbGateHop + 1;
  const bins = rbGateN ~/ 2 + 1;
  final cRe = [for (var f = 0; f < frames; f++) Float64List(bins)];
  final cIm = [for (var f = 0; f < frames; f++) Float64List(bins)];
  final pw = [for (var f = 0; f < frames; f++) Float64List(bins)];
  final dmg = [for (var f = 0; f < frames; f++) Float64List(bins)];
  final fft = RbFft.of(rbGateN);
  final re = Float64List(rbGateN), im = Float64List(rbGateN);
  final win = Float64List(rbGateN);
  for (var i = 0; i < rbGateN; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / rbGateN);
  }
  final cnt = used.length;
  for (final q in used) {
    final h = mem[q];
    final l = math.min(len, h.len);
    readFrac(x, h.at, l, buf);
    final g = h.gain > 1e-9 ? h.gain : 1.0;
    for (var f = 0; f < frames; f++) {
      final s0 = f * rbGateHop - rbGateN ~/ 2;
      // The copy (mono) and its residual, in one complex FFT.
      for (var i = 0; i < rbGateN; i++) {
        final t = s0 + i;
        if (t >= 0 && t < l) {
          final v = 0.5 * (buf[2 * t] + buf[2 * t + 1]) / g;
          final tv = 0.5 * (tmpl[2 * t] + tmpl[2 * t + 1]);
          re[i] = win[i] * v;
          im[i] = win[i] * (v - tv);
        } else {
          re[i] = 0;
          im[i] = 0;
        }
      }
      fft.run(re, im);
      for (var b = 0; b < bins; b++) {
        final nb = b == 0 ? 0 : rbGateN - b;
        final ar = 0.5 * (re[b] + re[nb]), ai = 0.5 * (im[b] - im[nb]);
        final br = 0.5 * (im[b] + im[nb]), bi = 0.5 * (re[nb] - re[b]);
        cRe[f][b] += ar;
        cIm[f][b] += ai;
        pw[f][b] += ar * ar + ai * ai;
        dmg[f][b] += br * br + bi * bi;
      }
    }
  }
  final damage = <Float32List>[], coherence = <Float32List>[];
  for (var f = 0; f < frames; f++) {
    final d = Float32List(bins), c = Float32List(bins);
    for (var b = 0; b < bins; b++) {
      final p = pw[f][b] / cnt;
      final m2 = (cRe[f][b] * cRe[f][b] + cIm[f][b] * cIm[f][b]) / (cnt * cnt);
      d[b] = dmg[f][b] / cnt;
      // Unbiased: pure noise gives about 0.
      c[b] = p > 0 ? ((m2 / p - 1 / cnt) / (1 - 1 / cnt)).clamp(0.0, 1.0) : 0;
    }
    damage.add(d);
    coherence.add(c);
  }
  return RbSound(
    tmpl,
    used.length,
    sw2 > 0 ? sw * sw / sw2 : 0,
    unSum / used.length,
    damage,
    coherence,
  );
}

/// The residual of [band] through the damage gate (see the top of this
/// file) at [amount] (0..1): turned down by up to [maxCutDb] where it is
/// the damage the templates took out, kept elsewhere. [beta]: how far
/// over the measured damage a residual must be to count as music.
Float32List gateResidual(
  RbBandResult band,
  int sr, {
  double amount = 1,
  double beta = 1.5,
  double maxCutDb = 18,
}) {
  final r = band.residual;
  final n = r.length ~/ 2;
  final stft = Stft(rbGateN);
  final frames = stft.frameCount(n);
  final bins = stft.bins;
  final f = StftFrame(bins);
  final out = Float32List(r.length);
  // Each frame's hit: the last one starting at or before its centre.
  final hits = [
    for (final h in band.hits)
      if (h.sound >= 0) h,
  ];
  var hi = 0;
  final floor = fromDb(-maxCutDb);
  final g = Float64List(bins), gs = Float64List(bins);
  for (var k = stft.first; k < frames; k++) {
    stft.analyse(r, k, f);
    final c = k * rbGateHop;
    while (hi + 1 < hits.length && hits[hi + 1].at <= c) {
      hi++;
    }
    RbHit? h;
    if (hits.isNotEmpty && hits[hi].at <= c && c < hits[hi].at + hits[hi].len) {
      h = hits[hi];
    }
    if (h == null) {
      stft.synthesise(f, out);
      continue;
    }
    final s = band.sounds[h.sound];
    final tf = ((c - h.at) / rbGateHop).round().clamp(0, s.damage.length - 1);
    final d = s.damage[tf], co = s.coherence[tf];
    final g2 = h.gain * h.gain;
    // The STFTs differ in scale: the copies' (mono, one window) power
    // against this frame's (stereo L/R spectra halves): both are the
    // window's sum of squares of the signal; L and R each match mono.
    for (var b = 0; b < bins; b++) {
      final p = 0.5 * f.power(b);
      final coh = ((co[b] - 0.3) / 0.4).clamp(0.0, 1.0);
      final nd = beta * g2 * d[b] * coh;
      var gg = p > 0 ? 1 - nd / p : 1.0;
      if (gg < floor) gg = floor;
      g[b] = gg;
    }
    for (var b = 0; b < bins; b++) {
      final a = b > 0 ? g[b - 1] : g[b], z = b + 1 < bins ? g[b + 1] : g[b];
      gs[b] = 1 - amount * (1 - (0.25 * a + 0.5 * g[b] + 0.25 * z));
    }
    for (var b = 0; b < bins; b++) {
      f.lr[b] *= gs[b];
      f.li[b] *= gs[b];
      f.rr[b] *= gs[b];
      f.ri[b] *= gs[b];
    }
    stft.synthesise(f, out);
  }
  return out;
}
