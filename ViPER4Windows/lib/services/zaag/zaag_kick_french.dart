// The frenchcore kicks: a short hard hit that falls onto a low note, and a
// rough tone on the same note that comes in between the beats and swells up to
// the next hit. That swell is the bounce of the style. Both go through one hard
// clip together, so the tone takes the room the hit leaves and there is never
// a hole.
//
// Rules it keeps: only the hit falls, and it is on its note before the tone is
// up; the tone stands still, with the same crackle on every turn of the low
// wave; the low end is mono. Nothing is read from a file, and the same strike
// gives the same samples.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_kick_uptempo.dart' show uptempoLock;

/// The character of one kick. Times are in ms for the hit, which is as fast at
/// every tempo, and in beats for the tone, which goes with it.
class FrenchTone {
  /// A steady beep on the hit, and bites the tone opens in (null: neither).
  final FrenchBeep? beep;
  final FrenchBites? bites;

  /// Where the fall is: (ms, semitones over the note), slowing down between two
  /// points as [fallBow] says.
  final List<(double, double)> fall;
  final double fallBow;

  /// How folded the wave of the hit is (0: a sine), its level into the clip,
  /// and what is left of it under the tone.
  final double fold, hit, under;

  /// The tone: (beats, level 0 to 1), its level into the clip.
  final List<(double, double)> swell;
  final double tone;

  /// Its overtones: how much they fall per octave up to [knee] and over it, dB,
  /// and how uneven they are.
  final double slope, slopeHigh, knee, uneven;

  /// Where it is loudest: (Hz, dB, width in octaves).
  final List<(double, double, double)> peaks;

  /// Which crackle it is (a seed), and a second one beside it, a little off the
  /// note (cents), 0 to 1.
  final int crackle;
  final double second, off;

  /// The clip: how far into it everything goes, dB, and how hard its knee is.
  final double drive, knee2;

  /// After the clip: the low end, everything over 700 Hz and the top, dB, and the
  /// click at the start.
  final double lowDb, highDb, topDb, click;

  /// How wide the tone is over 500 Hz, 0 to 1.
  final double wide;

  const FrenchTone({
    this.beep,
    this.bites,
    required this.fall,
    this.fallBow = 4,
    this.fold = 0.3,
    this.hit = 0.6,
    this.under = 0.5,
    required this.swell,
    this.tone = 1,
    this.slope = -3,
    this.slopeHigh = -5,
    this.knee = 900,
    this.uneven = 5,
    this.peaks = const [],
    this.crackle = 1,
    this.second = 0,
    this.off = 9,
    this.drive = 26,
    this.knee2 = 2.5,
    this.lowDb = 3,
    this.highDb = -4,
    this.topDb = -2,
    this.click = 0.2,
    this.wide = 0.25,
  });
}

const _table = 4096;

/// One turn of the tone on a note of [hz]: its overtones up to [top] Hz.
Float64List _wave(
  FrenchTone k,
  double hz,
  double top,
  int seed,
  int take, {
  int from = 1,
}) {
  final out = Float64List(_table);
  final dice = KickNoise(700 + 31 * k.crackle + seed);
  final own = KickNoise(1900 + 7 * take + seed);
  final sines = _sines;
  final count = math.min(_table ~/ 8, (top / hz).floor());
  var power = 0.0;
  for (var h = 1; h <= count; h++) {
    // (The low overtones of the second one are the first one's, or a long kick
    // would come and go.)
    if (h < from) continue;
    final f = h * hz;
    var db = f <= k.knee
        ? k.slope * math.log(h) / math.ln2
        : k.slope * math.log(math.max(1, k.knee / hz)) / math.ln2 +
              k.slopeHigh * math.log(f / math.max(k.knee, hz)) / math.ln2;
    for (final (at, up, wide) in k.peaks) {
      final d = math.log(f / at) / math.ln2 / wide;
      db += up * math.exp(-d * d);
    }
    // (The low note itself and its octave are never uneven.)
    final x = dice.next(), turn = dice.next();
    if (h > 2) db += k.uneven * x;
    final a = math.pow(10, db / 20).toDouble();
    // A take has the same tone with a little of its crackle moved.
    final p =
        (h == 1
            ? 0.0
            : 0.5 * turn + (take == 0 || h < 9 ? 0 : 0.05 * own.next())) *
        _table;
    power += a * a / 2;
    final start = ((p % _table) + _table) % _table;
    var j = start.toInt();
    for (var i = 0; i < _table; i++) {
      out[i] += a * sines[j];
      j += h;
      if (j >= _table) j -= _table * (j ~/ _table);
    }
  }
  final g = 0.5 / math.sqrt(math.max(1e-9, power));
  for (var i = 0; i < _table; i++) {
    out[i] *= g;
  }
  return out;
}

final Float64List _sines = Float64List.fromList([
  for (var i = 0; i < _table; i++) math.sin(2 * math.pi * i / _table),
]);

double _read(Float64List w, double turn) {
  final x = (turn - turn.floorToDouble()) * _table;
  final i = x.toInt(), f = x - i;
  final a = w[i & (_table - 1)], b = w[(i + 1) & (_table - 1)];
  return a + (b - a) * f;
}

/// The value at [t] of a line of points, from one to the next in a bow (0:
/// straight; more: most of the way at once).
double _at(List<(double, double)> line, double t, [double bow = 0]) {
  if (t <= line.first.$1) return line.first.$2;
  for (var i = 1; i < line.length; i++) {
    final (t1, v1) = line[i];
    if (t < t1) {
      final (t0, v0) = line[i - 1];
      var u = (t - t0) / (t1 - t0);
      if (bow > 0) u = (1 - math.exp(-bow * u)) / (1 - math.exp(-bow));
      return v0 + (v1 - v0) * u;
    }
  }
  return line.last.$2;
}

/// The clip at four times the rate, so that its overtones do not fold back.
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
      up[i * 4 + p] = a < 0.05
          ? s
          : s / math.exp(math.log(1 + math.exp(hard * math.log(a))) / hard);
    }
  }
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    final c = i * 4 + 47;
    for (var k = 0; k < 48; k++) {
      s += up[c - k] * h[k];
    }
    x[i] = s;
  }
}

/// A shelf over the whole of [x]: [db] under (or over) [hz].
void _shelf(Float64List x, double hz, double db, int sr, {bool high = false}) {
  if (db == 0) return;
  final k = 1 - math.exp(-2 * math.pi * hz / sr), g = math.pow(10, db / 20) - 1;
  var l = 0.0;
  for (var i = 0; i < x.length; i++) {
    l += k * (x[i] - l);
    x[i] += g * (high ? x[i] - l : l);
  }
}

/// A beep that stands still on a whole multiple of the note: about where, how
/// long it is whole and when it is gone (beats), its level into the clip, what
/// is left of the low under it, and its overtones from the first up, dB.
class FrenchBeep {
  final double hz, whole, gone, level, low;
  final List<double> tones;
  const FrenchBeep({
    this.hz = 700,
    this.whole = 0.3,
    this.gone = 0.42,
    this.level = 0.8,
    this.low = 0.55,
    this.tones = const [0, -8, -7, -14, -13, -20],
  });

  double at(double u) => u <= whole
      ? 1
      : u >= gone
      ? 0
      : 0.5 + 0.5 * math.cos(math.pi * (u - whole) / (gone - whole));
}

/// The highs of the tone open [count] times in a beat, [deep] (0 to 1) each: its
/// low does not move with them.
class FrenchBites {
  final int count;
  final double deep, bow;
  const FrenchBites({this.count = 4, this.deep = 0.9, this.bow = 1.6});

  /// How open it is, 0 to 1.
  double at(double u) {
    if (u < 0 || u >= 1) return 1 - 0.45 * deep;
    final x = u * count, f = x - x.floorToDouble();
    // (It opens in a tenth of a bite: no step.)
    final open = f < 0.1 ? f / 0.1 : math.pow((1 - f) / 0.9, bow).toDouble();
    return 1 - deep + deep * open;
  }
}

double _tenth(double db) => math.exp(db * 0.11512925464970229);

/// One turn [w] without its highs, from about 300 Hz.
Float64List _dark(Float64List w, double note, int sr) {
  final y = Float64List.fromList(w),
      c = 1 - math.exp(-2 * math.pi * 300 / (note * w.length));
  for (var pass = 0; pass < 2; pass++) {
    // (There and back, twice round: it stays in step and has no seam.)
    var l = 0.0;
    for (var i = 0; i < 2 * w.length; i++) {
      l += c * (y[i % w.length] - l);
      if (i >= w.length) y[i - w.length] = l;
    }
    l = 0;
    for (var i = 2 * w.length - 1; i >= 0; i--) {
      l += c * (y[i % w.length] - l);
      if (i < w.length) y[i] = l;
    }
  }
  return y;
}

/// One frenchcore kick of the character [k].
Float32List strikeFrench(BeatStrike s, FrenchTone k, {double lowest = 41.2}) {
  s.check();
  final sr = s.sr, n = s.frames;
  final note =
      foldHome(s.homeHz, lowest: lowest) * math.pow(2, s.interval / 12);
  final hard = s.stepUp.clamp(0, 2).toDouble();
  final gain = math.pow(10, (k.drive + 1.5 * hard) / 20).toDouble();
  final top = math.min(15000.0, 0.42 * sr);
  final w = _wave(k, note, top, 0, s.take);
  final w2 = _wave(k, note, top, 5, s.take, from: 7);

  // The tone comes in with the beat. Before a close hit it comes sooner, by as
  // much as the hit is closer, but never into the first moments.
  final room = math.min(1.0, s.cut.beats.toDouble());
  final beat = s.beat * (s.held ? 1.0 : room);
  final first = k.swell.firstWhere((p) => p.$2 > 0, orElse: () => (1, 0)).$1;
  final late = math.max(0.0, 0.018 - first * beat);
  final steady = k.swell.map((p) => p.$2).reduce(math.max);

  final mid = Float64List(n), side = Float64List(n);
  final noise = KickNoise(41 + s.take);
  final beep = k.beep, bites = k.bites;
  final beepHz = beep == null ? 0.0 : note * uptempoLock(beep.hz, note);
  // (The tone with its highs shut: the same wave, dark.)
  final shut = bites == null ? null : _dark(w, note, sr);
  var ring = 0.0, bk = 0.0, bkStep = 0.0, bite = 1.0, biteStep = 0.0;
  var turn = 0.0, stand = 0.0, stand2 = 0.0, hp = 0.0;
  // (On a long kick both layers stand still: out of tune they would come and go
  // against each other, and the low with them.)
  final cents = s.held ? 1.0 : math.pow(2, k.off / 1200).toDouble();
  final sk = 1 - math.exp(-2 * math.pi * 500 / sr);
  var fall = 1.0, swell = 0.0, low = 1.0;
  var fallStep = 0.0, swellStep = 0.0, lowStep = 0.0;
  const step = 16;
  // (A hit of a fast row gets to its note sooner, or the row would have no low.)
  final quick = (s.beat * room / 0.26).clamp(0.35, 1.0);
  double fallAt(double t) =>
      math.pow(2, _at(k.fall, t * 1000 / quick, k.fallBow) / 12).toDouble();
  double bendAt(double t) =>
      s.held ? math.pow(2, s.bend.at(t / s.beat) / 12).toDouble() : 1;
  double swellAt(double t) {
    final u = (t - late) / beat;
    // (A long one goes up once and stays there.)
    if (s.held && u > k.swell.last.$1 * 0.6) {
      return math.max(_at(k.swell, k.swell.last.$1 * 0.6), steady * 0.92);
    }
    // (One that rings past its beat goes on as it was.)
    return _at(k.swell, u);
  }

  for (var i = 0; i < n; i++) {
    if (i % step == 0) {
      final t = i / sr, t1 = (i + step) / sr;
      fall = fallAt(t) * bendAt(t);
      fallStep = (fallAt(t1) * bendAt(t1) - fall) / step;
      swell = swellAt(t);
      swellStep = (swellAt(t1) - swell) / step;
      low = 1 - (1 - k.under) * swell;
      lowStep = (1 - (1 - k.under) * swellAt(t1) - low) / step;
      if (beep != null) {
        bk = beep.at(t / beat);
        bkStep = (beep.at(t1 / beat) - bk) / step;
      }
      if (bites != null) {
        bite = bites.at(t / beat);
        biteStep = (bites.at(t1 / beat) - bite) / step;
      }
    }
    final f = i % step;
    turn += note * (fall + fallStep * f) / sr;
    stand += note / sr;
    stand2 += note * cents / sr;
    // The hit: a sine that folds over.
    final a = math.sin(2 * math.pi * turn);
    final hit = math.sin(a * (1 + 2.2 * k.fold)) / math.sin(1.4);
    final up = swell + swellStep * f;
    var m = k.hit * hit * (low + lowStep * f);
    if (up > 0) {
      var x = _read(w, stand);
      if (shut != null) {
        final d = _read(shut, stand);
        x = d + (x - d) * (bite + biteStep * f);
      }
      final y = _read(w2, k.second > 0 ? stand2 : stand);
      if (k.second > 0) x = (x + k.second * y) / (1 + 0.5 * k.second);
      m += k.tone * up * x;
      final d = y - x;
      hp += sk * (d - hp);
      side[i] = k.tone * up * (d - hp) * k.wide;
    }
    if (beep != null) {
      ring += beepHz / sr;
      final b = bk + bkStep * f;
      if (b > 0) {
        var x = 0.0;
        for (final (h, db) in beep.tones.indexed) {
          if ((h + 1) * beepHz < top) {
            x += _tenth(db) * _read(_sines, ring * (h + 1));
          }
        }
        m = m * (1 - (1 - beep.low) * b) + beep.level * b * x;
      }
    }
    if (k.click > 0 && i < 0.006 * sr) {
      m += k.click * noise.next() * math.exp(-i / (0.0012 * sr));
    }
    mid[i] = m * gain;
    side[i] *= gain;
  }
  // One clip per side.
  final l = Float64List(n), r = Float64List(n);
  for (var i = 0; i < n; i++) {
    l[i] = mid[i] + side[i];
    r[i] = mid[i] - side[i];
  }
  _clip(l, k.knee2);
  _clip(r, k.knee2);
  for (var i = 0; i < n; i++) {
    mid[i] = (l[i] + r[i]) / 2;
    side[i] = (l[i] - r[i]) / 2;
  }
  for (final x in [mid, side]) {
    _shelf(x, 90, k.lowDb, sr);
    _shelf(x, 700, k.highDb, sr, high: true);
    _shelf(x, 5000, k.topDb + 0.7 * hard, sr, high: true);
  }
  // (From silence in a fifth of a millisecond: as hard, without a step.)
  for (var i = 0; i < math.min(8, n); i++) {
    mid[i] *= (i + 0.5) / 8;
    side[i] *= (i + 0.5) / 8;
  }
  return finishStrike(mid, side, sr);
}

const _off = [(0.0, 0.0), (0.35, 0.0), (0.45, 0.55), (0.56, 0.92), (1.0, 1.0)];
const _pulse = [
  (0.0, 0.0), (0.14, 0.0), (0.25, 0.75), (0.42, 0.5), //
  (0.55, 0.92), (1.0, 1.0),
];
const _early = [(0.0, 0.0), (0.24, 0.0), (0.45, 0.65), (0.6, 0.9), (1.0, 1.0)];

const _tok = [
  (0.0, 46.0),
  (12.0, 30.0),
  (46.0, 25.0),
  (78.0, 6.0),
  (140.0, 0.0),
];
const _tokShort = [
  (0.0, 48.0), (10.0, 32.0), (32.0, 27.0), (62.0, 7.0), (120.0, 0.0), //
];
const _round = [(0.0, 40.0), (36.0, 18.0), (110.0, 0.0)];
const _deep = [(0.0, 40.0), (9.0, 30.0), (30.0, 17.0), (160.0, 0.0)];

/// The tones of each kick.
const frenchTones = <String, List<FrenchTone>>{
  'french_bounce': [
    FrenchTone(
      highDb: -5,
      fall: _tok,
      swell: _off,
      fold: 0.45,
      slope: -2.6,
      peaks: [(115, 3, 0.7), (230, -5, 0.6), (480, 3, 0.8)],
    ),
    FrenchTone(
      highDb: -5,
      fall: _tokShort,
      swell: _off,
      fold: 0.6,
      under: 0.8,
      tone: 0.85,
      crackle: 4,
      slope: -2.4,
      slopeHigh: -4.5,
      peaks: [(120, 3, 0.7), (230, -5, 0.6), (900, 5, 0.6)],
      drive: 28,
      topDb: -1.5,
    ),
    FrenchTone(
      highDb: -4,
      fall: _tok,
      swell: _off,
      fold: 0.35,
      crackle: 7,
      slope: -3,
      slopeHigh: -7,
      peaks: [(120, 4, 0.8), (230, -5, 0.6), (400, 3, 0.6)],
      drive: 25,
      topDb: -4,
    ),
  ],
  'french_roll': [
    FrenchTone(
      highDb: -2,
      fall: _round,
      swell: _pulse,
      fold: 0.4,
      crackle: 2,
      under: 0.7,
      tone: 0.8,
      peaks: [(110, 2, 0.7), (230, -5, 0.6), (650, 3, 0.7)],
      lowDb: 4,
    ),
    FrenchTone(
      highDb: -4,
      fall: _round,
      swell: _pulse,
      fold: 0.55,
      crackle: 5,
      under: 0.7,
      tone: 0.85,
      slopeHigh: -4,
      peaks: [(110, 2, 0.7), (230, -5, 0.6), (1250, 5, 0.6)],
      lowDb: 4,
      topDb: -1.5,
    ),
    FrenchTone(
      highDb: -1,
      fall: _round,
      swell: _pulse,
      fold: 0.35,
      crackle: 8,
      under: 0.75,
      tone: 0.75,
      slopeHigh: -7,
      peaks: [(120, 3, 0.8), (230, -5, 0.6), (400, 3, 0.7)],
      lowDb: 4,
      topDb: -4,
    ),
  ],
  'french_growl': [
    FrenchTone(
      highDb: -5,
      fall: _deep,
      swell: _early,
      fold: 0.5,
      crackle: 3,
      second: 0.8,
      wide: 0.35,
      peaks: [(110, 3, 0.7), (230, -5, 0.6), (560, 5, 0.6)],
    ),
    FrenchTone(
      highDb: -6,
      fall: _deep,
      swell: _early,
      fold: 0.65,
      crackle: 6,
      second: 0.9,
      wide: 0.35,
      slopeHigh: -4,
      peaks: [(110, 3, 0.7), (230, -5, 0.6), (760, 6, 0.55)],
      drive: 29,
      topDb: -1.5,
    ),
    FrenchTone(
      highDb: -5,
      fall: _deep,
      swell: _early,
      fold: 0.4,
      crackle: 9,
      second: 0.7,
      wide: 0.3,
      slopeHigh: -6.5,
      peaks: [(120, 4, 0.8), (230, -5, 0.6), (420, 4, 0.6)],
      topDb: -4,
    ),
  ],
};

StrikeFn _strikes(String id) =>
    (s) => strikeFrench(s, frenchTones[id]![s.variation.clamp(0, 2)]);

double _near(double bpm) {
  final d = math.log(bpm / 200) / math.ln2 / 0.4;
  return math.exp(-d * d);
}

double _fit(double v) => v.clamp(0.0, 1.0).toDouble();

/// The kick rings into the next one: the swell is what fills the beat.
const _len = KickLen(
  most: 2,
  rest: 1,
  tap: 1,
  fill: 0.7,
  stopFade: 0.02,
  longHolds: true,
);

const _mix = KickMixRule(
  leadDb: 9,
  midDb: 9,
  corrMaxDb: 10,
  duckStay: 0.55,
  masterDb: 1,
  overDb: 2,
  gapUnder: 4,
  kitDb: -4,
);

/// Long kicks: over a whole bar, over its second half, and over its first.
const _whole = [KickStep(0, held: true, beats: 4)];
const _held = KickStep(48, held: true, beats: 2);
const _start = KickStep(0, held: true, beats: 2);

final List<KickFlavor> frenchFlavors = [
  KickFlavor(
    id: 'french_bounce',
    label: 'Off-beat bounce',
    help: 'A hard knock on the beat and a rough bass that jumps in between.',
    bpm: (150, 260),
    fit: (f) => _fit(0.6 + 0.12 * _near(f.kickBpm) + 0.12 * (f.energy - 0.5)),
    strike: _strikes('french_bounce'),
    lowest: 41.2,
    variations: 3,
    len: _len,
    mix: _mix,
    gainDb: -1,
    hardness: 0.6,
    main: true,
    grooves: [
      KickGroove(
        'bounce_long',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          [
            ...bar16([0, 4]),
            _held,
          ],
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          _whole,
          [
            _start,
            ...bar16([8, 12]),
          ],
        ],
        smallFills: [
          [
            _start,
            ...bar16([8, 12, 13.33, 14.67]),
          ],
          [
            _start,
            ...bar16([8, 10, 12, 14]),
          ],
        ],
        bigFills: [
          _whole,
          [
            _start,
            ...bar16([8, 9.33, 10.67, 12, 13.33, 14.67]),
          ],
        ],
      ),
      KickGroove(
        'bounce',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
        ],
        smallFills: [
          bar16([0, 4, 8, 12, 13.33, 14.67]),
          bar16([0, 4, 8, 10, 12, 14]),
          bar16([0, 4, 6, 8, 12, 14]),
        ],
        bigFills: [
          bar16([0, 4]),
          bar16([0, 4, 8, 9.33, 10.67, 12, 13.33, 14.67]),
          [],
        ],
      ),
      KickGroove(
        'doubles',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 6, 8, 12]),
        ],
        smallFills: [
          bar16([0, 4, 8, 10, 12, 14]),
          bar16([0, 4, 8, 12, 13.33, 14.67]),
          [
            ...bar16([0, 4]),
            _held,
          ],
        ],
        bigFills: [
          [],
          bar16([0, 4, 8, 9.33, 10.67, 12, 13.33, 14.67]),
          bar16([0, 4]),
        ],
      ),
      KickGroove(
        'thirds',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 13.33, 14.67]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
        ],
        smallFills: [
          bar16([0, 4, 5.33, 6.67, 8, 12, 13.33, 14.67]),
          bar16([0, 4, 8, 10, 12, 14]),
        ],
        bigFills: [
          bar16([0, 4]),
          [],
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'french_roll',
    label: 'Rolling bass',
    help: 'A round deep kick whose bass pulses twice before the next one.',
    bpm: (150, 260),
    fit: (f) => _fit(
      0.56 +
          0.1 * _near(f.kickBpm) +
          0.24 * (f.bassClarity - 0.5) +
          0.12 * (f.vocals - 0.5),
    ),
    strike: _strikes('french_roll'),
    lowest: 41.2,
    variations: 3,
    len: _len,
    mix: _mix,
    gainDb: 0.7,
    hardness: 0.4,
    grooves: [
      KickGroove(
        'roll_long',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          [
            ...bar16([0, 4]),
            _held,
          ],
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          _whole,
          [
            _start,
            ...bar16([8, 12]),
          ],
        ],
        smallFills: [
          [
            _start,
            ...bar16([8, 12, 13.33, 14.67]),
          ],
          [
            _start,
            ...bar16([8, 10, 12, 14]),
          ],
        ],
        bigFills: [
          _whole,
          [
            _start,
            ...bar16([8, 9.33, 10.67, 12, 13.33, 14.67]),
          ],
        ],
      ),
      KickGroove(
        'roll',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
        ],
        smallFills: [
          bar16([0, 4, 8, 12, 13.33, 14.67]),
          bar16([0, 4, 6, 8, 12, 14]),
        ],
        bigFills: [
          bar16([0, 4]),
          bar16([0, 4, 8, 10, 12, 14]),
          [],
        ],
      ),
      KickGroove(
        'steps',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 10, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
        ],
        smallFills: [
          bar16([0, 4, 8, 10, 12, 14]),
          bar16([0, 4, 8, 12, 13.33, 14.67]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'french_growl',
    label: 'Growl',
    help: 'A deep punch that turns into a wide growl up to the next kick.',
    bpm: (150, 260),
    fit: (f) => _fit(
      0.54 +
          0.1 * _near(f.kickBpm) +
          0.26 * (f.energy - 0.5) +
          0.16 * (0.5 - f.vocals) +
          (f.minor ? 0.03 : 0),
    ),
    strike: _strikes('french_growl'),
    lowest: 41.2,
    variations: 3,
    len: _len,
    mix: _mix,
    gainDb: -1.2,
    hardness: 0.9,
    grooves: [
      KickGroove(
        'growl_long',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          [
            ...bar16([0, 4]),
            _held,
          ],
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          _whole,
          [
            _start,
            ...bar16([8, 12]),
          ],
        ],
        smallFills: [
          [
            _start,
            ...bar16([8, 12, 13.33, 14.67]),
          ],
          [
            _start,
            ...bar16([8, 10, 12, 14]),
          ],
        ],
        bigFills: [
          _whole,
          [
            _start,
            ...bar16([8, 9.33, 10.67, 12, 13.33, 14.67]),
          ],
        ],
      ),
      KickGroove(
        'growl',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
          bar16([0, 4, 8, 12]),
          [
            ...bar16([0, 4]),
            _held,
          ],
        ],
        smallFills: [
          [
            ...bar16([0, 4]),
            _held,
          ],
          bar16([0, 4, 8, 12, 13.33, 14.67]),
        ],
        bigFills: [
          bar16([0, 4]),
          [],
          bar16([0, 4, 8, 10, 12, 14]),
        ],
      ),
      KickGroove(
        'march',
        [
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 8, 12]),
          bar16([0, 4, 6, 8, 12]),
          bar16([0, 4, 8, 12, 14]),
        ],
        smallFills: [
          bar16([0, 4, 8, 10, 12, 14]),
          bar16([0, 4, 5.33, 6.67, 8, 12]),
        ],
        bigFills: [
          [],
          bar16([0, 4]),
        ],
      ),
    ],
  ),
];
