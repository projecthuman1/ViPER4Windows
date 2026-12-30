// The one stage that is laid over a finished strike of any kick: a stronger
// hit, a fall, more low, more, brighter or rougher metal, and a gallop. The
// low itself runs on untouched under every movement. Everything is counted
// from the hit and never from the end, so that every shorter piece of a kick,
// from its start, is the same kick.
//
// Rules it keeps: the low never moves with the metal; only the low may fall,
// right after the hit, and it never comes back up; nothing filters the metal
// in a way that changes over time; every edge of a movement is rounded.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_design.dart';
import 'zaag_move_fit.dart';
import 'zaag_stretch.dart' show FastFft;

/// How many seconds more than what is used of it a strike must be long for
/// [shapeKick] (its filters look ahead).
const kShapeAhead = 0.03;

// ---- the gallops

/// How the metal goes in one beat: (place in the beat, dB; [_gone]: nothing is
/// left of it), straight lines between, from 0 to 1.
typedef BeatWay = List<(double, double)>;

/// Written into a [BeatWay] where there is no metal.
const _gone = -60.0;

/// As far as anything needs to go down to be gone.
const _nothing = -40.0;

/// dB the metal gives way in 24 steps of a beat, read off the kicks of the app
/// that move like this by themselves.
const _stepped = {
  Gallop.light: [
    0, 0, 0, 0, 0, 2, 4, 5, 5, 4, 4, 4, 3, 3, 3, 3, 3, 3, 2, 2, 1, 1, 1, 1, //
  ],
  Gallop.classic: [
    1, 0, 0, 0, 2, 5, 8, 9, 9, 9, 9, 8, 7, 5, 4, 3, 3, 3, 2, 3, 2, 2, 2, 2, //
  ],
  Gallop.wave: [
    1, 0, 0, 0, 0, 1, 4, 7, 10, 14, 14, 16, 17, 15, 14, 12, 10, 8, 6, 5, //
    5, 4, 3, 3,
  ],
  Gallop.climb: [
    2, 1, 0, 0, 0, 3, 7, 15, 21, 21, 20, 19, 18, 15, 15, 13, 10, 8, 7, 7, //
    6, 5, 5, 4,
  ],
  Gallop.longShout: [
    2, 1, 1, 0, 0, 1, 3, 3, 6, 10, 12, 12, 11, 10, 10, 9, 8, 8, 6, 6, 6, //
    4, 4, 3,
  ],
  Gallop.shortShout: [
    0, 0, 0, 1, 1, 3, 5, 9, 13, 13, 13, 13, 12, 10, 10, 9, 7, 7, 5, 4, 5, //
    3, 3, 3,
  ],
  Gallop.thirds: [
    0,
    0,
    1,
    2,
    3,
    5,
    9,
    11,
    11,
    10,
    8,
    8,
    7,
    5,
    4,
    2,
    2,
    3,
    4,
    3,
    3,
    2,
    1,
    1, //
  ],
  Gallop.twoSteps: [
    0,
    0,
    1,
    3,
    7,
    12,
    14,
    12,
    8,
    5,
    3,
    3,
    2,
    2,
    3,
    4,
    4,
    6,
    6,
    6,
    5,
    4,
    2,
    1, //
  ],
};

/// The ones with sharp edges: beats after their first one, and dB.
const _written = <Gallop, BeatWay>{
  Gallop.favourite: [
    (0, -2), (0.05, -1), (0.10, 0), (0.15, -0.5), (0.219, -2), //
    (0.224, _gone), (0.395, _gone), (0.403, -14), (0.46, -8.5), (0.51, -5),
    (0.60, -3.8), (0.77, -2.6), (0.93, -2.4), (1, -2),
  ],
  Gallop.quick: [
    (0, -1), (0.05, 0), (0.15, -2), (0.155, _gone), (0.295, _gone), //
    (0.30, -2), (0.33, -6), (0.345, _gone), (0.465, _gone), (0.47, -2),
    (0.50, -6), (0.515, _gone), (0.605, _gone), (0.61, -2), (0.64, -6),
    (0.655, _gone), (0.725, _gone), (0.73, -1), (0.76, -5), (0.775, _gone),
    (0.815, _gone), (0.82, -1), (0.85, -5), (0.86, _gone), (0.895, _gone),
    (0.90, 0), (0.93, -4), (0.94, _gone), (0.96, _gone), (0.965, 0), (1, -1),
  ],
  Gallop.back: [
    (0, -1), (0.06, -2), (0.107, -6), (0.112, _gone), (0.24, _gone), //
    (0.30, -26), (0.50, -14), (0.70, -7), (0.88, -1.5), (0.95, 0),
    (0.985, 0), (1, -1),
  ],
  Gallop.breath: [
    (0, -1), (0.05, 0), (0.25, -3), (0.255, _gone), (0.55, _gone), //
    (0.60, -24), (1.0, -13), (1.4, -6), (1.75, -1), (1.95, 0), (2, -1),
  ],
  Gallop.skip: [
    (0, -2), (0.10, 0), (0.219, -2), (0.224, _gone), (0.395, _gone), //
    (0.403, -12), (0.51, -5), (0.77, -2.5), (1, -2), (1.04, 0), (1.17, -3),
    (1.175, _gone), (1.36, _gone), (1.365, -3), (1.40, -1), (1.49, -4),
    (1.495, _gone), (1.66, _gone), (1.665, -3), (1.75, -1), (1.95, -1),
    (2, -2),
  ],
  Gallop.walk: [
    (0, -2), (0.1, 0), (0.16, -1), (0.165, _gone), (0.33, _gone), //
    (0.34, -8), (0.55, -3), (1, -1), (1.1, 0), (1.30, -1), (1.305, _gone),
    (1.47, _gone), (1.48, -8), (1.7, -3), (2, -1), (2.1, 0), (2.45, -1),
    (2.455, _gone), (2.62, _gone), (2.63, -6), (2.8, -2), (3, -1), (3.1, 0),
    (3.60, -1), (3.605, _gone), (3.77, _gone), (3.78, -4), (3.9, -1), (4, -2),
  ],
  Gallop.horse: [
    (0, -3), (0.05, 0), (0.20, -3), (0.21, _gone), (0.325, _gone), //
    (0.335, -3), (0.37, -1), (0.53, -4), (0.54, _gone), (0.66, _gone),
    (0.67, -2), (0.71, 0), (0.88, -3), (0.89, _gone), (0.985, _gone), (1, -3),
  ],
  Gallop.longShort: [
    (0, -1), (0.05, 0), (0.38, -2), (0.385, _gone), (0.49, _gone), //
    (0.50, -3), (0.54, -1), (0.65, -3), (0.655, _gone), (0.745, _gone),
    (0.75, -2), (0.79, 0), (0.92, -3), (0.925, _gone), (0.99, _gone), (1, -1),
  ],
  Gallop.shortLong: [
    (0, -1), (0.04, 0), (0.16, -3), (0.165, _gone), (0.245, _gone), //
    (0.25, -2), (0.29, -1), (0.41, -4), (0.415, _gone), (0.495, _gone),
    (0.50, -1), (0.56, 0), (0.90, -3), (0.97, -8), (1, -1),
  ],
};

/// How far the metal goes where a gallop says [db], on a kick on which it goes
/// down to [floor] at the most (null: all the way), with [depth] of the gallop.
/// What is far above the floor stays as it is.
double givenAt(double db, double depth, double? floor) {
  if (floor != null) {
    final x = db / floor, y = x * x;
    db /= math.sqrt(math.sqrt(1 + y * y));
  }
  return depth == 1 ? db : math.max(db, _nothing) * depth;
}

/// How far the metal of a gallop comes back in single strokes, where nothing
/// else is asked for.
const _ticks = {Gallop.favourite: 0.9, Gallop.breath: 0.9};

/// Of every eight beats of a kick, the one in which the favourite gallop starts
/// over on the half.
const kHalfBeat = 5;

/// The most gaps a drawn beat can have.
const _mostGaps = 4;

/// The ones that are made already (the same list each time).
final _ways = <String, BeatWay>{};

/// How beat [at] of the gallop [move] goes, for a kick whose metal stands
/// still. [Gallop.own] and [Gallop.still] do nothing here.
BeatWay beatWay(BeatMove move, [int at = 0]) {
  final g = move.gallop;
  at %= move.beats;
  if (_ways.length > 400) _ways.clear();
  return _ways['${move.key}:$at'] ??= g == null
      ? _ofSteps(_drawable(move.steps!), 0.25)
      : _written.containsKey(g)
      ? _beatOf(_written[g]!, at)
      : _stepped.containsKey(g)
      ? _ofSteps(_stepped[g]!, 0.5)
      : const [(0, 0), (1, 0)];
}

/// The way through [steps]: each is held but for [edge] of it on both sides.
BeatWay _ofSteps(List<int> steps, double edge) {
  const n = kMoveSteps;
  double db(int i) => steps[i % n] >= kMoveGone ? _gone : -steps[i % n] / 1;
  final ends = (db(0) + db(n - 1)) / 2;
  return [
    (0, ends),
    for (var i = 0; i < n; i++) ...[
      ((i + edge) / n, db(i)),
      if (edge < 0.5) ((i + 1 - edge) / n, db(i)),
    ],
    (1, ends),
  ];
}

/// Beat [at] of a longer way.
BeatWay _beatOf(BeatWay way, int at) => [
  (0, _along(way, at / 1)),
  for (final (x, db) in way)
    if (x > at && x < at + 1) (x - at, db),
  (1, _along(way, at + 1.0)),
];

/// [steps] as a kick can play them: one that stands alone goes along with those
/// next to it, and there are no more gaps than a beat has room for.
List<int> _drawable(List<int> steps) {
  const n = kMoveSteps;
  final out = [
    for (var i = 0; i < n; i++)
      () {
        final a = steps[(i + n - 1) % n], b = steps[i], c = steps[(i + 1) % n];
        return math.max(math.min(a, b), math.min(math.max(a, b), c));
      }(),
  ];
  // A gap is where it is more than half way down.
  bool open(int i) => out[i % n] < kMoveGone ~/ 2;
  final first = [for (var i = 0; i < n; i++) i].where(open).firstOrNull;
  if (first == null) return out;
  final gaps = <(int, int)>[];
  for (var i = first; i < first + n; i++) {
    if (open(i)) continue;
    final from = i;
    while (!open(i)) {
      i++;
    }
    gaps.add((from, i));
  }
  gaps.sort((a, b) => (b.$2 - b.$1).compareTo(a.$2 - a.$1));
  for (final (from, to) in gaps.skip(_mostGaps)) {
    final least = math.max(out[(from + n - 1) % n], out[to % n]);
    for (var i = from; i < to; i++) {
      out[i % n] = least;
    }
  }
  return out;
}

double _along(BeatWay p, double u) {
  if (u <= p.first.$1) return p.first.$2;
  for (var i = 1; i < p.length; i++) {
    final (b, y) = p[i];
    if (u < b) {
      final (a, x) = p[i - 1];
      return x + (y - x) * (u - a) / (b - a);
    }
  }
  return p.last.$2;
}

/// Whether the gallop of [design] in beat [beat] starts over on its half.
bool halfOf(KickDesign design, int beat) =>
    beat % 8 == kHalfBeat &&
    design.moveAt(beat).move.gallop == Gallop.favourite;

/// Whether a gallop on [base] is a part of how the kick itself is made and not
/// laid over it: where low and metal go through one distortion together.
/// Never both.
bool movesInRecipe(KickBase base) =>
    base.style == 'KRACH' && kickFitOf(base).recipe;

/// By how many dB the metal gives way in each of the [kMoveSteps] steps of
/// beat [at] (from 0) of the gallop [move], 0 to [kMoveGone]: for pictures,
/// and where a drawn one starts from. [base]: whose own movement
/// [Gallop.own] shows (null: a still one).
List<int> gallopSteps(
  BeatMove move, {
  int at = 0,
  KickBase? base,
  bool driven = true,
}) {
  if (move.steps case final s?) return s;
  final g = move.gallop!;
  if (g == Gallop.own) {
    return base == null
        ? List.filled(kMoveSteps, 0)
        : [
            for (final v in kickFitOf(base, driven: driven).own)
              math.min(v, kMoveGone),
          ];
  }
  if (_stepped[g] case final s?) return s;
  final way = beatWay(move, at);
  const parts = 8;
  return [
    for (var i = 0; i < kMoveSteps; i++)
      () {
        var sum = 0.0;
        for (var j = 0; j < parts; j++) {
          final db = _along(way, (i + (j + 0.5) / parts) / kMoveSteps);
          sum += math.min(kMoveGone / 1, -db);
        }
        return (sum / parts).round().clamp(0, kMoveGone);
      }(),
  ];
}

// ---- filters that delay nothing

/// What of [x] is under [hz]: forwards and backwards, so nothing is late.
Float64List _lowOf(Float64List x, double hz, int sr) {
  final k = 1 - math.exp(-2 * math.pi * hz * 2.3 / sr);
  final y = Float64List.fromList(x);
  final n = y.length;
  for (var p = 0; p < 2; p++) {
    // (Two of them at once, each way.)
    var a = 0.0, b = 0.0;
    for (var i = 0; i < n; i++) {
      a += k * (y[i] - a);
      b += k * (a - b);
      y[i] = b;
    }
    a = b = y[n - 1];
    for (var i = n - 1; i >= 0; i--) {
      a += k * (y[i] - a);
      b += k * (a - b);
      y[i] = b;
    }
  }
  return y;
}

/// [x] over [ms], twice: every edge gets round.
Float64List _smooth(Float64List x, double ms, int sr) {
  final n = x.length;
  final h = math.max(1, (ms * sr / 2000).round()), w = 2 * h + 1;
  var y = x;
  for (var p = 0; p < 2; p++) {
    final o = Float64List(n);
    var sum = 0.0;
    for (var i = 0; i < math.min(h, n); i++) {
      sum += y[i];
    }
    for (var i = 0; i < n; i++) {
      if (i + h < n) sum += y[i + h];
      if (i - h - 1 >= 0) sum -= y[i - h - 1];
      final has = i < h || i + h >= n
          ? math.min(n - 1, i + h) - math.max(0, i - h) + 1
          : w;
      o[i] = sum / has;
    }
    y = o;
  }
  return y;
}

double _lin(double db) => math.exp(db * 0.11512925464970229);

// ---- the fall

final _ffts = <int, FastFft>{};

/// Lets the low [x] start [semis] higher and fall onto its note [hz] in [ms].
/// How loud it is, and all that comes after, stay as they are: only its turn
/// is another one, and by the end it is back at the one it had.
void _fall(Float64List x, double hz, double semis, double ms, int sr) {
  final to = math.min(x.length, (ms * sr / 1000).round());
  final keep = (0.05 * sr).round(), out = (0.04 * sr).round();
  const before = 1024;
  var size = 1024;
  while (size < before + to + keep + 2 * out) {
    size *= 2;
  }
  final fft = _ffts[size] ??= FastFft(size);
  final re = Float64List(size), im = Float64List(size);
  for (var i = 0; i < math.min(x.length, to + keep + out); i++) {
    final late = (i - to - keep) / out;
    re[before + i] = late <= 0
        ? x[i]
        : x[i] * (0.5 + 0.5 * math.cos(math.pi * late));
  }
  // Its other half, a quarter of a wave later.
  fft.run(re, im);
  for (var i = 1; i < size ~/ 2; i++) {
    re[i] *= 2;
    im[i] *= 2;
    re[size - i] = im[size - i] = 0;
  }
  fft.run(im, re);
  var ahead = 0.0;
  final comes = 0.004 * sr;
  for (var i = to - 1; i >= 0; i--) {
    final left = 1 - (i + 0.5) / to;
    ahead +=
        hz /
        sr *
        (math.exp(semis * left * math.sqrt(left) * math.ln2 / 12) - 1);
    final turn = -2 * math.pi * ahead;
    final a = re[before + i] / size, b = im[before + i] / size;
    final w = math.min(1.0, i / comes);
    x[i] += w * (a * math.cos(turn) - b * math.sin(turn) - x[i]);
  }
}

// ---- dirt

/// Half of a filter that takes away what is over the old rate, for twice of it.
final Float64List _halfBand = () {
  const half = 23;
  final h = Float64List(half + 1);
  var sum = 0.0;
  for (var i = 0; i <= half; i++) {
    final x = math.pi * i / (half + 1);
    final s = i == 0 ? 0.5 : math.sin(math.pi * i / 2) / (math.pi * i);
    h[i] = s * (0.42 + 0.5 * math.cos(x) + 0.08 * math.cos(2 * x));
    sum += i == 0 ? h[i] : 2 * h[i];
  }
  for (var i = 0; i <= half; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// Pushes [x] into a round clip, [drive] times as hard as [level] (how loud it
/// is around each place) asks for.
Float64List _push(Float64List x, Float64List level, double drive) {
  final n = x.length, h = _halfBand, half = h.length - 1;
  // Twice as many steps.
  final up = Float64List(2 * n + 2 * half);
  double at(int i) => i < 0 || i >= n ? 0 : x[i];
  for (var i = 0; i < n; i++) {
    up[2 * i + half] = x[i];
    var y = 0.0;
    if (i * 2 >= half && i * 2 + half + 2 < 2 * n) {
      for (var j = 1; j <= half; j += 2) {
        y += h[j] * (x[i + ((1 + j) >> 1)] + x[i + ((1 - j) >> 1)]);
      }
    } else {
      for (var j = 1; j <= half; j += 2) {
        y += h[j] * (at(i + ((1 + j) >> 1)) + at(i + ((1 - j) >> 1)));
      }
    }
    up[2 * i + 1 + half] = 2 * y;
  }
  // The clip: what it makes of the way between two steps, on average.
  var a = 0.0, ra = 1.0;
  for (var i = 0; i < 2 * n; i++) {
    final l = level[i >> 1];
    final b = up[i + half] * drive / l;
    final rb = math.sqrt(1 + b * b);
    up[i + half] = (a + b) / (ra + rb) * l;
    a = b;
    ra = rb;
  }
  final out = Float64List(n);
  for (var i = 0; i < n; i++) {
    final c = 2 * i + half;
    var y = h[0] * up[c];
    for (var j = 1; j <= half; j += 2) {
      y += h[j] * (up[c - j] + up[c + j]);
    }
    out[i] = y;
  }
  return out;
}

/// Makes what is over the low [lo], its middle [m] and its side [d], rough,
/// [dirt] of the way (0 to 1): all of it goes through one clip together, as in a
/// kick that is played too loud, and what comes out over the low is taken. Its
/// body (under [over] Hz) and its metal are as loud as they were at every moment,
/// and the low stays as it is. Gives the new bodies.
(Float64List, Float64List) _roughen(
  Float64List lo,
  Float64List m,
  Float64List d,
  Float64List body,
  Float64List side,
  double dirt,
  double split,
  double over,
  int sr,
) {
  final n = m.length;
  Float64List power(double Function(int i) mid, double Function(int i) wide) {
    final p = Float64List(n);
    for (var i = 0; i < n; i++) {
      final a = mid(i), b = wide(i);
      p[i] = a * a + b * b + 1e-8;
    }
    return _smooth(p, _follows, sr);
  }

  final level = power((i) => lo[i] + m[i], (i) => d[i]);
  final l = Float64List(n), r = Float64List(n);
  for (var i = 0; i < n; i++) {
    level[i] = math.sqrt(level[i]);
    l[i] = lo[i] + m[i] + d[i];
    r[i] = lo[i] + m[i] - d[i];
  }
  final drive = _softest * math.exp(dirt * math.log(_hardest / _softest));
  final a = _push(l, level, drive), b = _push(r, level, drive);
  for (var i = 0; i < n; i++) {
    final x = a[i], y = b[i];
    a[i] = (x + y) / 2;
    b[i] = (x - y) / 2;
  }
  final under = _lowOf(a, split, sr);
  for (var i = 0; i < n; i++) {
    a[i] -= under[i];
  }
  final ba = _lowOf(a, over, sr), bb = _lowOf(b, over, sr);
  final body0 = power((i) => body[i], (i) => side[i]);
  final body1 = power((i) => ba[i], (i) => bb[i]);
  final metal0 = power((i) => m[i] - body[i], (i) => d[i] - side[i]);
  final metal1 = power((i) => a[i] - ba[i], (i) => b[i] - bb[i]);
  final wet = math.min(1.0, dirt / 0.1);
  for (var i = 0; i < n; i++) {
    final g = math.sqrt(body0[i] / body1[i]);
    final h = math.sqrt(metal0[i] / metal1[i]);
    a[i] = (a[i] - ba[i]) * h;
    b[i] = (b[i] - bb[i]) * h;
    ba[i] = body[i] + wet * (ba[i] * g - body[i]);
    bb[i] = side[i] + wet * (bb[i] * g - side[i]);
    m[i] = ba[i] + (1 - wet) * (m[i] - body[i]) + wet * a[i];
    d[i] = bb[i] + (1 - wet) * (d[i] - side[i]) + wet * b[i];
  }
  return (ba, bb);
}

/// How many ms the level of the dirt follows over, and how hard it is pushed at
/// the two ends.
const _follows = 24.0, _softest = 0.3, _hardest = 6.0;

// ---- the strokes

/// Where in its wave the low [m] is, in waves.
Float64List _turnsOf(Float64List m, double hz, int sr) {
  final l = _lowOf(m, hz * 1.5, sr), at = Float64List(m.length);
  final z = <double>[];
  for (var i = 1; i < l.length; i++) {
    if (l[i - 1] < 0 && l[i] >= 0) {
      final t = i - l[i] / (l[i] - l[i - 1]);
      if (z.isEmpty || t - z.last > 0.3 * sr / hz) z.add(t);
    }
  }
  if (z.length < 2) {
    z
      ..clear()
      ..addAll([0, sr / hz]);
  }
  var j = 0;
  for (var i = 0; i < at.length; i++) {
    while (j + 2 < z.length && i >= z[j + 1]) {
      j++;
    }
    at[i] = j + (i - z[j]) / (z[j + 1] - z[j]);
  }
  return at;
}

/// Where a way comes back from the lowest it goes, in beats; null: it does not
/// go down far enough.
double? _backFrom(BeatWay way) {
  final least = way.map((p) => p.$2).reduce(math.min);
  if (least > -6) return null;
  return way.lastWhere((p) => p.$2 <= least + 1).$1;
}

/// Where the strokes start in a beat without a gap.
const _strokesAt = 0.395;

// ---- the stage

/// Lays what [design] changes over [strike], a strike of its base (stereo
/// interleaved, the hit at sample 0): [frames] frames of it.
///
/// [strike] is [kShapeAhead] seconds longer than [frames] or more; one that is
/// not is taken to be silent after its end. It may be struck by anyone, also
/// two of them joined to one, as long as its low plays the note [hz].
/// [beat]: seconds per kick beat. [held]: it holds its sound; any other one
/// gets no gallop and no ticks, only the rest. [fit]: what its base needs
/// (null: [kickFitOf]).
///
/// For a base with [movesInRecipe] the gallop is not laid here: whoever struck
/// it has it in already (see strikeRaw).
///
/// The same strike and design give the same samples, on every computer.
/// [strike] is not changed. A neutral design ([KickDesign.isNeutral]) gives
/// [strike] itself back where it has just [frames] frames, else its start.
Float32List shapeKick(
  Float32List strike,
  KickDesign design, {
  required double beat,
  required double hz,
  required int frames,
  int sr = 44100,
  bool held = true,
  KickFit? fit,
}) {
  final f = fit ?? kickFitOf(design.base, driven: design.driven);
  final recipe = movesInRecipe(design.base);
  final beats = (frames / sr / beat).ceil();
  var moves = false, strokes = false;
  if (held) {
    for (var k = 0; k < beats; k++) {
      final m = design.moveAt(k).move;
      moves = moves || !m.isOwn && !recipe;
      strokes =
          strokes || (design.ticks ?? (recipe ? 0 : _ticks[m.gallop] ?? 0)) > 0;
    }
  }
  final sound =
      design.hitDb != 0 ||
      design.fall != 0 ||
      design.lowDb != 0 ||
      design.metalDb != 0 ||
      design.bright != 0 ||
      design.dirt != 0 ||
      design.loud != 0;
  if (!sound && !moves && !strokes) {
    if (strike.length == 2 * frames) return strike;
    final n = math.min(strike.length, 2 * frames);
    return Float32List(2 * frames)..setRange(0, n, strike);
  }

  final n = frames + (kShapeAhead * sr).ceil();
  final has = math.min(n, strike.length ~/ 2);
  final m = Float64List(n), d = Float64List(n);
  var top = 1e-6, ends = 0;
  final peakOf = math.max((2 * beat * sr).round(), (0.2 * sr).round());
  for (var i = 0; i < has; i++) {
    final l = strike[2 * i], r = strike[2 * i + 1];
    m[i] = (l + r) / 2;
    d[i] = (l - r) / 2;
    final a = math.max(l.abs(), r.abs());
    if (i < peakOf && a > top) top = a;
    if (a > 1e-4) ends = i + 1;
  }

  // The low, the body and the metal, and the sides of the last two.
  final split = math.max(110.0, 2.6 * hz);
  final lo = _lowOf(m, split, sr);
  final up = Float64List(n);
  for (var i = 0; i < n; i++) {
    up[i] = m[i] - lo[i];
  }
  final waves = strokes ? _turnsOf(m, hz, sr) : null;
  if (design.fall > 0) _fall(lo, hz, design.fall, design.fallMs, sr);

  if (design.hitDb != 0) {
    final ms = design.hitMs ?? KickRange.hitMs.$3;
    final to = math.min(n, (1.5 * ms * sr / 1000).round());
    for (var i = 0; i < to; i++) {
      final past = i * 1000 / sr / ms;
      final g = _lin(
        design.hitDb *
            (past <= 1 ? 1 : 0.5 + 0.5 * math.cos(2 * math.pi * (past - 1))),
      );
      up[i] *= g;
      d[i] *= g;
    }
  }

  var body = _lowOf(up, f.over, sr), side = _lowOf(d, f.over, sr);
  if (design.metalDb != 0 || design.bright != 0) {
    final g = _lin(design.metalDb);
    final dark = g * _lin(-_tilts * design.bright);
    final bright = g * _lin(_tilts * design.bright);
    final k = 1 - math.exp(-2 * math.pi * _tiltHz / sr);
    void tilt(Float64List x, Float64List under) {
      var y = 0.0;
      for (var i = 0; i < n; i++) {
        final v = x[i] - under[i];
        y += k * (v - y);
        x[i] = under[i] + y * dark + (v - y) * bright;
      }
    }

    tilt(up, body);
    tilt(d, side);
  }
  // (Before the dirt, which has metal on both sides of a wave.)
  final home = waves == null ? 0.0 : _homeOf(waves, up, body, beat, sr);
  if (design.dirt > 0) {
    (body, side) = _roughen(
      lo,
      up,
      d,
      body,
      side,
      design.dirt,
      split,
      f.over,
      sr,
    );
  }

  // The movement: how much there is of the metal and of the body.
  Float64List? metalBy, bodyBy;
  if (moves || strokes) {
    final g = Float64List(n)..fillRange(0, n, 1);
    final b = Float64List(n)..fillRange(0, n, 1);
    // (How long ago the metal came back, in beats; and how much of it comes in
    // strokes.)
    final since = Float64List(strokes ? n : 0);
    final by = Float64List(strokes ? n : 0);
    final evening = f.evening;
    final beatMs = beat * 1000, depth = design.depth;
    double place(double ms) =>
        (ms <= 40 ? ms : 40 + (ms - 40) * 335 / (beatMs - 40)) / 375;
    for (var k = 0; k * beat * sr < n; k++) {
      final (:move, :at) = design.moveAt(k);
      final from = (k * beat * sr).ceil();
      final to = math.min(n, ((k + 1) * beat * sr).ceil());
      final laid = !move.isOwn && !recipe && k >= f.from;
      final way = laid ? beatWay(move, at) : const [(0.0, 0.0), (1.0, 0.0)];
      final evens = !laid
          ? 0.0
          : move.gallop == Gallop.still
          ? (f.still ? 1.0 : 0.0)
          : f.evens;
      final half = laid && halfOf(design, k);
      final tick =
          design.ticks ?? (laid ? depth * (_ticks[move.gallop] ?? 0.0) : 0.0);
      final back = laid || recipe
          ? _backFrom(beatWay(move, at)) ?? _strokesAt
          : _strokesAt;
      for (var i = from; i < to; i++) {
        final ms = i * 1000 / sr - k * beatMs;
        final again = half && ms >= beatMs / 2;
        final u = place(again ? ms - beatMs / 2 : ms);
        if (laid) {
          var v = givenAt(_along(way, u), depth, f.floor);
          if (evens > 0) {
            // What the metal of the kick does by itself is taken out.
            final p = (place(ms) * kMoveSteps - 0.5) % kMoveSteps;
            final j = p.floor(), w = p - j;
            v +=
                evens *
                (evening[j] * (1 - w) + evening[(j + 1) % kMoveSteps] * w);
          }
          final a = _lin(v);
          g[i] = a;
          if (f.body != 0 && move.gallop != Gallop.still) {
            b[i] = _lin(f.body * depth * (1 - math.min(1.0, a * 1.6)));
          }
        }
        if (strokes && k >= f.from) {
          since[i] = u - back;
          by[i] = tick;
        }
      }
    }
    metalBy = _smooth(g, 1.6, sr);
    bodyBy = _smooth(b, 9, sr);
    if (strokes) {
      _stroke(metalBy, since, by, waves!, home, f.floor);
    }
    // The hit stays as it is.
    for (var i = 0; i < math.min(n, (0.055 * sr).ceil()); i++) {
      final into = ((i / sr * 1000 - 40) / 15).clamp(0.0, 1.0);
      metalBy[i] = 1 + (metalBy[i] - 1) * into;
      bodyBy[i] = 1 + (bodyBy[i] - 1) * into;
    }
  }

  // All of it together, with a round top where the kick had its own.
  final low = _lin(design.lowDb), loud = _lin(design.loud);
  // (A kick whose low fills all the room there is gets more of it by having less
  // of the rest.)
  final rest = recipe && design.lowDb > 0 ? _lin(-0.4 * design.lowDb) : 1.0;
  final out = Float32List(2 * frames);
  final fades = (0.002 * sr).round();
  // (A short kick is closed where it was: behind that is air.)
  final shuts = held || ends >= has ? frames : math.min(frames, ends);
  for (var i = 0; i < math.min(frames, shuts); i++) {
    final a = metalBy == null ? 1.0 : metalBy[i];
    final b = bodyBy == null ? 1.0 : bodyBy[i];
    final x =
        lo[i] * low +
        rest * (a == b ? up[i] * a : body[i] * b + (up[i] - body[i]) * a);
    final y = rest * (a == b ? d[i] * a : side[i] * b + (d[i] - side[i]) * a);
    var l = (x + y) * loud, r = (x - y) * loud;
    final into = sound ? 1.0 : ((i / sr * 1000 - 40) / 15).clamp(0.0, 1.0);
    if (into > 0) {
      l += (_topped(l, top) - l) * into;
      r += (_topped(r, top) - r) * into;
    }
    final left = shuts - 1 - i;
    final g = left < fades ? left / fades : 1.0;
    out[2 * i] = l * g;
    out[2 * i + 1] = r * g;
  }
  return out;
}

/// The tilt of the metal: around where, Hz, and how far at both ends, dB.
const _tiltHz = 2500.0, _tilts = 6.0;

/// [x] with a round top over 0.8 of [peak], which it never passes.
double _topped(double x, double peak) {
  const from = 0.9; // (0.8 of the 0.89 a kick goes up to)
  final a = x.abs() / peak;
  if (a <= from) return x;
  final y = from + (1 - from) * (1 - math.exp(-(a - from) / (1 - from)));
  return x < 0 ? -y * peak : y * peak;
}

/// Where in a wave the kick has the most metal by itself, from its first beat.
double _homeOf(
  Float64List waves,
  Float64List up,
  Float64List body,
  double beat,
  int sr,
) {
  var c = 0.0, s = 0.0;
  for (
    var i = (0.3 * beat * sr).round();
    i < math.min(up.length, (0.95 * beat * sr).round());
    i++
  ) {
    final e = (up[i] - body[i]).abs(), t = 2 * math.pi * waves[i];
    c += e * math.cos(t);
    s += e * math.sin(t);
  }
  // (In steps: a strike of another length is never quite the same one, and its
  // strokes must not start elsewhere for that.)
  return (math.atan2(s, c) / 2 / math.pi * 12).round() / 12 - 0.12;
}

/// Lets the metal come back in strokes: one per wave of the low, each there at
/// once and longer than the one before, until they are one sound again. [home]:
/// where in a wave they start.
void _stroke(
  Float64List metal,
  Float64List since,
  Float64List by,
  Float64List waves,
  double home,
  double? floor,
) {
  // (Between two of them it goes no further down than in a gap.)
  final least = floor == null ? 0.0 : math.pow(10, floor / 20).toDouble();
  for (var i = 0; i < metal.length; i++) {
    final t = since[i], tick = by[i];
    if (tick <= 0 || t <= 0 || t >= 0.6) continue;
    var p = waves[i] - home;
    p -= p.floorToDouble();
    final wide = 0.15 + 0.85 * math.pow(math.min(1.0, t / 0.5), 1.2);
    final q = p / wide;
    final e = (p < 0.03 ? p / 0.03 : 1.0) * math.exp(-1.2 * q * q);
    final x = t / 0.6, now = tick * (1 - x * x * x);
    // (A short one is stronger: they are as loud together as the way says.)
    final more = math.min(2.5, 1.32 / math.sqrt(wide));
    final a = metal[i] * ((1 - now) + now * e * more);
    metal[i] = math.max(
      math.min(a, math.max(metal[i], 1.1)),
      math.min(metal[i], least),
    );
  }
}
