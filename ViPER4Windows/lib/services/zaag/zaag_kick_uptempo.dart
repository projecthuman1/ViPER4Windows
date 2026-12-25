// The uptempo kicks: one machine with three joined stages. A loud steady
// tone is the hit, with the low end stepping aside under it. Then the tone
// stops at once and only the low note is left, clipped flat. Then the same
// tone comes back on top of the low note, chopped by it, up to the next kick.
// There is no air anywhere.
//
// Two flavors are built from the same parts in another way: one is a deep
// fall in pitch without a tone, one is a low note that never stops and only
// breaks at the hit.
//
// Rules it keeps: only the low tone falls, and it is under 400 Hz within
// 30 ms; the tone and the grit stand still; the low end is mono; all of it
// goes through one clip per side. Nothing is read from a file, and the same
// strike gives the same samples.
//
// The numbers of the tones were found by a search against levels per band
// and moment, the shape of the low wave and the way it chops the highs. What
// each of them does is written at [UptempoTone].

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';

/// Below this a level counts as silence, dB.
const _silent = -75.0;

/// The middle of each band of the grit, Hz.
const uptempoGritHz = <double>[500, 1000, 2000, 4000, 8000, 14000];

/// A place in the low wave where the highs are let through: where it is and
/// how far it reaches to each side, both in turns of the wave, and its level
/// against the other one, dB.
class UptempoWindow {
  final double at, wide, level;
  const UptempoWindow(this.at, this.wide, [this.level = 0]);
}

/// The character of one kick.
///
/// Every line of levels (dB, against the shared clip) has one value per
/// entry of [at], the milliseconds after the hit on a beat of [beatMs]. The
/// three stages are not written anywhere else: they are where the lines jump.
class UptempoTone {
  /// The beat its times belong to, and where its clean stage starts and ends.
  final double beatMs, cleanFrom, cleanTo;

  /// About where the tone stands. It locks to a whole multiple of the note.
  /// 0: no tone.
  final double toneHz;

  /// How far over its place the tone starts, as a share of it, and how fast
  /// it gets there, ms: the knock in the first moments.
  final double toneUp, toneUpMs;

  /// The overtones of the tone at the hit and in the tail, from the first
  /// up, dB.
  final List<double> hitTones, tailTones;

  /// The points in time, ms.
  final List<double> at;

  /// The low tone: its level, how square it is (the drive of a soft clip),
  /// and its octave, dB against it.
  final List<double> low, lowEdge, lowOctave;

  /// How much of a triangle the low wave is before that clip (0 to 1), where
  /// it is in its turn at the hit, and where the octave is against it.
  final double triangle, lowTurn, octaveTurn;

  /// How far over the note the low tone is: (ms, Hz).
  final List<(double, double)> fall;

  /// The tone at the hit, and the tone in the tail.
  final List<double> tone, tail;

  /// The grit, one line per band of [uptempoGritHz].
  final List<List<double>> grit;

  /// How deep the low wave chops the tone and the lower grit, and the grit
  /// over 1.5 kHz: 0 to 1 per point in time.
  final List<double> chop, chopHigh;

  /// Where in the low wave each of them is open, what is left elsewhere (dB),
  /// and how soft the change is, in turns.
  final List<UptempoWindow> open, openHigh;
  final double shut, shutHigh, soft;

  /// Clicks on the low wave: where in its turn, and how loud against the grit,
  /// dB. Before [allFrom] ms there are only the first two of them. They have the
  /// color of the grit at that moment, and each is the same as the one before.
  final List<(double, double)> clicks;
  final double allFrom;

  /// How far the noise of the grit is under its clicks, dB (0: as loud): a
  /// tone whose highs are the same crackle on every turn of the low wave has
  /// hardly any.
  final double dust;

  /// A hit in a group of three holds its tone up to the next one.
  final bool holdsThirds;

  /// Its clean stage is long, but in a pair of short hits it is over sooner,
  /// so that the last stage is still heard.
  final bool soonInPairs;

  /// Left alone for two beats, only the clean low note goes on, after a last
  /// short burst of the tone.
  final bool cleanLong;

  /// Short breaks in the tone of the hit: (ms, how deep in dB, half its
  /// width in ms).
  final List<(double, double, double)> dents;

  /// The sides against the middle: of the tone, and of each band of the grit
  /// (0: mono, 1: as wide as it is loud).
  final double toneWide;
  final List<double> gritWide;

  /// The knee of the clip: 2 is soft, 10 nearly a wall.
  final double clipHard;

  const UptempoTone({
    required this.beatMs,
    required this.cleanFrom,
    required this.cleanTo,
    this.toneHz = 0,
    this.toneUp = 0,
    this.toneUpMs = 3,
    this.hitTones = const [0],
    this.tailTones = const [0],
    required this.at,
    required this.low,
    required this.lowEdge,
    required this.lowOctave,
    this.triangle = 0,
    this.lowTurn = 0,
    this.octaveTurn = 0,
    this.fall = const [],
    this.tone = const [],
    this.tail = const [],
    required this.grit,
    required this.chop,
    required this.chopHigh,
    this.open = const [],
    this.openHigh = const [],
    this.shut = -20,
    this.shutHigh = -14,
    this.soft = 0.05,
    this.clicks = const [],
    this.allFrom = 0,
    this.dust = 0,
    this.holdsThirds = false,
    this.soonInPairs = false,
    this.cleanLong = false,
    this.dents = const [],
    this.toneWide = 0.1,
    this.gritWide = const [0.1, 0.2, 0.3, 0.4, 0.5, 0.6],
    this.clipHard = 5,
  });
}

/// The whole multiple of [note] the tone near [near] Hz locks to: its root or
/// its fifth, or the ninth where neither is close. Never the fifth multiple: a
/// steady tone on it is a loud major third, and most of these songs are minor.
int uptempoLock(double near, double note) {
  const cost = {1: 0.0, 3: 0.0, 9: 0.12};
  var best = 1, off = double.infinity;
  for (var k = 2; k <= 48; k++) {
    var odd = k;
    while (odd.isEven) {
      odd ~/= 2;
    }
    final dear = cost[odd];
    if (dear == null) continue;
    final d = (math.log(k * note / near) / math.ln2).abs() + dear;
    if (d < off) {
      off = d;
      best = k;
    }
  }
  return best;
}

/// A band-pass, two of the same in a row.
class _Band {
  final double _b0, _a1, _a2;
  double _p1 = 0, _p2 = 0, _q1 = 0, _q2 = 0;

  _Band._(this._b0, this._a1, this._a2);

  factory _Band(double hz, double q, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q);
    return _Band._(
      al / (1 + al),
      -2 * math.cos(w) / (1 + al),
      (1 - al) / (1 + al),
    );
  }

  double run(double x) {
    final a = _b0 * x, u = a + _p1;
    _p1 = -_a1 * u + _p2;
    _p2 = -a - _a2 * u;
    final b = _b0 * u, y = b + _q1;
    _q1 = -_a1 * y + _q2;
    _q2 = -b - _a2 * y;
    return y;
  }
}

double _lin(double db) =>
    db <= _silent ? 0 : math.exp(db * 0.11512925464970229);

/// Levels change slowly, so they are worked out once per this many samples.
const _step = 16;

/// The clip at four times the rate, so that its overtones do not fold back:
/// a short low-pass on the way up and down.
final Float64List _fir = () {
  const n = 48;
  final h = Float64List(n);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final x = i - (n - 1) / 2, u = (i + 0.5) / n;
    final w =
        0.42 -
        0.5 * math.cos(2 * math.pi * u) +
        0.08 * math.cos(4 * math.pi * u);
    h[i] = math.sin(math.pi * x * 0.235) / (math.pi * x) * w;
    sum += h[i];
  }
  for (var i = 0; i < n; i++) {
    h[i] /= sum;
  }
  return h;
}();

void _clip(Float64List x, double hard) {
  final n = x.length, h = _fir, up = Float64List((n + 24) * 4);
  for (var i = 0; i < n + 24; i++) {
    for (var p = 0; p < 4; p++) {
      var s = 0.0;
      for (var k = 0; k < 12; k++) {
        final j = i - k;
        if (j < 0) break;
        if (j < n) s += x[j] * h[k * 4 + p];
      }
      s *= 4;
      final a = s.abs();
      up[i * 4 + p] = a < 0.25
          ? s
          : s / math.exp(math.log(1 + math.exp(hard * math.log(a))) / hard);
    }
  }
  // Both filters together are 47 fine samples late: taken back here.
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    final c = i * 4 + 47;
    for (var k = 0; k < 48; k++) {
      final j = c - k;
      if (j >= 0) s += up[j] * h[k];
    }
    x[i] = s;
  }
}

/// How far the highs are let through at [u] of the low wave, dB.
double _opened(double u, List<UptempoWindow> open, double shut, double soft) {
  var best = shut;
  for (final w in open) {
    var d = (u - w.at).abs();
    d -= d.floorToDouble();
    if (d > 0.5) d = 1 - d;
    final x = ((w.wide - d) / soft + 0.5).clamp(0.0, 1.0);
    final v = shut + (w.level - shut) * x * x * (3 - 2 * x);
    if (v > best) best = v;
  }
  return best;
}

/// How hard the corner of the last clip is, and its curve for looking up: 256
/// steps to 1, up to 8.
const _lastHard = 7.0;
final Float64List _curve = Float64List.fromList([
  for (var i = 0; i <= 2048; i++)
    i / 256 / math.pow(1 + math.pow(i / 256, _lastHard), 1 / _lastHard),
]);

double _rounded(double v) {
  final x = v.abs() * 256, i = x.toInt();
  if (i >= 2048) return v < 0 ? -1 : 1;
  final y = _curve[i] + (_curve[i + 1] - _curve[i]) * (x - i);
  return v < 0 ? -y : y;
}

double _lnDb(double v) => 20 * math.log(v) / math.ln10;

/// How loud all of these kicks are to the ear (K weighted, over a beat) on
/// the middle of the home octave, and how much louder an octave up is, dB. One
/// number for all of them: the mix knows one level per flavor, and a drop that
/// goes on in another tone must not jump.
const _loudness = -9.4, _loudnessPerOctave = 1.6;

/// How much louder than a kick its held tone is: it is all hit.
const _toneLouder = 1.2;

/// The power of [l] and [r] to the ear over their first [n] samples, dB.
double _heard(Float64List l, Float64List r, int n, int sr) {
  final k = math.tan(math.pi * 1681.974 / sr), q = k / 0.70718;
  const up = 1.584865, mid = 1.258721;
  final a0 = 1 + q + k * k;
  final b0 = (up + mid * q + k * k) / a0, b1 = 2 * (k * k - up) / a0;
  final b2 = (up - mid * q + k * k) / a0;
  final a1 = 2 * (k * k - 1) / a0, a2 = (1 - q + k * k) / a0;
  final h = math.tan(math.pi * 38.1355 / sr), p = h / 0.500327;
  final c0 = 1 + p + h * h;
  final c1 = 2 * (h * h - 1) / c0, c2 = (1 - p + h * h) / c0;
  var e = 0.0;
  for (final x in [l, r]) {
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0, z1 = 0.0, z2 = 0.0;
    for (var i = 0; i < n; i++) {
      final v = x[i];
      final y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      final z = y - 2 * y1 + y2 - c1 * z1 - c2 * z2;
      x2 = x1;
      x1 = v;
      y2 = y1;
      y1 = y;
      z2 = z1;
      z1 = z;
      e += z * z;
    }
  }
  return 10 * math.log(e / math.max(1, n) + 1e-12) / math.ln10 - 0.691;
}

/// One uptempo kick of the character [k].
Float32List strikeUptempo(BeatStrike s, UptempoTone k, {double lowest = 36.7}) {
  s.check();
  final sr = s.sr, frames = s.frames;
  // Always a whole beat at least: its loudness sets the level of a short
  // piece too, or the hits of a roll would jump out of the kicks around it.
  final n = math.max(frames, (s.beat * sr).round());
  final home = foldHome(s.homeHz, lowest: lowest);
  final rise = math.pow(2, s.interval / 12).toDouble(), note = home * rise;
  final toneHz = k.toneHz <= 0
      ? 0.0
      : uptempoLock(k.toneHz, home) * home * rise;
  final hard = s.stepUp.clamp(0, 2).toDouble();

  // The hit keeps its time in ms at every tempo; what comes later follows
  // the beat. A held one gets through its clean stage in half the time, so
  // that the hit runs into the steady sound without a hole.
  final beatMs = math.max(170.0, s.beat * 1000);
  final late = (math.max(beatMs, 140) - 110) / (k.beatMs - 110);
  final early = math.min(1.0, 0.45 + 0.55 * beatMs / k.beatMs);

  // The held tone: a held one with its next hit a beat away or less. The hit
  // does not stop, it stands (the roll that never lets go). A longer one is a
  // long kick.
  final stands =
      toneHz > 0 &&
      (s.held && s.cut.beats <= 1 && frames < 1.3 * s.beat * sr ||
          k.holdsThirds && s.cut == KickCut.third);
  final standsFrom = k.cleanFrom * 0.55;
  double follow(double t) => early < 1 || late < 1
      ? (t <= 110 ? t * early : 110 * early + (t - 110) * late)
      : (t <= 110 ? t : 110 + (t - 110) * late);

  // (See [UptempoTone.soonInPairs].)
  final pair = k.soonInPairs && !s.held && s.cut == KickCut.half
      ? 0.62 * s.beat * 500 - follow(k.cleanFrom)
      : double.infinity;
  final clean = follow(k.cleanTo) - follow(k.cleanFrom);
  final sooner = pair < clean ? math.max(0.2, pair / clean) : 1.0;
  double when(double t) {
    if (stands && t > standsFrom) t = standsFrom + (t - standsFrom) * 1e4;
    if (s.held && t > k.cleanFrom) {
      final c = math.min(t, k.cleanTo) - k.cleanFrom;
      t = t - c * 0.5;
    }
    if (sooner < 1 && t > k.cleanFrom) {
      final a = follow(k.cleanFrom), x = follow(t) - a;
      return a + math.min(x, clean) * sooner + math.max(0, x - clean);
    }
    return follow(t);
  }

  // A kick that rings past its beat: the crunch has grown over the low note
  // by then, which comes back under it. (By how far the next hit is: a kick
  // may be made longer than what is heard of it.)
  final past = !s.held && s.cut.beats > 1 && frames > 1.05 * s.beat * sr;
  final at = [for (final t in k.at) when(t), if (past) when(k.beatMs + 45)];
  final steps = n ~/ _step + 2, msStep = _step * 1000 / sr;
  // The place of every step between two points, worked out once for all
  // lines.
  final seg = Int32List(steps), part = Float64List(steps);
  for (var i = 0, j = 0; i < steps; i++) {
    final t = i * msStep;
    while (j < at.length - 2 && t >= at[j + 1]) {
      j++;
    }
    seg[i] = j;
    part[i] = ((t - at[j]) / math.max(0.01, at[j + 1] - at[j])).clamp(0.0, 1.0);
  }
  Float64List line(List<double> of, {double add = 0, bool level = true}) {
    final o = Float64List(steps);
    final v = past ? [...of, of.last] : of;
    for (var i = 0; i < steps; i++) {
      final j = seg[i];
      final x = v[j] + (v[j + 1] - v[j]) * part[i];
      o[i] = level ? _lin(x <= _silent ? x : x + add) : x + add;
    }
    return o;
  }

  // Where the low note of a tail gives way to the crunch, a held one keeps
  // more of it, or a long note would have no floor.
  final floor = k.low.reduce(math.max) - 5;
  final lows = [
    for (final (i, v) in k.low.indexed)
      s.held && k.at[i] >= k.cleanTo ? math.max(v, floor) : v,
  ];
  final eLow = line(lows),
      eEdge = line(k.lowEdge, add: 0.7 * hard, level: false);
  if (stands) {
    // (No low note under a tone that stands.)
    for (var i = 0; i < steps; i++) {
      eLow[i] *= 0.08 + 0.42 * math.exp(-i * msStep / 8);
    }
  }
  final eOct = line(k.lowOctave);
  final eTone = toneHz > 0 ? line(k.tone, add: 1.2 * hard) : Float64List(steps);
  final eTail = toneHz > 0 ? line(k.tail, add: 1.6 * hard) : Float64List(steps);
  final eChop = line(k.chop, level: false);
  final eChopHigh = line(k.chopHigh, level: false);
  for (final (t, deep, wide) in k.dents) {
    final mid = when(t);
    for (var i = 0; i < steps; i++) {
      final d = (i * msStep - mid).abs() / wide;
      if (d < 1) {
        final c = math.cos(d * math.pi / 2);
        eTone[i] *= _lin(-deep * c * c);
      }
    }
  }

  // The end of the crunch of a kick that rings on (see above), and what is
  // left of everything over the low note once a clean long one is alone.
  final above = Float64List(steps)..fillRange(0, steps, 1);
  if (past) {
    final a = s.beat * 1000, low = _lin(math.max(k.low.last, floor));
    for (var i = 0; i < steps; i++) {
      final x = ((i * msStep - a) / 60).clamp(0.0, 1.0);
      eLow[i] += (math.max(low, eLow[i]) - eLow[i]) * x;
    }
    if (k.cleanLong) {
      final from = when(k.cleanTo) + 30;
      final clean = k.at.lastIndexWhere((t) => t < k.cleanTo);
      final full = _lin(k.low[clean]), edge = k.lowEdge[clean];
      for (var i = 0; i < steps; i++) {
        final x = ((i * msStep - from) / 5).clamp(0.0, 1.0);
        eLow[i] += (full - eLow[i]) * x;
        eEdge[i] += (edge - eEdge[i]) * x;
        above[i] = 1 - 0.985 * x;
        eTail[i] *= above[i];
      }
    }
  }

  // The grit: the same noise in every take, with a little of its own on top.
  // Both are kept apart per band, so that one can change without the others.
  final own = s.take == 0 ? 0.0 : 0.35, same = math.sqrt(1 - own * own);
  final gm = [Float64List(n), Float64List(n)];
  final gs = [Float64List(n), Float64List(n)];
  // (Only the bands a slow sample rate can hold.)
  final bands = [
    for (final (b, hz) in uptempoGritHz.indexed)
      if (hz < 0.42 * sr) b,
  ];
  final click = [
    if (k.clicks.isNotEmpty)
      for (final b in bands) _Band(uptempoGritHz[b], 1.4, sr),
  ];
  final dust = click.isEmpty ? 1.0 : _lin(k.dust);
  final lines = <Float64List>[];
  for (final b in bands) {
    final e = line(k.grit[b], add: (0.8 + 0.25 * b) * hard);
    if (click.isEmpty && e.every((v) => v == 0)) continue;
    if (k.cleanLong && past) {
      for (var i = 0; i < steps; i++) {
        e[i] *= above[i];
      }
    }
    final hz = uptempoGritHz[b];
    // This keeps the level of a band at one whatever the rate is.
    final gain = math.sqrt(3 * sr * 1.4 / (math.pi * hz) * 2);
    if (click.isNotEmpty) lines.add(e);
    final a = KickNoise(11 + b), c = KickNoise(31 + b);
    final a2 = KickNoise(111 + b + 40 * s.take);
    final c2 = KickNoise(131 + b + 40 * s.take);
    final fm = _Band(hz, 1.4, sr), fs = _Band(hz, 1.4, sr);
    final wide = k.gritWide[b], m = gm[b < 2 ? 0 : 1], w = gs[b < 2 ? 0 : 1];
    for (var i = 0; i < n; i++) {
      final q = i ~/ _step, f = (i % _step) / _step;
      final g = (e[q] + (e[q + 1] - e[q]) * f) * gain * dust;
      var x = a.next(), y = c.next();
      if (own > 0) {
        x = x * same + a2.next() * own;
        y = y * same + c2.next() * own;
      }
      m[i] += fm.run(x) * g;
      w[i] += fs.run(y) * g * wide;
    }
  }

  // The overtones that stay under 17 kHz (less where the rate is slow).
  final highest = math.min(17000, 0.42 * sr);
  List<(double, double, double)> tones(List<double> v) => [
    for (final (i, d) in v.indexed)
      if (d > -60 && (i + 1) * toneHz < highest)
        (i + 1.0, _lin(d), math.min(1.2, k.toneWide * math.sqrt(i + 1.0))),
  ];
  final hitTones = tones(k.hitTones), tailTones = tones(k.tailTones);

  // The way through the gate, in 256 places of the low wave.
  Float64List way(List<UptempoWindow> open, double shut) =>
      Float64List.fromList([
        for (var i = 0; i <= 256; i++)
          open.isEmpty ? 0 : _opened(i / 256, open, shut, k.soft),
      ]);
  final gate = way(k.open, k.shut), gateHigh = way(k.openHigh, k.shutHigh);

  final over = Float64List(steps), bend = Float64List(steps);
  final fall = [for (final (t, v) in k.fall) (when(t), v)];
  for (var i = 0; i < steps; i++) {
    final t = i * msStep;
    if (fall.isNotEmpty && t < fall.last.$1) {
      for (var j = 1; j < fall.length; j++) {
        final (t1, v1) = fall[j];
        if (t < t1) {
          final (t0, v0) = fall[j - 1];
          over[i] = v0 + (v1 - v0) * (t - t0) / (t1 - t0);
          break;
        }
      }
    }
    bend[i] = math.pow(2, s.bend.at(t / 1000 / s.beat) / 12).toDouble();
  }

  final left = Float64List(n), right = Float64List(n);
  final fadeIn = 0.0008 * sr;
  final clicksFrom = (when(k.allFrom) * sr / 1000).round();
  // A click has the energy of one millisecond of the grit.
  final clickGain = [
    for (final (_, v) in k.clicks) _lin(v) * math.sqrt(sr / 3000),
  ];
  final bandGain = [
    for (final b in bands)
      math.sqrt(3 * sr * 1.4 / (math.pi * uptempoGritHz[b]) * 2),
  ];
  var turn = k.lowTurn - k.lowTurn.floorToDouble(), toneTurn = 0.0;
  var up = k.toneUp;
  final upDrop = math.exp(-1000 / sr / k.toneUpMs);
  for (var i = 0; i < n; i++) {
    final q = i ~/ _step, f = (i % _step) / _step;
    double now(Float64List e) => e[q] + (e[q + 1] - e[q]) * f;

    final was = turn;
    turn += (note * now(bend) + now(over)) / sr;
    turn -= turn.floorToDouble();
    final a = 2 * math.pi * turn;
    final sine = math.sin(a);
    final tri = turn < 0.25
        ? 4 * turn
        : turn < 0.75
        ? 2 - 4 * turn
        : 4 * turn - 4;
    final edge = math.max(0.05, now(eEdge));
    final wave = edge * (sine + (tri - sine) * k.triangle);
    final e1 = math.exp(2 * wave), e2 = math.exp(2 * edge);
    var low = (e1 - 1) / (e1 + 1) * (e2 + 1) / (e2 - 1);
    low += now(eOct) * math.sin(2 * a + 2 * math.pi * k.octaveTurn);
    low *= now(eLow);

    final place = turn * 256, p0 = place.floor(), pf = place - p0;
    final g = _lin(
      math.max(-70, (gate[p0] + (gate[p0 + 1] - gate[p0]) * pf) * now(eChop)),
    );
    final gh = _lin(
      math.max(
        -70,
        (gateHigh[p0] + (gateHigh[p0 + 1] - gateHigh[p0]) * pf) *
            now(eChopHigh),
      ),
    );

    var tm = 0.0, ts = 0.0;
    if (toneHz > 0) {
      toneTurn += toneHz * (1 + up) / sr;
      toneTurn -= toneTurn.floorToDouble();
      up *= upDrop;
      final h = now(eTone), t = now(eTail);
      final w = 2 * math.pi * toneTurn;
      if (h > 0) {
        for (final (m, v, wide) in hitTones) {
          final x = m * w;
          tm += h * v * math.sin(x);
          ts += h * v * wide * math.cos(x);
        }
      }
      if (t > 0) {
        for (final (m, v, wide) in tailTones) {
          final x = m * w;
          tm += t * v * math.sin(x);
          ts += t * v * wide * math.cos(x);
        }
      }
    }
    var mid = low + g * (tm + gm[0][i]) + gh * gm[1][i];
    if (click.isNotEmpty) {
      var hit = 0.0;
      for (var c = 0; c < k.clicks.length; c++) {
        if (c >= 2 && i < clicksFrom) break;
        final p = k.clicks[c].$1;
        if (was < turn ? was < p && p <= turn : p > was || p <= turn) {
          hit += clickGain[c];
        }
      }
      for (var b = 0; b < click.length; b++) {
        mid += click[b].run(hit) * now(lines[b]) * bandGain[b];
      }
    }
    final side = g * (ts + gs[0][i]) + gh * gs[1][i];
    final open = i < fadeIn ? i / fadeIn : 1.0;
    left[i] = (mid + side) * open;
    right[i] = (mid - side) * open;
  }

  // One clip per side: the low wave is the same in both, so it chops the
  // highs in both at the same moments.
  _clip(left, k.clipHard);
  _clip(right, k.clipHard);

  // To its loudness. What would stand over the peak then is rounded off by a
  // second clip, as the last stage of a loud kick does.
  const peak = 0.89;
  final octaves = (math.log(note / 52) / math.ln2).clamp(-0.5, 1.5);
  final want =
      _loudness + _loudnessPerOctave * octaves + (stands ? _toneLouder : 0);
  final beatLong = math.min(n, (s.beat * sr).round());
  final span = s.held && !stands ? n : beatLong;
  // (How hard it has to go into that clip is found on a plain copy of its
  // curve first, so that the clip itself is needed only once.)
  var loud = 1.0;
  final tryLeft = Float64List(span), tryRight = Float64List(span);
  for (var round = 0; round < 8; round++) {
    for (var i = 0; i < span; i++) {
      tryLeft[i] = _rounded(left[i] * loud);
      tryRight[i] = _rounded(right[i] * loud);
    }
    final off = want - _heard(tryLeft, tryRight, span, sr) - _lnDb(peak);
    if (off.abs() < 0.05) break;
    // (The curve takes a part of every step back, so the steps are longer.)
    loud *= _lin((1.5 * off).clamp(-12.0, 12.0));
  }
  var high = 0.0;
  for (var i = 0; i < n; i++) {
    left[i] *= loud;
    right[i] *= loud;
    high = math.max(high, math.max(left[i].abs(), right[i].abs()));
  }
  // (Once is enough for most of them: a very round one still stands too high
  // at its loudness after that, and goes through it again. The last step needs
  // some room as well, it moves the wave a little.)
  const most = peak * 0.88;
  for (var round = 0; round < 4; round++) {
    if (high > 0.6) {
      _clip(left, _lastHard);
      _clip(right, _lastHard);
    }
    final even = _lin(want - _heard(left, right, span, sr));
    high = 0;
    for (var i = 0; i < n; i++) {
      left[i] *= even;
      right[i] *= even;
      high = math.max(high, math.max(left[i].abs(), right[i].abs()));
    }
    if (high <= most) break;
    if (round < 3) {
      for (var i = 0; i < n; i++) {
        left[i] /= most;
        right[i] /= most;
      }
    }
  }
  final mid = Float64List(frames), side = Float64List(frames);
  var power = 0.0;
  for (var i = 0; i < frames; i++) {
    mid[i] = (left[i] + right[i]) / 2;
    side[i] = (left[i] - right[i]) / 2;
    power += mid[i] * mid[i];
  }
  // The last step sets every strike to the same peak: that is taken back, so
  // that a short piece keeps the level of the kick it is a piece of.
  final out = finishStrike(mid, side, sr, peak: peak);
  var alike = 0.0, top = 0.0;
  for (var i = 0; i < frames; i++) {
    alike += (out[2 * i] + out[2 * i + 1]) / 2 * mid[i];
    top = math.max(top, math.max(out[2 * i].abs(), out[2 * i + 1].abs()));
  }
  final back = math.min(power / math.max(1e-12, alike), peak / top);
  for (var i = 0; i < out.length; i++) {
    out[i] *= back;
  }
  return out;
}

/// The typical beep.
const _beep = UptempoTone(
  beatMs: 285.71,
  cleanFrom: 90,
  cleanTo: 142,
  toneHz: 370.6,
  toneUp: 0.3,
  toneUpMs: 3,
  hitTones: [
    0, -58, -8.2, -56, -13.7, -30.7, -15.4,
    -57.9, -24.3, -43.4, -32.6, -26.5, -28.3, // first up
  ],
  tailTones: [
    0, -4.9, -9.1, -18.2, -32.7, -55.9, -31.2,
    -41.8, -57.5, -57.2, -29.8, -27.9, -27.6, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 38, 57.8, 87.5, // hit
    92.5, 110.8, 139.5, // clean
    144.5, 177.2, 219.4, 278.7, // tail
  ],
  low: [
    -14.7, -18, -15.9, -22.8, -52.3, -27.1, -13.4, // hit
    -11, -12.5, -13.9, // clean
    -11.2, -14.7, -11.4, -14.3, // tail
  ],
  lowEdge: [
    8.93, 0.53, 0.47, 1.37, 5.05, 0.05, 0.05, // hit
    1.76, 2.33, 3.03, // clean
    2.09, 2.46, 0.94, 1.89, // tail
  ],
  lowOctave: [
    -9, -9, -60, -55.3, -41.6, -29.8, -17.4, // hit
    -23.4, -24.8, -46.2, // clean
    -44.4, -23.7, -40.8, -59.1, // tail
  ],
  triangle: 0.047,
  lowTurn: 0.137,
  octaveTurn: 0.098,
  tone: [
    -25.1, -21.7, -19.1, -17.3, -16.4, -14.9, -21.3, // hit
    -17.7, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -42.5, // clean
    -27.6, -17.7, -20, -18.3, // tail
  ],
  grit: [
    [
      -24.2, -29.3, -33, -50.3, -35.3, -35.5, -21.6,
      -24, -42.8, -56.3, -38.8, -31.7, -37.9, -47.8, // 500 Hz
    ],
    [
      -24.5, -29.9, -27.7, -35.8, -49.1, -44.8, -31,
      -33.7, -50.3, -66.6, -66.7, -42.7, -24, -34.9, // 1000 Hz
    ],
    [
      -35.2, -30.8, -40.7, -52.5, -39.2, -32.8, -33.7,
      -29.6, -49.1, -57.1, -38.1, -29.5, -33, -30.6, // 2000 Hz
    ],
    [
      -33, -32.8, -34, -33.3, -35.2, -32.9, -34.3,
      -33.1, -46, -80, -40.1, -33.8, -34.3, -34.1, // 4000 Hz
    ],
    [
      -32.6, -34.4, -34.7, -36, -34, -35, -35.6,
      -34.4, -44.7, -80, -53.2, -31.3, -35.9, -35.2, // 8000 Hz
    ],
    [
      -36.5, -33.3, -35.6, -34.5, -37.9, -40.1, -38.4,
      -35.7, -44, -80, -63.5, -35.8, -33.9, -37.1, // 14000 Hz
    ],
  ],
  chop: [
    0, 0, 0, 0, 0.02, 0, 0, // hit
    0.1, 0.35, 0.89, // clean
    1.08, 0.84, 0.83, 1.07, // tail
  ],
  chopHigh: [
    0, 0, 0, 0, 0, 0, 0, // hit
    0.11, 0.99, 1.4, // clean
    1.4, 0.68, 0.47, 0.62, // tail
  ],
  open: [UptempoWindow(0.457, 0.113), UptempoWindow(-0.011, 0.125, -0.4)],
  openHigh: [UptempoWindow(0.603, 0.123), UptempoWindow(0.159, 0.121)],
  shut: -21.6,
  shutHigh: -18.7,
  soft: 0.039,
  clicks: [(0.088, -5.3), (0.666, -6.7)],
  allFrom: 0,
  dents: [(29.2, 2.1, 5.7), (61.7, 4.6, 4.6)],
  gritWide: [0.73, 0.48, 0.27, 0.36, 0.38, 0.46],
  clipHard: 6.12,
);

/// A beep a fourth higher; its tail is one steady grain.
const _beepHigh = UptempoTone(
  beatMs: 333.33,
  cleanFrom: 75,
  cleanTo: 150,
  toneHz: 496,
  toneUp: 0.5,
  toneUpMs: 2.4,
  hitTones: [
    0, -22.8, -15, -28.2, -19.2, -35, -35.2,
    -45.6, -36.2, -40.9, -34.9, -32.6, -25.1, // first up
  ],
  tailTones: [
    0, -8.7, -17.9, -20.1, -16.1, -13, -52.5,
    -58, -46.5, -32.5, -29.7, -26.7, -29.8, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 38, 48.5, 72.5, // hit
    77.5, 105, 147.5, // clean
    152.5, 195.1, 249.2, 326.3, // tail
  ],
  low: [
    -12.5, -8.8, -18, -18.2, -25.7, -28.4, -35.2, // hit
    -18.5, -8.9, -15.1, // clean
    -10.6, -13.6, -13.3, -14, // tail
  ],
  lowEdge: [
    0.97, 0.05, 0.05, 1.56, 0.37, 1.42, 0.76, // hit
    3.03, 2, 3.15, // clean
    2.75, 2.41, 1.65, 2.3, // tail
  ],
  lowOctave: [
    -9, -20.1, -22.2, -19.5, -13, -36.1, -17.4, // hit
    -9, -28, -60, // clean
    -60, -59.1, -58.5, -59.1, // tail
  ],
  triangle: 0.29,
  lowTurn: 0.542,
  octaveTurn: -0.192,
  fall: [
    (0, 3.9), (72.5, 3.8), (90.6, 0.2), (102, 0), // ms, Hz
  ],
  tone: [
    -19.5, -19, -21.9, -11.3, -17.4, -8.6, -14.8, // hit
    -14.8, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -16.1, // clean
    -25.1, -20.6, -17.7, -20.8, // tail
  ],
  grit: [
    [
      -23.4, -32.7, -35.3, -33.6, -53.6, -37.4, -37.1,
      -31.7, -35.7, -36.6, -24.4, -46, -41.6, -31.9, // 500 Hz
    ],
    [
      -30.4, -29.3, -25.9, -28.9, -47.6, -38, -27.8,
      -30.8, -36.7, -48.8, -33.6, -29.5, -35, -38.4, // 1000 Hz
    ],
    [
      -37.1, -31.9, -32.1, -37.1, -37.5, -56.8, -51.9,
      -35.5, -43.2, -31.4, -29.2, -30, -33.3, -35.3, // 2000 Hz
    ],
    [
      -29.8, -31.3, -30.7, -32.5, -36.6, -43.5, -34.4,
      -37.3, -52.1, -29.7, -29.8, -29.6, -33.8, -34.5, // 4000 Hz
    ],
    [
      -35.9, -35.2, -36.2, -37, -34.5, -35.5, -36.5,
      -35.6, -42.3, -41.7, -35.8, -31.2, -33.5, -35.1, // 8000 Hz
    ],
    [
      -38.8, -34.4, -36.5, -33.5, -36.4, -35.9, -30.5,
      -39.6, -41.7, -40.6, -36.3, -35.8, -35, -38.3, // 14000 Hz
    ],
  ],
  chop: [
    0.21, 0.42, 0, 0, 0.15, 0.39, 0.09, // hit
    1.4, 0.96, 0.31, // clean
    0.34, 0.95, 1.26, 1.06, // tail
  ],
  chopHigh: [
    0, 0.39, 0.14, 0, 0, 0.77, 0.18, // hit
    0.97, 0.84, 1.4, // clean
    0.96, 0.56, 1.17, 1.4, // tail
  ],
  open: [UptempoWindow(0.649, 0.186), UptempoWindow(0.095, 0.105, -1.7)],
  openHigh: [UptempoWindow(0.39, 0.143), UptempoWindow(0.88, 0.085)],
  shut: -11,
  shutHigh: -5.1,
  soft: 0.142,
  dents: [(22.2, 2.5, 2), (48.8, 2.4, 2.5)],
  gritWide: [1.2, 0.82, 0.96, 1.13, 1.05, 1.08],
  clipHard: 3.12,
);

/// A short beep between the two, over a fuller tail.
const _beepShort = UptempoTone(
  beatMs: 269.5,
  cleanFrom: 52,
  cleanTo: 117,
  toneHz: 462.5,
  toneUp: 0.16,
  toneUpMs: 2.4,
  hitTones: [
    0, -17.6, -17.5, -27.3, -17.2, -23.7, -26.9,
    -58, -47, -34.2, -38, -35.7, -24.2, // first up
  ],
  tailTones: [
    0, -13.3, -24.2, -29.4, -16.2, -20.1, -19.4,
    -48.5, -56.3, -57.5, -40.3, -19.4, -26.6, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 49.5, // hit
    54.5, 78, 114.5, // clean
    119.5, 154.4, 199.2, 262.5, // tail
  ],
  low: [
    -21.8, -17.1, -36.7, -30.3, -11.2, // hit
    -16, -11.4, -13.9, // clean
    -12.8, -15.5, -14.7, -17.5, // tail
  ],
  lowEdge: [
    1.79, 0.05, 7.83, 1.22, 0.05, // hit
    2.64, 3.24, 1.96, // clean
    2.96, 1.52, 0.93, 2.46, // tail
  ],
  lowOctave: [
    -60, -60, -58.5, -60, -9, // hit
    -30.8, -19.8, -59.8, // clean
    -25.2, -14.5, -20.4, -9, // tail
  ],
  triangle: 0,
  lowTurn: 0.917,
  octaveTurn: 0.174,
  tone: [
    -20.6, -13.4, -12.3, -11.7, -16.9, // hit
    -41.9, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, // hit
    -80, -80, -43.1, // clean
    -16.4, -17.7, -16.7, -19.3, // tail
  ],
  grit: [
    [
      -13.6, -27, -42.2, -43.8, -54.8,
      -27.5, -33.9, -36.7, -80, -80, -51.3, -24.7, // 500 Hz
    ],
    [
      -80, -65.6, -50.1, -35.1, -31,
      -32.9, -37.5, -41.7, -24.1, -27.7, -30.1, -39.8, // 1000 Hz
    ],
    [
      -29.7, -37.7, -49.7, -30.4, -25.6,
      -34.8, -37.6, -33, -29.9, -38.9, -28.7, -30.3, // 2000 Hz
    ],
    [
      -25.9, -28.5, -27.1, -28.8, -31.4,
      -32.7, -34.7, -37.5, -30.4, -32.3, -33.1, -34.5, // 4000 Hz
    ],
    [
      -25.6, -32, -37.1, -29.4, -31.3,
      -34.8, -33.7, -40.9, -30, -28.7, -32.6, -31.9, // 8000 Hz
    ],
    [
      -35, -31.5, -37.1, -35.1, -40,
      -34.1, -33.3, -43.5, -28.8, -31.8, -34.3, -32.4, // 14000 Hz
    ],
  ],
  chop: [
    0.56, 0.12, 0.04, 0.13, 0, // hit
    0.46, 0.33, 0.41, // clean
    1.07, 1.14, 1.13, 0.6, // tail
  ],
  chopHigh: [
    0, 0, 0.17, 0, 0.4, // hit
    0, 1.04, 1.4, // clean
    0.42, 0.17, 0.98, 1.27, // tail
  ],
  open: [UptempoWindow(0.033, 0.095), UptempoWindow(0.57, 0.03)],
  openHigh: [UptempoWindow(0.86, 0.235), UptempoWindow(0.418, 0.089)],
  shut: -10.5,
  shutHigh: -18.4,
  soft: 0.08,
  clicks: [(0.03, -8.1), (0.42, -1.9), (0.758, -4.1)],
  allFrom: 0,
  holdsThirds: true,
  gritWide: [0, 0.88, 0.12, 0.25, 0.31, 0.41],
  clipHard: 2.5,
);

/// The typical deep drop: it stops for a moment on the way down.
const _drop = UptempoTone(
  beatMs: 352.94,
  cleanFrom: 58,
  cleanTo: 178,
  at: [
    0, 6, 14, 25, 55.5, // hit
    60.5, 106, 175.5, // clean
    180.5, 221, 272.6, 345.9, // tail
  ],
  low: [
    -16.9, -10.9, -18.1, -13.7, -7.6, // hit
    -9.6, -4, -2.7, // clean
    -3.2, -5.3, -6.4, -5.2, // tail
  ],
  lowEdge: [
    0.6, 0.6, 3.89, 3.5, 0.59, // hit
    1.75, 1.93, 0.72, // clean
    2.26, 1, 3.08, 2.35, // tail
  ],
  lowOctave: [
    -52.5, -55.5, -33.4, -9, -60, // hit
    -58.7, -60, -14.6, // clean
    -59.7, -58.8, -60, -13.7, // tail
  ],
  triangle: 0.306,
  lowTurn: 0.375,
  octaveTurn: 0.369,
  fall: [
    (0, 2556.9), (1.1, 2256.9), (3, 1376.9), (5.1, 1146.9), (8, 896.9),
    (10, 706.9), (13, 516.9), (17, 376.9), (22, 196.9), (29, 104.9),
    (33.5, 61.9), (57.4, 60.9), (65.5, 26.5), (78.7, 21), (92.1, 20.7),
    (107.1, 18.4), (109.2, 12.9), (121.2, 9.9), (127.8, 6.9), (150.3, 3.2),
    (149.2, 0.4), (171.3, 0), // ms, Hz
  ],
  grit: [
    [
      -27.3, -7.9, -67.4, -80, -37.4,
      -31.5, -30.6, -47, -25.4, -29.9, -31, -30.4, // 500 Hz
    ],
    [
      -39, -25.7, -28.6, -22.4, -27.2,
      -27.3, -33.3, -30.7, -27, -24.2, -25.6, -24.6, // 1000 Hz
    ],
    [
      -26.5, -29, -35.7, -37, -30.6,
      -29.8, -31.6, -34.4, -38.1, -33.6, -27.5, -26.5, // 2000 Hz
    ],
    [
      -21.7, -31.3, -26.4, -28, -28.7,
      -30.1, -29.1, -39.1, -23.6, -25.5, -26.4, -24, // 4000 Hz
    ],
    [
      -19.1, -48.2, -29.3, -25.7, -32.1,
      -30.8, -44.3, -28.1, -42.2, -24.8, -23.2, -30.6, // 8000 Hz
    ],
    [
      -29.6, -31.5, -37.9, -29.5, -34.5,
      -47.8, -44.3, -25.7, -53.8, -29.8, -31, -30, // 14000 Hz
    ],
  ],
  chop: [
    0, 0, 0.58, 1.36, 1.21, // hit
    0, 0, 0.29, // clean
    0.28, 1.4, 0, 0, // tail
  ],
  chopHigh: [
    0.51, 0.78, 0, 0.01, 0, // hit
    1.4, 1.4, 0.61, // clean
    0.03, 0.26, 1.1, 0.92, // tail
  ],
  open: [UptempoWindow(0.279, 0.055), UptempoWindow(0.757, 0.15, -0.9)],
  openHigh: [UptempoWindow(0.062, 0.119), UptempoWindow(0.122, 0.034, -4.6)],
  shut: -28.8,
  shutHigh: -7.6,
  soft: 0.01,
  clicks: [(0.949, 8), (0.45, 8.2), (0.163, 12.1), (0.693, 10.9)],
  allFrom: 50,
  dust: -2.2,
  soonInPairs: true,
  gritWide: [0.12, 0.07, 0, 0.37, 0.38, 0.03],
  clipHard: 10.22,
);

/// The fast one, with grit all the way.
const _dropFast = UptempoTone(
  beatMs: 249.16,
  cleanFrom: 55,
  cleanTo: 110,
  at: [
    0, 6, 14, 25, 52.5, // hit
    57.5, 77, 107.5, // clean
    112.5, 144, 184.9, 242.2, // tail
  ],
  low: [
    -16.2, -15, -16.9, -17.9, -8.8, // hit
    -8.3, -12.4, -8.6, // clean
    -6.6, -13.2, -14.3, -13, // tail
  ],
  lowEdge: [
    0.05, 1.04, 1.91, 1.36, 0.23, // hit
    1.98, 2.92, 2.69, // clean
    0.05, 4.64, 5.38, 5.18, // tail
  ],
  lowOctave: [
    -10.2, -26.1, -59.5, -18.4, -9, // hit
    -28.2, -30.2, -14.6, // clean
    -28.3, -25.6, -15.7, -44.7, // tail
  ],
  triangle: 0.124,
  lowTurn: 0.042,
  octaveTurn: 0.4,
  fall: [
    (0, 2657.9), (4, 2507.9), (7, 2192.9), (9, 1862.9), (11, 1617.9),
    (14, 1077.9), (17, 857.9), (20, 757.9), (24, 557.9), (28, 347.9),
    (33, 259.9), (38, 220.9), (45, 151.9), (48, 105.9), (55, 82.9),
    (60, 64.9), (65, 53.7), (70, 39.9), (77, 31.9), (84, 21.4),
    (91.6, 17.1), (102.3, 16.6), (108.7, 13.1), (121.4, 9.3), (140, 2.5),
    (160.6, 0), // ms, Hz
  ],
  grit: [
    [
      -3.4, -18, -80, -49.3, -26.1,
      -19.7, -21.9, -39, -32.2, -31.2, -33.7, -30.2, // 500 Hz
    ],
    [
      -22.9, -23.2, -43.1, -21.2, -29,
      -80, -35.7, -32, -34.6, -31.9, -35, -26.1, // 1000 Hz
    ],
    [
      -43.4, -34.7, -11.5, -23.2, -29.1,
      -30.5, -31.4, -23.3, -18.5, -22.8, -22.9, -21.8, // 2000 Hz
    ],
    [
      -22.8, -24.5, -23.3, -25.3, -28.7,
      -40.9, -37.2, -26.7, -23.2, -27.8, -27.5, -26.7, // 4000 Hz
    ],
    [
      -18.7, -18.6, -25, -17.6, -28.9,
      -57.6, -44.7, -31.1, -22.5, -25.9, -24.2, -24.7, // 8000 Hz
    ],
    [
      -38.1, -24.8, -28.8, -34.8, -60,
      -52.3, -45.8, -41.4, -33.1, -31.8, -34.6, -32.6, // 14000 Hz
    ],
  ],
  chop: [
    1.08, 0.47, 1.4, 0, 0.13, // hit
    0.68, 0.62, 0.97, // clean
    1.4, 1.22, 0.69, 1.4, // tail
  ],
  chopHigh: [
    0, 0.08, 1.4, 0.43, 0.4, // hit
    0, 0.58, 1.4, // clean
    1.28, 0.91, 0.96, 0.77, // tail
  ],
  open: [UptempoWindow(0.28, 0.175), UptempoWindow(0.912, 0.239, -9.6)],
  openHigh: [UptempoWindow(0.866, 0.16), UptempoWindow(0.253, 0.092, -1.3)],
  shut: -7,
  shutHigh: -9.5,
  soft: 0.09,
  gritWide: [0.49, 0.43, 0.72, 0.96, 0.82, 0.93],
  clipHard: 6.13,
);

/// The old one: clean on its way down, then a bass on the half beat.
const _dropBass = UptempoTone(
  beatMs: 374.98,
  cleanFrom: 60,
  cleanTo: 187,
  at: [
    0, 6, 14, 25, 57.5, // hit
    62.5, 110.8, 184.5, // clean
    189.5, 233.2, 288.7, 368, // tail
  ],
  low: [
    -42, -12.8, -23.3, -14.6, -11, // hit
    -14.7, -10.7, -17.7, // clean
    -14, -14.6, -16.6, -16.8, // tail
  ],
  lowEdge: [
    0.08, 0.71, 0.95, 2.22, 1.33, // hit
    1.27, 0.91, 1.45, // clean
    1.46, 7.07, 5.7, 3.17, // tail
  ],
  lowOctave: [
    -59.5, -24, -9, -9, -60, // hit
    -32.1, -17.9, -49, // clean
    -14.7, -15.6, -19.6, -11.7, // tail
  ],
  triangle: 0.233,
  lowTurn: 0.095,
  octaveTurn: -0.195,
  fall: [
    (0, 1445), (6, 945), (8.8, 675), (12, 445), (15, 335),
    (22, 158), (30.1, 125), (39.7, 110), (46.2, 97), (52.5, 66),
    (62.7, 56.2), (72, 40), (82.6, 29.7), (96, 19), (111.2, 14.3),
    (126.7, 7.1), (138.8, 0.5), (159.5, -4.5), (175.4, 7.6), (187.4, 14.4),
    (206.4, 0.6), (218.5, 0), // ms, Hz
  ],
  grit: [
    [
      -33.2, -24.5, -63.1, -80, -80,
      -32.6, -54.9, -45.7, -20.8, -26.8, -39.7, -36.3, // 500 Hz
    ],
    [
      -80, -66.9, -28.7, -29.2, -37.1,
      -31.6, -44.2, -80, -25.2, -26.5, -33.9, -80, // 1000 Hz
    ],
    [
      -21.1, -17.9, -26.3, -36.9, -37.9,
      -32.1, -55.4, -51.2, -30.4, -32.2, -56.9, -45.4, // 2000 Hz
    ],
    [
      -31.6, -27.1, -34.3, -37.6, -43.8,
      -32.1, -59.2, -62.3, -42, -31.6, -39.4, -80, // 4000 Hz
    ],
    [
      -32.6, -35.5, -45.3, -35.3, -44.8,
      -32.8, -58.1, -80, -34.1, -32.8, -40.1, -80, // 8000 Hz
    ],
    [
      -80, -41.3, -52.8, -65.6, -80,
      -43.9, -52.3, -80, -41.1, -40.2, -80, -80, // 14000 Hz
    ],
  ],
  chop: [
    0.25, 0.08, 0, 0.05, 0.26, // hit
    0, 1.3, 1.4, // clean
    0.78, 1.4, 0.7, 1.4, // tail
  ],
  chopHigh: [
    0, 0.08, 0.09, 0.58, 0.4, // hit
    0.16, 0.95, 0.99, // clean
    0.34, 0.29, 1.01, 1.02, // tail
  ],
  open: [UptempoWindow(0.168, 0.104), UptempoWindow(0.771, 0.123, -1)],
  openHigh: [UptempoWindow(0.729, 0.023), UptempoWindow(0.619, 0.03)],
  shut: -9.1,
  shutHigh: -4.8,
  soft: 0.01,
  gritWide: [0.86, 0.81, 0.48, 1.13, 1.2, 1.2],
  clipHard: 12,
);

/// The typical one: the shortest knock and the longest build.
const _crunch = UptempoTone(
  beatMs: 292.7,
  cleanFrom: 44,
  cleanTo: 155,
  toneHz: 349,
  toneUp: 0.4,
  toneUpMs: 3,
  hitTones: [
    0, -10.2, -14.2, -57.2, -31.7, -46.6, -26.9,
    -25, -29, -42.1, -35.9, -31.7, -53.6, // first up
  ],
  tailTones: [
    0, -5.9, -20.1, -17.4, -32.4, -29.7, -27.4,
    -57.1, -57.2, -57.5, -57.7, -57.8, -58, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 41.5, // hit
    46.5, 88.4, 152.5, // clean
    157.5, 188.7, 229.1, 285.7, // tail
  ],
  low: [
    -21.3, -19.6, -28.6, -24.5, // hit
    -12.1, -14.6, -14.3, // clean
    -13.7, -17.1, -19.1, -23.1, // tail
  ],
  lowEdge: [
    1.34, 1.62, 0.05, 1.94, // hit
    2.43, 1.75, 2.97, // clean
    2.37, 0.73, 1.86, 0.65, // tail
  ],
  lowOctave: [
    -33.7, -22, -15.8, -31.7, // hit
    -15.6, -39.1, -14.9, // clean
    -21.3, -36.5, -11, -15.3, // tail
  ],
  triangle: 0,
  lowTurn: 0.542,
  octaveTurn: 0.014,
  fall: [
    (0, 2.1), (64.1, 1.5), (128.8, 0.7), (153.5, 0), // ms, Hz
  ],
  tone: [
    -21.8, -14.5, -9, -18.9, // hit
    -42.5, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, // hit
    -80, -80, -27.9, // clean
    -24.5, -21.2, -16.2, -16.3, // tail
  ],
  grit: [
    [
      -17.6, -30.1, -38.9, -33.9,
      -51, -56.5, -36.5, -25.4, -32.9, -44.2, -20.1, // 500 Hz
    ],
    [
      -80, -32.2, -24.4, -44.6,
      -50.9, -61, -32.2, -44.2, -28.7, -34.7, -32, // 1000 Hz
    ],
    [
      -33.2, -34.9, -31, -34,
      -49.7, -60.6, -80, -37, -33.3, -32.7, -33.8, // 2000 Hz
    ],
    [
      -29.5, -36.3, -36.5, -39.7,
      -48.4, -60.7, -45.4, -45, -35.1, -34.7, -36.3, // 4000 Hz
    ],
    [
      -32.6, -38.7, -37.8, -35.7,
      -55.6, -80, -35.4, -42.6, -35, -36.2, -33.8, // 8000 Hz
    ],
    [
      -41, -40.8, -42.6, -43.6,
      -49.7, -66.7, -42.1, -40.9, -40.2, -38.2, -40.1, // 14000 Hz
    ],
  ],
  chop: [
    0, 0.64, 0.6, 0.67, // hit
    0.56, 0.01, 0.63, // clean
    1.4, 0.54, 0.79, 0.47, // tail
  ],
  chopHigh: [
    0, 0, 0.06, 0, // hit
    0.05, 0.98, 0.57, // clean
    0.04, 0.79, 0.93, 0.49, // tail
  ],
  open: [UptempoWindow(0.843, 0.169), UptempoWindow(0.519, 0.056, -6.1)],
  openHigh: [UptempoWindow(0.882, 0.053), UptempoWindow(0.645, 0.03)],
  shut: -9.7,
  shutHigh: -4.9,
  soft: 0.02,
  soonInPairs: true,
  gritWide: [0.86, 0.54, 0.78, 1.2, 1.11, 1.02],
  clipHard: 8.99,
);

/// A longer, rattling hit and a tail that is there at once.
const _crunchHigh = UptempoTone(
  beatMs: 346.24,
  cleanFrom: 88,
  cleanTo: 180,
  toneHz: 436.5,
  toneUp: 0.4,
  toneUpMs: 3.6,
  hitTones: [
    0, -23.9, -18.9, -48.4, -57.9, -40, -27.9,
    -33.8, -32.5, -37, -27.3, -38, -36.3, // first up
  ],
  tailTones: [
    0, -13.1, -22.2, -24.1, -30.5, -39.6, -38.8,
    -44.1, -52.8, -34.5, -29.5, -46.6, -40.8, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 38, 56.6, 85.5, // hit
    90.5, 124.8, 177.5, // clean
    182.5, 220.8, 269.8, 339.3, // tail
  ],
  low: [
    -15.7, -35.7, -19.4, -21.6, -26.6, -13.5, -22.1, // hit
    -15, -11.4, -15.6, // clean
    -14.7, -15.3, -16.1, -17.5, // tail
  ],
  lowEdge: [
    1.1, 0.05, 3.98, 7.29, 1.65, 1.29, 3.16, // hit
    1.33, 2.16, 2.71, // clean
    0.1, 1.19, 0.2, 1.04, // tail
  ],
  lowOctave: [
    -60, -60, -59, -23.9, -15, -18.4, -9, // hit
    -60, -11.6, -31, // clean
    -23.2, -19.8, -18.3, -13.2, // tail
  ],
  triangle: 0,
  lowTurn: 0.656,
  octaveTurn: -0.252,
  tone: [
    -16.2, -14, -15.1, -10.5, -19.4, -13.3, -18.1, // hit
    -41.7, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -46.7, // clean
    -23.9, -16.1, -15.2, -14.4, // tail
  ],
  grit: [
    [
      -57.6, -43.9, -48.9, -24.1, -37.2, -29.1, -27.3,
      -80, -60.4, -80, -33.2, -49.1, -38.6, -80, // 500 Hz
    ],
    [
      -23.8, -24.6, -27.7, -30, -49, -32.4, -36.5,
      -80, -80, -80, -39.9, -30.3, -33.5, -31.7, // 1000 Hz
    ],
    [
      -25.3, -33, -34.6, -31.7, -39.7, -32.7, -41.5,
      -64.9, -80, -80, -45.6, -31.5, -30, -34.8, // 2000 Hz
    ],
    [
      -27.9, -29.5, -32.9, -37.4, -39.2, -36.8, -38.7,
      -65.1, -80, -80, -42.8, -37.8, -34.6, -31.6, // 4000 Hz
    ],
    [
      -29.4, -29.4, -32, -34.6, -37.6, -36.8, -38.1,
      -53, -80, -46, -33.3, -34.1, -33.7, -33.4, // 8000 Hz
    ],
    [
      -50.4, -30.1, -33.1, -38.9, -41.1, -38.2, -44.3,
      -42.1, -80, -65.3, -35.4, -37, -36.9, -35.2, // 14000 Hz
    ],
  ],
  chop: [
    0, 0, 0, 0.16, 1.07, 0.32, 0, // hit
    0, 0, 0, // clean
    0, 0.98, 0.44, 1.26, // tail
  ],
  chopHigh: [
    0.43, 0.1, 0, 0, 0, 0.03, 0.1, // hit
    1.4, 1.4, 0.32, // clean
    0, 0.88, 0.6, 0.82, // tail
  ],
  open: [UptempoWindow(0.048, 0.355), UptempoWindow(0.594, 0.04)],
  openHigh: [UptempoWindow(0.762, 0.092), UptempoWindow(0.408, 0.099, -0.7)],
  shut: -15.5,
  shutHigh: -3,
  soft: 0.032,
  dents: [(32.8, 25, 3.7), (15.8, 24, 2), (61.9, 25, 2.4)],
  gritWide: [0.13, 0.78, 1.07, 1.2, 1.2, 1.2],
  clipHard: 12,
);

/// A dull low knock, and the build comes late.
const _crunchDeep = UptempoTone(
  beatMs: 315.75,
  cleanFrom: 45,
  cleanTo: 165,
  toneHz: 275,
  toneUp: 0.376,
  toneUpMs: 2.86,
  hitTones: [
    0, -55.3, -17.6, -17.8, -25.4, -36.4, -31.9,
    -27.1, -41.6, -57.4, -24.9, -21.3, -29.6, // first up
  ],
  tailTones: [
    0, -6.7, -10, -23.6, -14.9, -26.3, -26.9,
    -29.9, -23.1, -25.5, -19.6, -27.3, -27.5, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 42.5, // hit
    47.5, 93, 162.5, // clean
    167.5, 201.9, 246.3, 308.8, // tail
  ],
  low: [
    -80, -52.5, -20.7, -16.8, // hit
    -15, -14.1, -15.2, // clean
    -13.7, -15.6, -16, -15.5, // tail
  ],
  lowEdge: [
    0.05, 0.05, 0.18, 7.34, // hit
    5.05, 5.86, 5.61, // clean
    2.36, 3.16, 0.8, 1.69, // tail
  ],
  lowOctave: [
    -9, -23.3, -59.2, -56.8, // hit
    -28.3, -20.4, -60, // clean
    -20.2, -26, -29.3, -33.6, // tail
  ],
  triangle: 0.324,
  lowTurn: 0.224,
  octaveTurn: 0.156,
  tone: [
    -19.1, -15.9, -10.3, -21.3, // hit
    -33.1, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, // hit
    -80, -80, -18, // clean
    -27.8, -16.9, -13, -15.8, // tail
  ],
  grit: [
    [
      -46.3, -31.4, -26.4, -28.2,
      -28.3, -28, -47, -21.4, -34.3, -80, -24.1, // 500 Hz
    ],
    [
      -29.7, -29.6, -28.8, -25.4,
      -34, -29.9, -30.1, -36.5, -31.5, -41.7, -52.8, // 1000 Hz
    ],
    [
      -28, -28.3, -28.8, -40.3,
      -30.5, -44, -36.7, -35, -27.7, -30.4, -29.8, // 2000 Hz
    ],
    [
      -35.4, -29.6, -34.2, -34.6,
      -35.9, -60, -34.2, -30.5, -37.2, -30.6, -33.5, // 4000 Hz
    ],
    [
      -34.3, -30.4, -32.9, -34.8,
      -34.5, -43.4, -41.6, -39, -32.4, -32.5, -33.2, // 8000 Hz
    ],
    [
      -34.4, -33.3, -34.4, -37.5,
      -33.6, -40.6, -34.7, -33.2, -35.3, -32.7, -35.7, // 14000 Hz
    ],
  ],
  chop: [
    0, 0.03, 0.45, 0.43, // hit
    1.13, 1.39, 1.15, // clean
    1.07, 0.88, 0.62, 0.43, // tail
  ],
  chopHigh: [
    0, 0.26, 0.03, 0.12, // hit
    1.4, 1.38, 1.4, // clean
    0.63, 0.46, 0.5, 0.29, // tail
  ],
  open: [UptempoWindow(0.506, 0.096), UptempoWindow(0.079, 0.051)],
  openHigh: [UptempoWindow(0.117, 0.108), UptempoWindow(0.759, 0.155)],
  shut: -11.9,
  shutHigh: -9.9,
  soft: 0.02,
  gritWide: [0.52, 0.52, 0.38, 0.31, 0.42, 0.47],
  clipHard: 2.5,
);

/// The typical buzz.
const _buzz = UptempoTone(
  beatMs: 352.94,
  cleanFrom: 106,
  cleanTo: 206,
  toneHz: 698,
  toneUp: 0.16,
  toneUpMs: 1.72,
  hitTones: [
    0, -13.8, -17, -24.1, -19, -40.4, -18.8,
    -27.4, -23.3, -32.3, -35.2, -52.9, -34.5, // first up
  ],
  tailTones: [
    0, -5.2, -19.6, -22.3, -26.9, -39.2, -34,
    -25, -19.4, -34.3, -53.8, -43.9, -21.3, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 38, 67.7, 103.5, // hit
    108.5, 146, 203.5, // clean
    208.5, 242, 285.2, 345.9, // tail
  ],
  low: [
    -55.3, -22.4, -32.2, -23.8, -33.9, -19.2, -13.5, // hit
    -11.8, -10.7, -12.6, // clean
    -12.1, -16.7, -16.3, -14.4, // tail
  ],
  lowEdge: [
    0.67, 0.95, 3.09, 0.28, 3.64, 1.3, 1.98, // hit
    2.52, 2.44, 3.02, // clean
    1.32, 1.83, 1.56, 1.3, // tail
  ],
  lowOctave: [
    -9, -11.8, -23.9, -34.5, -9, -19.2, -60, // hit
    -60, -59.6, -56.2, // clean
    -60, -10.9, -20.8, -18.2, // tail
  ],
  triangle: 0.092,
  lowTurn: 0.665,
  octaveTurn: -0.148,
  tone: [
    -25.4, -14.9, -16.5, -11.6, -16.5, -11.9, -24.9, // hit
    -35.6, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -34.4, // clean
    -24.3, -20.6, -20.1, -20.9, // tail
  ],
  grit: [
    [
      -12.2, -42.4, -63.3, -31.8, -48.6, -37.5, -36.7,
      -41.7, -59.3, -53.9, -80, -37.9, -35.5, -41.5, // 500 Hz
    ],
    [
      -62.1, -54.3, -59.4, -32.6, -80, -30.8, -37.5,
      -66.6, -48.8, -41.2, -55.3, -80, -54.9, -30, // 1000 Hz
    ],
    [
      -29.9, -25.9, -32.3, -31, -27.1, -34.1, -31,
      -43.1, -50, -34.4, -33.7, -33.5, -33.9, -32.9, // 2000 Hz
    ],
    [
      -23.4, -39.4, -27.4, -30.2, -31.7, -36.5, -32.7,
      -44.5, -53.9, -34.7, -33.9, -34, -31.5, -34.1, // 4000 Hz
    ],
    [
      -32.7, -31.5, -31.6, -32.8, -30.4, -35.7, -32.7,
      -38.5, -46.3, -35.4, -34.5, -33.2, -34.7, -35.9, // 8000 Hz
    ],
    [
      -31.9, -37.1, -33.4, -35.5, -36, -35, -39.5,
      -35.7, -36.8, -40.8, -36.1, -34, -37, -34.8, // 14000 Hz
    ],
  ],
  chop: [
    1.1, 1.16, 0.05, 0.17, 0.11, 0.06, 0.08, // hit
    1.4, 0.8, 1.17, // clean
    0.9, 0.82, 0.76, 0.19, // tail
  ],
  chopHigh: [
    0.21, 0.33, 0.21, 0.53, 0.29, 0.3, 0, // hit
    1.06, 0.77, 1.4, // clean
    0.86, 0.71, 0.71, 0.39, // tail
  ],
  open: [UptempoWindow(0.08, 0.358)],
  openHigh: [UptempoWindow(0.29, 0.101), UptempoWindow(0.79, 0.131)],
  shut: -18.4,
  shutHigh: -7,
  soft: 0.045,
  cleanLong: true,
  dents: [
    (36.2, 25, 2.9),
    (62.6, 22.4, 7.6),
    (76.8, 22.6, 6.4),
    (90.8, 25, 3.4),
  ],
  gritWide: [0.21, 1.2, 0.72, 0.81, 1.14, 1.09],
  clipHard: 10.56,
);

/// The same height, shorter and wider.
const _buzzTight = UptempoTone(
  beatMs: 333.35,
  cleanFrom: 80,
  cleanTo: 172,
  toneHz: 698,
  toneUp: 0.5,
  toneUpMs: 3,
  hitTones: [
    0, -24, -16.8, -31.8, -16.6, -46.5, -27.7,
    -29.8, -32.7, -57.4, -51.4, -34, -23.2, // first up
  ],
  tailTones: [
    0, -15, -23.2, -25.9, -38, -28.4, -25.9,
    -29.3, -34.6, -22.6, -33.8, -45.6, -34, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 38, 51.6, 77.5, // hit
    82.5, 116.8, 169.5, // clean
    174.5, 211.6, 259.1, 326.4, // tail
  ],
  low: [
    -11.9, -19.8, -30.5, -22.6, -29.4, -18.7, -19.2, // hit
    -11.7, -10.8, -10.3, // clean
    -11.6, -12.4, -13.3, -14.7, // tail
  ],
  lowEdge: [
    0.27, 0.05, 0.05, 3.94, 0.94, 1.86, 0.05, // hit
    2.1, 2.95, 2.99, // clean
    1.6, 1.66, 0.83, 1.93, // tail
  ],
  lowOctave: [
    -9, -9, -41, -25.9, -9.8, -13.6, -48.7, // hit
    -60, -60, -59, // clean
    -24.1, -18.5, -22.8, -10.2, // tail
  ],
  triangle: 0.17,
  lowTurn: 0.375,
  octaveTurn: 0.056,
  fall: [
    (0, 9.1), (78.4, 9.4), (109.4, 5.4), (144.2, 2.1), (178.2, 0), // ms, Hz
  ],
  tone: [
    -53.1, -11.7, -10.9, -16.2, -15.6, -13.4, -18.4, // hit
    -26.4, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -22.2, // clean
    -20.6, -17.2, -17.4, -16.7, // tail
  ],
  grit: [
    [
      -12.7, -34.1, -37.6, -28.2, -35.3, -34.7, -54.7,
      -32.8, -34.9, -33.4, -32.8, -45.2, -80, -33.7, // 500 Hz
    ],
    [
      -56.5, -36.2, -64.9, -39, -60, -33, -50.7,
      -43.2, -34.2, -32.5, -80, -37, -39.2, -28.4, // 1000 Hz
    ],
    [
      -30.7, -33.2, -31.5, -31.1, -27.8, -55.7, -31.1,
      -34.4, -47.5, -51.2, -31.5, -33.9, -32.7, -35.8, // 2000 Hz
    ],
    [
      -27, -44.2, -30.3, -35.3, -35.3, -32.9, -31.6,
      -34.3, -51.1, -42.6, -33.3, -31.7, -32.7, -33.4, // 4000 Hz
    ],
    [
      -43.6, -31.2, -30.6, -39, -28.8, -34.6, -32.6,
      -37.1, -46.9, -34, -35.8, -34, -33.9, -32.4, // 8000 Hz
    ],
    [
      -38.5, -33.5, -30, -44.5, -35.5, -33.4, -37.1,
      -40.9, -49, -34.5, -40.2, -35.7, -34.4, -36.8, // 14000 Hz
    ],
  ],
  chop: [
    0.2, 0.27, 0.3, 0, 0.07, 0, 0, // hit
    0, 0.92, 0.54, // clean
    1.21, 1.01, 0.72, 0.59, // tail
  ],
  chopHigh: [
    0, 0.49, 1.4, 0.12, 0.06, 0, 0.51, // hit
    0.94, 0.96, 1.27, // clean
    0.99, 0.92, 0.74, 0.54, // tail
  ],
  open: [UptempoWindow(0.536, 0.243), UptempoWindow(0.939, 0.085, -0.9)],
  openHigh: [UptempoWindow(0.79, 0.377)],
  shut: -15.1,
  shutHigh: -6.4,
  soft: 0.034,
  clicks: [(0.02, -3.4), (0.514, -7.7)],
  allFrom: 0,
  cleanLong: true,
  dents: [(33.6, 9.6, 5.4), (59.5, 14.7, 2.6)],
  gritWide: [1.2, 1.2, 1.2, 1.2, 1.19, 1.13],
  clipHard: 2.5,
);

/// A thin high edge over a low hum.
const _buzzLow = UptempoTone(
  beatMs: 324.32,
  cleanFrom: 90,
  cleanTo: 175,
  toneHz: 324,
  toneUp: 0.4,
  toneUpMs: 2.4,
  hitTones: [
    0, -33.2, -9, -6.7, -56.6, -58, -49.6,
    -27.2, -23.7, -27.8, -26, -36.7, -37.1, // first up
  ],
  tailTones: [
    0, -2.3, -9.4, -1.9, -24.6, -20.5, -38.7,
    -24.1, -28.3, -18.9, -49.7, -58, -58, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 38, 57.8, 87.5, // hit
    92.5, 124, 172.5, // clean
    177.5, 211.6, 255.5, 317.3, // tail
  ],
  low: [
    -18.5, -11.1, -27.5, -23.4, -24.9, -11.7, -14.3, // hit
    -16, -12.1, -17.7, // clean
    -13.2, -16.1, -14.6, -13.7, // tail
  ],
  lowEdge: [
    0.05, 0.05, 1.36, 0.64, 1.37, 0.05, 2.73, // hit
    4.44, 2.92, 4.69, // clean
    1.27, 1.81, 1.68, 1.54, // tail
  ],
  lowOctave: [
    -9, -9, -10.3, -9, -15.4, -23.8, -10, // hit
    -46.8, -9.3, -60, // clean
    -43.1, -19.6, -14.7, -60, // tail
  ],
  triangle: 0.269,
  lowTurn: 0.303,
  octaveTurn: -0.116,
  fall: [
    (0, 8.4), (88.2, 8.8), (136.3, 4.5), (159.6, 2.3), (175.8, 0), // ms, Hz
  ],
  tone: [
    -17.1, -37.5, -19.3, -25.8, -20.9, -18.8, -34.4, // hit
    -51.3, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -23.7, // clean
    -26.9, -22.1, -28.2, -21.1, // tail
  ],
  grit: [
    [
      -80, -80, -43.8, -34.2, -61.4, -29.9, -38.2,
      -35.1, -39.2, -65.3, -30.1, -38.5, -35.7, -30.8, // 500 Hz
    ],
    [
      -28.1, -27, -23.3, -25.5, -26.9, -26, -40.9,
      -49.9, -41, -23.7, -26.3, -31.8, -23.6, -28.3, // 1000 Hz
    ],
    [
      -38.1, -44.9, -36.8, -37.1, -37.1, -32.6, -51.4,
      -48.7, -57.8, -33.9, -35.5, -30.3, -36.3, -38.7, // 2000 Hz
    ],
    [
      -31.8, -36.2, -30.6, -33.3, -34.5, -34.7, -54.6,
      -80, -45, -33.4, -35.6, -35.2, -37.3, -36, // 4000 Hz
    ],
    [
      -31.5, -34.4, -36, -32.1, -31.6, -34.2, -49.1,
      -57.6, -53.2, -30, -33.5, -35.1, -31.9, -35.3, // 8000 Hz
    ],
    [
      -31.4, -32.9, -27.6, -29.4, -33, -30.2, -52.7,
      -56.9, -40.8, -35.6, -29.6, -32.3, -33.2, -30.8, // 14000 Hz
    ],
  ],
  chop: [
    0, 0, 0, 0, 0.19, 0.93, 1.4, // hit
    1.4, 1.4, 1.4, // clean
    0.87, 0.97, 1.07, 0.99, // tail
  ],
  chopHigh: [
    0, 0, 0.91, 0.3, 0.45, 0, 1.28, // hit
    0.02, 1.06, 1.37, // clean
    0.3, 0.49, 0.46, 0.18, // tail
  ],
  open: [UptempoWindow(0.954, 0.123), UptempoWindow(0.481, 0.052)],
  openHigh: [UptempoWindow(-0.049, 0.214), UptempoWindow(0.322, 0.088)],
  shut: -9.9,
  shutHigh: -10.9,
  soft: 0.097,
  clicks: [(0.333, -1.6), (0.84, -4.2), (0.039, -13.8)],
  allFrom: 0,
  cleanLong: true,
  dents: [(25.8, 0.7, 2), (59.9, 3.6, 2)],
  gritWide: [0.2, 0.19, 0, 0.32, 0.16, 0.09],
  clipHard: 8.71,
);

/// The typical stepper.
const _step1 = UptempoTone(
  beatMs: 292.68,
  cleanFrom: 96,
  cleanTo: 190,
  toneHz: 494,
  toneUp: 0.3,
  toneUpMs: 3,
  hitTones: [
    0, -30, -11.7, -38.5, -12.8, -23.5, -18.3,
    -35.5, -29, -25.6, -28.5, -34, -34.5, // first up
  ],
  tailTones: [
    0, -12.7, -15.3, -19.7, -17.3, -18.3, -23.9,
    -24, -53.1, -33.8, -44.5, -33, -24.6, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 38, 61.5, 93.5, // hit
    98.5, 133.6, 187.5, // clean
    192.5, 214.9, 244.8, 285.7, // tail
  ],
  low: [
    -12.9, -13.5, -16.5, -27.7, -24.5, -16.2, -20.1, // hit
    -13.4, -14.3, -11.2, // clean
    -16.6, -16, -15.2, -16.5, // tail
  ],
  lowEdge: [
    0.55, 0.29, 1.4, 0.05, 3.68, 0.43, 2.13, // hit
    5.2, 6.12, 3.4, // clean
    2.67, 2.12, 0.55, 2.52, // tail
  ],
  lowOctave: [
    -53.1, -12.7, -18.7, -9.4, -9.5, -28.2, -23, // hit
    -59.5, -36, -9, // clean
    -40.4, -14.6, -21.5, -13, // tail
  ],
  triangle: 0.14,
  lowTurn: 0.042,
  octaveTurn: 0.026,
  fall: [
    (0, 4), (37.6, 1.5), (55.3, 4.8), (73, 13.8), (90.1, 16),
    (97, 9.2), (110.9, 3.9), (134.8, 3.1), (172.5, 1.8), (192.7, 0), // ms, Hz
  ],
  tone: [
    -21.8, -18.7, -15.5, -15.9, -13, -13.8, -19, // hit
    -42.2, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -26.9, // clean
    -16.9, -18.1, -14.3, -16.6, // tail
  ],
  grit: [
    [
      -80, -39, -34.7, -30.7, -80, -27, -37.8,
      -54.4, -64.8, -54.9, -80, -44.3, -31.7, -37.4, // 500 Hz
    ],
    [
      -33.2, -34.1, -24.9, -32.4, -47.2, -29.7, -28.4,
      -60.5, -48.6, -42.3, -35.9, -34.7, -36.5, -30.1, // 1000 Hz
    ],
    [
      -30.2, -43, -35.9, -36.9, -28.2, -34, -28.7,
      -59.3, -50, -80, -33.9, -35.2, -34.4, -34.4, // 2000 Hz
    ],
    [
      -27.5, -39.7, -32.4, -28.3, -39, -33.7, -29.3,
      -52.3, -80, -56.1, -32.4, -30, -37.7, -31.8, // 4000 Hz
    ],
    [
      -30.3, -33.7, -35.6, -30.4, -29.4, -34.4, -30.1,
      -49.8, -57.6, -42, -33, -30.1, -32.2, -32.7, // 8000 Hz
    ],
    [
      -32, -31.3, -30.6, -32.6, -32.9, -29.7, -31.8,
      -44.7, -80, -35, -30.6, -27.6, -28.7, -34.7, // 14000 Hz
    ],
  ],
  chop: [
    0.14, 0, 0.04, 0, 0, 0.09, 0.07, // hit
    0, 0, 0.72, // clean
    1.21, 0.86, 1.4, 1.17, // tail
  ],
  chopHigh: [
    0.05, 0, 0.05, 0.29, 1.4, 0.08, 0.16, // hit
    0, 0, 0.83, // clean
    1, 0.33, 0.38, 0.58, // tail
  ],
  open: [UptempoWindow(0.241, 0.362)],
  openHigh: [UptempoWindow(0.299, 0.402)],
  shut: -17.1,
  shutHigh: -13,
  soft: 0.032,
  dents: [(49, 13.7, 4.3), (71.3, 25, 2.2), (93.7, 15.6, 6.7)],
  gritWide: [0, 0.32, 0.11, 0.19, 0.22, 0.34],
  clipHard: 2.5,
);

/// A lower, darker one with wide steps.
const _stepLow = UptempoTone(
  beatMs: 336.25,
  cleanFrom: 66,
  cleanTo: 190,
  toneHz: 349,
  toneUp: 0.4,
  toneUpMs: 3.52,
  hitTones: [
    0, -13.2, -17.7, -21.4, -28, -27.8, -17.8,
    -27.3, -32.1, -35.4, -55.9, -58, -56.3, // first up
  ],
  tailTones: [
    0, -6.7, -14.7, -14.6, -22.9, -20.6, -18.4,
    -18.3, -21.9, -28.9, -32.4, -31.8, -31.7, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 42.9, 63.5, // hit
    68.5, 115.6, 187.5, // clean
    192.5, 225.8, 268.8, 329.3, // tail
  ],
  low: [
    -16.9, -12.9, -22.8, -19.2, -36, -6.9, // hit
    -11.6, -11, -11.9, // clean
    -16.5, -15.5, -16, -18.2, // tail
  ],
  lowEdge: [
    0.08, 0.26, 0.17, 0.05, 8.18, 1.51, // hit
    2.83, 2.69, 3.11, // clean
    3.37, 2.49, 1.99, 4.04, // tail
  ],
  lowOctave: [
    -57, -60, -60, -35.2, -9, -9.8, // hit
    -10.6, -60, -9, // clean
    -9, -9, -9, -29.2, // tail
  ],
  triangle: 0.234,
  lowTurn: 0.733,
  octaveTurn: 0.055,
  fall: [
    (0, 11.2), (73.8, 11.9), (100.4, 8.2), (138.3, 5.3), (167, 1.7),
    (187.1, 0), // ms, Hz
  ],
  tone: [
    -48.3, -12.3, -14.7, -13.1, -10.3, -36.8, // hit
    -80, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -14.1, // clean
    -23.1, -16, -15.5, -14.2, // tail
  ],
  grit: [
    [
      -17.7, -25.9, -24.6, -48.1, -23.9, -43.2,
      -37.2, -43.9, -36.1, -20.7, -34.1, -35.1, -43.2, // 500 Hz
    ],
    [
      -20.8, -46, -28.9, -32.7, -36, -80,
      -40.6, -46.7, -44.8, -34.4, -31.2, -28.6, -28.3, // 1000 Hz
    ],
    [
      -35.5, -42.4, -35.2, -35.8, -30.6, -46.8,
      -48.3, -55.7, -38, -38.9, -29, -37.9, -33.9, // 2000 Hz
    ],
    [
      -28.6, -31, -30.7, -32.3, -30.9, -47.5,
      -44.2, -42.5, -50.5, -28.1, -34.3, -36.6, -31.1, // 4000 Hz
    ],
    [
      -30.3, -36.3, -35, -34, -31, -51.2,
      -46.6, -57.9, -28.9, -27.1, -34.5, -32.1, -33.8, // 8000 Hz
    ],
    [
      -36.1, -34, -31.6, -35.4, -33, -50.5,
      -46.3, -58.7, -26.9, -35.9, -31.6, -34, -32.4, // 14000 Hz
    ],
  ],
  chop: [
    0.21, 0.02, 0, 0.08, 0.45, 1.27, // hit
    0, 0.13, 0.18, // clean
    0, 1.14, 0.97, 0.67, // tail
  ],
  chopHigh: [
    0, 0, 0, 0, 0, 0.73, // hit
    0.31, 0.96, 0, // clean
    0.03, 0.17, 1.4, 1.4, // tail
  ],
  open: [UptempoWindow(0.398, 0.372)],
  openHigh: [UptempoWindow(0.401, 0.435)],
  shut: -17.6,
  shutHigh: -7,
  soft: 0.185,
  dents: [(20.2, 2, 4.2), (42.4, 7.4, 2.3)],
  gritWide: [0.84, 0.42, 0.23, 0.59, 0.53, 0.44],
  clipHard: 2.5,
);

/// A higher one that starts with a small fall of the low note.
const _stepHigh = UptempoTone(
  beatMs: 266,
  cleanFrom: 70,
  cleanTo: 150,
  toneHz: 647,
  toneUp: 0.5,
  toneUpMs: 2.77,
  hitTones: [
    0, -38.1, -21.2, -58, -17.5, -37.4, -28.9,
    -37.9, -34.6, -39.1, -29.2, -58, -51.5, // first up
  ],
  tailTones: [
    0, -20.5, -23.8, -17.7, -19.5, -28.5, -31.5,
    -37.1, -25.9, -21.7, -28, -41.8, -45.1, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 45.4, 67.5, // hit
    72.5, 102, 147.5, // clean
    152.5, 178.3, 212.2, 259, // tail
  ],
  low: [
    -22, -16.7, -20.1, -18, -21.3, -21.8, // hit
    -12.2, -13.8, -13.9, // clean
    -16.4, -19.2, -16.6, -18.8, // tail
  ],
  lowEdge: [
    1.23, 0.56, 2.8, 3.59, 1.49, 0.75, // hit
    1.58, 1.77, 2.34, // clean
    0.05, 5.18, 1.14, 3.78, // tail
  ],
  lowOctave: [
    -19.9, -23.7, -14.3, -19.4, -18.1, -13, // hit
    -16.6, -38.6, -28.6, // clean
    -35.1, -9.5, -17.2, -17.4, // tail
  ],
  triangle: 0.104,
  lowTurn: 0.583,
  octaveTurn: -0.007,
  fall: [
    (0, -1.2), (48.4, -0.2), (58, -1.3), (69.8, 16.9), (82.1, 13.2),
    (95, 7.8), (107.8, 4.8), (121, 1.4), (139.3, 0), // ms, Hz
  ],
  tone: [
    -22.4, -17, -16.8, -25.2, -11.4, -19.2, // hit
    -37.7, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -29.2, // clean
    -17.5, -15.7, -15, -16.2, // tail
  ],
  grit: [
    [
      -64.1, -33.8, -39.6, -36.8, -32.4, -42.3,
      -31.7, -52.6, -42.8, -80, -55.9, -47.2, -26.5, // 500 Hz
    ],
    [
      -57.8, -33.5, -27.7, -34.8, -34.6, -38.4,
      -49.1, -61.1, -36.6, -35.8, -33.2, -54.8, -80, // 1000 Hz
    ],
    [
      -28, -29, -29.8, -28.3, -29.8, -31.5,
      -42.6, -49.8, -35.4, -28.4, -28.9, -32.5, -28.9, // 2000 Hz
    ],
    [
      -28, -26.3, -30, -32.1, -29.3, -25.7,
      -46.8, -61.7, -29.5, -31.9, -26.5, -28.5, -31.8, // 4000 Hz
    ],
    [
      -29, -28.2, -32.7, -30, -31.7, -30.4,
      -40.7, -47.4, -28.4, -27.3, -29.4, -28.3, -31.5, // 8000 Hz
    ],
    [
      -30.4, -26.2, -32, -33.6, -30.6, -29.6,
      -43.7, -56.1, -28, -25.4, -30.6, -31.2, -29.2, // 14000 Hz
    ],
  ],
  chop: [
    1.06, 0.02, 0.01, 0, 0, 0.78, // hit
    1.34, 0.88, 1.05, // clean
    0.64, 1.14, 1.21, 0.53, // tail
  ],
  chopHigh: [
    0, 0.11, 0.16, 0, 0.01, 0.21, // hit
    0.56, 0, 0, // clean
    0, 1.07, 1.4, 1.34, // tail
  ],
  open: [UptempoWindow(0.469, 0.344)],
  openHigh: [UptempoWindow(0.439, 0.36)],
  shut: -12.8,
  shutHigh: -7.9,
  soft: 0.02,
  dents: [(22, 10.1, 4.5), (45.8, 1.5, 2)],
  gritWide: [0, 0.13, 0.29, 0.31, 0.42, 0.39],
  clipHard: 5.12,
);

/// The typical rumble.
const _rumble = UptempoTone(
  beatMs: 296.25,
  cleanFrom: 12,
  cleanTo: 85,
  at: [
    0, 6, 9.5, // hit
    14.5, 41.2, 82.5, // clean
    87.5, 137.1, 199.5, 289.3, // tail
  ],
  low: [
    -31, -14.3, -8.8, // hit
    -21.1, -14.5, -10.9, // clean
    -13.2, -14.3, -12.3, -14.3, // tail
  ],
  lowEdge: [
    0.55, 2.75, 9, // hit
    2.49, 1.63, 2.01, // clean
    0.75, 3.92, 3.19, 1.87, // tail
  ],
  lowOctave: [
    -9, -12.9, -9, // hit
    -21.4, -37, -14.3, // clean
    -60, -58.5, -45.5, -18.3, // tail
  ],
  triangle: 0.413,
  lowTurn: 0.373,
  octaveTurn: -0.169,
  grit: [
    [
      -57.1, -25.1, -35.1,
      -37.8, -22.9, -37, -26.4, -34.9, -34.3, -23.4, // 500 Hz
    ],
    [
      -21.7, -23.4, -23.2,
      -24.6, -30.7, -32.5, -28.3, -33.3, -25.1, -30, // 1000 Hz
    ],
    [
      -30.7, -35.6, -30,
      -35.1, -28.7, -30, -29.6, -33.6, -32.8, -33.6, // 2000 Hz
    ],
    [
      -24.6, -29.5, -28.8,
      -33.1, -32.3, -33.4, -35.8, -35.3, -31.3, -35.1, // 4000 Hz
    ],
    [
      -20.6, -37.8, -38.3,
      -32.8, -33.4, -33, -32.3, -36.2, -33.6, -37.3, // 8000 Hz
    ],
    [
      -39.2, -37.7, -40,
      -39.4, -38.8, -35.9, -44.4, -41.4, -46.8, -39.2, // 14000 Hz
    ],
  ],
  chop: [
    0, 0.39, 0.11, // hit
    1.4, 1.13, 1.4, // clean
    0.5, 0, 1.4, 1.05, // tail
  ],
  chopHigh: [
    0.02, 1.21, 0.16, // hit
    0.45, 0.7, 1.4, // clean
    1.32, 1.4, 0.81, 0.52, // tail
  ],
  open: [UptempoWindow(0.653, 0.053), UptempoWindow(0.063, 0.03)],
  openHigh: [UptempoWindow(0.867, 0.142), UptempoWindow(0.249, 0.064)],
  shut: -4,
  shutHigh: -3,
  soft: 0.01,
  gritWide: [0.91, 0.7, 1.2, 1.2, 1.2, 1.2],
  clipHard: 4.42,
);

/// A rougher one.
const _rumbleRough = UptempoTone(
  beatMs: 296.25,
  cleanFrom: 12,
  cleanTo: 85,
  at: [
    0, 6, 9.5, // hit
    14.5, 41.2, 82.5, // clean
    87.5, 137.1, 199.5, 289.3, // tail
  ],
  low: [
    -9.3, -37.6, -39.9, // hit
    -17.6, -13.1, -12.1, // clean
    -13, -13.4, -12.1, -11.3, // tail
  ],
  lowEdge: [
    9, 5.18, 2.7, // hit
    3.13, 1.84, 2.08, // clean
    1.1, 4.77, 3.47, 2.36, // tail
  ],
  lowOctave: [
    -57.9, -42.8, -16.6, // hit
    -9, -17.3, -28.1, // clean
    -60, -58.1, -60, -16.7, // tail
  ],
  triangle: 0.7,
  lowTurn: 0.052,
  octaveTurn: -0.353,
  grit: [
    [
      -80, -38.9, -15,
      -33.1, -22.1, -28.3, -26.5, -30.7, -36.2, -24.3, // 500 Hz
    ],
    [
      -28.5, -22.8, -15,
      -21.8, -27.5, -24.5, -27.5, -25.3, -24.7, -28.7, // 1000 Hz
    ],
    [
      -26.2, -36.7, -24.5,
      -49.3, -25.7, -34.9, -26.9, -32.3, -36.9, -29.4, // 2000 Hz
    ],
    [
      -19.4, -33.5, -34,
      -33.9, -28.2, -35.8, -29.5, -34.6, -33.1, -33.2, // 4000 Hz
    ],
    [
      -40.8, -32.1, -27.3,
      -32.8, -32.9, -32.6, -33.2, -32.9, -35.7, -34, // 8000 Hz
    ],
    [
      -34.4, -45.5, -45.8,
      -37.3, -38, -35.4, -52.4, -43.5, -41.9, -39.6, // 14000 Hz
    ],
  ],
  chop: [
    1.4, 0, 1.04, // hit
    1.4, 1.28, 1.22, // clean
    0.11, 0.72, 0.22, 0.72, // tail
  ],
  chopHigh: [
    0.02, 0.38, 0, // hit
    0, 0.43, 1.4, // clean
    0.45, 0.45, 0.71, 1.28, // tail
  ],
  open: [UptempoWindow(0.336, 0.088), UptempoWindow(0.583, 0.023)],
  openHigh: [UptempoWindow(0.422, 0.179), UptempoWindow(0.901, 0.148)],
  shut: -4.5,
  shutHigh: -8,
  soft: 0.01,
  gritWide: [0.9, 0.57, 1.2, 1.2, 1.2, 1.2],
  clipHard: 2.5,
);

const _beepTones = [_beep, _beepHigh, _beepShort];
const _dropTones = [_drop, _dropFast, _dropBass];
const _crunchTones = [_crunch, _crunchHigh, _crunchDeep];
const _buzzTones = [_buzz, _buzzTight, _buzzLow];
const _stepTones = [_step1, _stepLow, _stepHigh];
const _rumbleTones = [_rumble, _rumbleRough];

StrikeFn _strikes(List<UptempoTone> tones) =>
    (s) => strikeUptempo(s, tones[s.variation.clamp(0, tones.length - 1)]);

/// 0 to 1: how close [bpm] is to [best]; 0.37 is left [wide] octaves away.
double _near(double bpm, double best, double wide) {
  final d = math.log(bpm / best) / math.ln2 / wide;
  return math.exp(-d * d);
}

/// 0 to 1: how close to its own place the tone of a kick stands over the
/// song's note (see [uptempoLock]).
double _atHome(double toneHz, double songHz) {
  final note = foldHome(songHz, lowest: _lowest);
  final off = (math.log(uptempoLock(toneHz, note) * note / toneHz) / math.ln2)
      .abs();
  return (1 - off * 7).clamp(0.0, 1.0);
}

double _fit(double v) => v.clamp(0.0, 1.0).toDouble();

/// The home octave of all of them: D1 up to C#2.
const _lowest = 36.7;

/// They ring until the next hit, without any air between two of them. After a
/// last one there is a beat of it and then silence, cut off short as the stops
/// of this style are.
const _len = KickLen(most: 2, rest: 1, tap: 1, fill: 0.7, stopFade: 0.012);

final List<KickFlavor> uptempoFlavors = [
  KickFlavor(
    id: 'uptempo_beep',
    label: 'Beep',
    help:
        'A loud short beep, a clean low hit, and the beep comes back chopped.',
    bpm: (140, 280),
    fit: (f) => _fit(
      0.48 +
          0.14 * _near(f.kickBpm, 210, 0.3) +
          0.22 * (f.energy - 0.5) +
          0.16 * (0.5 - f.vocals) +
          0.12 * _atHome(370, f.homeHz),
    ),
    strike: _strikes(_beepTones),
    lowest: _lowest,
    variations: 3,
    len: _len,
    mix: const KickMixRule(
      leadDb: 9.5,
      midDb: 7,
      corrMaxDb: 10,
      duckStay: 0.7,
      masterDb: 1,
      roomDb: 3,
      overDb: 2,
      gapUnder: 4,
      kitDb: -9,
    ),
    hardness: 0.65,
    grooves: [
      KickGroove(
        'moves',
        [
          bar16([0, 4, 8, 12, 14, 15]),
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8, 12.67, 13.33, 14, 14.67]),
          [
            ...bar16([0, 4, 8]),
            const KickStep(72, held: true, beats: 1),
          ],
          bar16([0, 4, 8, 12, 14, 15]),
          [
            ...bar16([0, 4, 8]),
            const KickStep(60, rise: 12),
            ...bar16([12]),
          ],
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          [
            ...bar16([0, 4]),
            const KickStep(48, held: true, beats: 1),
            const KickStep(72, held: true, beats: 1),
          ],
          [
            const KickStep(0, rise: 12),
            const KickStep(72, rise: 12),
            const KickStep(84, rise: 12),
          ],
          [
            const KickStep(0, held: true, beats: 1),
            const KickStep(24, held: true, beats: 1),
          ],
          bar16([0, 4, 8, 12.67, 13.33, 14, 14.67]),
        ],
        bigFills: [
          [],
          [
            const KickStep(0, rise: 5, held: true, beats: 1),
            const KickStep(24, held: true, beats: 1),
          ],
          bar16([0, 4]),
          bar16([0, 4, 8, 12.67, 13.33, 14, 14.67]),
        ],
      ),
      KickGroove(
        'plain',
        [
          bar16([0, 4, 8, 12]),
          [
            ...bar16([0, 4, 8]),
            const KickStep(72, held: true, beats: 1),
          ],
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 2, 4, 8, 10, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          [
            ...bar16([0, 4]),
            const KickStep(48, held: true, beats: 1),
            const KickStep(72, held: true, beats: 1),
          ],
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 8, 12.67, 13.33, 14, 14.67]),
        ],
      ),
      KickGroove(
        'calls',
        [
          bar16([0, 4, 8, 12, 14, 15]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12.67, 13.33, 14, 14.67]),
          [
            ...bar16([0, 4, 8]),
            const KickStep(72, held: true, beats: 1),
          ],
        ],
        smallFills: [
          bar16([0, 4, 8, 10, 11, 12, 14]),
          [
            const KickStep(0, rise: 12),
            const KickStep(72, rise: 12),
            const KickStep(84, rise: 12),
          ],
          bar16([0, 4]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          [
            ...bar16([0, 4]),
            const KickStep(48, held: true, beats: 1),
            const KickStep(72, held: true, beats: 1),
          ],
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'uptempo_drop',
    label: 'Deep drop',
    help: 'A quick deep fall onto a round low note, with little on top.',
    bpm: (130, 280),
    fit: (f) => _fit(
      0.51 +
          0.16 * _near(f.kickBpm, 172, 0.4) +
          0.28 * (f.vocals - 0.5) +
          0.2 * (0.5 - f.energy) +
          0.1 * (f.bassClarity - 0.5) +
          (f.minor ? 0 : 0.06),
    ),
    strike: _strikes(_dropTones),
    lowest: _lowest,
    variations: 3,
    len: _len,
    mix: const KickMixRule(
      leadDb: 9,
      midDb: 13,
      corrMaxDb: 10,
      duckStay: 0.7,
      masterDb: 0.5,
      roomDb: 3,
      overDb: 2,
      gapUnder: 4,
      kitDb: -9,
    ),
    gainDb: 0.1,
    hardness: 0.4,
    grooves: [
      KickGroove(
        'doubles',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          [
            const KickStep(0, beats: 0.5),
            ...bar16([6, 8, 10]),
            const KickStep(72, beats: 0.5),
          ],
          bar16([0, 2, 4, 8, 12, 14]),
          bar16([0, 2.67, 4, 5.33, 6.67, 8, 12]),
        ],
        bigFills: [
          bar16([0, 2, 4, 6, 8, 10, 12, 14]),
          bar16([0, 4]),
          [
            const KickStep(0, beats: 0.5),
            ...bar16([6, 8, 10]),
            const KickStep(72, beats: 0.5),
          ],
        ],
      ),
      KickGroove(
        'thirds',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 2.67, 4, 5.33, 6.67, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          bar16([0, 2.67, 4, 8, 12]),
          bar16([0, 4, 8, 9.33, 10.67, 12]),
          [
            const KickStep(0, beats: 0.5),
            ...bar16([6, 8, 10]),
            const KickStep(72, beats: 0.5),
          ],
        ],
        bigFills: [
          bar16([0, 2, 4, 6, 8, 10, 12, 14]),
          bar16([0, 4]),
          bar16([0, 2.67, 4, 5.33, 6.67, 8, 12]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'uptempo_crunch',
    label: 'Crunch build',
    help: 'A very short knock, then crunch that grows until the next kick.',
    bpm: (140, 270),
    fit: (f) => _fit(
      0.49 +
          0.12 * _near(f.kickBpm, 195, 0.3) +
          0.16 * (0.5 - f.bassClarity) +
          0.14 * (f.vocals - 0.5) +
          0.14 * (f.energy - 0.5) +
          (f.minor ? 0.06 : 0) +
          0.08 * _atHome(349, f.homeHz),
    ),
    strike: _strikes(_crunchTones),
    lowest: _lowest,
    variations: 3,
    len: _len,
    mix: const KickMixRule(
      leadDb: 9.5,
      midDb: 7,
      corrMaxDb: 10,
      duckStay: 0.7,
      masterDb: 1,
      roomDb: 3,
      overDb: 2,
      gapUnder: 4,
      kitDb: -9,
    ),
    gainDb: 0.3,
    hardness: 0.75,
    grooves: [
      KickGroove(
        'halts',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 10, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          bar16([0, 4]),
          bar16([0, 4, 6, 8, 12]),
          [
            ...bar16([0, 4]),
            const KickStep(48, held: true, beats: 1),
            const KickStep(72, held: true, beats: 1),
          ],
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 8, 10, 12, 14]),
        ],
      ),
      KickGroove(
        'breaks',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 6, 8, 12]),
          bar16([0, 4]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          bar16([0, 4, 6, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 6, 8, 10, 12]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'uptempo_buzz',
    label: 'Buzz',
    help: 'A high buzzing tone over a hard flat low note.',
    bpm: (130, 270),
    fit: (f) => _fit(
      0.53 +
          0.12 * _near(f.kickBpm, 180, 0.4) +
          0.36 * (f.brightness - 0.5) +
          0.16 * (f.energy - 0.5) +
          0.08 * _atHome(698, f.homeHz),
    ),
    strike: _strikes(_buzzTones),
    lowest: _lowest,
    variations: 3,
    len: _len,
    mix: const KickMixRule(
      leadDb: 9.5,
      midDb: 7,
      corrMaxDb: 10,
      duckStay: 0.7,
      masterDb: 1.5,
      roomDb: 3,
      overDb: 2,
      gapUnder: 4,
      kitDb: -9,
    ),
    gainDb: -0.1,
    hardness: 0.85,
    grooves: [
      KickGroove(
        'long and short',
        [
          bar16([0, 8]),
          bar16([0, 4, 8, 12, 13.33, 14.67]),
          bar16([0, 4, 8, 12]),
          [
            const KickStep(0, held: true, beats: 1),
            ...bar16([4, 6, 8]),
            const KickStep(72, held: true, beats: 1),
          ],
        ],
        smallFills: [
          [
            const KickStep(0, held: true, beats: 1),
            ...bar16([4, 6, 8]),
            const KickStep(72, held: true, beats: 1),
          ],
          bar16([0, 4, 8, 12, 13, 14, 15]),
          bar16([0, 4]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 8, 10, 12, 14]),
        ],
      ),
      KickGroove(
        'plain',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8, 10, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          bar16([0, 4, 8, 12, 13, 14, 15]),
          bar16([0, 4]),
          bar16([0, 4, 8, 10, 11, 12]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          [
            ...bar16([0, 4]),
            const KickStep(48, held: true, beats: 1),
            const KickStep(72, held: true, beats: 1),
          ],
        ],
      ),
      KickGroove(
        'thirds',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 13.33, 14.67]),
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
        ],
        smallFills: [
          bar16([0, 4]),
          bar16([0, 4, 6.67, 8, 12]),
          bar16([0, 4, 8, 12, 13.33, 14.67]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 8, 10, 12, 14]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'uptempo_step',
    label: 'Stepper',
    help: 'A hard square tone that the low note switches on and off.',
    bpm: (140, 280),
    fit: (f) => _fit(
      0.5 +
          0.14 * _near(f.kickBpm, 205, 0.3) +
          0.24 * (f.bassClarity - 0.5) +
          0.18 * (f.energy - 0.5) +
          0.1 * _atHome(494, f.homeHz),
    ),
    strike: _strikes(_stepTones),
    lowest: _lowest,
    variations: 3,
    len: _len,
    mix: const KickMixRule(
      leadDb: 10,
      midDb: 6,
      corrMaxDb: 10,
      duckStay: 0.7,
      masterDb: 2,
      roomDb: 3,
      overDb: 2,
      gapUnder: 4,
      kitDb: -9,
    ),
    gainDb: 0.1,
    hardness: 1,
    grooves: [
      KickGroove(
        'march',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 13.33]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          bar16([0, 4, 8, 13.33]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 8, 13.33]),
        ],
      ),
      KickGroove(
        'doubles',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
        ],
        smallFills: [
          bar16([0, 2, 4, 6, 8, 10, 12]),
          bar16([0, 4]),
          bar16([0, 2, 4, 6, 7, 8, 10, 11, 12]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 6, 7, 8, 10, 12]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'uptempo_rumble',
    label: 'Low rumble',
    help: 'A low note that never stops; the kick is only a break in it.',
    bpm: (150, 280),
    fit: (f) => _fit(
      0.45 +
          0.1 * _near(f.kickBpm, 205, 0.3) +
          0.3 * (0.5 - f.energy) +
          0.3 * (0.5 - f.brightness) +
          0.1 * (f.vocals - 0.5),
    ),
    strike: _strikes(_rumbleTones),
    lowest: _lowest,
    variations: 2,
    len: _len,
    mix: const KickMixRule(
      leadDb: 6,
      midDb: 7,
      corrMaxDb: 8,
      duckStay: 0.5,
      masterDb: 1,
      roomDb: 3,
      overDb: 2,
      gapUnder: 4,
      kitDb: -9,
    ),
    gainDb: 0.3,
    hardness: 0.15,
    grooves: [
      KickGroove(
        'roll on',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          bar16([0, 4, 6, 8, 12]),
          bar16([0, 4]),
          bar16([0, 2, 4, 8, 12, 14]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 2, 4, 8, 12, 14]),
        ],
      ),
      KickGroove(
        'gaps',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 2, 4, 8, 12]),
          bar16([0, 4, 8]),
        ],
        smallFills: [
          bar16([0, 4]),
          bar16([0, 4, 6, 8, 12, 14]),
          bar16([0, 4, 6, 8, 12]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
          bar16([0, 4, 8, 12, 14]),
        ],
      ),
    ],
  ),
];
