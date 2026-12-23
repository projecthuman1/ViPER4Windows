// The tekk kick: one beat of hardtekk in one sound. The first half of the
// beat is the kick, a loud gritty knock on fixed pitches over a low tone
// that falls slowly onto the note. On the half beat the bass comes in: a
// short tick, a quick drop onto the same note and then a nearly square wave
// at full level, up to the next kick. There is no air between the two and
// none after them.
//
// Rules it keeps: only the low tone falls, nothing in the middle or the top
// slides; the low end is mono; all of it goes through one clip, so the low
// wave chops the knock. Nothing is read from a file, and the same note in
// gives the same samples out.
//
// The numbers of the tones were found by a search against levels per band
// and moment (and the shape of the low wave), not set one by one: what a
// single one of them does is written at [TekkTone].

import 'dart:math' as math;
import 'dart:typed_data';

/// The styles that play the tekk kick.
const kTekkStyle = 'Hardtekk', kTekkBounceStyle = 'Tekk bounce';
bool isTekkStyle(String style) =>
    style == kTekkStyle || style == kTekkBounceStyle;

/// The longest a tekk kick rings when nothing cuts it, in kick beats. One
/// beat is its kick and its bass; over a missing beat the bass goes on.
const kTekkMostBeats = 2.0;

/// How long a tekk kick rings before a silence (a stop, a cut), in kick
/// beats: its kick and its bass, both whole.
const kTekkBeats = 1.0;

/// Where the bass comes in on a kick that stands on a half beat, in kick
/// beats after it: early, so that there is a bass before the next beat too.
/// Only one with more than [kTekkEarlyFrom] beats up to the next kick has
/// the room for it.
const kTekkEarly = 0.2, kTekkEarlyFrom = 0.3;

/// The octave of [hz] the tekk kick plays: from C#1 up to C2, where a bass
/// this square is felt and still has a pitch.
double tekkLowHz(double hz) {
  if (!hz.isFinite || hz <= 0) return hz;
  while (hz >= 68) {
    hz /= 2;
  }
  while (hz < 34) {
    hz *= 2;
  }
  return hz;
}

/// The banks of [style]'s kick (main, second, third): Hardtekk leads with
/// the typical one, Tekk bounce with the round one.
TekkTone tekkTone(String style, int bank) => (style == kTekkBounceStyle
    ? const [kTekkRound, kTekkMain, kTekkHard]
    : const [kTekkMain, kTekkRound, kTekkHard])[bank % 3];

/// The character of a tekk kick and its bass.
///
/// The lists are levels in front of the shared clip, dB, one per point in
/// time: [kickMs] counts from the hit, [bassMs] and [_tickMs] from where the
/// bass comes in. Every resonance has a fixed place: nothing above the low
/// tone slides.
class TekkTone {
  /// The knock: where it stands, how narrow its noise is, how much of it is
  /// a steady tone (0 to 1), and how far the phase of that tone wanders,
  /// radians (its grit).
  final double knockHz, knockQ, knockTone, knockWander;

  /// Where in each half of the low wave the knock is let through (0 to 1),
  /// how wide that is, what is left of it elsewhere, and from which
  /// millisecond on it is chopped like this at all.
  final double gateAt, gateWide, gateFloor, gateFromMs;

  /// The ring that leads into each edge of the bass: its pitch, how long
  /// before the edge it is loudest and how wide it is, its phase in turns,
  /// and how much closer to the edge it moves as it closes.
  final double ringHz, ringAtMs, ringWideMs, ringTurn, ringMoveMs;

  /// The start of the bass: its phase in turns, how far over the note it
  /// starts and how fast it gets there.
  final double bassTurn, bassUpHz, bassFallMs;

  /// The first push of the hit (its level, dB, and its length), and the
  /// phase of the low tone there, in turns.
  final double thump, thumpMs, lowTurn;

  /// The knee of the clip: 2 is soft, 8 nearly a wall.
  final double clipHard;

  /// Where the grit starts to fall off, and the middle of the little there
  /// is between the low tone and the knock.
  final double gritTopHz, bodyHz;

  /// How many Hz the kick's low tone is over the note, one per [fallMs].
  final List<double> fall;

  /// The low tone of the kick: its level and how square it is.
  final List<double> low, lowEdge;

  /// The knock, the smaller formants over it, the grit on top, and the
  /// little there is under it.
  final List<double> knock, upper, grit, body;

  /// The bass: its level and how square it is, the ring of its edges, the
  /// scratches on them, its noise, and the tick it starts with.
  final List<double> bass, bassEdge, ring, scratch, hiss, tick;

  const TekkTone({
    required this.knockHz,
    required this.knockQ,
    required this.knockTone,
    required this.knockWander,
    required this.gateAt,
    required this.gateWide,
    required this.gateFloor,
    required this.gateFromMs,
    required this.ringHz,
    required this.ringAtMs,
    required this.ringWideMs,
    required this.ringTurn,
    required this.bassTurn,
    required this.bassUpHz,
    required this.bassFallMs,
    required this.thump,
    required this.thumpMs,
    required this.lowTurn,
    required this.clipHard,
    required this.gritTopHz,
    required this.ringMoveMs,
    required this.bodyHz,
    required this.fall,
    required this.low,
    required this.lowEdge,
    required this.knock,
    required this.upper,
    required this.grit,
    required this.body,
    required this.bass,
    required this.bassEdge,
    required this.ring,
    required this.scratch,
    required this.hiss,
    required this.tick,
  });
}

/// The points in time of the kick's levels, the bass's levels, the bass's
/// tick, and the fall of the kick's low tone, in ms.
const kickMs = <double>[3, 14, 34, 57, 90, 145, 188];
const bassMs = <double>[3, 16, 38, 80, 145];
const _tickMs = <double>[1, 9, 24];
const fallMs = <double>[0, 8, 18, 30, 40, 52, 65, 79, 96, 116, 137, 165];

/// The typical one.
const kTekkMain = TekkTone(
  knockHz: 1167,
  knockQ: 2.084,
  knockTone: 0.996,
  knockWander: 1.28,
  gateAt: 0.598,
  gateWide: 0.415,
  gateFloor: 0.043,
  gateFromMs: 44,
  ringHz: 454.3,
  ringAtMs: 2.262,
  ringWideMs: 3.972,
  ringTurn: 0.567,
  bassTurn: -0.422,
  bassUpHz: 56.8,
  bassFallMs: 9.5,
  thump: -3,
  thumpMs: 15.7,
  lowTurn: -0.072,
  clipHard: 5.8,
  gritTopHz: 10332,
  ringMoveMs: 0.242,
  bodyHz: 254,
  fall: [348.2, 182.7, 132.5, 76.6, 63.3, 42.7, 27.3, 17.6, 7.6, 3.3, 0.3, 0],
  low: [-17.8, -17.2, -11.9, -3.7, -0.2, 0.6, 3],
  lowEdge: [-8.4, -5.4, -0.7, 3.2, 1.4, 2.5, 0.7],
  knock: [-3.9, -2.2, -2.5, 0.8, -1.5, -4.7, -4.8],
  upper: [-5.8, -10.2, -9.5, -8.2, -5.7, -5.8, -8.4],
  grit: [-6.7, -8.6, -9.4, -9, -10.3, -13.3, -20.3],
  body: [-27.3, -22.9, -18, -19.1, -26.3, -31.7, -31],
  bass: [-3.7, -4.2, 1.1, 1.4, 4.4],
  bassEdge: [1.3, 0.1, 4.7, 6.5, 3.7],
  ring: [-14.1, -5.4, -2.5, -6, -16.8],
  scratch: [-19.2, -11.5, -9.8, -12.5, -20.9],
  hiss: [-23.7, -25.7, -29.2, -31, -28.2],
  tick: [-7.4, -4.7, -27.1],
);

/// The round one: a lower, softer knock with less grit around it.
const kTekkRound = TekkTone(
  knockHz: 957,
  knockQ: 2.084,
  knockTone: 0.996,
  knockWander: 0.896,
  gateAt: 0.598,
  gateWide: 0.415,
  gateFloor: 0.043,
  gateFromMs: 44,
  ringHz: 395,
  ringAtMs: 2.262,
  ringWideMs: 3.972,
  ringTurn: 0.567,
  bassTurn: -0.422,
  bassUpHz: 56.8,
  bassFallMs: 9.5,
  thump: -3,
  thumpMs: 15.7,
  lowTurn: -0.072,
  clipHard: 5.8,
  gritTopHz: 10332,
  ringMoveMs: 0.242,
  bodyHz: 254,
  fall: [348.2, 182.7, 132.5, 76.6, 63.3, 42.7, 27.3, 17.6, 7.6, 3.3, 0.3, 0],
  low: [-17.8, -17.2, -11.9, -3.7, -0.2, 0.6, 3],
  lowEdge: [-8.4, -5.4, -0.7, 3.2, 1.4, 2.5, 0.7],
  knock: [-6.4, -4.7, -5, -1.7, -4, -7.2, -7.3],
  upper: [-10.8, -15.2, -14.5, -13.2, -10.7, -10.8, -13.4],
  grit: [-11.7, -13.6, -14.4, -14, -15.3, -18.3, -25.3],
  body: [-27.3, -22.9, -18, -19.1, -26.3, -31.7, -31],
  bass: [-3.7, -4.2, 1.1, 1.4, 4.4],
  bassEdge: [1.3, 0.1, 4.7, 6.5, 3.7],
  ring: [-17.1, -8.4, -5.5, -9, -19.8],
  scratch: [-23.2, -15.5, -13.8, -16.5, -24.9],
  hiss: [-23.7, -25.7, -29.2, -31, -28.2],
  tick: [-10.4, -7.7, -30.1],
);

/// The hard one: a higher, dirtier knock.
const kTekkHard = TekkTone(
  knockHz: 1318,
  knockQ: 2.084,
  knockTone: 0.876,
  knockWander: 1.764,
  gateAt: 0.598,
  gateWide: 0.415,
  gateFloor: 0.043,
  gateFromMs: 44,
  ringHz: 509,
  ringAtMs: 2.262,
  ringWideMs: 3.972,
  ringTurn: 0.567,
  bassTurn: -0.422,
  bassUpHz: 56.8,
  bassFallMs: 9.5,
  thump: -3,
  thumpMs: 15.7,
  lowTurn: -0.072,
  clipHard: 6.8,
  gritTopHz: 10332,
  ringMoveMs: 0.242,
  bodyHz: 254,
  fall: [348.2, 182.7, 132.5, 76.6, 63.3, 42.7, 27.3, 17.6, 7.6, 3.3, 0.3, 0],
  low: [-17.3, -16.7, -11.4, -3.2, 0.3, 1.1, 3.5],
  lowEdge: [-8.4, -5.4, -0.7, 3.2, 1.4, 2.5, 0.7],
  knock: [-2.4, -0.7, -1, 2.3, 0, -3.2, -3.3],
  upper: [-2.8, -7.2, -6.5, -5.2, -2.7, -2.8, -5.4],
  grit: [-3.7, -5.6, -6.4, -6, -7.3, -10.3, -17.3],
  body: [-27.3, -22.9, -18, -19.1, -26.3, -31.7, -31],
  bass: [-3.7, -4.2, 1.1, 1.4, 4.4],
  bassEdge: [1.3, 0.1, 4.7, 6.5, 3.7],
  ring: [-12.6, -3.9, -1, -4.5, -15.3],
  scratch: [-16.2, -8.5, -6.8, -9.5, -17.9],
  hiss: [-23.7, -25.7, -29.2, -31, -28.2],
  tick: [-5.4, -2.7, -25.1],
);

/// Small, fast, repeatable noise.
class _Noise {
  _Noise(int seed) : _s = (seed * 0x9E3779B1 + 0x7F4A7C15) & 0xFFFFFFFF {
    if (_s == 0) _s = 1;
    for (var i = 0; i < 8; i++) {
      next();
    }
  }
  int _s;

  double next() {
    _s ^= (_s << 13) & 0xFFFFFFFF;
    _s ^= _s >> 17;
    _s ^= (_s << 5) & 0xFFFFFFFF;
    return _s / 0x7FFFFFFF - 1.0;
  }
}

/// A second order filter.
class _Biquad {
  _Biquad.band(double hz, double q, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q);
    _set(al, 0, -al, 1 + al, -2 * math.cos(w), 1 - al);
  }
  _Biquad.high(double hz, double q, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q);
    final c = math.cos(w);
    _set((1 + c) / 2, -1 - c, (1 + c) / 2, 1 + al, -2 * c, 1 - al);
  }
  _Biquad.low(double hz, double q, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q);
    final c = math.cos(w);
    _set((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al);
  }
  late double _b0, _b1, _b2, _a1, _a2;
  double _z1 = 0, _z2 = 0;

  void _set(double b0, double b1, double b2, double a0, double a1, double a2) {
    _b0 = b0 / a0;
    _b1 = b1 / a0;
    _b2 = b2 / a0;
    _a1 = a1 / a0;
    _a2 = a2 / a0;
  }

  double run(double x) {
    final y = _b0 * x + _z1;
    _z1 = _b1 * x - _a1 * y + _z2;
    _z2 = _b2 * x - _a2 * y;
    return y;
  }
}

double _lin(double db) => math.exp(db * 0.11512925464970229);

/// The value at [t] of the line through the points, flat outside of them.
double _along(List<double> at, List<double> v, double t) {
  if (t <= at[0]) return v[0];
  for (var i = 1; i < at.length; i++) {
    if (t < at[i]) {
      return v[i - 1] +
          (v[i] - v[i - 1]) * (t - at[i - 1]) / (at[i] - at[i - 1]);
    }
  }
  return v[at.length - 1];
}

/// How far into its fall the low tone is at the hit of a kick with an early
/// bass, and how far into its levels that bass is, in ms.
const _earlyLowMs = 60.0, _earlyBassMs = 45.0;

/// Levels change slowly, so they are worked out once per this many samples.
const _step = 16;

/// The level line of [v] (dB) as a factor per step, from [skipMs] into it.
Float64List _levels(
  List<double> at,
  List<double> v,
  int n,
  double msPerSample, {
  double add = 0,
  double after = 0,
  double skipMs = 0,
}) {
  final o = Float64List(n ~/ _step + 2);
  final end = at[at.length - 1];
  for (var i = 0; i < o.length; i++) {
    final t = skipMs + i * _step * msPerSample;
    // Past the last point a level goes on by "after" dB per second.
    final more = t > end ? (t - end) * 0.001 * after : 0.0;
    o[i] = _lin(_along(at, v, t) + more + add);
  }
  return o;
}

double _at(Float64List e, int i) {
  final k = i ~/ _step, f = (i % _step) / _step;
  return e[k] + (e[k + 1] - e[k]) * f;
}

/// A window of one half wave: 1 at [at], 0 from [wide] away on.
double _window(double u, double at, double wide) {
  var d = (u - at).abs();
  if (d > 0.5) d = 1 - d;
  if (d >= wide) return 0;
  final c = math.cos(d / wide * math.pi / 2);
  return c * c;
}

/// Low wave between a sine ([edge] small) and a square (large).
double _tanh(double x) {
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

/// Half band style filter for the clip at four times the rate.
final Float64List _fir = () {
  const n = 64;
  final h = Float64List(n);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final x = i - (n - 1) / 2;
    final s = math.sin(math.pi * x * 0.23) / (math.pi * x);
    final w =
        0.42 -
        0.5 * math.cos(2 * math.pi * (i + 0.5) / n) +
        0.08 * math.cos(4 * math.pi * (i + 0.5) / n);
    h[i] = s * w;
    sum += h[i];
  }
  for (var i = 0; i < n; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// Everything goes through this one clip together, at four times the rate so
/// that its overtones do not fold back.
void _clip(Float64List x, double hard) {
  final n = x.length, h = _fir;
  final up = Float64List((n + 32) * 4);
  for (var i = 0; i < n + 32; i++) {
    for (var p = 0; p < 4; p++) {
      var s = 0.0;
      for (var k = 0; k < 16; k++) {
        final j = i - k;
        if (j < 0) break;
        if (j < n) s += x[j] * h[k * 4 + p];
      }
      s *= 4;
      final a = s.abs();
      up[i * 4 + p] = a < 1e-4 ? s : s / _root(1 + _power(a, hard), hard);
    }
  }
  // Both filters together are 63 fine samples late: taken back here.
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    final c = i * 4 + 63;
    for (var k = 0; k < 64; k++) {
      final j = c - k;
      if (j >= 0) s += up[j] * h[k];
    }
    x[i] = s;
  }
}

double _power(double a, double p) => math.exp(p * math.log(a));
double _root(double a, double p) => math.exp(math.log(a) / p);

/// One tekk kick on [hz] (any octave: see [tekkLowHz]), [sec] seconds from
/// its hit, on a kick grid of [beat] seconds: stereo interleaved at [sr],
/// peak 0.89. The kick has the first half of the beat and the bass comes in
/// on the second, or [bassAt] seconds after the hit ([bass] off: the kick's
/// own tail goes on as the low note). [take]: hits that are not quite alike
/// (their grit, never their note). [stepUp] (1, 2): a harder one. [held]:
/// the same hit, then the bass held steady for as long as [sec] says, with a
/// slow, small growl.
Float32List strikeTekkBeat({
  required double hz,
  required double beat,
  required double sec,
  int sr = 44100,
  int take = 0,
  int stepUp = 0,
  TekkTone tone = kTekkMain,
  bool bass = true,
  bool held = false,
  double? bassAt,
}) {
  if (!hz.isFinite ||
      hz <= 0 ||
      !beat.isFinite ||
      beat <= 0 ||
      !sec.isFinite ||
      bassAt != null && !(bassAt > 0) ||
      sr < 22050) {
    throw ArgumentError('Invalid kick settings');
  }
  final n = math.max(64, (sec * sr).round());
  final note = tekkLowHz(hz);
  final ms = 1000 / sr;
  final half = beat / 2;
  // On fast beats the kick is over sooner, so that the bass finds it done.
  final squeeze = half < 0.17 ? math.max(0.3, half / 0.17) : 1.0;
  final kms = ms / squeeze;
  final from = bass ? math.min(n, ((bassAt ?? half) * sr).round()) : n;
  final up = stepUp.clamp(0, 2).toDouble();

  // Each layer has its own noise, so that one can change without the others.
  final seed = 1 + take * 16;
  final vary = _Noise(seed + 9);
  double some(double d) => take == 0 ? 0.0 : vary.next() * d;

  final kn = math.min(n, from + (0.002 * sr).round());
  // A kick with an early bass has no time for a low end that opens up and
  // for a bass that starts anew: its low tone is well into its fall at the
  // hit, and its bass is the one that was playing, going on.
  final early = bassAt != null && bassAt < half;
  final lowMs = early ? _earlyLowMs : 0.0;
  final eLow = _levels(kickMs, tone.low, kn, kms, skipMs: lowMs);
  final eEdge = _levels(kickMs, tone.lowEdge, kn, kms, add: up, skipMs: lowMs);
  final eKnock = _levels(
    kickMs,
    tone.knock,
    kn,
    kms,
    add: 1.5 * up + some(0.7),
    after: -140,
  );
  final eUpper = _levels(
    kickMs,
    tone.upper,
    kn,
    kms,
    add: 2 * up + some(1.2),
    after: -140,
  );
  final eGrit = _levels(
    kickMs,
    tone.grit,
    kn,
    kms,
    add: 2 * up + some(1),
    after: -100,
  );
  final eBody = _levels(kickMs, tone.body, kn, kms, add: up, after: -100);

  final x = Float64List(n);
  // White noise is spread over the whole range up to sr / 2: the factor keeps
  // the level per Hz the same at every rate.
  final white = math.sqrt(sr / 48000);
  final wander = _Noise(seed + 1), nKnock = _Noise(seed + 2);
  final nUpper = _Noise(seed + 3), nGrit = _Noise(seed + 4);
  final nBody = _Noise(seed + 5);
  final knockBand = _Biquad.band(tone.knockHz, tone.knockQ, sr);
  final knockBand2 = _Biquad.band(tone.knockHz, tone.knockQ, sr);
  final up2 = _Biquad.band(tone.knockHz * 1.75, 7, sr);
  final up3 = _Biquad.band(tone.knockHz * 2.6, 9, sr);
  final up4 = _Biquad.band(tone.knockHz * 3.05, 9, sr);
  final gritHigh = _Biquad.high(2100, 0.7, sr);
  final gritLow = _Biquad.low(tone.gritTopHz, 0.6, sr);
  final bodyBand = _Biquad.band(tone.bodyHz, 0.7, sr);
  final wanderLow = _Biquad.low(170, 0.7, sr);
  final wanderGain = tone.knockWander * white * math.sqrt(48000 / 340) * 1.7;
  final noiseGain = white * math.sqrt(48000 * tone.knockQ / tone.knockHz) * 1.2;

  final fall = Float64List(kn ~/ _step + 2);
  for (var i = 0; i < fall.length; i++) {
    fall[i] = _along(fallMs, tone.fall, lowMs + i * _step * kms);
  }
  final thump = tone.thump <= -60 ? 0.0 : _lin(tone.thump);
  final thumpLen = tone.thumpMs * squeeze;
  final chop = tone.gateFromMs, floor = tone.gateFloor;
  final out = 1 / (0.002 * sr);
  final fadeIn = 0.0012 * sr;

  var turn = tone.lowTurn;
  var tone1 = 0.0;
  for (var i = 0; i < kn; i++) {
    final t = i * kms;
    turn += (note + _at(fall, i)) / sr;
    turn -= turn.floorToDouble();
    final edge = _at(eEdge, i);
    var low = _tanh(edge * math.sin(2 * math.pi * turn)) / _tanh(edge);
    low *= _at(eLow, i);
    if (t < thumpLen && thump > 0) {
      final s = math.cos(math.pi / 2 * t / thumpLen);
      low -= thump * s * s;
    }

    // The knock sits on the same part of every half wave. In the first
    // moments, while the low tone is still quick, it is not chopped yet.
    final u = turn * 2 - (turn * 2).floorToDouble();
    final open = ((chop + 20 - t) / 20).clamp(0.0, 1.0);
    final g = _window(u, tone.gateAt, tone.gateWide);
    final gate = open + (1 - open) * (floor + (1 - floor) * g);

    tone1 += tone.knockHz / sr;
    final w = wanderLow.run(wander.next()) * wanderGain;
    final steady = math.sin(2 * math.pi * tone1 + w);
    final loose = knockBand2.run(knockBand.run(nKnock.next())) * noiseGain;
    final knock = steady * tone.knockTone + loose * (1 - tone.knockTone);
    final e2 = nUpper.next() * white;
    final upper = up2.run(e2) * 6 + up3.run(e2) * 6 + up4.run(e2) * 6;
    final grit = gritLow.run(gritHigh.run(nGrit.next())) * white * 3;
    final body = bodyBand.run(nBody.next()) * white * 12;

    var v =
        low +
        gate * (knock * _at(eKnock, i) + upper * _at(eUpper, i)) +
        (0.4 + 0.6 * gate) * grit * _at(eGrit, i) +
        body * _at(eBody, i);
    if (i < fadeIn) v *= i / fadeIn;
    if (i >= from) v *= math.max(0, 1 - (i - from) * out);
    x[i] = v;
  }

  if (from < n) {
    _bass(x, from, note, sr, tone, seed, up, white, held, early, some(1));
  } else if (held && !bass) {
    _growl(x, note, sr, turn);
  }

  _clip(x, tone.clipHard);

  // No constant offset, whatever the clip made of the waves. The corner is
  // very low: a higher one would tilt the flat tops of the square bass.
  var offset = 0.0;
  final slow = 1 - math.exp(-2 * math.pi * 2 / sr);
  for (var i = 0; i < n; i++) {
    offset += slow * (x[i] - offset);
    x[i] -= offset;
  }
  return _stereo(x, sr);
}

/// Adds the bass note from sample [from] on.
void _bass(
  Float64List x,
  int from,
  double note,
  int sr,
  TekkTone tone,
  int seed,
  double up,
  double white,
  bool held,
  bool early,
  double some,
) {
  final n = x.length - from, ms = 1000 / sr;
  final into = early ? _earlyBassMs : 0.0;
  final eBass = _levels(bassMs, tone.bass, n, ms, skipMs: into);
  final eEdge = _levels(bassMs, tone.bassEdge, n, ms, add: up, skipMs: into);
  final eRing = _levels(
    bassMs,
    tone.ring,
    n,
    ms,
    add: 1.5 * up + some,
    skipMs: into,
  );
  final eScratch = _levels(
    bassMs,
    tone.scratch,
    n,
    ms,
    add: 2 * up + some,
    skipMs: into,
  );
  final eHiss = _levels(bassMs, tone.hiss, n, ms, add: 1.5 * up, skipMs: into);
  final eTick = _levels(
    _tickMs,
    tone.tick,
    n,
    ms,
    add: early ? -80 : up,
    after: -900,
  );
  final nScratch = _Noise(seed + 6), nHiss = _Noise(seed + 7);
  final nTick = _Noise(seed + 8);
  final scratchHigh = _Biquad.high(800, 0.7, sr);
  final scratchLow = _Biquad.low(2600, 0.6, sr);
  final hissHigh = _Biquad.high(2100, 0.7, sr);
  final hissLow = _Biquad.low(tone.gritTopHz, 0.6, sr);
  final tickBand = _Biquad.band(tone.knockHz * 1.3, 0.8, sr);
  final drop = math.exp(-ms / tone.bassFallMs);
  final move = math.exp(-ms / 60);
  final fadeIn = 0.0015 * sr;

  var over = early ? 0.0 : tone.bassUpHz, late = tone.ringMoveMs;
  var turn = tone.bassTurn;
  turn -= turn.floorToDouble();
  for (var i = 0; i < n; i++) {
    final f = note + over;
    over *= drop;
    late *= move;
    turn += f / sr;
    turn -= turn.floorToDouble();
    final edge = _at(eEdge, i);
    final low = _tanh(edge * math.sin(2 * math.pi * turn)) / _tanh(edge);

    // The ring leads into every edge: it is counted in ms back from the next
    // one, so that it has the same pitch whatever the note is.
    final u = turn * 2 - (turn * 2).floorToDouble();
    final side = turn < 0.5 ? 1.0 : -1.0;
    final wide = math.min(tone.ringWideMs, 250 / note);
    final left = (1 - u) * 500 / f, to = left - tone.ringAtMs - late;
    var ring = 0.0, near = 0.0;
    if (to.abs() < wide) {
      final c = math.cos(to / wide * math.pi / 2);
      // It has to be over when the edge comes, or it would jump there.
      near = c * c * math.min(1, left * 2.5);
      ring =
          -side *
          near *
          math.cos(2 * math.pi * (to * 0.001 * tone.ringHz + tone.ringTurn));
    }
    var growl = 1.0;
    if (held) {
      // A long note would stand still: its edges open a little and close
      // again, slowly, while the level of the note itself stays.
      final t = i / sr;
      final come = ((t - 0.15) / 0.35).clamp(0.0, 1.0);
      growl = 1 + come * (2.2 + 1.2 * math.sin(2 * math.pi * 1.3 * t));
    }

    final scratch =
        scratchLow.run(scratchHigh.run(nScratch.next())) * white * 5;
    final hiss = hissLow.run(hissHigh.run(nHiss.next())) * white * 3;
    final tick = tickBand.run(nTick.next()) * white * 6;
    var v =
        low * _at(eBass, i) +
        ring * _at(eRing, i) * growl +
        scratch * near * _at(eScratch, i) * growl +
        hiss * _at(eHiss, i) +
        tick * _at(eTick, i);
    if (i < fadeIn) v *= i / fadeIn;
    x[from + i] += v;
  }
}

/// A long kick without a bass: the slow small growl on its low tone.
void _growl(Float64List x, double note, int sr, double endTurn) {
  final n = x.length;
  // Counted back from the end, where the phase of the low tone is known.
  final first = (0.25 * sr).round();
  for (var i = first; i < n; i++) {
    final t = i / sr;
    var turn = endTurn - (n - 1 - i) * note / sr;
    turn -= turn.floorToDouble();
    final u = turn * 2 - (turn * 2).floorToDouble();
    final side = turn < 0.5 ? 1.0 : -1.0;
    final to = (1 - u) * 500 / note - 1.6;
    if (to.abs() >= 2) continue;
    final c = math.cos(to / 2 * math.pi / 2);
    final come = ((t - 0.25) / 0.35).clamp(0.0, 1.0);
    x[i] -=
        side *
        c *
        c *
        come *
        (0.16 + 0.07 * math.sin(2 * math.pi * 1.3 * t)) *
        math.cos(2 * math.pi * to * 0.47);
  }
}

/// Spreads the grit a little to the sides (nothing under 300 Hz), sets the
/// peak and closes the end.
Float32List _stereo(Float64List x, int sr) {
  final n = x.length;
  final high = _Biquad.high(420, 0.7, sr), high2 = _Biquad.high(420, 0.7, sr);
  final a = (0.0071 * sr).round(), b = (0.0113 * sr).round();
  final o = Float32List(n * 2);
  var mid = 1e-9;
  for (var i = 0; i < n; i++) {
    mid = math.max(mid, x[i].abs());
  }
  final top = Float64List(n);
  var peak = 1e-9;
  for (var i = 0; i < n; i++) {
    // Two late copies with opposite signs: in mono they are gone.
    top[i] = high2.run(high.run(x[i]));
    var s = (i >= a ? top[i - a] : 0.0) - (i >= b ? top[i - b] : 0.0);
    s *= 0.34;
    // Where the wave is already at the top the sides get no room, or the
    // peak would grow and everything would have to be quieter.
    final m = x[i], room = mid - m.abs();
    s = s.clamp(-room, room).toDouble();
    o[2 * i] = m + s;
    o[2 * i + 1] = m - s;
    peak = math.max(peak, math.max((m + s).abs(), (m - s).abs()));
  }
  final gain = 0.89 / peak;
  final close = math.min(n, (0.003 * sr).round());
  for (var i = 0; i < n; i++) {
    final left = n - 1 - i;
    final g = left < close ? gain * left / close : gain;
    o[2 * i] = o[2 * i] * g;
    o[2 * i + 1] = o[2 * i + 1] * g;
  }
  return o;
}
