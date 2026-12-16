// Cleanify's building blocks: filters, a varying-rate resampler, an STFT
// with overlap-add, loudness (ITU-R BS.1770) and a true-peak limiter.
//
// Pure Dart, interleaved stereo float at any rate (Cleanify works at
// 48 kHz). Nothing here decides anything: the plan (clean_analysis.dart)
// says what to do, these do it.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_analysis.dart' show Fft;

double dbOf(double power) => 10 * math.log(power + 1e-24) / math.ln10;
double ampDb(double amp) => 20 * math.log(amp + 1e-12) / math.ln10;
double fromDb(double db) => math.pow(10, db / 20).toDouble();

/// A biquad (RBJ cookbook) with its own state for each of two channels.
class Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  final _s = Float64List(8); // x1, x2, y1, y2 per channel

  Biquad._();

  static ({double w, double c, double s}) _w(double f, int sr) {
    final w = 2 * math.pi * math.min(f, 0.49 * sr) / sr;
    return (w: w, c: math.cos(w), s: math.sin(w));
  }

  factory Biquad.lowpass(double f, int sr, [double q = 0.7071]) {
    final t = _w(f, sr), al = t.s / (2 * q), a0 = 1 + al;
    return Biquad._()
      ..b0 = (1 - t.c) / 2 / a0
      ..b1 = (1 - t.c) / a0
      ..b2 = (1 - t.c) / 2 / a0
      ..a1 = -2 * t.c / a0
      ..a2 = (1 - al) / a0;
  }

  factory Biquad.highpass(double f, int sr, [double q = 0.7071]) {
    final t = _w(f, sr), al = t.s / (2 * q), a0 = 1 + al;
    return Biquad._()
      ..b0 = (1 + t.c) / 2 / a0
      ..b1 = -(1 + t.c) / a0
      ..b2 = (1 + t.c) / 2 / a0
      ..a1 = -2 * t.c / a0
      ..a2 = (1 - al) / a0;
  }

  factory Biquad.highShelf(double f, double db, int sr, [double q = 0.7071]) {
    final amp = math.pow(10, db / 40).toDouble();
    final t = _w(f, sr), al = t.s / (2 * q), sq = 2 * math.sqrt(amp) * al;
    final a0 = (amp + 1) - (amp - 1) * t.c + sq;
    return Biquad._()
      ..b0 = amp * ((amp + 1) + (amp - 1) * t.c + sq) / a0
      ..b1 = -2 * amp * ((amp - 1) + (amp + 1) * t.c) / a0
      ..b2 = amp * ((amp + 1) + (amp - 1) * t.c - sq) / a0
      ..a1 = 2 * ((amp - 1) - (amp + 1) * t.c) / a0
      ..a2 = ((amp + 1) - (amp - 1) * t.c - sq) / a0;
  }

  /// A peaking EQ: [db] at [f], bandwidth set by [q].
  factory Biquad.peaking(double f, double db, int sr, [double q = 1]) {
    final amp = math.pow(10, db / 40).toDouble();
    final t = _w(f, sr), al = t.s / (2 * q), a0 = 1 + al / amp;
    return Biquad._()
      ..b0 = (1 + al * amp) / a0
      ..b1 = -2 * t.c / a0
      ..b2 = (1 - al * amp) / a0
      ..a1 = -2 * t.c / a0
      ..a2 = (1 - al / amp) / a0;
  }

  /// A band-pass with 0 dB at its centre [f].
  factory Biquad.bandpass(double f, int sr, [double q = 1]) {
    final t = _w(f, sr), al = t.s / (2 * q), a0 = 1 + al;
    return Biquad._()
      ..b0 = al / a0
      ..b1 = 0
      ..b2 = -al / a0
      ..a1 = -2 * t.c / a0
      ..a2 = (1 - al) / a0;
  }

  /// A filter from raw coefficients (already divided by a0).
  factory Biquad.raw(double b0, double b1, double b2, double a1, double a2) =>
      Biquad._()
        ..b0 = b0
        ..b1 = b1
        ..b2 = b2
        ..a1 = a1
        ..a2 = a2;

  double run(int ch, double x) {
    final o = 4 * ch;
    final y =
        b0 * x + b1 * _s[o] + b2 * _s[o + 1] - a1 * _s[o + 2] - a2 * _s[o + 3];
    _s[o + 1] = _s[o];
    _s[o] = x;
    _s[o + 3] = _s[o + 2];
    _s[o + 2] = y;
    return y;
  }
}

/// [x] (mono) through [filters] in a row, as a new array.
Float32List filterMono(Float32List x, List<Biquad> filters) {
  final y = Float32List(x.length);
  for (var i = 0; i < x.length; i++) {
    var v = x[i].toDouble();
    for (final f in filters) {
      v = f.run(0, v);
    }
    y[i] = v;
  }
  return y;
}

/// Interleaved stereo through [filters] in a row, as a new array.
Float32List filterStereo(Float32List x, List<Biquad> filters) {
  final y = Float32List(x.length);
  for (var i = 0; i < x.length; i++) {
    var v = x[i].toDouble();
    final ch = i & 1;
    for (final f in filters) {
      v = f.run(ch, v);
    }
    y[i] = v;
  }
  return y;
}

/// The mono sum (L + R) / 2 of interleaved stereo.
Float32List monoOf(Float32List stereo) {
  final n = stereo.length ~/ 2;
  final m = Float32List(n);
  for (var i = 0; i < n; i++) {
    m[i] = 0.5 * (stereo[2 * i] + stereo[2 * i + 1]);
  }
  return m;
}

// ---------------------------------------------------------------- resample

/// A Kaiser-windowed sinc table for [resampleVarying]: [_taps] taps either
/// side, [_phases] fractional positions.
class _Sinc {
  static const taps = 16;
  static const phases = 512;
  final Float32List table; // (phases + 1) * 2 * taps
  final double cutoff;

  _Sinc(this.cutoff) : table = Float32List((phases + 1) * 2 * taps) {
    const beta = 8.0;
    double i0(double x) {
      var s = 1.0, t = 1.0;
      for (var k = 1; k < 30; k++) {
        t *= (x / (2 * k)) * (x / (2 * k));
        s += t;
      }
      return s;
    }

    final norm = i0(beta);
    for (var p = 0; p <= phases; p++) {
      final frac = p / phases;
      for (var k = 0; k < 2 * taps; k++) {
        final d = (k - taps + 1) - frac; // distance from the read point
        final r = d / taps;
        final w = r.abs() >= 1 ? 0.0 : i0(beta * math.sqrt(1 - r * r)) / norm;
        final x = math.pi * d * cutoff;
        final s = d == 0 ? cutoff : math.sin(x) / (math.pi * d);
        table[p * 2 * taps + k] = s * w;
      }
    }
  }
}

/// [stereo] read at a varying speed: output sample u plays input time
/// tau(u), where tau moves [rate](tau) input samples per output sample. A
/// rate over 1 raises the pitch (and shortens the sound) by that factor.
/// Returns the audio and tau at every output sample. Windowed-sinc
/// interpolation (16 taps a side), its cutoff under the lowest output
/// Nyquist, so nothing folds back.
({Float32List audio, Float64List tau}) resampleVarying(
  Float32List stereo,
  double Function(double inputSample) rate, {
  double maxRate = 1.06,
}) {
  final n = stereo.length ~/ 2;
  final sinc = _Sinc(0.97 / math.max(1.0, maxRate));
  const taps = _Sinc.taps, phases = _Sinc.phases;
  // Output length: walk tau to the end.
  final taus = <double>[];
  var t = 0.0;
  while (t < n - 1) {
    taus.add(t);
    t += rate(t).clamp(1 / maxRate, maxRate);
  }
  final m = taus.length;
  final out = Float32List(2 * m);
  final tau = Float64List.fromList(taus);
  for (var u = 0; u < m; u++) {
    final pos = tau[u];
    final i0 = pos.floor();
    final frac = pos - i0;
    final fp = frac * phases;
    final p0 = fp.floor();
    final pf = fp - p0;
    final o0 = p0 * 2 * taps, o1 = (p0 + 1) * 2 * taps;
    var l = 0.0, r = 0.0;
    for (var k = 0; k < 2 * taps; k++) {
      final j = i0 - taps + 1 + k;
      if (j < 0 || j >= n) continue;
      final c =
          sinc.table[o0 + k] + (sinc.table[o1 + k] - sinc.table[o0 + k]) * pf;
      l += c * stereo[2 * j];
      r += c * stereo[2 * j + 1];
    }
    out[2 * u] = l;
    out[2 * u + 1] = r;
  }
  return (audio: out, tau: tau);
}

// ---------------------------------------------------------------- STFT

/// One stereo frame's spectra (bins 0..n/2), to read and change in place.
class StftFrame {
  final Float64List lr, li, rr, ri;
  int index = 0;
  StftFrame(int bins)
    : lr = Float64List(bins),
      li = Float64List(bins),
      rr = Float64List(bins),
      ri = Float64List(bins);

  double power(int b) =>
      lr[b] * lr[b] + li[b] * li[b] + rr[b] * rr[b] + ri[b] * ri[b];

  /// Power of the mid (L + R) / 2 and side (L - R) / 2 at bin [b].
  double midPower(int b) {
    final a = 0.5 * (lr[b] + rr[b]), c = 0.5 * (li[b] + ri[b]);
    return a * a + c * c;
  }

  double sidePower(int b) {
    final a = 0.5 * (lr[b] - rr[b]), c = 0.5 * (li[b] - ri[b]);
    return a * a + c * c;
  }

  void copyFrom(StftFrame o) {
    lr.setAll(0, o.lr);
    li.setAll(0, o.li);
    rr.setAll(0, o.rr);
    ri.setAll(0, o.ri);
    index = o.index;
  }
}

/// Short-time Fourier analysis / resynthesis of interleaved stereo: Hann
/// frames of [n] samples every n / 4, both channels from one complex FFT.
/// Untouched spectra resynthesize the input exactly (within float error).
class Stft {
  final int n, hop;
  final Fft _fft;
  final Float64List _win, _re, _im;

  Stft(this.n)
    : hop = n ~/ 4,
      _fft = Fft(n),
      _win = Float64List(n),
      _re = Float64List(n),
      _im = Float64List(n) {
    for (var i = 0; i < n; i++) {
      _win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    }
  }

  int get bins => n ~/ 2 + 1;

  /// Frames 0 until this cover [frames] samples (frame k is centred on k *
  /// hop); [first] (negative) and on reach the very start too.
  int frameCount(int frames) => (frames + n ~/ 2) ~/ hop + 1;

  /// The first frame that reaches sample 0: resynthesis from here on gives
  /// every sample its full overlap.
  int get first => 1 - n ~/ (2 * hop);

  /// Frame [k] of [x] into [f].
  void analyse(Float32List x, int k, StftFrame f) {
    final len = x.length ~/ 2;
    final s0 = k * hop - n ~/ 2;
    for (var i = 0; i < n; i++) {
      final p = s0 + i;
      if (p >= 0 && p < len) {
        _re[i] = _win[i] * x[2 * p];
        _im[i] = _win[i] * x[2 * p + 1];
      } else {
        _re[i] = 0;
        _im[i] = 0;
      }
    }
    _fft.run(_re, _im);
    final half = n ~/ 2;
    for (var b = 0; b <= half; b++) {
      final nb = b == 0 ? 0 : n - b;
      final ar = _re[b], ai = _im[b], br = _re[nb], bi = _im[nb];
      f.lr[b] = 0.5 * (ar + br);
      f.li[b] = 0.5 * (ai - bi);
      f.rr[b] = 0.5 * (ai + bi);
      f.ri[b] = 0.5 * (br - ar);
    }
    f.index = k;
  }

  /// Adds frame [f] (centred on f.index * hop) to [out].
  void synthesise(StftFrame f, Float32List out) {
    final half = n ~/ 2;
    for (var b = 0; b <= half; b++) {
      var lr = f.lr[b], li = f.li[b], rr = f.rr[b], ri = f.ri[b];
      if (b == 0 || b == half) {
        li = 0;
        ri = 0;
      }
      _re[b] = lr - ri;
      _im[b] = -(li + rr);
      if (b > 0 && b < half) {
        _re[n - b] = lr + ri;
        _im[n - b] = li - rr;
      }
    }
    _fft.run(_re, _im);
    // Hann in and out at a quarter-frame hop add up to 1.5; and 1 / n.
    final g = 1 / (n * 1.5);
    final o0 = f.index * hop - n ~/ 2, len = out.length ~/ 2;
    final from = math.max(0, -o0), to = math.min(n, len - o0);
    for (var i = from; i < to; i++) {
      final w = _win[i] * g, o = 2 * (o0 + i);
      out[o] += _re[i] * w;
      out[o + 1] -= _im[i] * w;
    }
  }
}

// ---------------------------------------------------------------- loudness

/// The K-weighting filters of ITU-R BS.1770 at [sr] (the shelf and the
/// high-pass, from their analog prototypes).
List<Biquad> kWeighting(int sr) {
  // Stage 1: high shelf, +4 dB above about 1.5 kHz.
  var f0 = 1681.974450955533, g = 3.999843853973347, q = 0.7071752369554196;
  var k = math.tan(math.pi * f0 / sr);
  final vh = math.pow(10, g / 20).toDouble();
  final vb = math.pow(vh, 0.4996667741545416).toDouble();
  var a0 = 1 + k / q + k * k;
  final shelf = Biquad.raw(
    (vh + vb * k / q + k * k) / a0,
    2 * (k * k - vh) / a0,
    (vh - vb * k / q + k * k) / a0,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  );
  // Stage 2: high-pass at about 38 Hz.
  f0 = 38.13547087602444;
  q = 0.5003270373238773;
  k = math.tan(math.pi * f0 / sr);
  a0 = 1 + k / q + k * k;
  final hp = Biquad.raw(
    1,
    -2,
    1,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  );
  return [shelf, hp];
}

/// Integrated loudness (LUFS, BS.1770-4 gating) of interleaved stereo.
double integratedLufs(Float32List stereo, int sr) {
  final k = filterStereo(stereo, kWeighting(sr));
  final n = k.length ~/ 2;
  final step = (0.1 * sr).round(); // 100 ms; blocks of 400 ms overlap 75%
  final sub = <double>[];
  for (var o = 0; o + step <= n; o += step) {
    var s = 0.0;
    for (var i = o; i < o + step; i++) {
      s += k[2 * i] * k[2 * i] + k[2 * i + 1] * k[2 * i + 1];
    }
    sub.add(s / step);
  }
  final blocks = <double>[];
  for (var i = 0; i + 4 <= sub.length; i++) {
    blocks.add((sub[i] + sub[i + 1] + sub[i + 2] + sub[i + 3]) / 4);
  }
  double lufs(double p) => -0.691 + dbOf(p);
  final abs = blocks.where((p) => lufs(p) > -70).toList();
  if (abs.isEmpty) return -70;
  final rel = lufs(abs.reduce((a, b) => a + b) / abs.length) - 10;
  final gated = abs.where((p) => lufs(p) > rel).toList();
  if (gated.isEmpty) return -70;
  return lufs(gated.reduce((a, b) => a + b) / gated.length);
}

// ---------------------------------------------------------------- true peak

/// The polyphase filter for 4x oversampling (48 taps, Kaiser sinc).
final Float64List _tpTable = () {
  const phases = 4, half = 6; // 12 taps per phase
  final t = Float64List(phases * 2 * half);
  for (var p = 0; p < phases; p++) {
    final frac = p / phases;
    for (var k = 0; k < 2 * half; k++) {
      final d = (k - half + 1) - frac;
      final r = d / half;
      final w = r.abs() >= 1 ? 0.0 : math.pow(math.cos(math.pi * r / 2), 2);
      final s = d == 0 ? 1.0 : math.sin(math.pi * d) / (math.pi * d);
      t[p * 2 * half + k] = s * w;
    }
  }
  return t;
}();

/// The true peak (4x oversampled, both channels) of each sample frame of
/// interleaved stereo: the most of the frame and the points between it and
/// the next.
Float32List truePeaks(Float32List x) {
  final n = x.length ~/ 2;
  final out = Float32List(n);
  const half = 6;
  for (var i = 0; i < n; i++) {
    var p = math.max(x[2 * i].abs(), x[2 * i + 1].abs());
    for (var ph = 1; ph < 4; ph++) {
      final o = ph * 2 * half;
      for (var c = 0; c < 2; c++) {
        var s = 0.0;
        for (var k = 0; k < 2 * half; k++) {
          final j = i - half + 1 + k;
          if (j < 0 || j >= n) continue;
          s += _tpTable[o + k] * x[2 * j + c];
        }
        if (s.abs() > p) p = s.abs();
      }
    }
    out[i] = p;
  }
  return out;
}

/// Lookahead true-peak limiter, in place: [x] times [gain], held under
/// [ceilingDb] (dBTP). The gain reaches what a peak needs over [lookMs]
/// before it (a sliding minimum, then a moving average of the same length:
/// smooth and never late), and comes back over [releaseMs]. Returns the
/// most gain reduction (dB, <= 0).
double limitTruePeak(
  Float32List x,
  int sr, {
  double gain = 1,
  double ceilingDb = -1.0,
  double lookMs = 2,
  double releaseMs = 120,
  Float32List? peaks,
  // Given: the mean gain reduction over the whole song (dB, <= 0) is
  // added to it.
  List<double>? meanDb,
}) {
  final n = x.length ~/ 2;
  if (n == 0) return 0;
  final ceil = fromDb(ceilingDb);
  var sumDb = 0.0;
  final tp = peaks ?? truePeaks(x);
  final look = math.max(1, (lookMs * sr / 1000).round());
  final need = Float64List(n);
  for (var i = 0; i < n; i++) {
    final p = tp[i] * gain;
    need[i] = p > ceil ? ceil / p : 1;
  }
  // Sliding minimum over [i, i + look].
  final mn = Float64List(n);
  final dq = Int32List(n + 1);
  var h = 0, t = 0;
  for (var j = n - 1; j >= 0; j--) {
    while (t > h && need[dq[t - 1]] >= need[j]) {
      t--;
    }
    dq[t++] = j;
    while (dq[h] > j + look) {
      h++;
    }
    mn[j] = need[dq[h]];
  }
  // Moving average over [i - look + 1, i]: reaches mn's value at the peak.
  final g = Float64List(n);
  var acc = 0.0;
  for (var i = 0; i < n; i++) {
    acc += mn[i];
    if (i >= look) acc -= mn[i - look];
    g[i] = acc / math.min(i + 1, look);
  }
  // Release: the gain only rises slowly (never above what it needs).
  final rel = math.exp(-1 / (releaseMs * sr / 1000));
  var cur = 1.0, most = 1.0;
  for (var i = 0; i < n; i++) {
    final target = g[i];
    cur = target < cur ? target : target + (cur - target) * rel;
    if (cur > target) cur = target;
    if (cur < most) most = cur;
    if (meanDb != null && cur < 1) sumDb += ampDb(cur);
    final gg = gain * cur;
    x[2 * i] = (x[2 * i] * gg).clamp(-ceil, ceil);
    x[2 * i + 1] = (x[2 * i + 1] * gg).clamp(-ceil, ceil);
  }
  meanDb?.add(sumDb / n);
  return ampDb(most);
}

/// Percentile [q] (0..1) of [v] (a sorted copy).
double percentile(List<double> v, double q) {
  if (v.isEmpty) return double.nan;
  final s = [...v]..sort();
  return s[((s.length - 1) * q).round().clamp(0, s.length - 1)];
}
