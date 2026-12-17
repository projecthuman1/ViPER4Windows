// Makes the Long Zaag kicks in kicks/: long, held zaag kicks, synthesized
// from nothing but the settings below (no recording goes into them, so the
// files can ship with the app).
//
//   dart run tools/make_long_kicks.dart [out]
//
// A held zaag tail is a sine clipped a little off centre: a strong
// fundamental, odd harmonics in step with it, weaker even ones a quarter
// cycle off. The harmonics over those crack twice per cycle (each time the
// wave meets the ceiling), every pitch at the same moment, each
// cycle a little different, with noise in the cracks: the roughness. Over
// it all lie a curve (levels at fixed frequencies, so each
// pitch keeps the same body), four peaks that move a little and combs
// that stand still and fade between their halves (one that moves is a
// laser), all once a beat at 160 BPM (the growl), a wider top, a little noise, and at the
// start a fast fall of the pitch and the sub coming up. Most start
// with the growl alone, the sub climbing in under it; two hit straight
// away. Each voice is made
// on E, G# and B, so a song's notes are at most two semitones away.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Per voice: its settings (0..1 within [spec]), its attack ([aspec]), its
/// grain ([gspec]) and its voicing (dB, see [vf]).
const voices = <(List<double>, List<double>, List<double>, List<double>)>[
  (
    [
      0.652,
      0.489,
      0.498,
      0.893,
      0.294,
      0.617,
      0.520,
      0.431,
      0.374,
      0.364,
      0.172,
      0.110,
      0.435,
      0.574,
      0.402,
      0.608,
      0.657,
      0.996,
      0.578,
      0.529,
      0.560,
      0.763,
      0.460,
      0.409,
      0.444,
      0.760,
      0.803,
      0.666,
      0.635,
      0.430,
      0.195,
      0.411,
      0.619,
      0.533,
      0.433,
      0.534,
      0.484,
      0.543,
      0.343,
      0.575,
      0.176,
      0.353,
      0.528,
      0.852,
      0.443,
      0.076,
      0.638,
      0.330,
      0.742,
      0.316,
      0.331,
      0.480,
      0.955,
      0.409,
      0.401,
      0.459,
      0.449,
      0.742,
      0.416,
    ],
    [
      0.406,
      0.692,
      0.172,
      0.120,
      0.535,
      0.695,
      0.715,
      0.075,
      0.162,
      0.689,
      0.776,
      0.563,
      0.292,
    ],
    [
      0.035,
      0.430,
      0.801,
      0.928,
      0.669,
      0.072,
      0.954,
      0.133,
      0.000,
      0.285,
      0.032,
      0.375,
      1.000,
      1.000,
      0.500,
    ],
    [
      -1.300,
      0.500,
      0.900,
      -0.400,
      0.800,
      -4.700,
      -3.300,
      5.800,
      -3.400,
      4.400,
      2.900,
      4.600,
      -13.200,
      -20.500,
      -11.400,
      -15.600,
      -17.800,
      -18.100,
      -25.300,
      -25.300,
      -27.600,
      -21.800,
      -15.900,
      -18.700,
      -20.500,
      -32.100,
      -90.000,
      -46.300,
    ],
  ),
  (
    [
      0.526,
      0.389,
      0.433,
      0.915,
      0.606,
      0.339,
      0.811,
      0.394,
      0.326,
      0.637,
      0.474,
      0.297,
      0.524,
      0.260,
      0.648,
      0.445,
      0.126,
      0.035,
      0.027,
      0.355,
      0.529,
      0.358,
      0.446,
      0.181,
      0.427,
      0.549,
      0.491,
      0.678,
      0.262,
      0.011,
      0.017,
      0.818,
      0.378,
      0.473,
      0.553,
      0.471,
      0.621,
      0.264,
      0.284,
      0.551,
      0.119,
      0.759,
      0.559,
      0.911,
      0.534,
      0.114,
      0.600,
      0.468,
      0.362,
      0.276,
      0.346,
      0.497,
      0.854,
      0.515,
      0.357,
      0.525,
      0.479,
      0.520,
      0.895,
    ],
    [
      0.603,
      0.328,
      0.010,
      0.469,
      0.422,
      0.428,
      0.391,
      0.594,
      0.276,
      0.255,
      0.292,
      0.264,
      0.008,
    ],
    [
      0.034,
      0.314,
      0.269,
      0.962,
      0.554,
      0.028,
      0.920,
      0.816,
      0.291,
      0.255,
      0.017,
      0.375,
      0.806,
      0.863,
      1.000,
    ],
    [
      2.600,
      5.200,
      3.100,
      6.500,
      5.900,
      12.500,
      -2.000,
      0.900,
      -7.100,
      -0.500,
      2.600,
      -0.500,
      -19.000,
      -22.700,
      -9.400,
      -50.100,
      -11.800,
      -14.400,
      -24.500,
      -25.100,
      -28.300,
      -29.900,
      -17.300,
      -17.500,
      -19.000,
      -33.000,
      -46.800,
      -43.600,
    ],
  ),
  (
    [
      0.409,
      0.104,
      0.226,
      0.895,
      0.631,
      0.153,
      0.699,
      0.516,
      0.610,
      0.622,
      0.390,
      0.350,
      0.566,
      0.618,
      0.668,
      0.235,
      0.370,
      0.407,
      0.566,
      0.430,
      0.370,
      0.270,
      0.480,
      0.342,
      0.796,
      0.345,
      0.464,
      0.490,
      0.525,
      0.264,
      0.628,
      0.098,
      0.779,
      0.602,
      0.433,
      0.558,
      0.595,
      0.868,
      0.354,
      0.795,
      0.332,
      0.001,
      0.583,
      0.297,
      0.604,
      0.071,
      0.648,
      0.616,
      0.291,
      0.364,
      0.040,
      0.075,
      0.809,
      0.577,
      0.633,
      0.766,
      0.435,
      0.731,
      0.475,
    ],
    [
      0.750,
      0.506,
      0.170,
      0.000,
      0.981,
      0.145,
      0.678,
      0.979,
      0.108,
      0.141,
      0.134,
      0.201,
      0.026,
    ],
    [
      0.492,
      0.595,
      0.000,
      0.791,
      0.755,
      0.495,
      0.660,
      0.716,
      0.724,
      0.462,
      0.019,
      0.375,
      0.818,
      0.643,
      1.000,
    ],
    [
      -3.700,
      2.200,
      -0.600,
      4.400,
      3.400,
      4.800,
      -5.200,
      8.000,
      0.600,
      -2.300,
      4.200,
      2.400,
      -25.000,
      -25.000,
      -10.800,
      -9.300,
      -9.900,
      -13.500,
      -24.300,
      -25.200,
      -28.900,
      -57.100,
      -13.600,
      -13.500,
      -14.600,
      -31.800,
      -90.000,
      -48.700,
    ],
  ),
  (
    [
      0.533,
      0.001,
      0.161,
      0.919,
      0.650,
      0.456,
      0.689,
      0.616,
      0.147,
      0.007,
      0.379,
      0.175,
      0.356,
      0.606,
      0.360,
      0.535,
      0.338,
      0.361,
      0.002,
      0.387,
      0.363,
      0.602,
      0.972,
      0.601,
      0.059,
      0.493,
      0.525,
      0.468,
      0.396,
      0.002,
      0.470,
      0.740,
      0.613,
      0.306,
      0.349,
      0.739,
      0.271,
      0.765,
      0.510,
      0.591,
      0.231,
      0.273,
      0.522,
      0.724,
      0.801,
      0.009,
      0.329,
      0.297,
      0.684,
      0.496,
      0.234,
      0.220,
      0.787,
      1.000,
      0.270,
      0.648,
      0.250,
      0.216,
      0.597,
    ],
    [
      0.511,
      0.215,
      0.085,
      0.336,
      0.758,
      0.750,
      0.283,
      0.970,
      0.833,
      0.412,
      0.381,
      0.662,
      0.164,
    ],
    [
      0.592,
      0.370,
      0.172,
      0.857,
      0.451,
      0.548,
      0.589,
      0.070,
      0.786,
      0.416,
      0.165,
      0.375,
      0.828,
      0.336,
      0.000,
    ],
    [
      -0.200,
      -0.100,
      4.000,
      4.200,
      0.600,
      -8.600,
      -7.400,
      17.800,
      -6.600,
      1.300,
      3.600,
      5.500,
      -25.000,
      -25.000,
      -7.700,
      -8.500,
      -11.700,
      -16.300,
      -19.100,
      -21.200,
      -24.300,
      -21.500,
      -15.400,
      -15.500,
      -18.200,
      -23.800,
      -90.000,
      -59.300,
    ],
  ),
  (
    [
      0.591,
      0.407,
      0.537,
      0.793,
      0.346,
      0.567,
      0.531,
      0.406,
      0.330,
      0.637,
      0.434,
      0.001,
      0.414,
      0.060,
      0.705,
      0.517,
      0.581,
      0.534,
      0.553,
      0.672,
      0.362,
      0.338,
      0.474,
      0.345,
      0.561,
      0.482,
      0.654,
      0.693,
      0.292,
      0.009,
      0.039,
      0.646,
      0.353,
      0.197,
      0.776,
      0.497,
      0.008,
      0.413,
      0.673,
      0.473,
      0.125,
      0.331,
      0.660,
      0.453,
      0.520,
      0.110,
      0.609,
      0.545,
      0.620,
      0.378,
      0.342,
      0.455,
      0.853,
      0.534,
      0.251,
      0.188,
      0.264,
      0.543,
      0.978,
    ],
    [
      0.726,
      0.164,
      0.206,
      0.169,
      0.425,
      0.383,
      0.375,
      0.849,
      0.421,
      0.346,
      0.234,
      0.616,
      0.473,
    ],
    [
      0.006,
      0.290,
      0.973,
      0.980,
      0.721,
      0.009,
      0.425,
      0.602,
      0.545,
      0.970,
      0.159,
      0.375,
      0.205,
      0.722,
      1.000,
    ],
    [
      -2.600,
      2.100,
      1.900,
      3.600,
      3.100,
      16.700,
      -3.600,
      -8.200,
      -4.500,
      2.300,
      2.600,
      1.200,
      -25.000,
      -25.000,
      -6.800,
      -67.800,
      -9.800,
      -13.100,
      -26.900,
      -27.400,
      -30.700,
      -56.100,
      -13.400,
      -12.600,
      -14.600,
      -33.900,
      -46.900,
      -45.600,
    ],
  ),
];

/// One setting: its name and range.
// combs that stand still and fade between their halves (a comb that moves is a laser).
const sr = 44100;
const beat = .375;
const knots = [
  90.0,
  150.0,
  250.0,
  400.0,
  650.0,
  1000.0,
  1600.0,
  2600.0,
  4300.0,
  8000.0,
  14000.0,
];

class S {
  final String n;
  final double lo, hi;
  const S(this.n, this.lo, this.hi);
}

final spec = <S>[
  const S('sub', -5, 0),
  const S('h2', -34, -18),
  const S('h3', -20, -11),
  const S('even', -9, 5),
  for (final k in knots)
    S('k${k.round()}', k > 3000 ? -62 : -50, k > 3000 ? -30 : -16),
  for (var p = 0; p < 4; p++) ...[
    S('p$p.f', [7.2, 8.6, 9.8, 11.0][p], [9.2, 10.4, 11.4, 13.0][p]),
    S('p$p.g', -18, 18),
    S('p$p.w', .12, 1.1),
    S('p$p.d', 0, 1.1),
    S('p$p.ph', 0, 1),
    S('p$p.s', -.5, .5),
  ],
  for (var c = 0; c < 2; c++) ...[
    S('c$c.t', c == 0 ? 0.2 : 1.2, c == 0 ? 2.5 : 9),
    S('c$c.m', 0, .85),
    S('c$c.d', 0, .6),
    S('c$c.ph', 0, 1),
    S('c$c.a', 0, 1),
  ],
  const S('trem', 0, 6),
  const S('trem.ph', 0, 1),
  const S('trem.t', 0, 1),
  const S('side', -16, 4),
  const S('sideT', -8, 14),
  const S('side.t', .3, 8),
  const S('side.d', 0, .6),
  const S('side.ph', 0, 1),
  const S('noise', -62, -36),
  const S('noiseT', -8, 8),
];
final ix = {for (var i = 0; i < spec.length; i++) spec[i].n: i};

/// A voice at work: what each harmonic does over time.
class M {
  final List<double> v;
  M(List<double> u)
    : v = [
        for (var i = 0; i < spec.length; i++)
          spec[i].lo + (spec[i].hi - spec[i].lo) * u[i],
      ];
  double g(String n) => v[ix[n]!];
  late final int kn = ix['k90']!, pk = ix['p0.f']!, cb = ix['c0.t']!;
  late final ts = g('trem'), tp = g('trem.ph'), tt = g('trem.t');
  late final sd = g('side'),
      sT = g('sideT'),
      st = g('side.t'),
      sdd = g('side.d'),
      sp = g('side.ph');
  // per time: peaks' places, phaser delays
  late List<double> _pf = List.filled(4, 0), _cd = List.filled(2, 0);
  double _trem = 0, _sd = 0;
  static double lfo(double x, double s) =>
      sin(2 * pi * x) + s * sin(4 * pi * x);
  void at(double t) {
    final b = t / beat;
    for (var p = 0; p < 4; p++) {
      final o = pk + 6 * p;
      _pf[p] = v[o] + min(.33, v[o + 3]) * lfo(b + v[o + 4], v[o + 5]);
    }
    for (var c = 0; c < 2; c++) {
      final o = cb + 5 * c;
      _cd[c] =
          v[o + 1] *
          (1 -
              min(1.0, 1.5 * v[o + 2]) *
                  (.5 - .5 * sin(2 * pi * (b + v[o + 3]))));
    }
    _trem = ts * (sin(2 * pi * (b + tp)) - 1) / 2;
    _sd = .5 - .5 * min(1.0, 1.6 * sdd) * sin(2 * pi * (b + sp));
  }

  /// level (dB) of harmonic [h] ([f] Hz) now
  double db(int h, double f) {
    if (h == 1) return v[0];
    final lf = log(f) / ln2;
    var d = h == 2
        ? v[1]
        : h == 3
        ? v[2]
        : () {
            if (f >= knots.last)
              return v[kn + knots.length - 1] - 18 * log(f / knots.last) / ln2;
            var i = 0;
            while (f > knots[i + 1]) i++;
            final u = log(f / knots[i]) / log(knots[i + 1] / knots[i]);
            return v[kn + i] * (1 - u) + v[kn + i + 1] * u;
          }();
    if (h > 3 && h.isEven && f < 700) d += v[3];
    final low = ((lf - 6.6) / 1.0).clamp(0.0, 1.0);
    for (var p = 0; p < 4; p++) {
      final o = pk + 6 * p;
      final z = (lf - _pf[p]) / v[o + 2];
      if (z.abs() < 3) d += v[o + 1] * exp(-z * z) * low;
    }
    for (var c = 0; c < 2; c++) {
      final o = cb + 5 * c;
      final m = _cd[c];
      final w = 2 * pi * f * v[o] / 1000 + v[o + 4] * 2 * pi;
      d +=
          low *
          (10 * log(1 + m * m + 2 * m * cos(w)) / ln10 -
              10 * log(1 + m * m) / ln10);
    }
    return d + _trem * (tt * low + (1 - tt) * ((lf - 9) / 1.5).clamp(0.0, 1.0));
  }

  double side(double f, double d) {
    final w = 2 * pi * f * st / 1000;
    final tone = (1 - _sd) * sin(w / 2).abs() + _sd * cos(w / 2).abs();
    final lf = log(f) / ln2;
    final low = ((lf - 7) / 1.5).clamp(0.0, 1.0);
    return d +
        sd +
        sT * ((lf - 10) / 3) +
        20 * log(tone * .9 + .1) / ln10 -
        30 * (1 - low);
  }

  double nz(double f) => g('noise') + g('noiseT') * (log(f / 3000) / ln2);
}

/// The attack: name, low, high (log).
const aspec = <(String, double, double)>[
  ('a1', 60, 3000),
  ('t1', .0006, .008),
  ('a2', 3, 200),
  ('t2', .006, .06),
  ('subT', .002, .12),
  ('sub0', .02, 1.0),
  ('topUp', .1, 6),
  ('topT', .004, .15),
  ('tiltT', .004, .1),
  ('tilt', .05, 8),
  ('click', .0005, .5),
  ('clickT', .001, .02),
  ('drive', .3, 3),
];
double av(List<double> a, int i) =>
    aspec[i].$2 * pow(aspec[i].$3 / aspec[i].$2, a[i].clamp(0.0, 1.0));

/// The growl's grain, mid then side: where in the sub's cycle the top cracks
/// (twice: each time the wave meets the ceiling), how strong the second crack
/// is (below 0: upside down), how long a crack rattles (ms) and which rattle;
/// then how unsteady the cycles are, how long the noise of a crack lasts and
/// how much of it goes on between them (air: that much more from 3 kHz up).
const gspec = <(String, double, double)>[
  ('at', 0, 1),
  ('gap', .3, .7),
  ('second', -1.2, 1.2),
  ('rattle', .1, 3),
  ('which', 0, 64),
  ('sAt', 0, 1),
  ('sGap', .3, .7),
  ('sSecond', -1.2, 1.2),
  ('sRattle', .1, 3),
  ('sWhich', 0, 64),
  ('jit', 0, 120),
  ('amp', 0, .8),
  ('tight', .03, .5),
  ('between', 0, .5),
  ('air', 0, 3),
];
double gv(List<double> g, int i) =>
    gspec[i].$2 + (gspec[i].$3 - gspec[i].$2) * g[i];

/// Centres (Hz) of the bands the voicing sets: dB on the harmonics, mid then
/// side, then the level of the noise in the bursts, mid then side.
const vf = [212.0, 424.0, 849.0, 1697.0, 3394.0, 6788.0, 12000.0];

/// The start into the bass: the growl first, wide and bright, and the sub
/// climbing in under it. dB against the held tone every 23 ms, for the sub,
/// 115 Hz, 400 Hz, 1.8 kHz, 7 kHz, and the side.
const into = <List<double>>[
  [-16, -13, -8, -6, -4, -3, -2, -1.5, -1.5, -1.5, -.5, 0],
  [-11, -9, -8, -6, -5, -5, -4, -3, -3, -3, -2, 0],
  [1, 2, 1, 2, 3, 3, 2, 2, 1, 1, 1, 0],
  [6.5, 3.5, 3.5, 3.5, 3.5, 2.5, 2.5, 2.5, 1.5, .5, 0, 0],
  [-4, -3, -3, -2, -1, -1, 0, 0, 2, 1, 0, 0],
  [6, 7, 7, 5, 4, 4, 3, 3, 3, 2, 1, 0],
];
double intoDb(int band, double t) {
  final x = (t / .0229 - .5).clamp(0.0, 11.0), i = min(10, x.floor());
  return into[band][i] + (into[band][i + 1] - into[band][i]) * (x - i);
}

double tanh_(double x) {
  final e = exp(2 * x);
  return (e - 1) / (e + 1);
}

/// Pushed against the ceiling, as these kicks are: straight up to 0.8, then
/// bent flat at 0.97.
double ceiling(double x) {
  final a = x.abs();
  return a <= .8 ? x : x.sign * (.8 + .17 * tanh_((a - .8) / .17));
}

/// A band of [f] (an octave wide), two stages.
class Bp {
  final double b0, a1, a2;
  final _z = Float64List(4);
  Bp._(this.b0, this.a1, this.a2);
  factory Bp(double f) {
    final w = 2 * pi * f / sr, al = sin(w) / 2 * 1.0, a0 = 1 + al;
    return Bp._(al / a0, -2 * cos(w) / a0, (1 - al) / a0);
  }
  double run(double x) {
    for (var s = 0; s < 4; s += 2) {
      final y = b0 * x + _z[s];
      _z[s] = -a1 * y + _z[s + 1];
      _z[s + 1] = -b0 * x - a2 * y;
      x = y;
    }
    return x;
  }
}

/// A stereo kick on [f0]: [u] model, [a] attack, [g] grain (each 0..1),
/// [v] voicing (dB). [parts]: 1 the harmonics, 2 the noise, 3 both.
Float32List render(
  List<double> u,
  List<double> a,
  List<double> g,
  List<double> v,
  double f0,
  double len, {
  int seed = 11,
  int parts = 3,
  bool bassIn = false,
}) {
  final m = M(u),
      n = (len * sr).round(),
      out = Float32List(2 * n),
      r = Random(seed);
  final maxH = (15500 / f0).floor(), nb = vf.length;
  final q = [for (var i = 0; i < gspec.length; i++) gv(g, i)],
      p = [for (var i = 0; i < aspec.length; i++) av(a, i)];
  if (bassIn) {
    // (Its start is the curves: no thump or fall of its own.)
    p[0] = p[2] = p[10] = 0;
    p[5] = p[6] = p[9] = 1;
  }
  // Two cracks a cycle, each a few hits close together: the same moment for
  // every pitch (a moment that moves with the pitch is a laser). Evened out
  // over neighbouring harmonics, so the tone stays the model's.
  (List<double>, List<double>) cracks(int from, int o) {
    final r = Random(q[o + 4].floor());
    final hits = <(double, double)>[];
    for (final (at, g) in [(q[o], 1.0), (q[o] + q[o + 1], q[o + 2])]) {
      hits.add((at, g));
      for (var i = 0; i < 7; i++) {
        final late = r.nextDouble();
        hits.add((
          at + late * q[o + 3] * .001 * f0,
          g * (r.nextBool() ? 1 : -1) * .75 * exp(-1.5 * late),
        ));
      }
    }
    final re = List.filled(maxH + 1, 0.0),
        im = List.filled(maxH + 1, 0.0),
        e = List.filled(maxH + 1, 0.0);
    for (var h = 1; h <= maxH; h++) {
      for (final (at, g) in hits) {
        re[h] += g * cos(2 * pi * h * at);
        im[h] -= g * sin(2 * pi * h * at);
      }
      e[h] = re[h] * re[h] + im[h] * im[h];
    }
    final c = List.filled(maxH + 1, 0.0), s = List.filled(maxH + 1, 0.0);
    for (var h = 1; h <= maxH; h++) {
      if (h < from) {
        c[h] = h.isOdd ? 1 : 0;
        s[h] = h.isOdd ? 0 : 1;
        continue;
      }
      final w = max(3, h ~/ 5);
      var m = 0.0, n = 0;
      for (var k = max(1, h - w); k <= min(maxH, h + w); k++) {
        m += e[k];
        n++;
      }
      final g = 1 / sqrt(m / n + 1e-9);
      // (cos -> sin form)
      c[h] = -im[h] * g;
      s[h] = re[h] * g;
    }
    return (c, s);
  }

  double voiced(double f, int o) {
    if (f <= vf.first) return v[o];
    for (var i = 1; i < nb; i++) {
      if (f < vf[i]) {
        final x = log(f / vf[i - 1]) / log(vf[i] / vf[i - 1]);
        return v[o + i - 1] * (1 - x) + v[o + i] * x;
      }
    }
    return v[o + nb - 1];
  }

  final (pc1, ps1) = cracks(6, 0);
  final (qc1, qs1) = cracks(3, 5);
  // The start into the bass is one dense growl (the harmonics at random
  // places in the cycle) that pulls together into the cracks.
  final spread = Random(5);
  final any = [
    for (var i = 0; i < 2 * (maxH + 1); i++) spread.nextDouble() * 2 * pi,
  ];
  final pc = [...pc1], ps = [...ps1], qc = [...qc1], qs = [...qs1];
  void pull(double t) {
    final a = exp(-pow(t / .1, 2)), b = sqrt(1 - a * a);
    for (var h = 6; h <= maxH; h++) {
      final x = any[h], y = any[maxH + 1 + h];
      pc[h] = b * pc1[h] + a * cos(x);
      ps[h] = b * ps1[h] + a * sin(x);
      qc[h] = b * qc1[h] + a * cos(y);
      qs[h] = b * qs1[h] + a * sin(y);
    }
  }

  final gm = [for (var h = 0; h <= maxH; h++) h < 4 ? 0.0 : voiced(h * f0, 0)],
      gs = [for (var h = 0; h <= maxH; h++) voiced(max(1, h) * f0, nb)];
  final mA = Float64List(maxH + 1),
      mB = Float64List(maxH + 1),
      sA = Float64List(maxH + 1),
      sB = Float64List(maxH + 1);
  // The noise follows the growl: its bands move with the harmonics there.
  final mean = [
    for (final f in vf)
      () {
        var s = 0.0;
        for (var i = 0; i < 32; i++) {
          m.at(i / 32 * beat);
          s += m.db(50, f) / 32;
        }
        return s;
      }(),
  ];
  final nA = Float64List(2 * nb), nB = Float64List(2 * nb);
  double hz(double t) => f0 + p[0] * exp(-t / p[1]) + p[2] * exp(-t / p[3]);
  void level(double t, Float64List x, Float64List y, Float64List z) {
    m.at(t);
    final f = hz(t),
        up = 1 + (p[6] - 1) * exp(-t / p[7]),
        sb = 1 - (1 - p[5]) * exp(-t / p[4]);
    final tilt = (log(p[9]) / ln2 * .5) * exp(-t / p[8]);
    final b0 = [for (var i = 0; i < 6; i++) bassIn ? intoDb(i, t) : 0.0];
    double at(double f) {
      const c = [115.0, 400.0, 1800.0, 7000.0];
      if (f <= c.first) return b0[1];
      for (var i = 1; i < 4; i++) {
        if (f < c[i]) {
          final x = log(f / c[i - 1]) / log(c[i] / c[i - 1]);
          return b0[i] * (1 - x) + b0[i + 1] * x;
        }
      }
      return b0[4];
    }

    for (var h = 1; h <= maxH; h++) {
      final hf = h * f0;
      if (h * f > 18000) {
        x[h] = y[h] = 0;
        continue;
      }
      final d = m.db(h, hf);
      var k = h == 1 ? sb : up;
      if (h > 1) k *= pow(max(1, hf / 300), tilt);
      x[h] = pow(10, (d + gm[h] + (h == 1 ? b0[0] : at(hf))) / 20) * k;
      y[h] = h < 3 ? 0 : pow(10, (m.side(hf, d) + gs[h] + b0[5]) / 20) * up;
    }
    for (var i = 0; i < nb; i++) {
      final move = m.db(50, vf[i]) - mean[i];
      z[i] = pow(10, (v[2 * nb + i] + move + at(vf[i])) / 20) * up;
      z[nb + i] = pow(10, (v[3 * nb + i] + move + b0[5]) / 20) * up;
    }
  }

  final bm = [for (final f in vf) Bp(f)], bs = [for (final f in vf) Bp(f)];
  const st = 128;
  double rn() =>
      (r.nextDouble() + r.nextDouble() + r.nextDouble() + r.nextDouble() - 2) *
      1.73;
  final jit = q[10] * 1e-6 * 2 * pi * f0;
  var th = 0.0, j0 = 0.0, j1 = 0.0, a0 = 1.0, a1 = 1.0, ck = 0.0;
  double hit(double x) => exp(-pow(sin(pi * x) / (pi * q[12]), 2) * 4);
  double gate(int o) =>
      q[13] +
      hit(th - q[o] - .01) +
      q[o + 2].abs() * hit(th - q[o] - q[o + 1] - .01);
  level(0, mA, sA, nA);
  for (var b = 0; b * st < n; b++) {
    if (bassIn && b * st < .35 * sr) pull(b * st / sr);
    level((b + 1) * st / sr, mB, sB, nB);
    for (var i = b * st; i < min(n, (b + 1) * st); i++) {
      final t = i / sr, w = (i - b * st) / st;
      th += hz(t) / sr;
      if (th >= 1) {
        th -= 1;
        j0 = j1;
        j1 = rn() * jit;
        a0 = a1;
        a1 = max(.1, 1 + rn() * q[11]);
      }
      final x = 2 * pi * th,
          y = x + j0 + (j1 - j0) * th,
          amp = a0 + (a1 - a0) * th;
      var mid = 0.0, side = 0.0, low = 0.0;
      if (parts & 1 != 0) {
        // (The low harmonics are the body: steady.)
        for (var h = 1; h < 6; h++) {
          low +=
              (mA[h] + (mB[h] - mA[h]) * w) *
              (sin(h * x) * pc[h] + cos(h * x) * ps[h]);
          side +=
              (sA[h] + (sB[h] - sA[h]) * w) *
              (sin(h * x) * qc[h] + cos(h * x) * qs[h]);
        }
        final c1 = cos(y), s1 = sin(y);
        var c = cos(6 * y), s = sin(6 * y);
        for (var h = 6; h <= maxH; h++) {
          mid += (mA[h] + (mB[h] - mA[h]) * w) * (s * pc[h] + c * ps[h]);
          side += (sA[h] + (sB[h] - sA[h]) * w) * (s * qc[h] + c * qs[h]);
          final z = c * c1 - s * s1;
          s = c * s1 + s * c1;
          c = z;
        }
      }
      mid = low + mid * amp;
      final e = r.nextDouble() * 2 - 1, e2 = r.nextDouble() * 2 - 1;
      if (parts & 2 != 0) {
        final g0 = gate(0), g1 = gate(5);
        for (var k = 0; k < nb; k++) {
          mid +=
              bm[k].run(e) *
              (g0 + (k > 3 ? q[14] : 0)) *
              (nA[k] + (nB[k] - nA[k]) * w);
          side +=
              bs[k].run(e2) *
              (g1 + (k > 3 ? q[14] : 0)) *
              (nA[nb + k] + (nB[nb + k] - nA[nb + k]) * w);
        }
      }
      ck += .2 * (e - ck);
      mid += ck * p[10] * exp(-t / p[11]);
      out[2 * i] = ceiling(tanh_(p[12] * (mid + side)) / tanh_(p[12]));
      out[2 * i + 1] = ceiling(tanh_(p[12] * (mid - side)) / tanh_(p[12]));
    }
    mA.setAll(0, mB);
    sA.setAll(0, sB);
    nA.setAll(0, nB);
  }
  return out;
}

/// 16-bit stereo WAV, peak -0.3 dBFS, the last 10 ms faded.
void writeWav(String path, Float32List x) {
  var peak = 0.0;
  for (final v in x) {
    peak = max(peak, v.abs());
  }
  final g = 0.966 / peak, frames = x.length ~/ 2;
  final d = ByteData(44 + x.length * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      d.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  d.setUint32(4, 36 + x.length * 2, Endian.little);
  text(8, 'WAVEfmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 2, Endian.little);
  d.setUint32(24, sr, Endian.little);
  d.setUint32(28, sr * 4, Endian.little);
  d.setUint16(32, 4, Endian.little);
  d.setUint16(34, 16, Endian.little);
  text(36, 'data');
  d.setUint32(40, x.length * 2, Endian.little);
  for (var i = 0; i < x.length; i++) {
    final out = min(1.0, (frames - i ~/ 2) / (0.01 * sr));
    d.setInt16(44 + 2 * i, (x[i] * g * out * 32767).round(), Endian.little);
  }
  File(path).writeAsBytesSync(d.buffer.asUint8List());
}

void main(List<String> args) {
  final out = args.isEmpty ? 'kicks' : args.first;
  const notes = [('E', 41.203), ('G#', 51.913), ('B', 61.735)];
  var n = 1;
  void make(
    (List<double>, List<double>, List<double>, List<double>) voice, {
    required bool bassIn,
  }) {
    final (set, attack, grain, voicing) = voice;
    for (final (name, hz) in notes) {
      final no = '${n++}'.padLeft(2, '0');
      writeWav(
        '$out/Long Zaag Kick $no $name.wav',
        render(set, attack, grain, voicing, hz, 1.9, seed: n, bassIn: bassIn),
      );
      stdout.writeln('Long Zaag Kick $no $name');
    }
  }

  // Every voice growling into the bass, then two that hit straight away.
  for (final v in voices) {
    make(v, bassIn: true);
  }
  for (final v in voices.take(2)) {
    make(v, bassIn: false);
  }
}
