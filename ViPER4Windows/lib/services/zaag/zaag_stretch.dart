// The song's time-stretch with its sub bass kept in tune.
//
// ffmpeg's atempo (a WSOLA stretch with a ~46 ms window at 44.1 kHz) can't
// line its splices up on periods longer than about a third of its window:
// below about 57 Hz it plays the song's sub bass transposed by the tempo
// ratio (53.1 Hz at 0.9375 comes out at 49.8 Hz, 112 cents flat; a 49.1 Hz
// G1 turns into an F#1). The song is therefore decoded twice:
//  * A, the plain stretch (exactly what played before), and
//  * B, its low end only (low-passed, at [kLowStretchRate]), stretched here
//    by [lowStretch]: a WSOLA with 120 ms frames that may each move by up to
//    [kLowStretchSlack] (18 ms, half a cycle of 30 Hz) to splice in phase.
//    B keeps the note from 30 Hz up. Its frames follow A's own timeline
//    ([stretchPath]: atempo moves each hit by a few ms, differently from
//    hit to hit), and a frame where a hit comes in is read right there, so
//    a hit's low end comes in with its click. (ffmpeg's atempo with a long
//    window, relabelled, kept the note too, but lined up with A once for
//    the whole song it let each hit's low end land up to about 55 ms off
//    its click: the song's own kick body flammed against it.)
// [joinStretch] puts them together at [kStretchSplitHz]: A above, B below
// where B holds a note (a sub note, a kick's body), else A's own low end
// (noise has no note to keep).
//
// The two are separate stretches, and their splices fall in different
// places: near the split they hold no fixed phase (A itself is a few cents
// off there). The split is a power-complementary pair, flat on noise and on
// music; a lone steady tone right at the split beats slowly between the
// two (a sweep through 80-160 Hz reads up to a few dB off at moments).
// That's the price of a sub bass in tune.

import 'dart:math' as math;
import 'dart:typed_data';

/// Where the two stretches meet, Hz. Plain atempo is near the note from
/// about 65 Hz up; below the split its leak falls 30 dB per octave (35 dB
/// down at 53 Hz).
const kStretchSplitHz = 120.0;

/// The low stretch runs (and is decoded) at this rate.
const kLowStretchRate = 11025;

/// The low stretch only gets the low end (two 2-pole low-passes here, see
/// [lowStretchInput]): higher partials would steer its splices away from
/// the sub's phase.
const kLowStretchPreHz = 250.0;

/// The ffmpeg filter for B (see the top of this file): [pitchPart] (the
/// plain filter's resampling, if any), then down to [kLowStretchRate], not
/// stretched ([lowStretchInput] keeps its low end, [lowStretch] stretches
/// that).
String lowStretchFilter(String pitchPart) => [
  if (pitchPart.isNotEmpty) pitchPart,
  'aresample=$kLowStretchRate',
].join(',');

/// [raw] (the song at [sr] as [lowStretchFilter] decodes it, interleaved
/// stereo) low-passed for [lowStretch]: two 2-pole Butterworth low-passes
/// at [kLowStretchPreHz] (as ffmpeg's lowpass). (The full band stays for
/// [stretchPath], which reads where A's hits come from on it.)
Float32List lowStretchInput(Float32List raw, int sr) {
  final out = Float32List(raw.length);
  for (var c = 0; c < 2; c++) {
    final fs = [
      _Section.second(true, kLowStretchPreHz, 0.7071, sr),
      _Section.second(true, kLowStretchPreHz, 0.7071, sr),
    ];
    for (var i = c; i < raw.length; i += 2) {
      var v = raw[i].toDouble();
      for (final f in fs) {
        v = f.run(v);
      }
      out[i] = v;
    }
  }
  return out;
}

/// The low stretch's frame (s): over three cycles of 30 Hz, so its
/// alignment sees the lowest note's shape.
const kLowStretchFrame = 0.12;

/// The low stretch's hop at [sr] (half a frame): its frame k is centred
/// at output sample k * this.
int lowStretchHop(int sr) => (kLowStretchFrame * sr).round() ~/ 2;

/// Where in the song (input sample at [srB], the rate of [raw]: the song
/// not stretched, see [lowStretchFilter]) each frame of the low
/// stretch should be read from so it plays in step with [a] (the plain
/// atempo stretch by [ratio], interleaved stereo at [sr]): for frame k
/// (centred at output k * [lowStretchHop]), the input around which A plays
/// there. atempo's splices move its timeline by up to about 20 ms from an
/// exact time-scaling, from hit to hit (a hit's click comes that much
/// early or late); a low end stretched exactly would flam against it.
///
/// Read on the 100-1000 Hz band (A plays it on its notes, and a hit's
/// click is there): A's frame (80 ms) against the song within 60 ms of
/// where an exact scaling and atempo's usual lead ([kAtempoLead]) put it.
/// Frames that match by 0.7 or more give the place; the others follow the
/// nearest ones that did (in between, a straight line), or with none the
/// exact scaling and the lead.
Float64List stretchPath(
  Float32List a,
  int sr,
  Float32List raw,
  int srB,
  double ratio,
) {
  const rate = _pathRate;
  assert(sr % rate == 0 && srB % rate == 0);
  final xa = _bandMono(a, sr, sr ~/ rate, lo: 100, hi: 1000);
  final xr = _bandMono(raw, srB, srB ~/ rate, lo: 100, hi: 1000);
  final hop = lowStretchHop(srB);
  final per = srB / rate; // input samples per band sample
  final frames = (a.length ~/ 2 * srB / sr / hop).ceil() + 1;
  const w = rate * 8 ~/ 100, reach = rate * 6 ~/ 100;
  final lead = kAtempoLead * rate;
  // Per frame: input centre (band samples) minus the exact scaling's.
  final off = List<double?>.filled(frames, null);
  for (var k = 0; k < frames; k++) {
    final ca = (k * hop / per).round();
    final e = (k * hop * ratio / per + lead).round();
    if (ca - w ~/ 2 < 0 || ca + w ~/ 2 >= xa.length) continue;
    var ea = 0.0;
    for (var i = ca - w ~/ 2; i < ca + w ~/ 2; i++) {
      ea += xa[i] * xa[i];
    }
    if (ea <= 1e-9) continue;
    var best = 0.0;
    int? arg;
    for (var p = e - reach; p <= e + reach; p++) {
      if (p - w ~/ 2 < 0 || p + w ~/ 2 >= xr.length) continue;
      var c = 0.0, er = 0.0;
      for (var i = -w ~/ 2; i < w ~/ 2; i++) {
        final y = xr[p + i];
        c += xa[ca + i] * y;
        er += y * y;
      }
      if (er <= 0) continue;
      final r = c / math.sqrt(ea * er);
      if (r > best) {
        best = r;
        arg = p;
      }
    }
    if (arg != null && best >= 0.7) off[k] = arg - k * hop * ratio / per;
  }
  // The frames without a match: between the nearest ones that matched.
  final known = [
    for (var k = 0; k < frames; k++)
      if (off[k] != null) k,
  ];
  final out = Float64List(frames);
  for (var k = 0; k < frames; k++) {
    double o;
    if (known.isEmpty) {
      o = lead;
    } else if (off[k] != null) {
      o = off[k]!;
    } else {
      var j = 0;
      while (j < known.length && known[j] < k) {
        j++;
      }
      if (j == 0) {
        o = off[known.first]!;
      } else if (j == known.length) {
        o = off[known.last]!;
      } else {
        final k0 = known[j - 1], k1 = known[j];
        final u = (k - k0) / (k1 - k0);
        o = off[k0]! + (off[k1]! - off[k0]!) * u;
      }
    }
    out[k] = k * hop * ratio + o * per;
  }
  return out;
}

/// How far (s) a frame may move from its place on the stretched timeline
/// to line up with the one before it: half a cycle of 30 Hz is enough for
/// any note from there up to splice in phase (so it keeps its pitch), and
/// it bounds how far any moment of the low end strays from where the
/// stretch puts it (plain atempo's own window is 46 ms; ffmpeg's long one
/// let the low end of a hit wander by up to about 90 ms).
const kLowStretchSlack = 0.018;

/// [stereo] (interleaved, at [sr], only low notes: see [lowStretchFilter])
/// played [ratio] times faster at the same pitch: a WSOLA stretch. Hann
/// frames of [kLowStretchFrame] at half overlap; frame k, centred at output
/// sample k * [lowStretchHop], is read from the input around [path]'s k-th
/// sample (see [stretchPath]; without one, k * hop * ratio: an exact
/// time-scaling), moved by up to [kLowStretchSlack] to where it best
/// continues the frame before (the mono sum's normalised correlation,
/// found on every 5th sample, then to the sample; nearer its place wins a
/// near tie).
///
/// With [tone] (one value per output sample), it gets how much each
/// sample is a note's (1) rather than noise's (0): frames that repeat
/// within a period of 28-80 Hz by [_toneMin] (a sub note, a kick's body),
/// overlapped as the frames are. [joinStretch] plays A's own low end where
/// there is none (noise has no note to keep, and B's splices differ from
/// A's, which near the split would add up off phase).
Float32List lowStretch(
  Float32List stereo,
  int sr,
  double ratio, {
  Float64List? path,
  Float32List? tone,
}) {
  final n = stereo.length ~/ 2;
  final m = (n / ratio).round();
  final out = Float32List(2 * m);
  if (n == 0 || m == 0) return out;
  final hop = lowStretchHop(sr);
  final len = 2 * hop;
  final slack = (kLowStretchSlack * sr).round();
  const dec = 5;
  final mono = Float64List(n);
  for (var i = 0; i < n; i++) {
    mono[i] = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
  }
  double at(int i) => i >= 0 && i < n ? mono[i] : 0.0;
  // Similarity of the input frames at [p] and [q] (sample step [step]).
  double sim(int p, int q, int step) {
    var c = 0.0, ep = 0.0, eq = 0.0;
    for (var i = 0; i < len; i += step) {
      final x = at(p + i), y = at(q + i);
      c += x * y;
      ep += x * x;
      eq += y * y;
    }
    return ep > 0 && eq > 0 ? c / math.sqrt(ep * eq) : 0;
  }

  final win = Float64List(len);
  for (var i = 0; i < len; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / len);
  }
  // A hit (the low end's energy in the frame's middle half 4 times what
  // came before): the frame is read where it belongs, not moved to
  // continue the frame before (which would pull the hit early or late).
  double energy(int from, int to) {
    var e = 0.0;
    for (var i = from; i < to; i += dec) {
      final v = at(i);
      e += v * v;
    }
    return e;
  }

  bool onset(int start) =>
      energy(start + hop ~/ 2, start + 3 * hop ~/ 2) >
      4 * energy(start - hop ~/ 2, start + hop ~/ 2) + 1e-12;
  // A note: the frame repeats a period on (12.5-36 ms) by _toneMin, a
  // peak there (noise's likeness only falls from lag 0).
  final minL = (0.0125 * sr).round(), maxL = 2 * slack;
  bool tonal(int start) {
    var best = -1.0, at = minL;
    for (var l = minL; l <= maxL; l += 2) {
      final r = sim(start + l, start, dec);
      if (r > best) {
        best = r;
        at = l;
      }
    }
    return best >= _toneMin && at > minL;
  }

  int? prev; // the last frame's input start
  for (var k = 0; k * hop - hop < m; k++) {
    final o0 = k * hop - hop; // output start (frame centred at k * hop - 0)
    final ideal =
        (path != null && k < path.length
                ? path[k]
                : path != null && path.isNotEmpty
                ? path.last + (k - path.length + 1) * hop * ratio
                : k * hop * ratio)
            .round() -
        hop;
    var start = ideal;
    if (prev != null && !onset(ideal)) {
      // Where the last frame would go on: the frame that continues it.
      final cont = prev + hop;
      double score(int d, int step) =>
          sim(ideal + d, cont, step) - 0.02 * d.abs() / slack;
      var best = 0;
      var bestScore = double.negativeInfinity;
      for (var d = -slack; d <= slack; d += dec) {
        final s = score(d, dec);
        if (s > bestScore) {
          bestScore = s;
          best = d;
        }
      }
      final lo = math.max(-slack, best - dec), hi = math.min(slack, best + dec);
      bestScore = double.negativeInfinity;
      var fine = best;
      for (var d = lo; d <= hi; d++) {
        final s = score(d, 1);
        if (s > bestScore) {
          bestScore = s;
          fine = d;
        }
      }
      start = ideal + fine;
    }
    prev = start;
    final g = tone != null && tonal(start) ? 1.0 : 0.0;
    for (var i = 0; i < len; i++) {
      final o = o0 + i, p = start + i;
      if (o < 0 || o >= m) continue;
      if (tone != null && o < tone.length) tone[o] += win[i] * g;
      if (p < 0 || p >= n) continue;
      out[2 * o] += win[i] * stereo[2 * p];
      out[2 * o + 1] += win[i] * stereo[2 * p + 1];
    }
  }
  return out;
}

/// How alike a [lowStretch] frame must be to itself a period on to hold a
/// note (normalised correlation).
const _toneMin = 0.8;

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

/// Mono of interleaved stereo [s] (at [sr]), band-passed to 100-250 Hz
/// (the band both stretches carry, and on its notes in both: under about
/// 65 Hz plain atempo moves the notes, and a held sub bass there would
/// decorrelate A from B) and taken down by [d].
Float64List _bandMono(
  Float32List s,
  int sr,
  int d, {
  double lo = 100,
  double hi = 250,
}) {
  final fs = [
    _Section.second(false, lo, 0.7071, sr),
    _Section.second(false, lo, 0.7071, sr),
    _Section.second(true, hi, 0.7071, sr),
    _Section.second(true, hi, 0.7071, sr),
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

/// The rate [stretchPath] reads its band at, Hz (A's and B's rates are
/// whole multiples of it).
const _pathRate = 3675;

/// How [b] (at [srB]) lines up with [a] (at [sr]): the lag in seconds with
/// a(t) ~ b(t - lag), from their 100-250 Hz bands. The two stretches keep
/// no one offset (their splices move each by a few ms), so the song is
/// read in 1 s blocks: each block's best lag within +-80 ms and its
/// correlation; the lag is the median over the blocks that correlate by
/// 0.5 or more ([share]: their share of the blocks with sound). 0 when
/// fewer than 4 blocks do (no shared band to go by).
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

/// How far ahead of an exact time-scaling (s, of the song) ffmpeg's atempo
/// plays at 44.1 kHz: its output at t holds the song's t * ratio + this.
/// On a click track at ratios 0.7-1.4 every one read 19.5-19.9 ms (with a
/// low end under the clicks it moves from hit to hit: [stretchPath]).
const kAtempoLead = 0.0196;

/// The song stretched, its sub bass in tune: [a] (the plain stretch, see
/// the top of this file, interleaved stereo at [sr]) above
/// [kStretchSplitHz], [b] (the low stretch, interleaved stereo at [srB],
/// lined up with A by [lag], else by [stretchAlign]; where [tone] (B's,
/// see [lowStretch]) holds no note, A's own low end) below it. The split's
/// all-pass is then undone by running it backwards over the sum (forward
/// and back, its phase cancels): the bass keeps its timing (no crossover
/// delay; it still sits on its beats) and the top is as it was. Written
/// into [a], which is returned.
Float32List joinStretch(
  Float32List a,
  int sr,
  Float32List b,
  int srB, {
  double? lag,
  Float32List? tone,
}) {
  final n = a.length ~/ 2, nb = b.length ~/ 2;
  lag ??= stretchAlign(a, sr, b, srB).lag;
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
      if (tone != null) {
        final w = k < 0
            ? 0.0
            : k + 1 < tone.length
            ? tone[k] + (tone[k + 1] - tone[k]) * f
            : 0.0;
        vb = w * vb + (1 - w) * va;
      }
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
