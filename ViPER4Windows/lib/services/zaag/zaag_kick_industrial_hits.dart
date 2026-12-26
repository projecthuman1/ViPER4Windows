part of 'zaag_kick_industrial.dart';

// The three hits whose metal is not a plate: Slam and Grind, two crashes with
// a rough low that grows behind them, and Pipe, which tolls.
//
// In all three a low wave and a noise in bands go into one clip together.
// Where the wave lies against the clip the noise is swallowed, so behind the
// crash the low chops its own grit. Every one of them has a deep thump on the
// beat, before its low comes in.

// ---- what they share

/// How often the levels are looked up, samples.
const _look = 16;

/// How narrow the bands of the noise are.
const _bandQ = 1.9;

/// A clip with a soft knee, and its integral. Taking the slope of the
/// integral between two samples keeps the folded highs of the clip down.
double _round(double x) => x.abs() >= 1.5 ? x.sign : x - x * x * x * (4 / 27);
double _roundSum(double x) {
  final a = x.abs();
  if (a >= 1.5) return a - 0.5625;
  final q = x * x;
  return q / 2 - q * q / 27;
}

class _RoundClip {
  double _x = 0, _s = 0;
  double run(double x) {
    final s = _roundSum(x), d = x - _x;
    final y = d.abs() > 1e-5 ? (s - _s) / d : _round((x + _x) / 2);
    _x = x;
    _s = s;
    return y;
  }
}

/// Noise in bands around [bands], Hz: [level] gives the level of a band (dB)
/// in a step of [_look] samples.
Float64List _bandNoise(
  List<double> bands,
  int n,
  int sr,
  int seed,
  int take,
  double Function(int band, int step) level,
) {
  final out = Float64List(n);
  // Every take has a small part of its noise for itself.
  const own = 0.3;
  final same = take == 0 ? 1.0 : math.sqrt(1 - own * own);
  for (final (k, hz) in bands.indexed) {
    if (hz > 0.42 * sr) break;
    final noise = KickNoise(seed * 131 + k * 17 + 5);
    final other = KickNoise(seed * 131 + k * 17 + 7919 * take);
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * _bandQ);
    final b0 = al / (1 + al);
    final a1 = -2 * math.cos(w) / (1 + al), a2 = (1 - al) / (1 + al);
    // To the same level in every band.
    final norm = 1 / math.sqrt(math.pi / 3 * hz / _bandQ / sr);
    double gain(int j) {
      final db = level(k, j);
      return db < -70 ? 0 : norm * _lin(db);
    }

    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    // The filter is swinging before the hit.
    for (var i = -(3 * sr / hz).ceil(); i < 0; i++) {
      final x = noise.next();
      final y = b0 * (x - x2) - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = y;
    }
    var g = gain(0);
    for (var i = 0, j = 1; i < n; i += _look, j++) {
      final to = gain(j), end = math.min(n, i + _look);
      if (g == 0 && to == 0 && take == 0) {
        for (var q = i; q < end; q++) {
          noise.next();
        }
        x1 = x2 = y1 = y2 = 0;
        continue;
      }
      final d = (to - g) / _look;
      for (var q = i; q < end; q++) {
        var x = noise.next();
        if (take != 0) x = same * x + own * other.next();
        final y = b0 * (x - x2) - a1 * y1 - a2 * y2;
        x2 = x1;
        x1 = x;
        y2 = y1;
        y1 = y;
        out[q] += g * y;
        g += d;
      }
      g = to;
    }
  }
  return out;
}

// ---- the slam: a wide crash, then a low that swells up to the next hit and
// hops up an octave for one wave on the half beat.

/// Where the bands of the crash stand, Hz, and how narrow they are. They
/// never move, whatever the note does.
const _slamBands = <double>[
  165, 250, 375, 540, 780, 1120, 1620, 2350, 3400, 5000, 7600, //
  12000,
];
const _slamBandQ = 2.0;

/// The kick beat all times in the tones are written for, ms, and how far the
/// first part goes, which always takes as long as written. The later part
/// stretches with the beat, so what comes on the half beat stays on it.
const _slamBeat = 370.0, _slamHead = 130.0;

/// One tone of the kick. Times are ms after the hit at a beat of 370 ms.
class _SlamTone {
  /// The low wave: its pitch in shares of the note, how far it is driven
  /// into the clip (1 just touches it), and how far it leans to one side,
  /// which makes its halves unlike without moving its pitch.
  final List<double> lowAt, ratio, drive, lean;

  /// Where the low takes one wave an octave up, and how many waves of the
  /// note that takes. Each hop puts exactly one more wave in, so the note is
  /// the same one behind it.
  final List<(double, double)> hops;

  /// The crash into the clip, middle and side: levels per band and moment,
  /// dB; and what is left of it while a long kick is held.
  final List<double> crashAt;
  final List<List<double>> crash, wide;
  final List<double> crashHold, wideHold;

  /// Above this nothing comes out of the clip, Hz, over the times of the
  /// crash: the highs of a hit are gone long before its low is.
  final List<double> top;

  /// How far the low is driven while a long kick is held.
  final double driveHold;

  /// Ringing tones in the crash, which stand still: (times the note, dB).
  final List<(double, double)> rings;

  /// Where the clip starts to bend, 0 to 1: 1 is a wall.
  final double knee;

  const _SlamTone({
    required this.lowAt,
    required this.ratio,
    required this.drive,
    required this.lean,
    required this.hops,
    required this.crashAt,
    required this.crash,
    required this.wide,
    required this.crashHold,
    required this.wideHold,
    required this.top,
    this.driveHold = 1.6,
    this.rings = const [],
    this.knee = 0.7,
  });
}

double _slamSmooth(double x) => x <= 0
    ? 0
    : x >= 1
    ? 1
    : x * x * (3 - 2 * x);

/// Adds [x] through a band at [hz] to [o], at the level [g] per step.
void _slamBand(
  Float64List x,
  Float64List o,
  double hz,
  double q,
  Float64List g,
  int sr,
) {
  final w = 2 * math.pi * math.min(hz, sr * 0.45) / sr;
  final al = math.sin(w) / (2 * q), a0 = 1 + al;
  final a1 = -2 * math.cos(w) / a0, a2 = (1 - al) / a0;
  // The level is that of the band itself, at every rate.
  final b0 = al / a0 * math.sqrt(3 * sr * q / (math.pi * hz));
  var z1 = 0.0, z2 = 0.0;
  final n = x.length;
  for (var s = 0, i = 0; i < n; s++) {
    var k = g[s];
    final d = (g[s + 1] - k) / _look, to = math.min(n, i + _look);
    for (; i < to; i++) {
      final v = b0 * x[i], y = v + z1;
      z1 = z2 - a1 * y;
      z2 = -v - a2 * y;
      o[i] += y * k;
      k += d;
    }
  }
}

/// A clip that is straight up to a knee, round for a moment and flat, taken
/// over the way from one sample to the next, which keeps it from folding
/// its highs back down.
class _SlamClip {
  final double knee;
  double _x = 0, _f = 0;
  _SlamClip(this.knee);

  double _area(double a) {
    final k = knee;
    if (a <= k) return a * a / 2;
    final d = math.min(a, 2 - k) - k;
    final y = (k + d) * (k + d) / 2 - d * d * d / (12 * (1 - k));
    return a <= 2 - k ? y : y + a - (2 - k);
  }

  double _at(double x) {
    final a = x.abs(), k = knee;
    if (a <= k) return x;
    final d = a - k, y = a >= 2 - k ? 1.0 : a - d * d / (4 * (1 - k));
    return x < 0 ? -y : y;
  }

  double run(double x) {
    final f = _area(x.abs()), d = x - _x;
    final y = d.abs() < 1e-5 ? _at((x + _x) / 2) : (f - _f) / d;
    _x = x;
    _f = f;
    return y;
  }
}

/// A low-pass without a peak, whose place may move.
class _SlamTop {
  double _a = 0, _b = 0;
  double run(double x, double g) {
    // (g: the tangent of its place; 1.6: no peak at all.)
    final h = (x - (1.6 + g) * _a - _b) / (1 + 1.6 * g + g * g);
    final v = g * h + _a, y = g * v + _b;
    _a = g * h + v;
    _b = g * v + y;
    return y;
  }
}

/// Takes the DC out as one slow wave and makes up for the quicker filter that
/// every strike ends with, which would let the flat tops of the low sink.
void _slamFlat(Float64List x, int sr) {
  final n = x.length, quick = 1 - math.exp(-2 * math.pi * 4 / sr);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    sum += x[i];
  }
  final off = sum / n, turn = 2 * math.pi / n;
  sum = 0;
  for (var i = 0; i < n; i++) {
    final v = x[i] - off * (1 - math.cos(turn * i));
    x[i] = v + quick * sum;
    sum += v;
  }
}

/// Strikes [tone] on [hz], the low note the kick stands on.
Float32List _slamStrike(
  BeatStrike s,
  _SlamTone tone, {
  required double hz,
  double loud = 1,
  int seed = 1,
}) {
  final n = s.frames, sr = s.sr, ms = 1000 / sr, beat = s.beat * 1000;
  final harder = s.stepUp.clamp(0, 2).toDouble();
  final short = !s.held && s.cut.beats <= 0.5;
  // A kick before a close one brings its low sooner.
  final hurry = !short
      ? 1.0
      : s.cut.beats < 0.3
      ? 1.7
      : 1.3;

  double model(double t) => t <= _slamHead || beat <= _slamHead + 20
      ? t
      : _slamHead +
            (t - _slamHead) * (_slamBeat - _slamHead) / (beat - _slamHead);

  final steps = n ~/ _look + 3;
  final u = Float64List(steps), held = Float64List(steps);
  for (var i = 0; i < steps; i++) {
    final t = i * _look * ms;
    u[i] = model(t);
    // A long kick is on its steady sound when its first beat is over.
    if (s.held) held[i] = _slamSmooth((t / beat - 0.45) / 0.5);
  }

  // ---- the crash, middle and side
  Float64List noise(int k) {
    final a = KickNoise(seed + k), o = Float64List(n);
    // Another hit is nearly the same one.
    final b = s.take == 0 ? null : KickNoise(seed + k + 977 * s.take);
    for (var i = 0; i < n; i++) {
      final v = a.next();
      o[i] = b == null ? v : 0.95 * v + 0.31 * b.next();
    }
    return o;
  }

  final g = Float64List(steps);
  Float64List crash(int k, List<List<double>> levels, List<double> hold) {
    final x = noise(k), o = Float64List(n);
    for (var b = 0; b < _slamBands.length; b++) {
      for (var i = 0; i < steps; i++) {
        var v = _along(tone.crashAt, levels[b], u[i]);
        v += (hold[b] - v) * held[i];
        g[i] = _lin(v + 1.5 * harder);
      }
      _slamBand(x, o, _slamBands[b], _slamBandQ, g, sr);
    }
    if (k == 1) {
      for (final (times, level) in tone.rings) {
        for (var i = 0; i < steps; i++) {
          final v = -u[i] / 14, h = held[i];
          g[i] = _lin(level + v + (-9 - v) * h);
        }
        _slamBand(x, o, hz * times, 28, g, sr);
      }
    }
    return o;
  }

  final mid = crash(1, tone.crash, tone.crashHold);
  final side = crash(2, tone.wide, tone.wideHold);

  // ---- the low, and all of it through the clip
  final clipL = _SlamClip(tone.knee), clipR = _SlamClip(tone.knee);
  final hard = 1 + 0.12 * harder;
  // (A long kick and a fast one hop less: their note is to be heard first.)
  final last = s.held
      ? 250
      : s.beat < 0.32
      ? 0
      : s.beat < 0.352
      ? 250
      : 999;
  final hops = [
    for (final (at, waves) in tone.hops)
      if (at < last)
        (
          // (Back from the tone's time to that of this beat.)
          at <= _slamHead || beat <= _slamHead + 20
              ? at
              : _slamHead +
                    (at - _slamHead) *
                        (beat - _slamHead) /
                        (_slamBeat - _slamHead),
          1000 * waves / hz,
        ),
  ];
  final topL = _SlamTop(), topR = _SlamTop();
  final tops = Float64List(steps);
  for (var i = 0; i < steps; i++) {
    var v = _along(tone.crashAt, tone.top, u[i]);
    v += (tone.top[8] - v) * held[i];
    tops[i] = math.tan(math.pi * math.min(v, sr * 0.42) / sr);
  }
  // Short ones have air behind them, if the rhythm has not left some already.
  final full = s.sec > 0.95 * s.cut.beats * s.beat;
  final end = short && full ? 0.88 * n : 1.0 * n;
  final close = 0.008 * sr, open = 0.0004 * sr;
  var turn = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i * ms, k = i ~/ _look, f = i % _look / _look;
    var at = u[k] + (u[k + 1] - u[k]) * f;
    if (at > 25) at = 25 + (at - 25) * hurry;
    final h = held[k];
    var drive = _along(tone.lowAt, tone.drive, at) * hard;
    drive += (tone.driveHold - drive) * h;
    final lean = _along(tone.lowAt, tone.lean, at) * (1 - h);
    var phase = turn;
    for (final (from, long) in hops) {
      phase += _slamSmooth((t - from) / long);
    }
    final low = drive * math.sin(2 * math.pi * phase) + lean;
    var pitch = _along(tone.lowAt, tone.ratio, at);
    pitch += (1 - pitch) * h;
    if (s.held && s.bend.points.isNotEmpty) {
      pitch *= math.exp(s.bend.at(t / beat) * math.ln2 / 12);
    }
    turn += hz * pitch / sr;
    turn -= turn.floorToDouble();
    var level = i < open ? i / open : 1.0;
    if (t > beat && !s.held) level *= math.exp((beat - t) / 150);
    if (i > end - close) {
      level *= 1 - _slamSmooth((i - end + close) / close);
    }
    final m = mid[i], d = side[i];
    // (A long one keeps some of its crash whole, over the chopping low.)
    final air = 0.3 * h;
    final top = tops[k] + (tops[k + 1] - tops[k]) * f;
    final l = topL.run(clipL.run(low + m + d) + air * (m + d), top);
    final r = topR.run(clipR.run(low + m - d) + air * (m - d), top);
    mid[i] = (l + r) / 2 * level;
    side[i] = (l - r) / 2 * level;
  }
  _slamFlat(mid, sr);
  // Without the low end of its sides, and behind the low-pass, single peaks
  // stand out over the wall: they would set the level of all of it.
  double most(double x) {
    final a = x.abs();
    if (a <= 0.85) return x;
    final y = 0.85 + 0.15 * (1 - math.exp((0.85 - a) / 0.15));
    return x < 0 ? -y : y;
  }

  final under = 1 - math.exp(-2 * math.pi * 320 / sr);
  var s1 = 0.0, s2 = 0.0;
  for (var i = 0; i < n; i++) {
    var d = side[i];
    s1 += under * (d - s1);
    d -= s1;
    s2 += under * (d - s2);
    d -= s2;
    final l = most(mid[i] + d), r = most(mid[i] - d);
    mid[i] = (l + r) / 2;
    side[i] = (l - r) / 2;
  }
  return finishStrike(mid, side, sr, monoBelow: 50, peak: 0.89 * loud);
}

/// The slam itself.
const _slam = _SlamTone(
  lowAt: [
    0, 10, 22, 34, 46, 56, 64, 72, 82, 95, 110, //
    122, 132, 150, 170, 190, 208, 222, 240, 260, 285, 310,
    330, 350, 368,
  ],
  ratio: [
    2.7, 1.9, 1.25, 1.2, 1.91, 2.17, 2.43, 2.41, 1.74, 1.57, 1.78, //
    1.59, 1.08, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1,
  ],
  drive: [
    0.95, 0.95, 0.85, 0.35, 0.08, 0.09, 0.44, 0.51, 0.63, 0.68, 0.84, //
    0.69, 1.34, 1.31, 2.4, 1.99, 1.71, 0.59, 0.97, 2.4, 2.22, 1.61,
    2.4, 2.4, 2.4,
  ],
  lean: [
    0, 0, 0, 0, 0.1, -0.1, -0.1, 0.01, 0.02, 0.01, 0.1, //
    0.13, 0.28, -0.15, 0.1, 0.1, 0.1, 0.1, 0.03, -0.05, -0.1, -0.08,
    -0.1, -0.1, -0.1,
  ],
  hops: [(183, 1.1), (309, 1)],
  crashAt: [
    0, 8, 18, 30, 45, 60, 80, 105, 135, 165, 195, //
    225, 265, 315, 368,
  ],
  crash: [
    [
      -9.9,
      -14.8,
      -16.9,
      -19.2,
      -26.4,
      -28.5,
      -24.6,
      -20.2,
      -20.9,
      -17.5,
      -14.2, //
      -16.1, -15.1, -9, -5.1,
    ],
    [
      -15.8,
      -20.5,
      -24,
      -26.3,
      -26.5,
      -27.4,
      -27.7,
      -25.8,
      -24.7,
      -20.6,
      -18, //
      -18.1, -19.7, -17.9, -15.2,
    ],
    [
      -20.7,
      -24.8,
      -29,
      -28,
      -26.4,
      -26.9,
      -24.2,
      -23.8,
      -23.6,
      -29.1,
      -33.3, //
      -26.3, -23.8, -27.5, -30.2,
    ],
    [
      -14.7,
      -12.1,
      -13.7,
      -13.4,
      -9.6,
      -15.3,
      -18.1,
      -18.1,
      -16.6,
      -18,
      -27.2, //
      -29.2, -28.9, -37.1, -43.7,
    ],
    [
      -8.3, -7.1, -7.7, -6.8, -7.6, -13.3, -16.3, -15.9, -14, -15.4, -25.5, //
      -31.1, -34.7, -45.7, -48,
    ],
    [
      -13.9,
      -14.8,
      -15.8,
      -15.1,
      -16.2,
      -20.3,
      -25.6,
      -28,
      -27.2,
      -26.5,
      -28.3, //
      -30.5, -34.3, -44.4, -48,
    ],
    [
      -18.1,
      -18.9,
      -18.8,
      -18.1,
      -20.2,
      -25.3,
      -31.4,
      -34.1,
      -38.5,
      -40.6,
      -37.3, //
      -36.1, -36, -39.8, -42.8,
    ],
    [
      -21.4,
      -21.9,
      -22.3,
      -23.1,
      -27.3,
      -34,
      -38.5,
      -39.7,
      -45.8,
      -46.9,
      -42.3, //
      -40.8, -36.6, -33.9, -33.8,
    ],
    [
      -37.1, -36.4, -36.2, -38.6, -43.6, -47.1, -47, -48, -48, -48, -41, //
      -34.5, -30.3, -29.8, -29.9,
    ],
    [
      -45.7, -47.3, -47.9, -48, -48, -48, -48, -48, -48, -44.4, -36.4, //
      -31.2, -28.6, -28.2, -27.6,
    ],
    [
      -47.6, -48, -48, -48, -48, -48, -48, -48, -43.4, -35, -31, //
      -30, -27.1, -23.7, -21.5,
    ],
    [
      -47.4,
      -47.8,
      -47.8,
      -48,
      -48,
      -45.8,
      -44.8,
      -41.8,
      -32.4,
      -24.8,
      -25.9, //
      -29.6, -29.6, -26.4, -23.3,
    ],
  ],
  wide: [
    [
      -11.1,
      -11.3,
      -14.7,
      -15,
      -16.7,
      -23.5,
      -19.8,
      -12.5,
      -12.7,
      -13.2,
      -7.4, //
      -3, -3, -6.2, -12.9,
    ],
    [
      -21.1,
      -23.1,
      -27.7,
      -23.7,
      -19.7,
      -25.8,
      -25.4,
      -22.1,
      -19.4,
      -18.1,
      -18.1, //
      -17.8, -18, -14.5, -13.8,
    ],
    [
      -42.5,
      -42.9,
      -42.2,
      -34.1,
      -25,
      -27.3,
      -27,
      -26.1,
      -24.9,
      -25.8,
      -34.1, //
      -39.9, -38.1, -30.5, -24.8,
    ],
    [
      -33, -33.5, -31.2, -25.9, -22, -19.8, -18.6, -22.7, -29.2, -30, -36.9, //
      -48, -48, -46.8, -42.4,
    ],
    [
      -21.6, -19, -22.2, -24.2, -22.1, -22, -23.2, -25.7, -29.5, -32.3, -41, //
      -48, -48, -48, -48,
    ],
    [
      -29.2,
      -26.6,
      -28.9,
      -31.3,
      -28.4,
      -29.4,
      -34.6,
      -35.1,
      -34.5,
      -35.3,
      -44.3, //
      -48, -48, -48, -47.6,
    ],
    [
      -41.7,
      -37.2,
      -32.9,
      -29.2,
      -26.4,
      -29.4,
      -34.9,
      -36.5,
      -36.3,
      -35,
      -41.4, //
      -48, -48, -43.6, -41,
    ],
    [
      -48,
      -43.9,
      -36.9,
      -30.3,
      -28.3,
      -31.5,
      -34.2,
      -36.4,
      -37.1,
      -34.6,
      -37.9, //
      -44.1, -39.8, -35.3, -35,
    ],
    [
      -47.6,
      -44.3,
      -40.5,
      -36.2,
      -35.2,
      -40.1,
      -43.8,
      -45.3,
      -44.6,
      -37,
      -33.6, //
      -35.5, -33, -31, -30.5,
    ],
    [
      -48, -47, -44.8, -41.6, -40.1, -41.8, -43, -42.4, -40.6, -34, -31.8, //
      -34.8, -33.4, -30.5, -28.5,
    ],
    [
      -48, -48, -45, -38, -32.7, -34.5, -38.8, -36.3, -31.8, -27.8, -28.4, //
      -32, -29.4, -23.2, -19.5,
    ],
    [
      -48,
      -47.3,
      -42.5,
      -32.4,
      -24.4,
      -25.6,
      -32.2,
      -32.4,
      -27.9,
      -27.1,
      -31.2, //
      -34.4, -30.4, -23.4, -19.3,
    ],
  ],
  top: [
    12866, 12010, 9862, 9123, 6312, 6443, 8091, 6634, 4610, 4019, 3199, //
    2214, 2026, 1606, 1568,
  ],
  knee: 0.3,
  crashHold: [
    -19.5,
    -23.7,
    -25.5,
    -17.6,
    -15.1,
    -27.3,
    -37.7,
    -44.1,
    -48,
    -46.8,
    -42.1, //
    -33,
  ],
  wideHold: [
    -12.8, -19.9, -25.6, -27.3, -29.2, -35, -35.9, -36, -42.3, -39, -32, //
    -29.1,
  ],
);

/// The same kick in another tone: the levels of its crash moved per band,
/// dB, and the rest as named.
_SlamTone _slamOther(
  List<double> by, {
  double top = 1,
  double drive = 1,
  double knee = 0.66,
  List<(double, double)> rings = const [],
}) {
  const t = _slam;
  List<List<double>> move(List<List<double>> x) => [
    for (final (b, v) in x.indexed) [for (final y in v) y + by[b]],
  ];
  return _SlamTone(
    lowAt: t.lowAt,
    ratio: t.ratio,
    drive: [for (final v in t.drive) v * drive],
    lean: t.lean,
    hops: t.hops,
    crashAt: t.crashAt,
    crash: move(t.crash),
    wide: move(t.wide),
    crashHold: [for (final (b, v) in t.crashHold.indexed) v + by[b]],
    wideHold: [for (final (b, v) in t.wideHold.indexed) v + by[b]],
    top: [for (final v in t.top) v * top],
    driveHold: t.driveHold * drive,
    rings: rings,
    knee: knee,
  );
}

/// The crash rings on the note and its fifth.
final _slamRing = _slamOther(
  const [0, 0, -3, -6, -8, -8, -6, -4, -3, 0, 0, 0],
  rings: const [
    (8, -13),
    (12, -14),
    (16, -13),
    (24, -15),
    (32, -17),
    (48, -20),
  ],
);

/// Darker: a heavy door, and more of the low.
final _slamDark = _slamOther(
  const [0, 1, 3, 3, 0, -4, -8, -10, -12, -12, -12, -12],
  top: 0.4,
  drive: 1.15,
);

/// Harder: more crash and a harder wall.
final _slamHard = _slamOther(
  const [2, 2, 2, 2, 3, 4, 5, 5, 4, 3, 3, 3],
  top: 1.5,
  drive: 1.3,
  knee: 0.85,
);

/// The lowest note it stands on, Hz.
const _slamLowest = 34.65;

Float32List _slamHit(BeatStrike s) {
  s.check();
  final (tone, loud) = switch (s.variation % 4) {
    1 => (_slamRing, 1.0),
    2 => (_slamDark, 0.975),
    3 => (_slamHard, 0.905),
    _ => (_slam, 1.0),
  };
  final hz =
      foldHome(s.homeHz, lowest: _slamLowest) *
      math.exp(s.interval * math.ln2 / 12);
  return _slamStrike(s, tone, hz: hz, loud: loud);
}

// (A press that stamps.)
final _slamGrooves = [
  KickGroove(
    'slam_press',
    [
      _floor,
      [
        ..._on([0, 4, 8]),
        ..._cut([12, 14], 2),
      ],
      _floor,
      [
        ..._cut([0], 2),
        ..._cut([2], 2, tone: 1),
        ..._on([4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12], 2),
        ..._cut([14], 2, tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._on([12], tone: 3),
      ],
      [
        ..._on([0]),
        _long(4, 3),
      ],
      [
        ..._cut([8], 2, tone: 1),
        ..._cut([12], 2, tone: 3),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._cut([8, 10], 2),
        ..._cut([12, 14], 2, tone: 1),
      ],
    ],
    bigFills: [
      [_long(0, 4)],
      [
        ..._on([0]),
        ..._cut([4], 2, tone: 3),
      ],
      [
        ..._on([0, 4]),
        _long(8, 2, tone: 2),
      ],
    ],
  ),
  KickGroove(
    'slam_twin',
    [
      [
        ..._cut([0, 2], 2),
        ..._on([4, 8, 12]),
      ],
      _floor,
      [
        ..._cut([0, 2], 2),
        ..._on([4, 8, 12]),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12, 14], 2, tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._cut([0, 2], 2),
        ..._on([4], tone: 1),
        _long(8, 2),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8, 10], 2, tone: 1),
        ..._on([12]),
      ],
      [
        ..._on([0]),
        ..._on([4], tone: 3),
      ],
    ],
    bigFills: [
      [_long(0, 2), _long(8, 2, tone: 2)],
      _cut([0, 4], 2),
      [
        ..._cut([8, 10], 2),
        ..._on([12], tone: 3),
      ],
    ],
  ),
  KickGroove(
    'slam_shutter',
    [
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 1.25),
        ..._on([12]),
      ],
      _floor,
      [
        ..._on([0]),
        ..._cut([4], 2.5),
        ..._cut([7], 0.85, tone: 1),
        ..._cut([8], 2.5),
        ..._cut([11], 0.85, tone: 1),
        ..._cut([12, 14], 1.25),
      ],
    ],
    smallFills: [
      [
        ..._on([0, 4]),
        ..._cut([8, 10, 12, 14], 1.25),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 1.25, tone: 1),
        _long(8, 2),
      ],
      [
        ..._cut([0], 2),
        ..._cut([4, 8, 12], 1.25, tone: 3),
      ],
    ],
    bigFills: [
      [_long(0, 3, tone: 2)],
      [
        ..._cut([0], 2),
        ..._cut([4], 1.25, tone: 3),
      ],
      [
        ..._cut([8, 10], 1.25),
        ..._cut([12, 13, 14], 0.85),
      ],
    ],
  ),
];

final _slamKick = KickFlavor(
  id: 'industrial_slam',
  label: 'Slam',
  help: 'A wide crash of metal, then a rough low that swells to the next kick.',
  bpm: _bpm,
  // For a loud song with little singing.
  fit: (f) => 0.51 + 0.07 * f.energy + 0.04 * (1 - f.vocals),
  strike: _slamHit,
  lowest: _slamLowest,
  variations: 4,
  // (Its low is at its loudest where the next hit comes: without one it dies
  // away.)
  len: const KickLen(most: 1, rest: 1.5, tap: 1, fill: 0.7, stopFade: 0.1),
  mix: _mix,
  guest: true,
  gainDb: -1.7,
  grooves: _slamGrooves,
  hardness: 0.6,
);

// ---- the grind: a wide crash of clipped noise, then a low that grinds.
// Some steady tones ring in the crash.

/// The bands of the noise, Hz.
const _grindBands = <double>[
  200, 300, 440, 630, 880, 1250, 1770, 2500, 3500, 5000, 7100, //
  10000, 14500,
];

/// All times are written for this kick beat, ms. The crash (up to
/// [_grindCrash]) always takes as long as written, the rest goes with the
/// beat.
const _grindBeat = 375.0, _grindCrash = 140.0;

/// The lowest note of its home octave: D.
const _grindLowest = 36.7;

/// The metal rings within half an octave of this, on a tone of the bar.
const _grindRing = 1437.0;

/// Its tones: semitones over the ringing note where that is the note of the
/// bar, the same where it is the fifth, and how loud, dB. The octave, the
/// fifths and the root are in key, the pair at the top beats a little, the two
/// highest are what makes it metal.
const _grindTones = <(double, double, double)>[
  (0, 0, 0), (0.1, 0.1, -5), (-5, -7, -5), (-12, -12, -6), (-17, -19, -8), //
  (7.02, 5.02, -7), (9.3, 9.3, -9), (14.35, 14.35, -10),
];

/// The one that is struck: the third of them stands out at first, by this much
/// (its amplitude), and is back in the crash after some ms.
const _grindStruck = 2, _grindStruckBy = 2.0, _grindStruckMs = 16.0;

/// Moments of the noise and the ring, ms, and those of the low wave.
const _grindAt = <double>[
  0, 6, 18, 40, 70, 100, 125, 142, 170, 210, 250, //
  290, 330, 365, 380,
];
const _grindLowAt = <double>[
  0, 20, 38, 52, 72, 92, 115, 140, 165, 190, 215, //
  240, 270, 300, 330, 360, 380, 400,
];

/// The way of the low wave down to its note and once around it: ms after the
/// hit, semitones. From 182 ms on it is home.
const _grindFallAt = <double>[0, 8, 20, 36, 60, 86, 100, 122, 140, 162, 182];
const _grindFall = <double>[22, 13, 5.5, 1.2, 0, 3, 0.8, -0.8, -2.2, 0.9, 0];

/// How the thump comes and goes, ms and share.
const _grindThumpAt = <double>[0, 3, 22, 44, 64];
const _grindThump = <double>[0.6, 1, 0.9, 0.35, 0];

/// One tone of the kick.
class _GrindTone {
  /// The noise in front of the clip: one list per band of [_grindBands], its
  /// level at each of [_grindAt], dB.
  final List<List<double>> bed;

  /// The metal tones there, all of them, dB.
  final List<double> ring;

  /// The low wave in front of the clip at each of [_grindLowAt] (1 just
  /// touches it), and how far it leans to one side.
  final List<double> low, lean;

  /// How much of the noise goes around the clip once the crash is over (0 to
  /// 1): that part does not wait for the low wave.
  final double around;

  /// How uneven the low wave is from turn to turn: its pitch (turns), its
  /// height and its lean (shares).
  final double wander, uneven;

  /// How loud the noise on the sides is against that in the middle: up to
  /// 700 Hz and over it.
  final double wideLow, wide;

  /// How fast the flat tops sink, Hz (4 Hz more than written).
  final double droop;

  /// How high the low wave stands behind the first clip, against the crash: the
  /// noise that goes around it has the rest of the way for itself.
  final double height;

  /// How much of the noise behind the crash waits for its place on the low wave
  /// (0 to 1), and where that is, turns before the wave crosses the middle.
  final double chop, ahead;

  /// The deep thump in front of the crash, behind the first clip.
  final double thump;

  /// Semitones the ring is moved by (0, or to a fifth: 7 or -5), and what the
  /// highs get on top, dB: nothing at 600 Hz, this much at 4 kHz, with a
  /// straight line between.
  final double tune, tilt;

  /// How far all of it is driven into the last clip: it makes the tones equally
  /// loud.
  final double push;

  /// The long kick: the noise by band, the ring, the low wave.
  final List<double> bedHold;
  final double ringHold, lowHold;
  final int seed;

  const _GrindTone({
    required this.bed,
    required this.ring,
    required this.low,
    required this.lean,
    required this.around,
    required this.wander,
    required this.uneven,
    required this.wideLow,
    required this.wide,
    required this.droop,
    required this.height,
    required this.chop,
    required this.ahead,
    this.thump = 0,
    required this.bedHold,
    required this.ringHold,
    required this.lowHold,
    this.tune = 0,
    this.tilt = 0,
    this.push = 1.08,
    this.seed = 1,
  });

  /// The same kick with some of it changed.
  _GrindTone but({
    double tune = 0,
    double tilt = 0,
    double ringBy = 0,
    double bodyBy = 0,
    double drive = 1,
    double push = 1.08,
    int? seed,
  }) => _GrindTone(
    // (The crash is over at the seventh moment.)
    bed: [
      for (final b in bed)
        [for (final (i, v) in b.indexed) i < 7 ? v : v + bodyBy],
    ],
    ring: [for (final v in ring) v + ringBy],
    low: [for (final (i, v) in low.indexed) i < 5 ? v : v * drive],
    lean: lean,
    around: around,
    wander: wander,
    uneven: uneven,
    wideLow: wideLow,
    wide: wide,
    droop: droop,
    height: height,
    chop: chop,
    ahead: ahead,
    thump: thump,
    bedHold: [for (final v in bedHold) v + bodyBy / 2],
    ringHold: ringHold + ringBy / 2,
    lowHold: lowHold * drive,
    tune: tune,
    tilt: tilt,
    push: push,
    seed: seed ?? this.seed,
  );
}

/// Strikes the kick.
Float32List _grindStrike(BeatStrike s, _GrindTone tone) {
  s.check();
  final n = s.frames, sr = s.sr, ms = 1000 / sr;
  final beat = s.beat * 1000, harder = s.stepUp.clamp(0, 2).toDouble();
  final home = foldHome(s.homeHz, lowest: _grindLowest);
  final note = home * math.pow(2, s.interval / 12);
  // A kick before a close one is the same kick with a shorter crash, and it
  // is over a little before the next: short ones have air behind them.
  final room = s.cut.beats * beat, short = !s.held && s.cut.beats < 0.9;
  final squeeze = short ? (0.42 + 0.0017 * room).clamp(0.45, 0.8) : 1.0;
  final until = short ? 0.88 * math.min(room, n * ms) : 1e9;

  // The tone's own time of a moment.
  double model(double t) {
    if (t <= _grindCrash || short) return t / squeeze;
    if (t >= beat && !s.held) return _grindBeat + t - beat;
    return _grindCrash +
        (t - _grindCrash) *
            (_grindBeat - _grindCrash) /
            math.max(20, beat - _grindCrash);
  }

  final steps = n ~/ _look + 3;
  final at = Float64List(steps), held = Float64List(steps);
  for (var j = 0; j < steps; j++) {
    final t = j * _look * ms;
    at[j] = model(t);
    // A long one is on its steady sound when its first beat is over.
    if (s.held) held[j] = ((t / beat - 0.55) / 0.4).clamp(0.0, 1.0);
  }
  double shut(double t) => ((until - t) / 9).clamp(0.0, 1.0);

  // ---- the noise, middle and side
  double level(int k, int j) {
    var v = _along(_grindAt, tone.bed[k], at[j]);
    if (at[j] > 380) v -= (at[j] - 380) * 2.5;
    v += (tone.bedHold[k] - v) * held[j];
    final hz = _grindBands[k];
    if (tone.tilt != 0) {
      v += tone.tilt * (math.log(hz / 600) / 1.897).clamp(0.0, 1.4);
    }
    return v + 1.5 * harder;
  }

  final mid = _bandNoise(_grindBands, n, sr, tone.seed, s.take, level);
  final wl = 20 * math.log(tone.wideLow) / math.ln10;
  final wh = 20 * math.log(tone.wide) / math.ln10;
  final side = _bandNoise(
    _grindBands,
    n,
    sr,
    tone.seed + 71,
    s.take,
    (k, j) => level(k, j) + (_grindBands[k] < 700 ? wl : wh),
  );

  // ---- the metal: on the note of the bar, wherever the low wave goes
  final ring = Float64List(steps);
  for (var j = 0; j < steps; j++) {
    var v = _along(_grindAt, tone.ring, at[j]);
    if (at[j] > 380) v -= (at[j] - 380) * 0.5;
    v += (tone.ringHold - v) * held[j] + harder;
    ring[j] = _lin(v);
  }
  final struck = Float64List(steps);
  for (var j = 0; j < steps; j++) {
    struck[j] = _grindStruckBy * math.exp(-at[j] / _grindStruckMs);
  }
  final metal =
      foldHome(home, lowest: _grindRing / math.sqrt2) *
      math.pow(2, tone.tune / 12);
  for (final (i, (root, fifth, db)) in _grindTones.indexed) {
    final semis = tone.tune == 0 ? root : fifth;
    final hz = metal * math.pow(2, semis / 12);
    if (hz > 0.45 * sr) continue;
    final w = 2 * math.pi * hz / sr, c = 2 * math.cos(w);
    // Every tone starts somewhere else and stands a little to one side.
    final p = 2.4 * i * i + 1.9, a = _lin(db);
    final l = a * (i.isEven ? 1 : 0.55), r = a * (i.isEven ? 0.55 : 1);
    final first = i == _grindStruck ? 1.0 : 0.0;
    var y1 = math.sin(p - w), y2 = math.sin(p - 2 * w);
    for (var q = 0; q < n; q++) {
      final y = c * y1 - y2;
      y2 = y1;
      y1 = y;
      final k = q ~/ _look;
      final g = q % _look / _look;
      final v =
          y *
          (ring[k] +
              (ring[k + 1] - ring[k]) * g +
              first * (struck[k] + (struck[k + 1] - struck[k]) * g));
      mid[q] += v * (l + r) / 2;
      side[q] += v * (l - r) / 2;
    }
  }

  // ---- the low wave, and all of it through the clip
  final cl = _RoundClip(), cr = _RoundClip();
  final cl2 = _RoundClip(), cr2 = _RoundClip();
  final drop = math.exp(-2 * math.pi * (tone.droop + 4) / sr);
  final hard = 1 + 0.15 * harder;
  var turn = 0.0, mx = 0.0, my = 0.0, sx = 0.0, sy = 0.0;
  double pitch(double t, double u) {
    var v = s.interval == 0 || u > 60
        ? _along(_grindFallAt, _grindFall, u)
        : _along(_grindFallAt, _grindFall, u) *
              (1 - s.interval / 30).clamp(0.0, 1.0);
    if (s.held) v *= 1 - ((t / beat - 0.4) / 0.2).clamp(0.0, 1.0);
    v += s.bend.points.isEmpty ? 0 : s.bend.at(t / beat);
    return note * math.exp(v * math.ln2 / 12);
  }

  var f = pitch(0, 0), step = 0.0;
  var round = 0.0;
  final low = Float64List(steps), lean = Float64List(steps);
  final away = Float64List(steps), tall = Float64List(steps);
  final thump = Float64List(steps), wait = Float64List(steps);
  for (var j = 0; j < steps; j++) {
    final asked = _along(_grindLowAt, tone.low, at[j]);
    low[j] = (asked + (tone.lowHold - asked) * held[j]) * hard;
    if (!s.held && at[j] > 400) low[j] *= math.exp((400 - at[j]) / 70);
    lean[j] = _along(_grindLowAt, tone.lean, at[j]) * (1 - held[j]);
    away[j] = tone.around * ((at[j] - 110) / 40).clamp(0.0, 1.0);
    wait[j] = tone.chop * ((at[j] - 110) / 40).clamp(0.0, 1.0);
    tall[j] = 1 - (1 - tone.height) * ((at[j] - 80) / 40).clamp(0.0, 1.0);
    thump[j] =
        tone.thump *
        (short ? 1.2 : 1) *
        _along(_grindThumpAt, _grindThump, at[j]);
  }
  for (var i = 0; i < n; i++) {
    final j = i ~/ _look;
    if (i % _look == 0) {
      final to = pitch((j + 1) * _look * ms, at[j + 1]);
      f = pitch(j * _look * ms, at[j]);
      step = (to - f) / _look;
      // Uneven once the kick is on its note, half as much in a long one.
      round = ((at[j] - 150) / 40).clamp(0.0, 1.0) * (1 - 0.6 * held[j]);
      if (short) round = 0;
    }
    final g = i % _look / _look;
    // It repeats after three turns of the wave, so its middle is the note.
    final slow = 2 * math.pi * turn / 3;
    final a = math.sin(slow + 0.9), b = math.sin(2 * slow + 2.2);
    final p = 2 * math.pi * (turn + round * tone.wander * (0.12 * a + b));
    final u = 1 + round * tone.uneven * b;
    double now(Float64List x) => x[j] + (x[j + 1] - x[j]) * g;
    final d = now(low), aw = now(away);
    final v = d * u * math.sin(p) + now(lean) + round * tone.uneven * 0.8 * a;
    turn += f / sr;
    f += step;
    final gate = shut(i * ms);
    final at2 = math.cos(p + 2 * math.pi * tone.ahead);
    final open = 1 - now(wait) * (1 - at2 * at2);
    final m = mid[i] * open, q = side[i] * open, through = 1 - aw;
    final h = now(tall), knock = now(thump) * math.sin(2 * math.pi * turn);
    final loud = gate * tone.push;
    double both(_RoundClip one, _RoundClip two, double noise) =>
        two.run((h * one.run(v + noise * through) + knock + aw * noise) * loud);
    final l = both(cl, cl2, m + q), r = both(cr, cr2, m - q);
    final mm = (l + r) / 2, ss = (l - r) / 2;
    my = mm - mx + drop * my;
    mx = mm;
    sy = ss - sx + drop * sy;
    sx = ss;
    mid[i] = my;
    side[i] = sy;
  }
  // A kick that is cut ends in the middle of its low wave. What that leaves on
  // one side goes out as one slow wave under all of it, and the filter every
  // strike ends with is made up for (its share is in the drop already).
  final long = math.min(n, (math.min(until, n * ms) * sr / 1000).round());
  final close = math.min(n, (0.002 * sr).round());
  double end(int i) => math.min(1, (n - 1 - i) / close);
  double slow(int i) => 1 - math.cos(2 * math.pi * i / long);
  var sum = 0.0, by = 1e-9;
  for (var i = 0; i < n; i++) {
    sum += mid[i] * end(i);
    if (i < long) by += slow(i) * end(i);
  }
  final off = sum / by, back = 1 - math.exp(-2 * math.pi * 4 / sr);
  sum = 0;
  for (var i = 0; i < n; i++) {
    final v = i < long ? mid[i] - off * slow(i) : mid[i];
    mid[i] = v + back * sum;
    sum += v;
  }
  return finishStrike(mid, side, sr, monoBelow: 140);
}

/// The typical one.
const _grindMain = _GrindTone(
  bed: [
    [
      -52,
      -63.3,
      -62.1,
      -60.7,
      -63,
      -58.6,
      -37.5,
      -19.7,
      -19.5,
      -18.7,
      -12.5, //
      -10.1, -12.2, -16.5, -35.2,
    ],
    [
      -58.6,
      -60.8,
      -63.7,
      -53.9,
      -60.2,
      -59.8,
      -47.9,
      -37.3,
      -27,
      -41.2,
      -75, //
      -50.5, -50.7, -55, -55.4,
    ],
    [
      -45.8,
      -42.4,
      -35.3,
      -21.2,
      -16.1,
      -13.5,
      -18.4,
      -22.5,
      -30.6,
      -27.4,
      -33.3, //
      -27.4, -29.5, -48, -56.8,
    ],
    [
      -46.1,
      -32.8,
      -12.6,
      -9.8,
      -20.6,
      -33.9,
      -33.3,
      -25.3,
      -27,
      -20.8,
      -20.1, //
      -12.4, -22.8, -46.5, -40.6,
    ],
    [
      -1.4, -19, -8, -12.1, -34.8, -47.4, -45, -42.9, -48.4, -52.1, -45.5, //
      -38.5, -34.9, -37.4, -45.6,
    ],
    [
      3.9, 3.8, -3.7, -6.5, -9.3, -14, -13.5, -16.7, -15.2, -18.4, -19, //
      -14.1, -23.3, -42.2, -47.3,
    ],
    [
      1.1, -1.7, -7.5, -8.2, -11.9, -13.1, -13.1, -17.3, -15.1, -9.5, -13.3, //
      -16.4, -16.4, -41.8, -46.1,
    ],
    [
      -1.9, -7.1, -19, -25.6, -32.2, -34, -33, -45.9, -50, -44.4, -41.6, //
      -30, -20.8, -33.1, -52.4,
    ],
    [
      -2, -2, -8.4, -11.1, -13.9, -16.9, -17.3, -25, -20.7, -16.4, -26.1, //
      -23.7, -15.2, -39.6, -55.4,
    ],
    [
      -26.9,
      -14.5,
      -9.6,
      -12.6,
      -15.6,
      -16.8,
      -17.9,
      -31.4,
      -21.1,
      -16.9,
      -25, //
      -22.1, -12.3, -48.2, -62.7,
    ],
    [
      -37.5,
      -35.8,
      -34.5,
      -37.6,
      -34.5,
      -25.2,
      -19.4,
      -37.3,
      -39.9,
      -30.4,
      -30.8, //
      -27.5, -22.9, -35, -52.2,
    ],
    [
      -2, -10.8, -18.3, -25, -22.6, -24.6, -28.7, -50.1, -48, -40.5, -43.1, //
      -37.5, -26.2, -29.3, -52.6,
    ],
    [
      -2, -2, -2, -7.4, -9.1, -12.9, -13.5, -34.4, -28.6, -20.3, -22.5, //
      -21.3, -18.9, -43.4, -61.4,
    ],
  ],
  ring: [
    -9, -7, -7, -12, -17, -24, -27, -29, -29, -28, -27, //
    -25, -25, -40, -50,
  ],
  low: [
    0.02, 0.02, 0.04, 0.15, 0.03, 0.57, 0.8, 1.01, 1.18, 1.53, 1.09, //
    1.35, 2.15, 1.09, 1.28, 1.47, 1.31, 0.1,
  ],
  lean: [
    0, 0, 0, 0, 0, -0.15, -0.03, 0.06, 0.17, 0.29, 0.35, //
    0.35, 0.25, 0.28, 0.35, 0.25, -0.25, -0.28,
  ],
  around: 0,
  wander: 0.022,
  uneven: 0.2,
  wideLow: 0.81,
  wide: 0.94,
  droop: 5,
  height: 0.73,
  chop: 0.54,
  ahead: 0.3,
  thump: 1.25,
  bedHold: [
    -12.2, -32.8, -28.1, -16.8, -35.9, -13, -9.3, -23.3, -14.6, -16.1, -26.6, //
    -31.7, -20.4,
  ],
  ringHold: -20,
  lowHold: 1.4,
  seed: 2741,
);

/// The typical one, the ring a fifth up, the crash dark and low, and a harder
/// one.
final _grindAll = <_GrindTone>[
  _grindMain,
  _grindMain.but(tune: 7, ringBy: 10, tilt: 2, push: 1.08, seed: 77),
  _grindMain.but(tune: -5, ringBy: 9, tilt: -7, push: 1.3, seed: 303),
  _grindMain.but(
    ringBy: 4,
    bodyBy: 5,
    drive: 1.35,
    tilt: 1,
    push: 0.98,
    seed: 512,
  ),
];

// (A machine that is switched, never swung.)
final _grindGrooves = [
  KickGroove(
    'grind_piston',
    [
      _on([0, 4, 8, 12]),
      [
        ..._on([0, 4, 8]),
        ..._cut([12], 2),
        ..._cut([14], 2, tone: 1),
      ],
      _on([0, 4, 8, 12]),
      [
        ..._cut([0, 4, 8], 2), //
        ..._cut([10, 11], 1),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 1, tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._cut([12, 13, 14, 15], 1, tone: 1),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 10, 12], 2, tone: 2),
        ..._cut([14, 15], 1),
      ],
      [
        ..._on([0, 4, 8]),
        ..._cut([12], 2, tone: 3),
        ..._cut([14, 14.5, 15, 15.5], 0.5),
      ],
    ],
    bigFills: [
      [
        ..._on([0, 4]),
        ..._cut([8, 12], 1),
      ],
      [
        ..._cut([0, 2, 4], 2),
        ..._cut([8], 2, tone: 3),
        ..._cut([10, 11, 12, 14], 1),
      ],
      [
        ..._on([0, 4]),
        _long(8, 2),
      ],
    ],
  ),
  KickGroove(
    'grind_mill',
    [
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6], 2, tone: 1),
        ..._on([8, 12]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4, 8, 12]),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6], 2, tone: 1),
        ..._on([8, 12]),
      ],
      [
        ..._on([0]), //
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._cut([8, 10], 1.5, tone: 1),
        ..._cut([12, 14], 1),
      ],
    ],
    smallFills: [
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._cut([8, 9, 10, 11], 1, tone: 1),
        ..._on([12]),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 1.5),
        ..._cut([12, 13, 14], 1, tone: 3),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8, 10, 12, 14], 1.5, tone: 2),
      ],
    ],
    bigFills: [
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8], 2, tone: 3),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._cut([8, 10, 11, 12, 14], 1, tone: 1),
      ],
      [
        ..._on([0, 4]),
        _long(8, 2, bend: KickBend.dive),
      ],
    ],
  ),
  KickGroove(
    'grind_shutter',
    [
      _on([0, 4, 8, 12]),
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 1.5),
        ..._cut([12, 14], 1.5, tone: 1),
      ],
      _on([0, 4, 8, 12]),
      [
        ..._cut([0, 2], 1.5), //
        ..._cut([4], 2.5, tone: 3),
        ..._cut([8], 1.5),
        ..._cut([10, 11, 12, 14], 0.75),
      ],
    ],
    smallFills: [
      [
        ..._on([0, 4]),
        ..._cut([8, 9.5, 11], 1.25, tone: 1),
        ..._cut([12, 13, 14, 15], 0.75),
      ],
      [
        ..._cut([0, 2, 4, 6], 1.5),
        ..._cut([8, 10], 1.5, tone: 2),
        ..._on([12]),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6, 8], 1.5),
        ..._cut([10, 11, 12, 13, 14], 0.75, tone: 3),
      ],
    ],
    bigFills: [
      [
        ..._cut([0, 2], 1.5),
        ..._cut([4], 2.5, tone: 1),
      ],
      [
        ..._cut([0, 4], 2.5),
        ..._cut([8, 10, 11, 12, 13, 14, 15], 0.75),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 1.5, tone: 3),
        ..._cut([12, 14], 0.75),
      ],
    ],
  ),
];

final _grindKick = KickFlavor(
  id: 'industrial_grind',
  label: 'Grind',
  help: 'A wide metal crash, then a rough low that grinds up to the next kick.',
  bpm: _bpm,
  // For a full song with little singing.
  fit: (f) => 0.51 + 0.06 * f.energy + 0.05 * (1 - f.vocals),
  strike: (s) =>
      _grindStrike(s, _grindAll[s.variation.clamp(0, _grindAll.length - 1)]),
  lowest: _grindLowest,
  variations: _grindAll.length,
  // Behind its beat there is only a quiet low left.
  len: const KickLen(most: 1.5, rest: 1, tap: 1, fill: 0.7, stopFade: 0.06),
  mix: _mix,
  guest: true,
  gainDb: 0,
  hardness: 0.6,
  grooves: _grindGrooves,
);

// ---- the pipe: it rings on over the whole beat, and its low comes twice: a
// solid thump on the 1, and a clipped surge on the half beat. Its strongest
// tone stands on the note of the bar or on its fifth, whichever is nearer to
// where it sounds best; the others keep their distance to it. Part of the ring
// goes around the clip, so that it stays clear while the low is loud.

/// The bands of the noise, Hz.
const _pipeBands = <double>[
  210, 315, 450, 640, 900, 1250, 1770, 2500, 3500, 5000, 7100, //
  10000, 14500,
];

/// All times are ms at this kick beat. The surge is always on the half beat;
/// what is before [_pipeCrash] takes as long as written, the rest stretches.
const _pipeBeat = 375.0, _pipeCrash = 60.0;

/// The lowest note of its home octave: C sharp.
const _pipeLowest = 34.65;

/// Where the strongest tone of the pipe sounds best, Hz.
const _pipeRing = 1346.0;

/// The tones of the pipe: semitones over the strongest one, how loud, dB, and
/// which way of [_PipeTone.ring] they go: 0 the strongest, 1 the round one
/// under it, 2 the body, 3 the thin ones on top. The pairs beat slowly; a long
/// kick leaves the second of a pair out (true).
const _pipeTones = <(double, double, int, bool)>[
  (0, 0, 0, false), (0.09, -6, 0, true), //
  (-9, 0, 1, false), (-9.3, -3, 1, true), (-8.74, -3, 1, true), //
  (-7, -9, 1, false), //
  (-24, 0, 2, false), (-24.35, -2, 2, true), //
  (5.92, 0, 3, false), (12.49, -7, 3, false), (15.17, -9, 3, false), //
  (18.63, -8, 3, false), (22.5, -5, 3, false), (25.4, -11, 3, false), //
  (28.03, -15, 3, false),
];

/// One more tone of the body: the chord under the strongest one is another one
/// when that stands on the note than when it stands on the fifth.
const _pipeUnderNote = -17.0, _pipeUnderFifth = -19.0;

/// Moments of the noise and the ring, ms, and those of the low wave.
const _pipeAt = <double>[
  0, 8, 25, 55, 95, 140, 178, 192, 220, 265, 315, //
  370, 450, 540,
];
const _pipeLowAt = <double>[
  0, 18, 40, 62, 90, 120, 150, 174, 187, 198, 212, //
  235, 265, 300, 335, 365, 385, 410, 450, 495, 540,
];

/// The way of the low wave down to its note: ms, semitones.
const _pipeFallAt = <double>[0, 5, 12, 25, 45, 75, 110, 145, 175];
const _pipeFall = <double>[27, 19, 13, 8.5, 5.2, 3, 1.5, 0.5, 0];

/// How the thump on the 1 comes and goes, ms and share.
const _pipeThumpAt = <double>[0, 3, 48, 80, 125, 160, 187];
const _pipeThump = <double>[0.7, 1, 0.95, 0.62, 0.5, 0.35, 0];

/// Behind the first clip there is a hole in the noise around here, Hz: the
/// ring of the pipe is over and its hiss has not begun.
const _pipeHole = 1850.0;

/// One tone of the kick.
class _PipeTone {
  /// The noise: one list per band of [_pipeBands], its level at each of
  /// [_pipeAt], dB.
  final List<List<double>> bed;

  /// The ring, four ways ([_pipeTones]), dB.
  final List<List<double>> ring;

  /// The surge of the low wave in front of the clip at each of [_pipeLowAt] (1
  /// just touches it), and the thump under the crash, behind the first clip.
  final List<double> low;
  final double thump;

  /// How much of the noise goes around all clips once the crash is over, so
  /// that the low never opens and shuts it, and how much of the ring goes
  /// around the first one (0 to 1).
  final double around, clear;

  /// How uneven the low wave is from turn to turn: its pitch (turns), its
  /// height and its lean (shares).
  final double wander, uneven;

  /// How loud the noise on the sides is against that in the middle: up to
  /// 700 Hz and over it.
  final double wideLow, wide;

  /// How high all of it stands behind the first clip, and how deep the hole
  /// at [_pipeHole] is there, dB.
  final double height, hole;

  /// Where the pipe sounds best against [_pipeRing], semitones, and whether
  /// its strongest tone stands at the second of its two places.
  final double aim;
  final bool other;

  /// What the highs get on top, dB: at 600 Hz nothing, this much at 4 kHz,
  /// with a straight line between.
  final double tilt;

  /// The long kick: the noise by band, the four ways of the ring, the low
  /// wave.
  final List<double> bedHold, ringHold;
  final double lowHold;
  final int seed;

  const _PipeTone({
    required this.bed,
    required this.ring,
    required this.low,
    required this.thump,
    required this.around,
    required this.clear,
    required this.wander,
    required this.uneven,
    required this.wideLow,
    required this.wide,
    required this.height,
    required this.hole,
    required this.bedHold,
    required this.ringHold,
    required this.lowHold,
    this.aim = 0,
    this.other = false,
    this.tilt = 0,
    this.seed = 1,
  });

  /// The same kick with some of it changed.
  _PipeTone but({
    double aim = 0,
    bool other = false,
    double tilt = 0,
    double ringBy = 0,
    double bedBy = 0,
    double drive = 1,
    double? thump,
    int? seed,
  }) => _PipeTone(
    bed: [
      for (final b in bed) [for (final v in b) v + bedBy],
    ],
    ring: [
      for (final r in ring) [for (final v in r) v + ringBy],
    ],
    low: [for (final v in low) v * drive],
    thump: thump ?? this.thump,
    around: around,
    clear: clear,
    wander: wander,
    uneven: uneven,
    wideLow: wideLow,
    wide: wide,
    height: height,
    hole: hole,
    bedHold: [for (final v in bedHold) v + bedBy],
    ringHold: [for (final v in ringHold) v + ringBy],
    lowHold: lowHold * drive,
    aim: aim,
    other: other,
    tilt: tilt,
    seed: seed ?? this.seed,
  );
}

/// How hard the whole kick goes into the last clip.
const _pipeLast = 1.3;

/// How much softer its noise is where a voice is strongest, dB.
const _pipeRoom = 3.0;

/// A hole in a sound: [db] deep around [hz].
class _PipeDip {
  final double b0, b1, b2, a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;
  _PipeDip._(this.b0, this.b1, this.b2, this.a2);
  factory _PipeDip(double hz, double db, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / 1.6;
    final a = math.pow(10, -db / 40), n = 1 + al / a;
    return _PipeDip._(
      (1 + al * a) / n,
      -2 * math.cos(w) / n,
      (1 - al * a) / n,
      (1 - al / a) / n,
    );
  }
  double run(double x) {
    final y = b0 * x + b1 * (_x1 - _y1) + b2 * _x2 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    return _y1 = y;
  }
}

/// Where the strongest tone of the pipe stands over the note [home], and
/// whether that is the fifth.
(double, bool) _pipeMain(double home, _PipeTone tone) {
  final aim = _pipeRing * math.pow(2, tone.aim / 12);
  double near(double hz) => foldHome(hz, lowest: aim / math.sqrt2);
  final a = near(home), b = near(home * math.pow(2, 7 / 12));
  final onFifth =
      (math.log(b / aim).abs() < math.log(a / aim).abs()) != tone.other;
  return (onFifth ? b : a, onFifth);
}

/// A short kick ends in the middle of its low wave: what that leaves on one
/// side ([finishStrike] takes only a part of it) goes out as one slow wave
/// under its first [long] samples.
void _pipeLevel(Float64List x, int long, int sr) {
  double bump(int i) => i < long ? 1 - math.cos(2 * math.pi * i / long) : 0;
  final n = x.length;
  final by = _passed(n, sr, (i) => x[i]) / _passed(n, sr, bump);
  for (var i = 0; i < long; i++) {
    x[i] -= by * bump(i);
  }
}

/// Strikes the kick.
Float32List _pipeStrike(BeatStrike s, _PipeTone tone) {
  s.check();
  final n = s.frames, sr = s.sr, ms = 1000 / sr;
  final beat = s.beat * 1000, harder = s.stepUp.clamp(0, 2).toDouble();
  final home = foldHome(s.homeHz, lowest: _pipeLowest);
  final note = home * math.pow(2, s.interval / 12);
  // A kick before a close one is the same kick over a little before the next:
  // short ones have air behind them.
  final room = s.cut.beats * beat, short = !s.held && s.cut.beats < 0.9;
  final until = short ? 0.88 * math.min(room, n * ms) : 1e9;

  // Where more than half a beat of it is heard, only its low stops there and
  // the pipe rings on up to the next kick.
  final rings = short && n * ms > 0.75 * beat;

  // The tone's own time of a moment: its half beat is always this one's.
  double moment(double t) {
    final half = beat / 2;
    if (t <= _pipeCrash) return t;
    if (t <= half) {
      return _pipeCrash +
          (t - _pipeCrash) *
              (_pipeBeat / 2 - _pipeCrash) /
              math.max(20, half - _pipeCrash);
    }
    if (t < beat || s.held) return _pipeBeat * t / beat;
    return _pipeBeat + t - beat;
  }

  final steps = n ~/ _look + 3;
  final at = Float64List(steps), held = Float64List(steps);
  for (var j = 0; j < steps; j++) {
    final t = j * _look * ms;
    at[j] = moment(t);
    // A long one is on its steady sound when its first beat is over.
    if (s.held) held[j] = ((t / beat - 0.5) / 0.4).clamp(0.0, 1.0);
  }
  double shut(double t) => ((until - t) / 9).clamp(0.0, 1.0);
  // Behind the last moment it dies away.
  double after(int j, double perMs) =>
      s.held ? 0 : math.max(0, at[j] - _pipeAt.last - 90) * perMs;

  // ---- the noise, middle and side
  double level(int k, int j) {
    var v = _along(_pipeAt, tone.bed[k], at[j]) - after(j, 0.033);
    v += (tone.bedHold[k] - v) * held[j];
    final hz = _pipeBands[k];
    if (tone.tilt != 0) {
      v += tone.tilt * (math.log(hz / 600) / 1.897).clamp(0.0, 1.4);
    }
    // The song and its singing are here too.
    if (hz > 300 && hz < 1000) v -= _pipeRoom;
    return v + harder;
  }

  final mid = _bandNoise(_pipeBands, n, sr, tone.seed, s.take, level);
  final wl = 20 * math.log(tone.wideLow) / math.ln10;
  final wh = 20 * math.log(tone.wide) / math.ln10;
  final side = _bandNoise(
    _pipeBands,
    n,
    sr,
    tone.seed + 71,
    s.take,
    (k, j) => level(k, j) + (_pipeBands[k] < 700 ? wl : wh),
  );

  // ---- the ring: on the note of the bar, wherever the low wave goes
  final ringM = Float64List(n), ringS = Float64List(n);
  final ways = [
    for (final way in tone.ring)
      () {
        final o = Float64List(steps),
            hold = tone.ringHold[tone.ring.indexOf(way)];
        for (var j = 0; j < steps; j++) {
          var v = _along(_pipeAt, way, at[j]) - after(j, 0.03);
          v += (hold - v) * held[j] + 0.7 * harder;
          o[j] = _lin(v);
        }
        return o;
      }(),
  ];
  final (main, onFifth) = _pipeMain(home, tone);
  final tones = [
    ..._pipeTones,
    (onFifth ? _pipeUnderFifth : _pipeUnderNote, 1.0, 2, false),
  ];
  for (final (i, (semis, db, way, pair)) in tones.indexed) {
    final hz = main * math.pow(2, semis / 12);
    if (hz > 0.45 * sr || (pair && s.held)) continue;
    final w = 2 * math.pi * hz / sr, c = 2 * math.cos(w);
    // Every tone starts somewhere else and stands a little to one side.
    final p = 2.4 * i * i + 0.7, a = _lin(db + (way == 3 ? tone.tilt : 0));
    final l = a * (i.isEven ? 1 : 0.62), r = a * (i.isEven ? 0.62 : 1);
    final m = (l + r) / 2, d = (l - r) / 2;
    final e = ways[way];
    var y1 = math.sin(p - w), y2 = math.sin(p - 2 * w);
    for (var j = 0, i = 0; i < n; j++) {
      final end = math.min(n, i + _look);
      var g = e[j];
      final up = (e[j + 1] - g) / _look;
      for (; i < end; i++) {
        final y = c * y1 - y2;
        y2 = y1;
        y1 = y;
        final v = y * g;
        g += up;
        ringM[i] += v * m;
        ringS[i] += v * d;
      }
    }
  }

  // ---- the low wave, and all of it through the clip
  final cl = _RoundClip(), cr = _RoundClip();
  final cl2 = _RoundClip(), cr2 = _RoundClip();
  final cl3 = _RoundClip(), cr3 = _RoundClip();
  final sideLow = 1 - math.exp(-2 * math.pi * 210 / sr);
  var s1 = 0.0, s2 = 0.0;
  final dl = _PipeDip(_pipeHole, tone.hole, sr);
  final dr = _PipeDip(_pipeHole, tone.hole, sr);
  final hard = 1 + 0.15 * harder;
  double pitch(double t, double u) {
    var v = _along(_pipeFallAt, _pipeFall, short ? u * 1.25 : u);
    // From a higher note it falls less far.
    if (s.interval > 0) v *= (1 - s.interval / 30).clamp(0.0, 1.0);
    if (s.bend.points.isNotEmpty) v += s.bend.at(t / beat);
    return note * math.exp(v * math.ln2 / 12);
  }

  final low = Float64List(steps), thump = Float64List(steps);
  final rise = Float64List(steps), past = Float64List(steps);
  for (var j = 0; j < steps; j++) {
    var v = _along(_pipeLowAt, tone.low, at[j]);
    if (!s.held && at[j] > _pipeLowAt.last) {
      v *= math.exp(-(at[j] - _pipeLowAt.last) / 260);
    }
    low[j] = (v + (tone.lowHold - v) * held[j]) * hard;
    thump[j] =
        tone.thump *
        (short ? 1.12 : 1) *
        _along(_pipeThumpAt, _pipeThump, at[j]) *
        hard;
    past[j] = tone.around * ((at[j] - 150) / 37).clamp(0.0, 1.0);
    // Uneven from the surge on, half as much in a long one.
    rise[j] = short
        ? 0
        : ((at[j] - 160) / 22).clamp(0.0, 1.0) * (1 - 0.6 * held[j]);
  }
  final straight = 1 - tone.clear, clear = tone.clear, h = tone.height;
  var turn = 0.0, f = pitch(0, 0), step = 0.0;
  for (var i = 0; i < n; i++) {
    final j = i ~/ _look;
    if (i % _look == 0) {
      f = pitch(i * ms, at[j]);
      step = (pitch((j + 1) * _look * ms, at[j + 1]) - f) / _look;
    }
    final g = i % _look / _look;
    double now(Float64List x) => x[j] + (x[j + 1] - x[j]) * g;
    // It repeats after three turns of the wave, so its middle is the note.
    final slow = 2 * math.pi * turn / 3, round = now(rise);
    final a = math.sin(slow + 0.9), b = math.sin(2 * slow + 2.2);
    final p = 2 * math.pi * (turn + round * tone.wander * (0.12 * a + b));
    final u = 1 + round * tone.uneven * b;
    final stop = shut(i * ms), gate = rings ? 1.0 : stop;
    final v =
        now(low) * stop * u * math.sin(p) +
        round * stop * tone.uneven * 0.8 * a;
    final push = now(thump) * stop * math.sin(2 * math.pi * turn);
    turn += f / sr;
    f += step;
    final by = now(past), through = 1 - by;
    double both(
      _RoundClip one,
      _PipeDip dip,
      _RoundClip two,
      double noise,
      double ring,
    ) => two.run(
      (h * dip.run(one.run(v + noise * through + ring * straight)) +
              push +
              ring * clear) *
          gate,
    );
    final l = both(cl, dl, cl2, mid[i] + side[i], ringM[i] + ringS[i]);
    final r = both(cr, dr, cr2, mid[i] - side[i], ringM[i] - ringS[i]);
    // The low goes out of the sides here already, and what sticks out after
    // that is made round: so the kick is as loud as its peak allows.
    var w = (l - r) / 2;
    s1 += sideLow * (w - s1);
    w -= s1;
    s2 += sideLow * (w - s2);
    w -= s2;
    final hiss = by * gate;
    final left =
        cl3.run(_pipeLast * ((l + r) / 2 + w)) + hiss * (mid[i] + side[i]);
    final right =
        cr3.run(_pipeLast * ((l + r) / 2 - w)) + hiss * (mid[i] - side[i]);
    mid[i] = (left + right) / 2;
    side[i] = (left - right) / 2;
  }
  if (n * ms < 600) _pipeLevel(mid, math.min(n, until * sr ~/ 1000), sr);
  return finishStrike(mid, side, sr, monoBelow: 140);
}

/// The typical one.
const _pipeMetal = _PipeTone(
  bed: [
    [
      -60, -60, -60, -60, -48.3, -60, -60, -26.4, -30.5, -60, -46.6, //
      -60, -52.7, -60,
    ],
    [
      -28.7, -12.8, -2.3, 1.4, -6.3, -20.8, -27.5, -24.2, -7, -60, -16.7, //
      -27.7, -28.4, -31.1,
    ],
    [
      -26.6, -20.5, -8.9, 0.3, 2, 2, -5.7, -9.3, -13.3, -7.6, -12.4, //
      -16.5, -16.4, -25,
    ],
    [
      -3.8, -0.5, -4.3, -5.7, -2.4, -19.7, -38.5, -7, -15.3, -13.9, -26.8, //
      -26.6, -25.3, -14.8,
    ],
    [
      -7, -9.2, 1.6, 0.5, 1, -15.2, -38.5, -60, -41.7, -30.1, -15.4, //
      -18.3, -15.7, -31,
    ],
    [
      -60, -30, -18.2, -17.4, -20.6, -4.2, -6.9, -34.3, -60, -53.4, -51.2, //
      -55, -42.6, -60,
    ],
    [
      -41.2, -41.8, -60, -60, -60, -60, -60, -60, -60, -60, -60, //
      -60, -60, -60,
    ],
    [
      -38.8, -47.2, -60, -47.5, -60, -60, -60, -60, -60, -60, -60, //
      -52.6, -60, -60,
    ],
    [
      2, -9.4, -25.6, -32.7, -35.6, -43.5, -60, -60, -60, -60, -35.6, //
      -29, -30.4, -26.3,
    ],
    [
      -1.2, -5, -14.6, -13.8, -16.6, -23.5, -27.4, -35, -41.8, -42.3, -37.4, //
      -29.7, -29, -30.7,
    ],
    [
      2, -3.6, -16.2, -30.2, -41.2, -48.3, -60, -60, -60, -60, -60, //
      -60, -60, -60,
    ],
    [
      2, 2, -5.3, -8.9, -10.6, -14.8, -30.3, -39, -22, -29.2, -36.9, //
      -39.4, -36.2, -34.3,
    ],
    [
      2, 2, 2, 2, 2, -2.5, -9.8, -13.6, -23.8, -20, -18.7, //
      -18.8, -25.8, -32.3,
    ],
  ],
  ring: [
    [
      -9.8, -3.5, -6.7, -9.7, -7.1, -4.4, -10.8, -14.1, -19.9, -18.3, -23.3, //
      -21.2, -17.5, -22.3,
    ],
    [
      -11.9,
      -2.8,
      -1.2,
      -3.8,
      -10.9,
      -15.9,
      -26.4,
      -27.7,
      -21.2,
      -16.2,
      -21.8, //
      -20.2, -19.2, -21.2,
    ],
    [
      -2, -2, -2, -6.8, -20.5, -30.9, -34.8, -36.7, -44.2, -44, -39.1, //
      -30.8, -27.3, -29.8,
    ],
    [
      -5.5, -6, -8.4, -10.2, -20.3, -23.1, -32.5, -36.6, -32.6, -30, -33.9, //
      -35.2, -37.4, -59.2,
    ],
  ],
  low: [
    0.05, 0.05, 0.05, 0.08, 0.05, 0.19, 0.33, 0.08, 0.68, 0.71, 1.56, //
    1.84, 1.45, 1.19, 1.21, 1.11, 0.55, 0.42, 0.32, 0.26, 0.22,
  ],
  thump: 1.3,
  around: 0.11,
  clear: 0.77,
  wander: 0.021,
  uneven: 0.14,
  wideLow: 1.08,
  wide: 0.63,
  height: 0.85,
  hole: 12.4,
  bedHold: [
    -36.4, -12.6, -11.3, -17.3, -19.5, -53.9, -60, -56.8, -34.1, -34.6, -60, //
    -27.1, -19.9,
  ],
  ringHold: [
    -15.3, -16.3, -35.9, -32.5, //
  ],
  lowHold: 1.6,
  seed: 1219,
);

/// The typical one, the pipe at its other place in the chord, a longer pipe
/// that is darker, and a harder hit.
final _pipeAll = <_PipeTone>[
  _pipeMetal,
  _pipeMetal.but(other: true, ringBy: 2, seed: 1207),
  _pipeMetal.but(aim: -5, tilt: -6, ringBy: 1.5, seed: 303),
  _pipeMetal.but(bedBy: 3, ringBy: 2, drive: 1.3, tilt: 2, seed: 640),
];

// (A machine that tolls: the pipe rings on, and a pipe of another length
// answers.)
final _pipeGrooves = [
  KickGroove(
    'pipe_toll',
    [
      _floor,
      [
        ..._on([0, 4, 8]),
        ..._on([12], tone: 1),
      ],
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
      _floor,
      [
        ..._on([0, 4, 8]),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
      _floor,
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._on([12], tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._cut([12, 13, 14], 1, tone: 1),
      ],
      [
        ..._on([0]),
        ..._on([4], tone: 1),
        _long(8, 2),
      ],
      [
        ..._on([0]),
        ..._on([4], tone: 2),
      ],
    ],
    bigFills: [
      _on([0], tone: 1),
      [
        ..._cut([0, 2], 2),
        ..._cut([4], 2, tone: 3),
        ..._cut([8, 9, 10, 11], 1),
        ..._cut([12], 2, tone: 1),
      ],
      [_long(0, 2), _long(8, 2, tone: 1)],
    ],
  ),
  KickGroove(
    'pipe_stamp',
    [
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6], 2, tone: 1),
        ..._on([8, 12]),
      ],
      _floor,
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6], 2, tone: 1),
        ..._on([8, 12]),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._cut([8, 10], 1.5, tone: 2),
        ..._cut([12], 1.5),
        ..._cut([14], 1, tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._cut([8, 10], 1.5, tone: 1),
        ..._on([12], tone: 2),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 9.5, 11], 1.5, tone: 3),
        ..._cut([12.5, 14], 1.5),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4], tone: 1),
      ],
    ],
    bigFills: [
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6], 2, tone: 1),
      ],
      [
        ..._on([0, 4]),
        _long(8, 2, bend: KickBend.dive),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4], tone: 3),
        ..._cut([8, 10, 11], 1),
        ..._cut([12, 14], 1.5, tone: 1),
      ],
    ],
  ),
  KickGroove(
    'pipe_axis',
    [
      [
        ..._cut([0, 3], 3),
        ..._cut([6], 2, tone: 1),
        ..._on([8, 12]),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 11], 3),
        ..._cut([14], 2, tone: 1),
      ],
      [
        ..._cut([0, 3], 3),
        ..._cut([6], 2, tone: 1),
        ..._on([8, 12]),
      ],
      [
        ..._cut([0, 3], 3),
        ..._cut([6], 2, tone: 2),
        ..._cut([8, 9], 1),
        ..._cut([10], 2, tone: 1),
        ..._cut([12, 14], 1),
      ],
    ],
    smallFills: [
      [
        ..._cut([0, 3], 3),
        ..._cut([6], 2),
        ..._on([8], tone: 1),
        ..._cut([12, 13, 14], 1),
      ],
      [
        ..._on([0]),
        ..._cut([4, 7, 10], 3, tone: 2),
        ..._cut([13, 14, 15], 1),
      ],
      [
        ..._cut([0, 3], 3),
        ..._cut([6], 2, tone: 1),
      ],
    ],
    bigFills: [
      [
        ..._cut([0, 3], 3),
        ..._cut([6], 3, tone: 1),
      ],
      [
        ..._on([0]),
        _long(4, 3),
      ],
      [
        ..._cut([0, 3], 3),
        ..._cut([6], 2, tone: 3),
        ..._cut([8, 9, 10, 11], 1),
        ..._on([12], tone: 1),
      ],
    ],
  ),
];

/// 0 to 1: how low the song's note stands in the home octave.
double _pipeLow(SongFacts f) =>
    (1 -
            math.log(foldHome(f.homeHz, lowest: _pipeLowest) / _pipeLowest) /
                math.ln2)
        .clamp(0.0, 1.0);

final _pipeKick = KickFlavor(
  id: 'industrial_pipe',
  label: 'Pipe',
  help: 'A struck pipe that rings on, with a deep surge on every half beat.',
  bpm: _bpm,
  // The lower the note and the calmer the song, the more there is of it.
  fit: (f) => 0.58 + 0.1 * _pipeLow(f) + 0.06 * (1 - f.energy),
  strike: (s) =>
      _pipeStrike(s, _pipeAll[s.variation.clamp(0, _pipeAll.length - 1)]),
  lowest: _pipeLowest,
  variations: _pipeAll.length,
  // The pipe rings on where the kicks stop; its low is gone after a beat.
  len: const KickLen(
    most: 2,
    rest: 2,
    tap: 1.5,
    fill: 0.7,
    stopFade: 0.3,
    ringsOut: true,
  ),
  mix: _mix,
  gainDb: 0,
  hardness: 0.65,
  grooves: _pipeGrooves,
);
