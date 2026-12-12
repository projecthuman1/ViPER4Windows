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
//    [kLowStretchSlack] (18 ms, half a cycle of 30 Hz) to splice in phase
//    with the sub (lined up on the low end under 60 Hz, where A is off).
//    B keeps the note from 30 Hz up. Its frames follow A's own timeline
//    ([stretchPath]: atempo moves each hit by a few ms, differently from
//    hit to hit), and a frame where a hit comes in stays within
//    [kLowStretchHitSlack] (11 ms) of its place: close to its click, and
//    a sub held through the hit still mostly goes on in phase. (ffmpeg's
//    atempo with a long window, relabelled, kept the note too, but lined
//    up with A once for the whole song it let each hit's low end land up
//    to about 55 ms off its click: the song's own kick body flammed
//    against it.)
// [joinStretch] puts them together at [kStretchSplitHz]: A above, B below
// as far as B holds a note (a sub note, a moving bass line, a kick's body:
// read per frame as how alike it is to itself a period on, on the band B
// gives the join, mapped softly from noise to note), else A's own low end:
// noise has no note to keep, and a frame holding a hit's rise takes A's,
// which has the hit with its click.
//
// The two are separate stretches, and their splices fall in different
// places: near the split they hold no fixed phase (A itself is a few cents
// off there: about 9 cents at 78 Hz at 0.9375, so a steady tone there
// beats once every 2-3 s). The split is a steep power-complementary pair,
// flat on noise and on music, at 160 Hz where A is nearly in tune; B is
// moved onto A's phase there block by block ([_residualLag]: slowly where
// B holds a note, so a held sub stays in tune), and the handover from B to
// A before a hit keeps its level ([_handoverGain]). A lone steady tone
// near the split still beats a little between the two (a 120 Hz tone
// within about 3 dB; with a 5th-order split at 120 Hz it dipped by up to
// 34 dB). That's the price of a sub bass in tune.

import 'dart:math' as math;
import 'dart:typed_data';

/// Where the two stretches meet, Hz. Plain atempo is near the note from
/// about 65 Hz up, but still a few cents off under 100 Hz: B (in tune)
/// plays the bass up to here, and A's leak below falls 42 dB per octave.
/// (Lower, at 78 Hz, the kick bodies of the song's own drums came from B
/// and landed up to 60 ms off their clicks at 1.25; a steady tone at the
/// split beat down to -30 dB; at 150 Hz a 120 Hz tone, where A is still a
/// few cents off, swung by 4.4 dB.)
const kStretchSplitHz = 160.0;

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

/// How far (s) a frame where a hit comes in may move from its place to line
/// up with the frame before (other frames: [kLowStretchSlack]): half a cycle
/// of 45 Hz. A sub note held through the hit then mostly goes on in phase
/// (read right in place, it jumped by up to half a cycle at every hit, which
/// smeared it by 10-30 cents), and the hit's low end stays close to its
/// click (the join plays A's own low end at the hit itself, see
/// [lowStretch]'s tone).
const kLowStretchHitSlack = 0.011;

/// The band B gives the join (see [joinStretch]), Hz: the self-similarity
/// that says a frame holds a note is read here, so partials above the split
/// (which A plays) and rumble under the lowest note don't hide it.
const _toneLoHz = 28.0, _toneHiHz = 125.0;

/// The splices line up on the low end up to here, Hz: where plain atempo
/// plays the notes off (under about 60 Hz). Another partial in the band (a
/// fifth above the sub, a pad) would pull them away from the sub's phase
/// (at 90 Hz a moving bass line under a 70 Hz tone came out 8 cents off).
const _alignHiHz = 60.0;

/// The periods a note may have, s (128 Hz down to 22 Hz): everything B
/// gives the join, down to a sub note with a fifth over it (their common
/// period, 43 ms for 46 and 69 Hz).
const _toneMinPeriod = 1 / 128, _toneMaxPeriod = 1 / 22;

/// [stereo] (interleaved, at [sr], only low notes: see [lowStretchFilter])
/// played [ratio] times faster at the same pitch: a WSOLA stretch. Hann
/// frames of [kLowStretchFrame] at half overlap; frame k, centred at output
/// sample k * [lowStretchHop], is read from the input around [path]'s k-th
/// sample (see [stretchPath]; without one, k * hop * ratio: an exact
/// time-scaling), moved by up to [kLowStretchSlack] to where it best
/// continues the frame before (the normalised correlation of the mono sum's
/// low end, up to [_alignHiHz], found on every 5th sample, then to the
/// sample; nearer its place wins a near tie). A frame where a hit comes in
/// (the low end's energy in its middle half 4 times what came before) may
/// only move by [kLowStretchHitSlack].
///
/// With [tone] (one value per output sample), it gets how much each
/// sample is a note's (1) rather than noise's (0), overlapped as the frames
/// are: per frame, how alike it is to itself a period on (7.8-45 ms, a peak
/// there: noise's likeness only falls from lag 0) on the band B gives the
/// join ([_toneLoHz]-[_toneHiHz]), from [_toneNoise] (0) to [_toneNote] (1).
/// A busy bass (a moving line, a fifth over the sub, other partials up to
/// the split) still reads as a note there; pink noise stays near 0 (99 % of
/// its frames under 0.6). A frame that holds a hit's rise (it or the
/// next one comes in with a hit) gets 0: there [joinStretch] plays A's own
/// low end, which has the hit with its click. Elsewhere at 0 it plays A's
/// own low end too: noise has no note to keep, and B's splices differ from
/// A's, which near the split would add up off phase.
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
  final hitSlack = (kLowStretchHitSlack * sr).round();
  const dec = 5;
  final mono = Float64List(n);
  for (var i = 0; i < n; i++) {
    mono[i] = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
  }
  // The low end the splices line up on, and the band the tone is read on.
  final align = _band(mono, sr, _toneLoHz, _alignHiHz);
  final band = tone == null ? align : _band(mono, sr, _toneLoHz, _toneHiHz);
  double at(int i) => i >= 0 && i < n ? mono[i] : 0.0;
  // Similarity of the frames of [x] at [p] and [q] (sample step [step]).
  double sim(Float64List x, int p, int q, int step) {
    var c = 0.0, ep = 0.0, eq = 0.0;
    for (var i = 0; i < len; i += step) {
      final j = p + i, k = q + i;
      final a = j >= 0 && j < n ? x[j] : 0.0;
      final b = k >= 0 && k < n ? x[k] : 0.0;
      c += a * b;
      ep += a * a;
      eq += b * b;
    }
    return ep > 0 && eq > 0 ? c / math.sqrt(ep * eq) : 0;
  }

  final win = Float64List(len);
  for (var i = 0; i < len; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / len);
  }
  // A hit (the low end's energy in the frame's middle half 4 times what
  // came before): the frame stays near where it belongs, not moved to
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
  // How much the frame is a note's: its likeness a period on, on the band
  // (the band is limited to 125 Hz: every 4th sample is enough).
  final minL = (_toneMinPeriod * sr).round();
  final maxL = (_toneMaxPeriod * sr).round();
  double note(int start) {
    var best = -1.0, at = minL;
    for (var l = minL; l <= maxL; l += 2) {
      final r = sim(band, start + l, start, 4);
      if (r > best) {
        best = r;
        at = l;
      }
    }
    if (at <= minL) return 0;
    return ((best - _toneNoise) / (_toneNote - _toneNoise)).clamp(0.0, 1.0);
  }

  int ideal(int k) =>
      (path != null && k < path.length
              ? path[k]
              : path != null && path.isNotEmpty
              ? path.last + (k - path.length + 1) * hop * ratio
              : k * hop * ratio)
          .round() -
      hop;
  int? prev; // the last frame's input start
  var hitNext = onset(ideal(0));
  for (var k = 0; k * hop - hop < m; k++) {
    final o0 = k * hop - hop; // output start (frame centred at k * hop - 0)
    final place = ideal(k);
    final hit = hitNext;
    hitNext = onset(ideal(k + 1));
    var start = place;
    if (prev != null) {
      // Where the last frame would go on: the frame that continues it.
      final cont = prev + hop;
      final reach = hit ? hitSlack : slack;
      double score(int d, int step) =>
          sim(align, place + d, cont, step) - 0.02 * d.abs() / slack;
      var best = 0;
      var bestScore = double.negativeInfinity;
      for (var d = -reach; d <= reach; d += dec) {
        final s = score(d, dec);
        if (s > bestScore) {
          bestScore = s;
          best = d;
        }
      }
      final lo = math.max(-reach, best - dec);
      final hi = math.min(reach, best + dec);
      bestScore = double.negativeInfinity;
      var fine = best;
      for (var d = lo; d <= hi; d++) {
        final s = score(d, 1);
        if (s > bestScore) {
          bestScore = s;
          fine = d;
        }
      }
      start = place + fine;
    }
    prev = start;
    final g = tone == null || hit || hitNext ? 0.0 : note(start);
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

/// A [lowStretch] frame's likeness to itself a period on (normalised
/// correlation, on its band) that reads as noise (tone 0) and as a note
/// (tone 1), in between a part of each. Pink noise: 99 % of frames under
/// 0.6 (a soft gate there kept it within 0.1 dB of A's); a held note: over
/// 0.9; a busy moving bass: about 0.75 on the median. (A hard gate, or a
/// narrower one, let a hit under a held bass flam by up to 20 ms.)
const _toneNoise = 0.55, _toneNote = 0.8;

/// [x] (at [sr]) band-passed to [lo]-[hi] Hz (two 2-pole Butterworth
/// sections each way).
Float64List _band(Float64List x, int sr, double lo, double hi) {
  final fs = [
    _Section.second(false, lo, 0.7071, sr),
    _Section.second(false, lo, 0.7071, sr),
    _Section.second(true, hi, 0.7071, sr),
    _Section.second(true, hi, 0.7071, sr),
  ];
  final out = Float64List(x.length);
  for (var i = 0; i < x.length; i++) {
    var v = x[i];
    for (final f in fs) {
      v = f.run(v);
    }
    out[i] = v;
  }
  return out;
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

/// A 7th-order Butterworth low- or high-pass at [f] (42 dB per octave: A
/// and B are within 10 dB of each other only over 135-189 Hz at a 160 Hz
/// split). The two halves of an odd-order Butterworth pair add up in
/// power (|L|^2 + |H|^2 = 1), which keeps the sum flat where A and B hold
/// no fixed phase (an in-phase Linkwitz-Riley pair dips 3 dB there), and
/// in amplitude to an all-pass ([_butter7Undo]) where they do.
List<_Section> _butter7(bool low, double f, int sr) => [
  _Section.first(low, f, sr),
  for (final q in const [0.5549581321, 0.8019377358, 2.2469796037])
    _Section.second(low, f, q, sr),
];

/// The all-pass a [_butter7] pair adds up to, as [_Section.allPass] q's:
/// the factors of 1 + s^7 and of the Butterworth polynomial that don't
/// cancel ((s + 1) and s^2 + 1.247 s + 1 do).
const _butter7Undo = [0.5549581321, 2.2469796037];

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
/// lined up with A by [lag], else by [stretchAlign], and then block by
/// block by [_residualLag]; where [tone] (B's, see [lowStretch]) holds no
/// note, A's own low end, handed over at [_handoverGain]) below it. The
/// split's all-pass is then undone by running it backwards over the sum
/// (forward and back, its phase cancels): the bass keeps its timing (no
/// crossover delay; it still sits on its beats) and the top is as it was.
/// Written into [a], which is returned.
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
  final drift = _residualLag(a, sr, b, srB, lag, tone);
  final blk = _residualBlockSec * sr;
  List<_Section> lowPass() => _butter7(true, kStretchSplitHz, sr);
  final loA = [for (var c = 0; c < 2; c++) lowPass()];
  final loB = [for (var c = 0; c < 2; c++) lowPass()];
  final hi = [for (var c = 0; c < 2; c++) _butter7(false, kStretchSplitHz, sr)];
  // How alike the two low ends are (see [_handoverGain]): powers and
  // cross term, smoothed over [_handoverRhoSec].
  final k = 1 - math.exp(-1 / (_handoverRhoSec * sr));
  final pa = [0.0, 0.0], pb = [0.0, 0.0], pab = [0.0, 0.0];
  for (var i = 0; i < n; i++) {
    // B at i / sr - lag - its drift (Catmull-Rom; B holds nothing over
    // 250 Hz).
    var d = 0.0;
    if (drift.isNotEmpty) {
      final u = i / blk - 0.5;
      final k0 = u.floor().clamp(0, drift.length - 1);
      final k1 = math.min(k0 + 1, drift.length - 1);
      d = drift[k0] + (drift[k1] - drift[k0]) * (u - k0).clamp(0.0, 1.0);
    }
    final pos = (i / sr - lag - d) * srB;
    final j = pos.floor();
    final f = pos - j;
    final w = tone == null
        ? 1.0
        : j < 0
        ? 0.0
        : j + 1 < tone.length
        ? tone[j] + (tone[j + 1] - tone[j]) * f
        : 0.0;
    for (var c = 0; c < 2; c++) {
      double at(int m) => m < 0 || m >= nb ? 0.0 : b[2 * m + c];
      final y0 = at(j - 1), y1 = at(j), y2 = at(j + 1), y3 = at(j + 2);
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
      var la = va;
      for (final s in loB[c]) {
        vb = s.run(vb);
      }
      for (final s in loA[c]) {
        la = s.run(la);
      }
      for (final s in hi[c]) {
        va = s.run(va);
      }
      pa[c] += k * (la * la - pa[c]);
      pb[c] += k * (vb * vb - pb[c]);
      pab[c] += k * (la * vb - pab[c]);
      final low = w >= 1
          ? vb
          : w <= 0
          ? la
          : _handoverGain(w, pa[c], pb[c], pab[c]) * (w * vb + (1 - w) * la);
      a[2 * i + c] = va + low;
    }
  }
  for (var c = 0; c < 2; c++) {
    for (final q in _butter7Undo) {
      final ap = _Section.allPass(kStretchSplitHz, q, sr);
      for (var i = n - 1; i >= 0; i--) {
        a[2 * i + c] = ap.run(a[2 * i + c]);
      }
    }
  }
  return a;
}

/// The window (s) [joinStretch] reads how alike A's and B's low ends are
/// over, for [_handoverGain].
const _handoverRhoSec = 0.02;

/// The gain of a handover between B's low end and A's ([w]: B's share)
/// that keeps its level: two low ends that are not in phase add up in
/// power, not in amplitude, and a plain crossfade dipped 3 dB (more where
/// they were out of phase) at its middle, right before a hit. [pa], [pb]:
/// their powers, [pab]: their cross term (over [_handoverRhoSec]); the
/// gain takes the crossfade's power to w pB + (1 - w) pA, counting their
/// likeness (correlation) as -0.6 at the least (fully out of phase, no
/// gain makes up for it), and stays within 1-2.
double _handoverGain(double w, double pa, double pb, double pab) {
  final want = w * pb + (1 - w) * pa;
  final rho = pa > 0 && pb > 0
      ? (pab / math.sqrt(pa * pb)).clamp(-0.6, 1.0)
      : 0.0;
  final got =
      w * w * pb +
      (1 - w) * (1 - w) * pa +
      2 * w * (1 - w) * rho * math.sqrt(pa * pb);
  if (got <= 1e-20 || want <= 0) return 1;
  return math.sqrt(want / got).clamp(1.0, 2.0);
}

/// The hop (s) of the blocks [joinStretch] reads B's residual lag in (see
/// [_residualLag]); each block reads twice that around its centre.
const _residualBlockSec = 1.0;

/// How far B lags A (s; a(t) ~ b(t - lag - d)) beyond [lag], every
/// [_residualBlockSec] of A (block k centred at (k + 0.5) of them, read
/// over two), on their 60-160 Hz band: within +-6 ms. The two stretches
/// splice in different places, so near [kStretchSplitHz], where both
/// play, their phases drift apart and back over seconds, and a steady
/// note there beat down to silence; B moved onto A's phase there adds up
/// with it. Blocks that correlate by less than 0.6 (no shared note, or a
/// sub that A plays off) follow the nearest ones that did (in between, a
/// straight line), or with none: 0. Where B holds a note ([tone] half
/// and more over the block; everywhere without it) the lag follows its
/// peak from block to block, not the strongest one, and moves by at most
/// [_residualSlope]: B stays in tune when A plays the note a little off.
Float64List _residualLag(
  Float32List a,
  int sr,
  Float32List b,
  int srB,
  double lag, [
  Float32List? tone,
]) {
  if (sr % _alignRate != 0 || srB % _alignRate != 0) return Float64List(0);
  final xa = _bandMono(a, sr, sr ~/ _alignRate, lo: 60, hi: 160);
  final xb = _bandMono(b, srB, srB ~/ _alignRate, lo: 60, hi: 160);
  const blk = _alignRate * _residualBlockSec ~/ 1;
  const maxL = _alignRate * 6 ~/ 1000;
  final shift = lag * _alignRate;
  final blocks = (xa.length / blk).ceil();
  final got = List<double?>.filled(blocks, null);
  // Blocks where B holds a note (all, without [tone]).
  final held = List<bool>.filled(blocks, true);
  if (tone != null) {
    for (var k = 0; k < blocks; k++) {
      final t0 = k * _residualBlockSec - lag, t1 = t0 + _residualBlockSec;
      final j0 = math.max(0, (t0 * srB).round());
      final j1 = math.min(tone.length, (t1 * srB).round());
      var sum = 0.0;
      for (var j = j0; j < j1; j++) {
        sum += tone[j];
      }
      held[k] = j1 > j0 && sum / (j1 - j0) >= 0.5;
    }
  }
  double? prev;
  var missed = 0;
  for (var k = 0; k < blocks; k++) {
    final s = ((k + 0.5) * blk - blk).round();
    double corr(int l) {
      var c = 0.0, ea = 0.0, eb = 0.0;
      for (var i = math.max(0, s); i < math.min(xa.length, s + 2 * blk); i++) {
        // B at i - shift - l (to the sample: the residual is the fine part).
        final j = i - shift.round() - l;
        final vb = j >= 0 && j < xb.length ? xb[j] : 0.0;
        c += xa[i] * vb;
        ea += xa[i] * xa[i];
        eb += vb * vb;
      }
      return ea > 1e-9 && eb > 1e-9 ? c / math.sqrt(ea * eb) : 0;
    }

    final rs = [for (var l = -maxL - 1; l <= maxL + 1; l++) corr(l)];
    // The correlation peaks (0.6 and up), as lags.
    final peaks = <(double, double)>[];
    for (var i = 1; i < rs.length - 1; i++) {
      if (rs[i] < 0.6 || rs[i] < rs[i - 1] || rs[i] < rs[i + 1]) continue;
      final den = rs[i - 1] - 2 * rs[i] + rs[i + 1];
      final off = den < 0
          ? (0.5 * (rs[i - 1] - rs[i + 1]) / den).clamp(-0.5, 0.5)
          : 0.0;
      peaks.add((
        (i - maxL - 1 + off + shift.round() - shift) / _alignRate,
        rs[i],
      ));
    }
    if (peaks.isEmpty) continue;
    // The strongest at first; then the one nearest the last (a held note
    // A plays a little off moves its peak on smoothly: the strongest
    // jumps a cycle). One that is far from it 3 blocks in a row is taken.
    var pick = peaks.first;
    final strongest = prev == null || !held[k];
    for (final p in peaks) {
      if (strongest
          ? p.$2 > pick.$2
          : (p.$1 - prev).abs() < (pick.$1 - prev).abs()) {
        pick = p;
      }
    }
    if (!strongest && (pick.$1 - prev).abs() > _residualJump && ++missed < 3) {
      continue;
    }
    missed = 0;
    prev = pick.$1;
    got[k] = pick.$1;
  }
  final known = [
    for (var k = 0; k < blocks; k++)
      if (got[k] != null) k,
  ];
  final out = Float64List(known.isEmpty ? 0 : blocks);
  for (var k = 0; k < out.length; k++) {
    if (got[k] != null) {
      out[k] = got[k]!;
      continue;
    }
    var j = 0;
    while (j < known.length && known[j] < k) {
      j++;
    }
    if (j == 0) {
      out[k] = got[known.first]!;
    } else if (j == known.length) {
      out[k] = got[known.last]!;
    } else {
      final k0 = known[j - 1], k1 = known[j];
      out[k] = got[k0]! + (got[k1]! - got[k0]!) * (k - k0) / (k1 - k0);
    }
  }
  // Slowly: moving B by d s every second plays it d (a share) faster, and
  // a held sub must stay in tune.
  const step = _residualSlope * _residualBlockSec;
  for (var k = 1; k < out.length; k++) {
    if (!held[k] && !held[k - 1]) continue;
    out[k] = out[k].clamp(out[k - 1] - step, out[k - 1] + step);
  }
  return out;
}

/// The most B's residual lag changes per second (s/s) where B holds a note:
/// 1 ms a second plays B 0.1 % (1.7 cents) off. (Unlimited, a held sub
/// followed A's few cents off, and each time the peak moved on a cycle it
/// bent by 20 cents for a second.)
const _residualSlope = 1.0e-3;

/// A block's lag further than this (s) from the last one's is a different
/// peak (a cycle on), not the same one moving on.
const _residualJump = 0.002;
