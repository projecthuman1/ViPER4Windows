// The song's time-stretch: a stereo phase vocoder with its phases locked to
// the spectral peaks and its transients put back in place.
//
// Frames of 4096 samples at 44.1 kHz (93 ms: 10.8 Hz bins, so the sub's
// notes come apart), Hann in and out, the output hop 1/8 of that. Frame k
// is read around input sample round(k * hop * ratio) and laid around k *
// hop: the timeline is exact (input time t plays at t / ratio, the length
// is round(n / ratio)), so the beat grid only scales with the speed.
//
// - Phase locking (Laroche and Dolson's identity locking): each spectral
//   peak's phase turns on by its own frequency (read from the advance since
//   the last frame, against the peak it came from up to 6 bins away: a
//   glide moves several bins a hop at the top), and every bin around it
//   turns with it, so a partial keeps its shape and a voice its formants
//   (no "phasiness"). Under 150 Hz a peak only has to beat the bins next to
//   it, so a held sub under a kick keeps its own peak.
// - Stereo: one rotation per bin for both channels, from the strongest of
//   left, right and their sum, so every partial keeps its left-right phase
//   and level exactly (the image doesn't wash out).
// - Transients ([_onsets]: the onsets of the top band, 1-4 a second on
//   songs): in the frames that hold one, the bins it raised are turned
//   together so it lands at its time / ratio in each of them, so it comes
//   out whole and in place (no pre-echo, no smear) instead of spread over a
//   frame.
//
// Measured against ffmpeg's atempo with the sub bass stretched apart and
// joined back in (what this replaces), at 0.8 / 0.9375 / 0.97 / 1.07:
// - a voice with vibrato, YIN jitter: 1.22 / 1.04 / 1.09 / 0.91 cents RMS
//   (atempo 1.66-1.96; the tracker's own on the input: 1.14)
// - clicks: at their time / ratio within 0.33 ms (atempo 21-30 ms early,
//   1-13 ms apart hit to hit), attack unchanged, the 50 ms before each
//   38-51 dB under it on the median, 25 at worst (atempo slowing down:
//   8-22 at worst)
// - a stereo pad: left-right phase exact, partial levels steady (atempo
//   wobbled them 1 dB on the median, 4 at most), no energy smeared between
//   them (atempo: 25 dB more)
// - 30-80 Hz: within 0.15 cents (atempo alone: up to a semitone; the join,
//   2), also under kicks and in a moving bass line
// - pink noise within 1 dB of the input in every 1/3 octave; a sweep within
//   0.3 dB at 0.94-1.07, but at 0.8 dipping to -2.2 dB at the very top (-1
//   at 11 kHz; atempo + join: up to 9 dB)
// - on songs, pre-onset energy 0.5-1.2 dB over the input's (atempo 3-5),
//   onsets in place within 2-3 ms (p90)
// - speed: 4.4 s to stretch a 3:47 song (compiled, the PC busy), where
//   atempo + join took 6.9 s over the plain decode (it runs in the
//   render's isolate). The radix-4 FFT is about half of it.
//
// Tried and dropped: two bands split around 150-250 Hz (a low band with
// longer frames): tones moving across the split swung 3-17 dB, whatever
// the crossover; 2048-sample frames (pads smeared and wobbled), 8192
// (vibrato blurred, high sweeps -8 dB); a hop of 1/16 (as good, twice the
// time); freezing the phases through a transient (moved dry kicks by 28
// ms).

import 'dart:math' as math;
import 'dart:typed_data';

/// The frame length (s): 4096 samples at 44.1 kHz.
const _frameSec = 0.0929;

/// Frames per frame length (the hop is the frame / this).
const _overlap = 8;

/// A peak's phase advance is read against the last frame's peak up to this
/// many bins away (a glide moves several bins per hop at the top).
const _trackBins = 6;

/// Under this (Hz), a peak only has to beat the bins next to it.
const _wideHz = 150.0;

/// A bin belongs to a transient when its power is this many times what it
/// was in the frame before the transient came in.
const _transientRise = 4.0;

/// [stereo] (interleaved, at [sr]) played [ratio] times faster at the same
/// pitch (see the top of this file): round(n / ratio) frames, input time t
/// at output time t / ratio. [part]: something [stereo] is made of (its voice),
/// as long as it; it comes out as it is in the result, sample for sample, in
/// [partOut] (as long as that).
Float32List timeStretch(
  Float32List stereo,
  int sr,
  double ratio, {
  Float32List? part,
  Float32List? partOut,
}) {
  assert(ratio > 0);
  final n = stereo.length ~/ 2;
  final m = (n / ratio).round();
  final out = Float32List(2 * m);
  if (n == 0 || m == 0) return out;
  final pv = _Vocoder(stereo, out, sr, ratio, _onsets(stereo, sr));
  final hop = pv.hop;
  pv.part = part;
  pv.partOut = partOut;
  // Every frame that reaches into the output (the first ones read before
  // the input: silence there).
  for (var k = 1 - pv.half ~/ hop; k * hop < m + pv.half; k++) {
    pv.frame((k * hop * ratio).round(), k * hop);
  }
  return out;
}

/// [stereo] (interleaved, at [sr]) played along a varying timeline at the
/// same pitch: [frames] output frames, output sample t read around input
/// sample [inputAt](t) (rising; its slope is the local speed). The same
/// vocoder as [timeStretch] (phase locking, stereo, transients in place),
/// with each frame's speed taken from the map. Cleanify uses it to undo the
/// length change of a varying resample (a pitch shift that follows a
/// song's tuning drift).
Float32List timeWarp(
  Float32List stereo,
  int sr,
  int frames,
  double Function(double outSample) inputAt,
) {
  final out = Float32List(2 * frames);
  if (stereo.length < 2 || frames == 0) return out;
  final pv = _Vocoder(stereo, out, sr, 1, _onsets(stereo, sr));
  final hop = pv.hop;
  for (var k = 1 - pv.half ~/ hop; k * hop < frames + pv.half; k++) {
    final c = k * hop;
    final a = inputAt(c.toDouble());
    final speed = (inputAt(c + hop / 2) - inputAt(c - hop / 2)) / hop;
    pv.ratio = speed > 0.05 ? speed : 0.05;
    pv.frame(a.round(), c);
  }
  return out;
}

/// The phase vocoder (see the top of this file).
class _Vocoder {
  final Float32List x, out; // interleaved stereo in and out
  // The local speed: fixed for [timeStretch], set per frame by [timeWarp].
  double ratio;
  final List<double> onsets; // input samples
  final int n, hop, half, wideBins;
  final _Fft fft;
  final Float64List win, re, im;
  // This frame's and the last frame's spectra (left, right).
  final Float64List xlr, xli, xrr, xri, plr, pli, prr, pri;
  // The rotation each bin got in the last frame, and in this one.
  final Float64List rotR, rotI, nrR, nrI;
  final Float64List pow, base;
  final Int32List peaks;
  final Uint8List lastPeak;
  final double gain;
  int _prevA = 0, _onsetAt = 0;
  bool _first = true;
  double? _onset; // the transient the last frame held

  /// What goes through every turn that [x] does, into [partOut].
  Float32List? part, partOut;

  factory _Vocoder(
    Float32List x,
    Float32List out,
    int sr,
    double ratio,
    List<double> onsets,
  ) {
    final n = 1 << (math.log(_frameSec * sr) / math.ln2).round();
    return _Vocoder._(x, out, ratio, onsets, n, sr);
  }

  _Vocoder._(this.x, this.out, this.ratio, this.onsets, this.n, int sr)
    : hop = n ~/ _overlap,
      half = n ~/ 2,
      wideBins = (_wideHz * n / sr).round(),
      fft = _Fft(n),
      win = Float64List(n),
      re = Float64List(n),
      im = Float64List(n),
      xlr = Float64List(n ~/ 2 + 1),
      xli = Float64List(n ~/ 2 + 1),
      xrr = Float64List(n ~/ 2 + 1),
      xri = Float64List(n ~/ 2 + 1),
      plr = Float64List(n ~/ 2 + 1),
      pli = Float64List(n ~/ 2 + 1),
      prr = Float64List(n ~/ 2 + 1),
      pri = Float64List(n ~/ 2 + 1),
      rotR = Float64List(n ~/ 2 + 1)..fillRange(0, n ~/ 2 + 1, 1.0),
      rotI = Float64List(n ~/ 2 + 1),
      nrR = Float64List(n ~/ 2 + 1),
      nrI = Float64List(n ~/ 2 + 1),
      pow = Float64List(n ~/ 2 + 1),
      base = Float64List(n ~/ 2 + 1),
      peaks = Int32List(n ~/ 2 + 1),
      lastPeak = Uint8List(n ~/ 2 + 1),
      // Hann in and out, overlapped [_overlap] times, add up to 3/8 of it;
      // and the inverse FFT's 1 / n.
      gain = 1 / (n * 3 / 8 * _overlap) {
    for (var i = 0; i < n; i++) {
      win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    }
  }

  /// The frame read around input sample [a], laid around output sample [c].
  void frame(int a, int c) {
    _analyse(a);
    final ha = a - _prevA;
    final onset = _transientAt(a);
    var maxPow = 0.0;
    for (var b = 0; b <= half; b++) {
      if (pow[b] > maxPow) maxPow = pow[b];
    }
    if (_first || maxPow <= 0 || ha <= 0) {
      for (var b = 0; b <= half; b++) {
        nrR[b] = rotR[b];
        nrI[b] = rotI[b];
      }
    } else {
      _lockedRotations(ha, maxPow);
    }
    if (onset != null) _alignTransient(onset - a, maxPow);
    _synthesise(c);
    if (part != null) _follow(a, c);
    _prevA = a;
    _first = false;
  }

  /// Both channels' spectra of the frame around [a] (one complex FFT of
  /// left + i right), and their power per bin.
  void _analyse(int a) {
    final s0 = a - half, len = x.length ~/ 2;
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
    for (var b = 0; b <= half; b++) {
      final nb = b == 0 ? 0 : n - b;
      final ar = re[b], ai = im[b], br = re[nb], bi = im[nb];
      final lr = 0.5 * (ar + br), li = 0.5 * (ai - bi);
      final rr = 0.5 * (ai + bi), ri = 0.5 * (br - ar);
      xlr[b] = lr;
      xli[b] = li;
      xrr[b] = rr;
      xri[b] = ri;
      pow[b] = lr * lr + li * li + rr * rr + ri * ri;
    }
  }

  /// The transient the frame around [a] holds (the nearest to its middle),
  /// if any. Coming in, the power each bin had before it is kept ([base]:
  /// the last frame's, the most of each bin and its neighbours).
  double? _transientAt(int a) {
    while (_onsetAt < onsets.length && onsets[_onsetAt] < a - half) {
      _onsetAt++;
    }
    double? onset;
    var best = double.infinity;
    for (var j = _onsetAt; j < onsets.length && onsets[j] < a + half; j++) {
      final d = (onsets[j] - a).abs();
      if (d < best) {
        best = d;
        onset = onsets[j];
      }
    }
    if (onset != null && onset != _onset) {
      double last(int b) =>
          plr[b] * plr[b] + pli[b] * pli[b] + prr[b] * prr[b] + pri[b] * pri[b];
      for (var b = 0; b <= half; b++) {
        var v = last(b);
        if (b > 0) v = math.max(v, last(b - 1));
        if (b < half) v = math.max(v, last(b + 1));
        base[b] = v;
      }
    }
    _onset = onset;
    return onset;
  }

  /// The rotations of this frame (input [ha] samples on from the last):
  /// each peak's turns on by its own frequency, and every bin up to the
  /// lowest one between it and the next peak turns with it.
  void _lockedRotations(int ha, double maxPow) {
    var np = 0;
    final floor = maxPow * 1e-12;
    for (var b = 1; b < half; b++) {
      final p = pow[b];
      if (p <= floor || p <= pow[b - 1] || p < pow[b + 1]) continue;
      if (b >= wideBins &&
          ((b >= 2 && p <= pow[b - 2]) || (b + 2 <= half && p < pow[b + 2]))) {
        continue;
      }
      peaks[np++] = b;
    }
    if (np == 0) {
      for (var b = 0; b <= half; b++) {
        nrR[b] = rotR[b];
        nrI[b] = rotI[b];
      }
      return;
    }
    final binW = 2 * math.pi / n;
    var lastEnd = -1;
    for (var q = 0; q < np; q++) {
      final p = peaks[q];
      // Where the peak was in the last frame: on its bin or next to it (a
      // steady partial), else the nearest peak within [_trackBins] bins.
      var pp = p;
      if (lastPeak[p] == 0 &&
          !(p > 0 && lastPeak[p - 1] != 0) &&
          !(p < half && lastPeak[p + 1] != 0)) {
        for (var d = 2; d <= _trackBins; d++) {
          if (p - d >= 0 && lastPeak[p - d] != 0) {
            pp = p - d;
            break;
          }
          if (p + d <= half && lastPeak[p + d] != 0) {
            pp = p + d;
            break;
          }
        }
      }
      // Its phase advance since then, on the strongest of left, right and
      // their sum (a partial on one side only, or out of phase).
      final cLr = xlr[p] * plr[pp] + xli[p] * pli[pp];
      final cLi = xli[p] * plr[pp] - xlr[p] * pli[pp];
      final cRr = xrr[p] * prr[pp] + xri[p] * pri[pp];
      final cRi = xri[p] * prr[pp] - xrr[p] * pri[pp];
      final mr = xlr[p] + xrr[p], mi = xli[p] + xri[p];
      final pmr = plr[pp] + prr[pp], pmi = pli[pp] + pri[pp];
      final cMr = mr * pmr + mi * pmi, cMi = mi * pmr - mr * pmi;
      var cr = cLr, ci = cLi, mag = cLr * cLr + cLi * cLi;
      final mR = cRr * cRr + cRi * cRi, mM = cMr * cMr + cMi * cMi;
      if (mR > mag) {
        cr = cRr;
        ci = cRi;
        mag = mR;
      }
      if (mM > mag) {
        cr = cMr;
        ci = cMi;
      }
      // The frequency (radians per sample) that advance means: a bin's
      // phase is read from the frame's start, its middle's minus pi * bin.
      final w = binW * 0.5 * (p + pp);
      var dev = math.atan2(ci, cr) + math.pi * (p - pp) - w * ha;
      dev -= 2 * math.pi * (dev / (2 * math.pi)).roundToDouble();
      final th = (w + dev / ha) * (hop - ha);
      final er = math.cos(th), ei = math.sin(th);
      var rr = rotR[pp] * er - rotI[pp] * ei;
      var ri = rotR[pp] * ei + rotI[pp] * er;
      final g = 1 / math.sqrt(rr * rr + ri * ri);
      rr *= g;
      ri *= g;
      var end = half;
      if (q + 1 < np) {
        final nx = peaks[q + 1];
        end = p;
        for (var b = p + 1; b < nx; b++) {
          if (pow[b] < pow[end]) end = b;
        }
      }
      for (var b = lastEnd + 1; b <= end; b++) {
        nrR[b] = rr;
        nrI[b] = ri;
      }
      lastEnd = end;
    }
    for (var b = 0; b <= half; b++) {
      lastPeak[b] = 0;
    }
    for (var q = 0; q < np; q++) {
      lastPeak[peaks[q]] = 1;
    }
  }

  /// A transient [at] samples from the frame's middle: the bins it holds
  /// are moved as a whole (a circular shift of the frame) by what an exact
  /// time-scaling moves it from there, at / ratio - at.
  void _alignTransient(double at, double maxPow) {
    final d = at * (1 / ratio - 1);
    final step = -2 * math.pi * d / n;
    final sr = math.cos(step), si = math.sin(step);
    var tr = 1.0, ti = 0.0;
    final quiet = maxPow * 1e-10;
    for (var b = 0; b <= half; b++) {
      if (pow[b] > _transientRise * base[b] && pow[b] > quiet) {
        nrR[b] = tr;
        nrI[b] = ti;
      }
      final t = tr * sr - ti * si;
      ti = tr * si + ti * sr;
      tr = t;
    }
  }

  /// The frame of [part] around [a], its bins turned as those of [x] were, to
  /// [partOut] around [c].
  void _follow(int a, int c) {
    final p = part!, into = partOut!;
    final s0 = a - half, len = p.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final q = s0 + i, inside = q >= 0 && q < len;
      re[i] = inside ? win[i] * p[2 * q] : 0;
      im[i] = inside ? win[i] * p[2 * q + 1] : 0;
    }
    fft.run(re, im);
    // (Left and right in one: a turn by g below, by its mirror above.)
    for (var b = 0; b <= half; b++) {
      final nb = b == 0 ? 0 : n - b;
      final gr = b == 0 || b == half ? 1.0 : nrR[b];
      final gi = b == 0 || b == half ? 0.0 : nrI[b];
      final ar = re[b] * gr - im[b] * gi, ai = re[b] * gi + im[b] * gr;
      final br = re[nb] * gr + im[nb] * gi, bi = im[nb] * gr - re[nb] * gi;
      // (Conjugated: the forward FFT then inverts it.)
      re[b] = ar;
      im[b] = -ai;
      if (nb != b) {
        re[nb] = br;
        im[nb] = -bi;
      }
    }
    fft.run(re, im);
    final o0 = c - half, m = into.length ~/ 2;
    final from = math.max(0, -o0), to = math.min(n, m - o0);
    for (var i = from; i < to; i++) {
      final g = win[i] * gain, o = 2 * (o0 + i);
      into[o] += re[i] * g;
      into[o + 1] -= im[i] * g;
    }
  }

  /// Turns each bin by its rotation, and adds the frame (both channels from
  /// one inverse FFT) to the output around [c].
  void _synthesise(int c) {
    for (var b = 0; b <= half; b++) {
      final gr = nrR[b], gi = nrI[b];
      var lr = xlr[b] * gr - xli[b] * gi, li = xlr[b] * gi + xli[b] * gr;
      var rr = xrr[b] * gr - xri[b] * gi, ri = xrr[b] * gi + xri[b] * gr;
      if (b == 0 || b == half) {
        // Real bins stay real (and as they were).
        lr = xlr[b];
        rr = xrr[b];
        li = 0;
        ri = 0;
      }
      // Left + i right, conjugated: the forward FFT then inverts it.
      re[b] = lr - ri;
      im[b] = -(li + rr);
      if (b > 0 && b < half) {
        re[n - b] = lr + ri;
        im[n - b] = li - rr;
      }
      plr[b] = xlr[b];
      pli[b] = xli[b];
      prr[b] = xrr[b];
      pri[b] = xri[b];
      rotR[b] = gr;
      rotI[b] = gi;
    }
    fft.run(re, im);
    final o0 = c - half, m = out.length ~/ 2;
    final from = math.max(0, -o0), to = math.min(n, m - o0);
    for (var i = from; i < to; i++) {
      final g = win[i] * gain, o = 2 * (o0 + i);
      out[o] += re[i] * g;
      out[o + 1] -= im[i] * g;
    }
  }
}

/// The transients of [stereo] (interleaved, at [sr]), input samples: where
/// the energy of the mono sum's first difference (its top: a kick's click,
/// a snare, a consonant) in 1.45 ms blocks jumps to 8 times the mean of the
/// 23 ms before (and over a twentieth of the song's mean); at most one per
/// 23 ms. On songs: 1-4 a second.
List<double> _onsets(Float32List stereo, int sr) {
  final n = stereo.length ~/ 2;
  final blk = math.max(8, (sr * 0.00145).round());
  const back = 16;
  final nb = n ~/ blk;
  final e = Float64List(nb);
  var prev = 0.0, total = 0.0;
  for (var j = 0; j < nb; j++) {
    var s = 0.0;
    for (var i = j * blk; i < (j + 1) * blk; i++) {
      final v = stereo[2 * i] + stereo[2 * i + 1];
      final d = v - prev;
      prev = v;
      s += d * d;
    }
    e[j] = s;
    total += s;
  }
  final floor = nb == 0 ? 0.0 : total / nb * 0.05;
  final out = <double>[];
  var last = -back - 1;
  var sum = 0.0;
  for (var j = 0; j < nb; j++) {
    if (j >= back) {
      if (e[j] > 8 * sum / back + floor && e[j] > e[j - 1] && j - last > back) {
        out.add((j * blk).toDouble());
        last = j;
      }
      sum -= e[j - back];
    }
    sum += e[j];
  }
  return out;
}

/// [_Fft], for the other parts of Zaagify.
typedef FastFft = _Fft;

/// In-place complex FFT, [n] a power of two: bit-reversed order, a radix-2
/// stage if log2 n is odd, then radix-4 stages (two radix-2 stages in one
/// pass); twiddles per stage in a row.
class _Fft {
  final int n;
  final Int32List _rev;
  final bool _odd;
  // Per radix-4 stage of size 4h: t, t^2, t^3 (t = e^(-2 pi i k / 4h)) at
  // h..2h-1.
  final Float64List _c1, _s1, _c2, _s2, _c3, _s3;
  _Fft(this.n)
    : _rev = Int32List(n),
      _odd = (math.log(n) / math.ln2).round().isOdd,
      _c1 = Float64List(n),
      _s1 = Float64List(n),
      _c2 = Float64List(n),
      _s2 = Float64List(n),
      _c3 = Float64List(n),
      _s3 = Float64List(n) {
    final bits = (math.log(n) / math.ln2).round();
    for (var i = 0; i < n; i++) {
      var r = 0;
      for (var b = 0; b < bits; b++) {
        if (i & (1 << b) != 0) r |= 1 << (bits - 1 - b);
      }
      _rev[i] = r;
    }
    for (var h = _odd ? 2 : 1; 4 * h <= n; h <<= 2) {
      for (var k = 0; k < h; k++) {
        final a = -2 * math.pi * k / (4 * h);
        _c1[h + k] = math.cos(a);
        _s1[h + k] = math.sin(a);
        _c2[h + k] = math.cos(2 * a);
        _s2[h + k] = math.sin(2 * a);
        _c3[h + k] = math.cos(3 * a);
        _s3[h + k] = math.sin(3 * a);
      }
    }
  }

  void run(Float64List re, Float64List im) {
    final rev = _rev, n = this.n;
    for (var i = 0; i < n; i++) {
      final j = rev[i];
      if (j > i) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    var h = 1;
    if (_odd) {
      for (var i = 0; i < n; i += 2) {
        final ar = re[i], ai = im[i], br = re[i + 1], bi = im[i + 1];
        re[i] = ar + br;
        im[i] = ai + bi;
        re[i + 1] = ar - br;
        im[i + 1] = ai - bi;
      }
      h = 2;
    }
    final c1 = _c1, s1 = _s1, c2 = _c2, s2 = _s2, c3 = _c3, s3 = _s3;
    for (; 4 * h <= n; h <<= 2) {
      // Sub-blocks in bit-reversed order: a, b (its half-size partner),
      // c, d.
      for (var s = 0; s < n; s += 4 * h) {
        for (var k = 0; k < h; k++) {
          final ia = s + k, ib = ia + h, ic = ib + h, id = ic + h;
          final w1r = c1[h + k], w1i = s1[h + k];
          final w2r = c2[h + k], w2i = s2[h + k];
          final w3r = c3[h + k], w3i = s3[h + k];
          final ar = re[ia], ai = im[ia];
          final xr = re[ib], xi = im[ib];
          final br = xr * w2r - xi * w2i, bi = xr * w2i + xi * w2r;
          final yr = re[ic], yi = im[ic];
          final cr = yr * w1r - yi * w1i, ci = yr * w1i + yi * w1r;
          final zr = re[id], zi = im[id];
          final dr = zr * w3r - zi * w3i, di = zr * w3i + zi * w3r;
          final pr = ar + br, pi = ai + bi, mr = ar - br, mi = ai - bi;
          final qr = cr + dr, qi = ci + di, ur = cr - dr, ui = ci - di;
          re[ia] = pr + qr;
          im[ia] = pi + qi;
          re[ic] = pr - qr;
          im[ic] = pi - qi;
          // -i (c t - d t^3).
          re[ib] = mr + ui;
          im[ib] = mi - ur;
          re[id] = mr - ui;
          im[id] = mi + ur;
        }
      }
    }
  }
}
