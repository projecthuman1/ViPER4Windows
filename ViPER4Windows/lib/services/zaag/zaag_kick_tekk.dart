// The tekk kick: short, dry and hollow, built from the ground up and not
// from the zaag patch. A sine that drops onto the note within 20 ms (the
// knock), the note itself under it from the first sample, and a body: the
// note's own 2nd, 3rd and 4th partials, which take turns from the hit on
// and leave the plain bass note. All of it is driven into one hard clip,
// so the body comes out flat and hollow; the top is a rough grit that is
// loudest at the hit and falls away.
//
// Rules it keeps: once the drop has landed no pitch and no resonance moves
// (the partials stay where they are, only their levels change); the sub is
// there from the first sample; the low end is mono; no room and no tail
// after it. Nothing is read from a file, and the same note in gives the
// same samples out.

import 'dart:math';
import 'dart:typed_data';

double _gain(double db) => pow(10, db / 20).toDouble();

/// The character of a tekk kick. Levels, and where its fixed bells stand:
/// nothing here moves a pitch.
class TekkShape {
  /// The dropping sine at the hit, and how far over the note it starts.
  final double punch, from;

  /// The note at the hit (1: as loud as in the tail), and when it is full,
  /// seconds.
  final double sub, subAt;

  /// The body: the 2nd, 3rd and 4th partials at their loudest, and how long
  /// they last (1: gone by about a sixth of a second).
  final double second, third, fourth, last;

  /// How hard it is driven into the clip, at the hit and in the tail, dB.
  final double driveDb, tailDb;

  /// How lopsided the clip is (the even partials of the tail).
  final double lean;

  /// The hit: a struck knock on a fixed pitch, Hz, and a click of noise.
  final double knock, knockHz, click;

  /// The grit on the body: at the hit, a twentieth of a second in, and in
  /// the tail; and where it ends, Hz.
  final double grit, gritBody, gritTail, gritHz;

  /// The hollow middle: a bell at [boxHz], dB.
  final double boxDb, boxHz;

  /// The clip's own edges over 1 kHz, dB.
  final double edgeDb;

  /// How wide the grit is (the rest is mono).
  final double width;

  const TekkShape({
    required this.punch,
    required this.from,
    required this.sub,
    required this.subAt,
    required this.second,
    required this.third,
    required this.fourth,
    required this.last,
    required this.driveDb,
    required this.tailDb,
    required this.lean,
    required this.knock,
    required this.knockHz,
    required this.click,
    required this.grit,
    required this.gritBody,
    required this.gritTail,
    required this.gritHz,
    required this.boxDb,
    required this.boxHz,
    required this.edgeDb,
    required this.width,
  });
}

/// The typical one: a hard knock on a thick body, some grit.
const kTekkMain = TekkShape(
  punch: 0.5,
  from: 4.6,
  sub: 0.52,
  subAt: 0.13,
  second: 0.88,
  third: 0.65,
  fourth: 0.68,
  last: 1,
  driveDb: 7,
  tailDb: 6.2,
  lean: 0.16,
  knock: 0.32,
  knockHz: 1300,
  click: 0.28,
  grit: 0.7,
  gritBody: 0.38,
  gritTail: 0.22,
  gritHz: 5500,
  boxDb: 2.5,
  boxHz: 440,
  edgeDb: -4,
  width: 0.2,
);

/// The round one: more thump, a duller knock and little grit.
const kTekkRound = TekkShape(
  punch: 0.6,
  from: 4.2,
  sub: 0.45,
  subAt: 0.115,
  second: 1.1,
  third: 0.6,
  fourth: 0.68,
  last: 1.1,
  driveDb: 7,
  tailDb: 6,
  lean: 0.1,
  knock: 0.36,
  knockHz: 800,
  click: 0.22,
  grit: 0.7,
  gritBody: 0.3,
  gritTail: 0.17,
  gritHz: 4500,
  boxDb: 3,
  boxHz: 470,
  edgeDb: -2,
  width: 0.1,
);

/// The hard one: a sharper knock and a rough, gritty body.
const kTekkHard = TekkShape(
  punch: 0.42,
  from: 4.6,
  sub: 0.55,
  subAt: 0.13,
  second: 0.86,
  third: 0.55,
  fourth: 0.9,
  last: 1,
  driveDb: 10,
  tailDb: 8,
  lean: 0.05,
  knock: 0.42,
  knockHz: 1550,
  click: 0.25,
  grit: 0.95,
  gritBody: 0.75,
  gritTail: 0.33,
  gritHz: 12000,
  boxDb: 1.5,
  boxHz: 620,
  edgeDb: 3,
  width: 0.25,
);

/// The banks of [style]'s kick (main, second, third): Hardtekk leads with
/// the typical one, Tekk bounce with the round one.
TekkShape tekkShape(String style, int bank) => (style == kTekkBounceStyle
    ? const [kTekkRound, kTekkMain, kTekkHard]
    : const [kTekkMain, kTekkRound, kTekkHard])[bank % 3];

/// The styles that play the tekk kick.
const kTekkStyle = 'Hardtekk', kTekkBounceStyle = 'Tekk bounce';
bool isTekkStyle(String style) =>
    style == kTekkStyle || style == kTekkBounceStyle;

/// How long the drop onto the note lasts, seconds.
const kTekkDropSec = 0.02;

/// How much of its 2nd and 3rd partials a long kick keeps.
const kTekkHeldBody = 0.3;

/// Where the grit begins, Hz: the only thing with a side, so the low end is
/// mono.
const _gritFrom = 350.0;

/// One biquad (the usual audio EQ cookbook shapes).
class _Eq {
  final double b0, b1, b2, a1, a2;
  double _z1 = 0, _z2 = 0;
  _Eq._(double b0, double b1, double b2, double a0, double a1, double a2)
    : b0 = b0 / a0,
      b1 = b1 / a0,
      b2 = b2 / a0,
      a1 = a1 / a0,
      a2 = a2 / a0;

  factory _Eq.low(double hz, double fs, [double q = sqrt1_2]) {
    final w = 2 * pi * hz / fs, c = cos(w), al = sin(w) / (2 * q);
    return _Eq._((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al);
  }

  factory _Eq.high(double hz, double fs, [double q = sqrt1_2]) {
    final w = 2 * pi * hz / fs, c = cos(w), al = sin(w) / (2 * q);
    return _Eq._((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al);
  }

  factory _Eq.bell(double hz, double fs, double q, double db) {
    final w = 2 * pi * hz / fs, c = cos(w), al = sin(w) / (2 * q);
    final a = _gain(db / 2);
    return _Eq._(
      1 + al * a,
      -2 * c,
      1 - al * a,
      1 + al / a,
      -2 * c,
      1 - al / a,
    );
  }

  factory _Eq.highShelf(double hz, double fs, double db) {
    final w = 2 * pi * hz / fs, c = cos(w), a = _gain(db / 2);
    final s = 2 * sqrt(a) * sin(w) * sqrt1_2;
    return _Eq._(
      a * ((a + 1) + (a - 1) * c + s),
      -2 * a * ((a - 1) + (a + 1) * c),
      a * ((a + 1) + (a - 1) * c - s),
      (a + 1) - (a - 1) * c + s,
      2 * ((a - 1) - (a + 1) * c),
      (a + 1) - (a - 1) * c - s,
    );
  }

  double run(double x) {
    final y = b0 * x + _z1;
    _z1 = b1 * x - a1 * y + _z2;
    _z2 = b2 * x - a2 * y;
    return y;
  }
}

/// A hard clip at 1 with only its corner rounded.
double _clip(double x) {
  final s = x * x;
  return x / sqrt(sqrt(1 + s * s));
}

/// 1 at the middle [at], falling to nothing within [sec] either side.
double _turn(double t, double at, double sec) {
  final u = (t - at) / sec;
  return exp(-u * u);
}

double _smooth(double u) {
  final v = u.clamp(0.0, 1.0);
  return v * v * (3 - 2 * v);
}

/// The tekk kick on [hz] for [sec] seconds, stereo interleaved at [sr],
/// peak 0.89. [take]: hits that are not quite alike (their noise, a little
/// of their knock and grit; never their note). [stepUp] (1, 2): a harder
/// one, with as much sub.
///
/// [held]: the same hit, opening into its bass note, clipped and steady,
/// for as long as [sec] says.
Float32List strikeTekk({
  required double hz,
  required double sec,
  int sr = 44100,
  int take = 0,
  int stepUp = 0,
  TekkShape shape = kTekkMain,
  bool held = false,
}) {
  if (!hz.isFinite || hz <= 0 || !sec.isFinite || sr < 22050) {
    throw ArgumentError('Invalid kick settings');
  }
  final n = max(64, (sec * sr).round());
  const over = 4;
  final os = over * sr.toDouble(), m = over * n;
  final rnd = Random(6151 + 7919 * take);
  // (Take 0 is the kick as it is.)
  double vary(double by) => take == 0 ? 0 : by * (2 * rnd.nextDouble() - 1);
  final knockHz = shape.knockHz * (1 + vary(0.03));
  final knock = shape.knock * _gain(vary(0.8));
  final gritty = _gain(vary(0.6) + 2.0 * stepUp);

  final tail = held ? (shape.gritTail + shape.gritBody) / 2 : shape.gritTail;

  // ---- The drop: from [TekkShape.from] times the note down to it. Its
  // phase is counted back from where it lands, so it lands in step with the
  // note, whatever the note is.
  final land = (kTekkDropSec * os).round();
  final drop = Float64List(land + 1);
  for (var i = land - 1; i >= 0; i--) {
    final left = 1 - (i + 0.5) / land;
    drop[i] =
        drop[i + 1] - hz / os * pow(shape.from, left * sqrt(left)).toDouble();
  }
  final w = 2 * pi * hz / os;

  final box = _Eq.bell(shape.boxHz, os, 0.8, shape.boxDb);
  final edge = _Eq.highShelf(1000, os, shape.edgeDb + stepUp);
  final still = exp(-2 * pi * 5 / os);
  final noiseLow = [for (var c = 0; c < 2; c++) _Eq.low(shape.gritHz, os, 0.6)];
  final noiseHigh = [for (var c = 0; c < 2; c++) _Eq.high(_gritFrom, os, 0.6)];
  // (Darker the higher it goes, as grit from a clip is.)
  final dull = [0.0, 0.0], dulls = 1 - exp(-2 * pi * 900 / os);
  final down = [
    for (var c = 0; c < 2; c++)
      [
        for (final q in const [0.5098, 0.6013, 0.9, 2.5629])
          _Eq.low(min(17000.0, 0.42 * sr), os, q),
      ],
  ];
  final out = Float32List(2 * n);
  var most = 1e-9, dcIn = 0.0, dcOut = 0.0;
  var hitGrit = 0.0, sub = 0.0, drive = 0.0, two = 0.0, three = 0.0, four = 0.0;
  var punch = 0.0;
  final rest = _clip(shape.lean);
  for (var i = 0; i < m; i++) {
    final t = i / os;
    if (i % 8 == 0) {
      // The slow parts.
      final k = shape.last;
      final open = _smooth((t - 0.45 * shape.subAt) / (0.55 * shape.subAt));
      sub = shape.sub + (1 - shape.sub) * open;
      punch = shape.punch * exp(-t / 0.012);
      final on = _smooth(t / 0.012);
      two = shape.second * on * _turn(max(t, 0.063 * k), 0.063 * k, 0.07 * k);
      three = shape.third * on * _turn(max(t, 0.034 * k), 0.034 * k, 0.048 * k);
      // (A long kick keeps some of its body: a bass note, not a bare sub.)
      if (held) {
        two = max(two, kTekkHeldBody * shape.second);
        three = max(three, kTekkHeldBody * shape.third);
      }
      four = shape.fourth * on * _turn(max(t, 0.017 * k), 0.017 * k, 0.028 * k);
      drive = _gain(
        shape.tailDb +
            (shape.driveDb - shape.tailDb) * exp(-t / 0.06) +
            1.5 * stepUp,
      );
      hitGrit =
          gritty *
          (tail +
              (shape.gritBody - tail) * exp(-pow(t / 0.085, 2).toDouble()) +
              (shape.grit - shape.gritBody) * exp(-t / 0.009));
    }
    // ---- The note, the drop onto it, and the body.
    final th = w * (i - land);
    var x = sub * sin(th);
    x += punch * sin(i < land ? 2 * pi * drop[i] : th);
    x += two * sin(2 * th) + three * sin(3 * th) + four * sin(4 * th);
    // (In from nothing within a thousandth of a second: no step, whatever
    // the note's phase is there.)
    if (t < 0.001) x *= _smooth(t / 0.001);
    // ---- The clip, its hollow middle and its edges.
    final into = drive * x + shape.lean, hot = into * into;
    var y = _clip(into) - rest;
    // (The grit sits where the wave runs through the clip, not on its flat
    // tops: rough in step with the note, never a steady hiss.)
    final bite = 0.12 + 0.88 / (1 + hot * sqrt(hot));
    y = edge.run(box.run(y));
    // ---- The knock: two partials of a struck thing, gone in a few
    // thousandths of a second.
    if (t < 0.05) {
      final kn = 2 * pi * knockHz * t;
      y +=
          knock *
          (1 - exp(-t / 0.0002)) *
          exp(-t / 0.004) *
          (sin(kn) + 0.55 * sin(2.31 * kn));
    }
    // ---- The offset out, the grit on top, the last clip.
    final dc = y - dcIn + still * dcOut;
    dcIn = y;
    dcOut = dc;
    final click = t < 0.03 ? shape.click * exp(-t / 0.0022) : 0.0;
    final a = 2 * rnd.nextDouble() - 1, b = 2 * rnd.nextDouble() - 1;
    for (var c = 0; c < 2; c++) {
      final raw = a + (c == 0 ? b : -b) * shape.width;
      dull[c] += dulls * (noiseHigh[c].run(noiseLow[c].run(raw)) - dull[c]);
      final g = dull[c];
      var v = _clip(1.15 * (dc + 12 * g * (hitGrit * bite + click)));
      for (final f in down[c]) {
        v = f.run(v);
      }
      if (i % over == 0) {
        out[2 * (i ~/ over) + c] = v;
        most = max(most, v.abs());
      }
    }
  }
  // (The last 8 ms fade out, so a kick that is not cut ends cleanly.)
  final fade = min(n, (0.008 * sr).round());
  for (var i = 0; i < n; i++) {
    final g = 0.89 / most * (i >= n - fade ? (n - 1 - i) / fade : 1.0);
    out[2 * i] *= g;
    out[2 * i + 1] *= g;
  }
  return out;
}
