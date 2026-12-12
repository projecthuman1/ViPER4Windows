// The song's time-stretch with its sub bass kept in tune.
//
// ffmpeg's atempo (a WSOLA stretch with a ~46 ms window at 44.1 kHz) can't
// line its splices up on periods longer than about a third of its window:
// below about 57 Hz it plays the song's sub bass transposed by the tempo
// ratio (53.1 Hz at 0.9375 comes out at 49.8 Hz, 112 cents flat; a 49.1 Hz
// G1 turns into an F#1). The song is therefore decoded twice:
//  * A, the plain stretch (exactly what played before), and
//  * B, its low end only, stretched with a 4 times longer window: low-passed,
//    taken down to [kLowStretchRate] and relabelled [kLowStretchRelabel]
//    times faster (an "octave relabel": atempo sizes its window for the rate
//    it is told), so the window spans 186 ms of the song. B keeps the note
//    within 3 cents from 30 Hz up (ratios 0.7-1.4).
// [joinStretch] puts them together at [kStretchSplitHz]: A above, B below.
//
// The two are separate stretches, and their splices fall in different
// places: B's low end wanders by about +-15 ms against A, so near the split
// they hold no fixed phase (A itself is a few cents off there). The split
// is a power-complementary pair, flat on noise and on music; a lone steady
// tone right at the split beats slowly between the two (a sweep through
// 80-160 Hz reads up to a few dB off at moments). That's the price of a
// sub bass in tune; ffmpeg has no other pitch-true stretch for it.

import 'dart:math' as math;
import 'dart:typed_data';

/// Where the two stretches meet, Hz. Plain atempo is near the note from
/// about 65 Hz up; below the split its leak falls 30 dB per octave (35 dB
/// down at 53 Hz).
const kStretchSplitHz = 120.0;

/// The low stretch runs (and is decoded) at this rate ...
const kLowStretchRate = 11025;

/// ... relabelled this many times faster: atempo's window is the rate it is
/// told / 24, rounded up to a power of two (2048 at 33075 Hz), which spans
/// 2048 / 11025 s = 186 ms of the song. A twice-relabelled 44.1 kHz stretch
/// (93 ms) still leaves 41 Hz 8 cents flat.
const kLowStretchRelabel = 3;

/// The low stretch only gets the low end (two 2-pole low-passes here): any
/// higher partial steers its splices and costs the sub its note again (at
/// 300 Hz, 41 Hz comes out 9 cents off at 0.7).
const kLowStretchPreHz = 250.0;

/// The ffmpeg filter for B (see the top of this file): [pitchPart] (the
/// plain filter's resampling, if any), then the low end stretched by
/// [atempo] with the long window, at [kLowStretchRate].
String lowStretchFilter(String pitchPart, double atempo) {
  const rate = kLowStretchRate;
  return [
    if (pitchPart.isNotEmpty) pitchPart,
    'aresample=44100',
    'lowpass=f=${kLowStretchPreHz.round()}',
    'lowpass=f=${kLowStretchPreHz.round()}',
    'aresample=$rate',
    'asetrate=${rate * kLowStretchRelabel}',
    'atempo=${atempo.toStringAsFixed(5)}',
    'asetrate=$rate',
  ].join(',');
}

/// One filter section (direct form I).
class _Section {
  final double b0, b1, b2, a1, a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;
  _Section(this.b0, this.b1, this.b2, this.a1, this.a2);

  /// First order (bilinear, prewarped at [f]).
  factory _Section.first(bool low, double f, int sr) {
    final k = math.tan(math.pi * f / sr);
    final a1 = (k - 1) / (k + 1);
    return low
        ? _Section(k / (1 + k), k / (1 + k), 0, a1, 0)
        : _Section(1 / (1 + k), -1 / (1 + k), 0, a1, 0);
  }

  /// Second order (RBJ cookbook: bilinear, prewarped at [f]).
  factory _Section.second(bool low, double f, double q, int sr) {
    final w = 2 * math.pi * f / sr;
    final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al;
    final g = (low ? 1 - c : 1 + c) / 2 / a0;
    return _Section(g, low ? 2 * g : -2 * g, g, -2 * c / a0, (1 - al) / a0);
  }

  /// Second-order all-pass (s^2 - s/q + 1) / (s^2 + s/q + 1) at [f].
  factory _Section.allPass(double f, double q, int sr) {
    final w = 2 * math.pi * f / sr;
    final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al;
    return _Section((1 - al) / a0, -2 * c / a0, 1, -2 * c / a0, (1 - al) / a0);
  }

  double run(double x) {
    final y = b0 * x + b1 * _x1 + b2 * _x2 - a1 * _y1 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }
}

/// A 5th-order Butterworth low- or high-pass at [f]. The two halves of an
/// odd-order Butterworth pair add up in power (|L|^2 + |H|^2 = 1), which
/// keeps the sum flat where A and B hold no fixed phase (an in-phase
/// Linkwitz-Riley pair dips 3 dB there), and in amplitude to an all-pass
/// ([_Section.allPass] at q 0.618: the factors of 1 + s^5 and of the
/// Butterworth polynomial that don't cancel) where they do.
List<_Section> _butter5(bool low, double f, int sr) => [
  _Section.first(low, f, sr),
  for (final q in const [0.6180339887, 1.6180339887])
    _Section.second(low, f, q, sr),
];

/// Mono of interleaved stereo [s] (at [sr]), band-passed to 60-250 Hz (the
/// band both stretches carry) and taken down by [d].
Float64List _bandMono(Float32List s, int sr, int d) {
  final fs = [
    _Section.second(false, 60, 0.7071, sr),
    _Section.second(false, 60, 0.7071, sr),
    _Section.second(true, 250, 0.7071, sr),
    _Section.second(true, 250, 0.7071, sr),
  ];
  final out = Float64List(s.length ~/ 2 ~/ d);
  for (var i = 0; i < out.length * d; i++) {
    var v = (s[2 * i] + s[2 * i + 1]) * 0.5;
    for (final f in fs) {
      v = f.run(v);
    }
    if (i % d == 0) out[i ~/ d] = v;
  }
  return out;
}

/// The analysis rate of [stretchAlign], Hz.
const _alignRate = 2205;

/// How [b] (at [srB]) lines up with [a] (at [sr]): the lag in seconds with
/// a(t) ~ b(t - lag), from their 60-250 Hz bands. The two stretches keep no
/// one offset (B's long splices wander by about +-15 ms against A's), so
/// the song is read in 1 s blocks: each block's best lag within +-80 ms
/// and its correlation; the lag is the median over the blocks that
/// correlate by 0.5 or more ([share]: their share of the blocks with
/// sound). 0 when fewer than 4 blocks do (no shared low end to go by).
({double lag, double share}) stretchAlign(
  Float32List a,
  int sr,
  Float32List b,
  int srB,
) {
  assert(sr % _alignRate == 0 && srB % _alignRate == 0);
  final xa = _bandMono(a, sr, sr ~/ _alignRate);
  final xb = _bandMono(b, srB, srB ~/ _alignRate);
  final n = math.min(xa.length, xb.length);
  const blk = _alignRate, maxL = _alignRate * 8 ~/ 100;
  double corr(int s, int lag) {
    var c = 0.0, ea = 0.0, eb = 0.0;
    for (var i = s; i < s + blk; i++) {
      final j = i - lag;
      final vb = j >= 0 && j < n ? xb[j] : 0.0;
      c += xa[i] * vb;
      ea += xa[i] * xa[i];
      eb += vb * vb;
    }
    return ea > 0 && eb > 0 ? c / math.sqrt(ea * eb) : 0;
  }

  final lags = <double>[];
  var blocks = 0;
  for (var s = 0; s + blk <= n; s += blk) {
    var e = 0.0;
    for (var i = s; i < s + blk; i++) {
      e += xa[i] * xa[i];
    }
    if (e <= 1e-9) continue; // no low end here
    blocks++;
    final rs = [for (var l = -maxL; l <= maxL; l++) corr(s, l)];
    var k = 1;
    for (var i = 1; i < rs.length - 1; i++) {
      if (rs[i] > rs[k]) k = i;
    }
    if (rs[k] < 0.5) continue;
    final den = rs[k - 1] - 2 * rs[k] + rs[k + 1];
    final off = den < 0
        ? (0.5 * (rs[k - 1] - rs[k + 1]) / den).clamp(-0.5, 0.5)
        : 0.0;
    lags.add((k - maxL + off) / _alignRate);
  }
  final share = blocks == 0 ? 0.0 : lags.length / blocks;
  if (lags.length < 4) return (lag: 0.0, share: share);
  lags.sort();
  return (lag: lags[lags.length ~/ 2], share: share);
}

/// The song stretched, its sub bass in tune: [a] (the plain stretch, see
/// the top of this file, interleaved stereo at [sr]) above
/// [kStretchSplitHz], [b] (the long-window low stretch, interleaved stereo
/// at [srB], lined up with A by [stretchAlign]) below it. The split's
/// all-pass is then undone by running it backwards over the sum (forward
/// and back, its phase cancels): the bass keeps its timing (no crossover
/// delay; it still sits on its beats) and the top is as it was. Written
/// into [a], which is returned.
Float32List joinStretch(Float32List a, int sr, Float32List b, int srB) {
  final n = a.length ~/ 2, nb = b.length ~/ 2;
  final lag = stretchAlign(a, sr, b, srB).lag;
  final lo = [for (var c = 0; c < 2; c++) _butter5(true, kStretchSplitHz, sr)];
  final hi = [for (var c = 0; c < 2; c++) _butter5(false, kStretchSplitHz, sr)];
  for (var i = 0; i < n; i++) {
    // B at i / sr - lag (Catmull-Rom; B holds nothing over 250 Hz).
    final pos = (i / sr - lag) * srB;
    final k = pos.floor();
    final f = pos - k;
    for (var c = 0; c < 2; c++) {
      double at(int j) => j < 0 || j >= nb ? 0.0 : b[2 * j + c];
      final y0 = at(k - 1), y1 = at(k), y2 = at(k + 1), y3 = at(k + 2);
      var vb =
          y1 +
          0.5 *
              f *
              (y2 -
                  y0 +
                  f *
                      (2 * y0 -
                          5 * y1 +
                          4 * y2 -
                          y3 +
                          f * (3 * (y1 - y2) + y3 - y0)));
      var va = a[2 * i + c].toDouble();
      for (final s in lo[c]) {
        vb = s.run(vb);
      }
      for (final s in hi[c]) {
        va = s.run(va);
      }
      a[2 * i + c] = va + vb;
    }
  }
  for (var c = 0; c < 2; c++) {
    final ap = _Section.allPass(kStretchSplitHz, 0.6180339887, sr);
    for (var i = n - 1; i >= 0; i--) {
      a[2 * i + c] = ap.run(a[2 * i + c]);
    }
  }
  return a;
}
