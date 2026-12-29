// The industrial kicks: struck metal, and a deep, rough low behind it. In four
// of them the metal is a plate, each time in another way: as it is, stamped
// twice by a press, high and rattling, driven until it is rusty. The other
// three, a pipe and two crashes, are in zaag_kick_industrial_hits.dart.
//
// The two take turns. The crash of the metal comes first and owns the first
// tenth of a second, with only a short thump under it. Then the low swells in
// and carries the rest of the beat, and the metal closes: what is left of it is
// noise behind the low, not a tone that rings over the song. It does so in a
// long kick and in the last one before a stop too: there only the low rings on.
//
// The plate is made of three things: noise in bands that each die away at
// their own speed (the plate itself), a few steady lines that swell after the
// strike (its tone), and a fast, even flutter of everything over 2 kHz (its
// buzz).
//
// All of it stands at one pitch, the same in every song, on every chord, in
// every rhythm, fill and long kick and in every tone of a kick: a piece of
// metal is not an instrument. The tones of a kick differ in how it is struck.
// Only the low plays the note of the bar ([KickFlavor.ownMetal]).
//
// Rules it keeps: only the low tone falls, everything else stands at fixed
// places; the low end is mono; the metal has a drive of its own and is not
// pushed through the clip of the low; one line leads it, and the overtones of
// the low stop under that line; nothing is read from a file, and the same strike
// gives the same samples.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';

part 'zaag_kick_industrial_hits.dart';

/// Nothing at all.
const _off = -90.0;

double _lin(double db) => math.exp(db * 0.11512925464970229);

/// The value of the points ([at], [v]) at [t], straight lines between.
double _along(List<double> at, List<double> v, double t) {
  if (t <= at.first) return v.first;
  for (var i = 1; i < at.length; i++) {
    if (t < at[i]) {
      return v[i - 1] +
          (v[i] - v[i - 1]) * (t - at[i - 1]) / (at[i] - at[i - 1]);
    }
  }
  return v.last;
}

// ---- the plate: noise in bands

/// A colour of noise: level per third of an octave at the hit, dB. [size]
/// moves all of it: under 1 is a bigger piece of metal. (Every tone of a kick
/// is of one size.)
class _Plate {
  final List<double> hz, db;
  final double size;
  final int seed;
  const _Plate(this.hz, this.db, {this.size = 1, required this.seed});
}

const _plateHz = <double>[
  157, 198, 250, 315, 397, 500, 630, 794, 1000, 1260, 1587, 2000, 2520, //
  3175, 4000, 5040, 6350, 8000, 10079, 12699, 16000, 18500,
];
const _plateDb = <double>[
  -31, -32, -36, -36, -33, -27.5, -24.5, -24, -22, -23.5, -20.5, -20, //
  -18.5, -17.5, -16.5, -17, -18.5, -18, -18.5, -20.5, -24.5, -60,
];

const _plate = _Plate(_plateHz, _plateDb, seed: 1);
const _bigPlate = _Plate(_plateHz, _plateDb, size: 0.74, seed: 2);
const _smallPlate = _Plate(_plateHz, _plateDb, size: 1.24, seed: 3);

/// The parts of a plate that die away at speeds of their own: where they
/// stand, Hz, how fast they fall, dB per second, and how deep they flutter.
const _partHz = <double>[560, 1200, 2500, 4500, 9000, 14500];
const _partFall = <double>[18, 18, 21, 28, 54, 88];
const _parts = 6;

/// How deep the parts flutter [t] seconds after the hit, 0 to 1.
double _flutter(int part, double t) => switch (part) {
  0 || 1 => 0,
  2 => 0.58 * math.exp(-t / 0.5),
  3 => 0.62 * math.exp(-t / 0.4),
  _ => 0.65 * math.exp(-math.max(0.0, t - 0.08) / 0.35),
};

/// A plate as noise that goes round without a seam: per part its middle and
/// its sides.
class _Noise {
  static const size = 1 << 16;
  final List<Float32List> mid, side;
  const _Noise(this.mid, this.side);
}

/// The last few plates that were made. (Making one takes much longer than
/// striking it; every isolate has its own.)
final _made = <(int, int), _Noise>{};
const _keep = 4;

_Noise _noiseOf(_Plate p, int sr) {
  final key = (p.seed, sr);
  final was = _made.remove(key);
  if (was != null) return _made[key] = was;
  while (_made.length >= _keep) {
    _made.remove(_made.keys.first);
  }
  return _made[key] = _makeNoise(p, sr);
}

_Noise _makeNoise(_Plate p, int sr) {
  const n = _Noise.size;
  final noise = KickNoise(700 + p.seed);
  for (var i = 0; i < 16; i++) {
    noise.next();
  }
  final step = sr / n;
  final re = Float64List(n), im = Float64List(n);
  final part = [for (var g = 0; g < _parts; g++) Float64List(n ~/ 2)];
  final logs = [for (final f in p.hz) math.log(f)];
  for (var k = 1; k < n ~/ 2; k++) {
    final hz = k * step, f = hz / p.size;
    if (hz < 170 || f > p.hz.last || hz > 0.47 * sr) continue;
    // Each of the two halves of the noise gets half the power of the level,
    // spread over the bins of a third of an octave.
    final power =
        math.pow(10, _along(logs, p.db, math.log(f)) / 10) /
        (0.2316 * hz / step) /
        2;
    // Under 220 Hz there is only the low of the kick.
    final open = hz >= 260 ? 1.0 : math.pow((hz - 170) / 90, 1.5).toDouble();
    final a = math.sqrt(0.75 * power) * open;
    re[k] = a * noise.next();
    im[k] = a * noise.next();
    re[n - k] = a * noise.next();
    im[n - k] = a * noise.next();
    // Between two parts both have a share, together the whole.
    var g = 0;
    while (g < _parts - 1 && f > _partHz[g + 1]) {
      g++;
    }
    if (f <= _partHz.first || g == _parts - 1) {
      part[g][k] = 1;
    } else {
      final u =
          math.log(f / _partHz[g]) / math.log(_partHz[g + 1] / _partHz[g]);
      final s = math.sin(u * math.pi / 2);
      part[g][k] = 1 - s * s;
      part[g + 1][k] = s * s;
    }
  }
  final mid = <Float32List>[], side = <Float32List>[];
  final cos = Float64List(n ~/ 2), sin = Float64List(n ~/ 2);
  for (var k = 0; k < n ~/ 2; k++) {
    cos[k] = math.cos(2 * math.pi * k / n);
    sin[k] = math.sin(2 * math.pi * k / n);
  }
  for (var g = 0; g < _parts; g++) {
    final x = Float64List(n), y = Float64List(n);
    for (var k = 1; k < n ~/ 2; k++) {
      final w = part[g][k];
      if (w == 0) continue;
      x[k] = re[k] * w;
      y[k] = im[k] * w;
      x[n - k] = re[n - k] * w;
      y[n - k] = im[n - k] * w;
    }
    _toTime(x, y, cos, sin);
    mid.add(Float32List.fromList(x));
    side.add(Float32List.fromList(y));
  }
  return _Noise(mid, side);
}

/// From a spectrum to the wave (a plain transform of a power of two).
void _toTime(Float64List re, Float64List im, Float64List cos, Float64List sin) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var b = n >> 1;
    for (; j & b != 0; b >>= 1) {
      j ^= b;
    }
    j ^= b;
    if (i < j) {
      final a = re[i], c = im[i];
      re[i] = re[j];
      im[i] = im[j];
      re[j] = a;
      im[j] = c;
    }
  }
  for (var h = 1; h < n; h <<= 1) {
    final step = n ~/ (2 * h);
    for (var i = 0; i < n; i += 2 * h) {
      for (var k = 0, w = 0; k < h; k++, w += step) {
        final p = i + k, q = p + h;
        final xr = re[q] * cos[w] - im[q] * sin[w];
        final xi = re[q] * sin[w] + im[q] * cos[w];
        re[q] = re[p] - xr;
        im[q] = im[p] - xi;
        re[p] += xr;
        im[p] += xi;
      }
    }
  }
}

// ---- the tone: steady lines

/// One line of the metal at its own pitch: its level right and left at
/// [_lineMs] after the hit, dB. [pair]: it stands so close to a stronger one
/// that the two would throb in a long kick, which leaves it out.
class _Line {
  final double hz;
  final List<double> right, left;
  final bool pair;
  const _Line(this.hz, this.right, this.left, {this.pair = false});
}

const _lineMs = <double>[0, 80, 160, 240, 320, 450, 600, 1000, 1700];

/// The strongest line of the metal, Hz.
const kMetalHz = 867.2;

const _lines = <_Line>[
  _Line(
    kMetalHz,
    [-30, -26, -17.5, -15, -13.5, -15.5, -20, -34, -47],
    [-25, -23, -26, -23, -20.5, -21, -33, -38, -53],
  ),
  _Line(
    1560.4,
    [-29, -25.5, -25, -22, -24, -26, -30, -39, -50],
    [-26, -20, -20, -17.5, -17, -21, -26, -37, -47],
  ),
  _Line(
    1952.8,
    [-29, -29, -28, -28, -30, -33, -39, -38, -60],
    [-32, -31, -26, -24, -23.5, -31, -41, -42, -53],
  ),
  _Line(
    875.3,
    [-32, -32, -33, -34, -35, -38, -39, -48, -75],
    [-30, -28, -28, -29, -33, -35, -33, -44, -57],
    pair: true,
  ),
  _Line(
    1965.4,
    [-38, -38, -31, -29, -32, -36, -40, -41, -63],
    [-31, -31, -31, -38, -33, -33, -40, -41, -58],
    pair: true,
  ),
];

/// The weaker lines: Hz, highest level right and left, dB, when it is
/// reached, ms, how far it swells up to it, dB, and how fast it falls after
/// it, dB per second. The last number is 1 for a pair (see [_Line.pair]).
const _weak = <List<double>>[
  [334.9, -34, -32, 280, 8, 24, 0],
  [366.2, -37, -33, 240, 9, 17, 0],
  [581, -30.5, -30, 280, 9, 22, 0],
  [776.8, -32, -34, 200, 8, 9, 0],
  [792.8, -40, -37, 300, 4, 10, 1],
  [1279.7, -38, -32, 200, 6, 22, 0],
  [1584.8, -36, -35, 260, 5, 18, 1],
  [2004.6, -41, -36, 300, 8, 18, 1],
  [2645.6, -29.5, -29, 120, 4, 18, 0],
  [2658, -35, -27, 120, 4, 18, 1],
  [2674.6, -32, -30.5, 150, 4, 20, 1],
  [3549, -32.5, -34, 260, 5, 28, 0],
  [4118.7, -39, -39, 450, 6, 24, 0],
  [5031.4, -34, -39, 280, 8, 36, 0],
  [6581.6, -38, -35, 80, 2, 37, 0],
  [8349.8, -39, -30.5, 60, 0, 55, 0],
  [9044, -46, -32, 100, 0, 70, 0],
];

/// How often the highs flutter in a second. (Two of the lines are as far
/// apart, so it moves with them.)
const _flutterHz = 693.2;

// ---- one kick

/// One blow on the plate: when it falls (ms at a beat of 375 ms), its level,
/// dB, which share of it stays, and how fast the rest is gone, ms.
class _Blow {
  final double at, db, stays, gone;
  const _Blow(this.at, {this.db = 0, this.stays = 1, this.gone = 30});
}

/// One kick. Times are ms after the hit at a beat of 375 ms: the first 100 of
/// them always take as long as written, the later ones stretch with the beat.
class _Tone {
  final _Plate plate;

  /// The pitch of the metal: 1 is where it was struck, its strongest line at
  /// [kMetalHz].
  final double pitch;

  /// Which piece of the noise it is.
  final int piece;

  /// The level of its lines, dB; how many ms further on in their swell they
  /// start; how deep it flutters; how much faster it dies away, dB per second.
  final double lineDb, early, flutter, dies;

  /// What is added to its lowest lines (under 700 Hz), dB.
  final double deepDb;

  /// Its own drive (0: none), dB in front of a soft clip.
  final double drive;

  /// How loud all of the metal is, dB, and what is added to its noise and to
  /// its lines over time: the crash, and how far it steps back for the low.
  final double level;
  final List<double> crashMs, crashDb, ringDb;

  /// What is added to the parts of its noise on top of that, dB, one row for
  /// each at the times of the crash; null: nothing.
  final List<List<double>>? partDb;

  /// How long its noise takes to be there with a soft start, ms; null: it is
  /// there at once.
  final double? rise;

  /// The highest point of the metal over time. Together with [lowTop] it may
  /// leave room for both under the limit: then the waves of the low do not
  /// swallow the metal.
  final List<double> wallMs, wall;
  final List<_Blow> blows;

  /// The low tone: how many Hz the fast part of its fall starts over the
  /// note, and how long it takes, ms.
  final double fastHz, fastMs;

  /// Its level, dB, over time, its drive in front of the clip, and how far
  /// its wave leans to one side.
  final List<double> lowMs, lowDb;
  final double push, lean;

  /// The highest point of the low before it meets the metal, and where the two
  /// together begin to be rounded.
  final double lowTop, knee;

  /// Where its overtones begin to go, Hz: the metal starts there.
  final double lowEnd;

  /// Semitones it strays from its note, over time.
  final List<double> strayMs, stray;

  /// How much of the plate's low half goes through the clip of the low tone,
  /// dB: its waves chop it, which makes them rough. And how loud a fixed
  /// resonance in what comes out is, dB (at 340 Hz).
  final double dirtDb, bodyDb;

  /// How far the metal goes down after a blow, dB, over time: it hits, then it
  /// gets out of the way of the song, and the low carries the beat. [lineShut]:
  /// what its steady lines go down on top of that. So does a long kick, and one
  /// before a stop: there only its low rings on.
  final List<double> shutMs, shutDb, lineShut;

  /// How much louder its strongest line is in the crash, dB: over the noise by
  /// as much as it takes to be the one pitch of the hit.
  final double lead;

  /// What is added to its noise over 6 kHz, dB. (One tone of a kick has more
  /// air than another; under that all of them have the same colour.)
  final double air;

  const _Tone({
    this.plate = _plate,
    this.pitch = 1,
    this.piece = 0,
    this.lineDb = 0,
    this.early = 0,
    this.flutter = 1.25,
    this.dies = 0,
    this.deepDb = 0,
    this.drive = 0,
    this.level = 0,
    this.crashMs = _crashMs,
    this.crashDb = _crashDb,
    this.ringDb = _ringDb,
    this.partDb,
    this.rise,
    this.wallMs = const [0],
    this.wall = const [_wall],
    this.lowTop = _lowTop,
    this.knee = _knee,
    this.blows = const [_Blow(0)],
    this.fastHz = 150,
    this.fastMs = 9,
    this.lowMs = _lowMs,
    this.lowDb = _lowDb,
    this.push = 3,
    this.lean = 0.12,
    this.lowEnd = 180,
    this.strayMs = const [0],
    this.stray = const [0],
    this.dirtDb = 4,
    this.bodyDb = _off,
    this.shutMs = _shutMs,
    this.shutDb = const [0, 0, 0],
    this.lineShut = const [0, 0, 0],
    this.lead = 0,
    this.air = 0,
  });

  /// Another tone of the same kick: the same piece of metal, louder or not, for
  /// longer or not, with more or less air, over a low that is driven more or
  /// less. Its pitch and its colour are the kick's.
  _Tone but({
    double level = 0,
    double dies = 0,
    double air = 0,
    double push = 1,
    double dirtDb = 0,
    List<_Blow>? blows,
    List<double>? shutDb,
    List<double>? stray,
  }) => _Tone(
    plate: plate,
    pitch: pitch,
    piece: piece,
    lineDb: lineDb,
    early: early,
    flutter: flutter,
    dies: this.dies + dies,
    deepDb: deepDb,
    drive: drive,
    level: this.level + level,
    crashMs: crashMs,
    crashDb: crashDb,
    ringDb: ringDb,
    partDb: partDb,
    rise: rise,
    wallMs: wallMs,
    wall: wall,
    lowTop: lowTop,
    knee: knee,
    blows: blows ?? this.blows,
    fastHz: fastHz,
    fastMs: fastMs,
    lowMs: lowMs,
    lowDb: lowDb,
    push: this.push * push,
    lean: lean,
    lowEnd: lowEnd,
    strayMs: strayMs,
    stray: stray ?? this.stray,
    dirtDb: this.dirtDb + dirtDb,
    bodyDb: bodyDb,
    shutMs: shutMs,
    shutDb: shutDb ?? this.shutDb,
    lineShut: lineShut,
    lead: lead,
    air: this.air + air,
  );
}

/// When the metal closes after its blow.
const _shutMs = <double>[0, 62, 132];

/// How far the lines beside the strongest one stand back, and how much further
/// they go down when it closes: the metal has one pitch, and no kick swaps it
/// for another of its lines.
const _otherDb = 5.0, _otherLines = 1.8;

/// Behind the beat there is no line left, only noise: how fast all of them are
/// gone from then on, dB per second. (On its own one would be a clear tone.)
const _linesUntil = 0.24, _linesGone = 110.0;

/// Until when the strongest one leads the crash ([_Tone.lead]), ms.
const _leadMs = <double>[0, 75, 115], _leads = <double>[1, 1, 0];

/// How long the metal and the levels are worked out at once, samples.
const _step = 32;

/// The crash, and what is left of it behind: its noise steps back when the
/// low comes in, its tone gets louder.
const _crashMs = <double>[0, 95, 165, 375];
const _crashDb = <double>[11.5, 11.5, 4.5, 3];
const _ringDb = <double>[5.5, 5.5, 8, 7];

/// The low: a short thump under the crash, a gap, and then all of it.
const _lowMs = <double>[0, 24, 40, 62, 114, 340, 375];
const _lowDb = <double>[-0.5, -0.5, -13, -13, 0, 0, -1.5];

/// How loud the metal is next to the low tone, dB, and the wall its crash is
/// driven into.
const _metalDb = 3.5, _wall = 1.05;

/// The metal is a little stronger at its sides than in the middle: it stands
/// around a voice, and still hits on one speaker.
const _middle = 0.96, _wide = 1.07;

/// The highest point of the low tone before it meets the metal, and where its
/// overtones stop, Hz.
const _lowTop = 1.4, _lowStops = 330.0;

Float32List _strike(BeatStrike s, _Tone tone, double lowest) {
  s.check();
  final n = s.frames, sr = s.sr;
  final hz = foldHome(s.homeHz, lowest: lowest) * math.pow(2, s.interval / 12);
  final beatMs = s.beat * 1000, room = s.cut.beats * beatMs;
  final short = !s.held && s.cut.beats < 1;
  // From here on a long kick stands still.
  const still = 0.32;
  // Written time (ms at a beat of 375 ms) at [ms] after the hit.
  double written(double ms) =>
      ms <= 100 ? ms : 100 + (ms - 100) * 275 / math.max(50, beatMs - 100);
  double shut(List<double> by, double ms) =>
      -_along(tone.shutMs, by, written(ms));
  // (A long kick goes on grinding, so its noise stays open halfway.)
  double shutNoise(double ms) => shut(tone.shutDb, ms) * (s.held ? 0.5 : 1);
  double real(double ms) =>
      ms <= 100 ? ms : 100 + (ms - 100) * math.max(50, beatMs - 100) / 275;

  // -- the metal
  // (It knows nothing of the note: only the user moves it, and then all of the
  // kick.)
  final ratio = tone.pitch * math.pow(2, s.interval / 12);
  final noise = _noiseOf(tone.plate, sr);
  const mask = _Noise.size - 1;
  final loM = Float64List(n), loS = Float64List(n);
  final hiM = Float64List(n), hiS = Float64List(n);
  final flutterStep = 2 * math.pi * _flutterHz * ratio / sr;
  // The flutter as it is needed below: one turn is counted for all of it.
  final wobble = Float64List(n);
  {
    final c = math.cos(flutterStep), d = math.sin(flutterStep);
    var x = 1.0, y = 0.0;
    for (var i = 0; i < n; i++) {
      wobble[i] = x;
      final z = x * c - y * d;
      y = x * d + y * c;
      x = z;
    }
  }
  final deeper = tone.flutter * (1 + 0.08 * s.stepUp);
  // (Behind a drive of its own, or the drive would level it.)
  final driven = tone.drive > 0;
  double crash(double ms) => _along(tone.crashMs, tone.crashDb, written(ms));
  double depth(int g, double t) =>
      math.min(1.0, deeper * _flutter(g, s.held ? math.min(t, still) : t));
  for (final (bi, blow) in tone.blows.indexed) {
    if (bi > 0 && (s.held || real(blow.at) >= room - 20)) continue;
    final from = (real(blow.at) * sr / 1000).round();
    for (var g = 0; g < _parts; g++) {
      final m = noise.mid[g], d = noise.side[g];
      // (Another take is another piece of the noise in the highs only. Another
      // blow falls on the same metal: it stirs the noise up again, or, once the
      // first one is over, strikes the same sound.)
      final off =
          tone.piece * 5003 +
          (g < 3 ? 0 : s.take * 9973) +
          (blow.at < 100 ? from : 0) +
          1;
      final toM = g < 2 ? loM : hiM, toS = g < 2 ? loS : hiS;
      double level(int i) {
        final t = i / sr, ts = s.held ? math.min(t, still) : t;
        var db =
            blow.db -
            (_partFall[g] + tone.dies) * ts -
            4.5 * math.exp(-ts / 0.19);
        if (g == 1 && t < 0.02) db += 2;
        // The thump takes some of the highs, so they start louder.
        if (g > 1) db += 3 * math.exp(-t * t / 0.0005);
        if (g > 3) db += tone.air;
        if (!driven) db += crash((i + _step) * 1000 / sr);
        if (tone.partDb case final more?) {
          db += _along(tone.crashMs, more[g], written((i + _step) * 1000 / sr));
        }
        final stays =
            blow.stays + (1 - blow.stays) * math.exp(-t * 1000 / blow.gone);
        final soft = tone.rise;
        final there = soft == null
            ? 1 - math.exp(-t / 0.0012)
            : 1 - math.exp(-t * t * 1e6 / (soft * soft));
        return _lin(db) * stays * there;
      }

      var a = 0.0;
      for (var i = from; i < n; i += _step) {
        final end = math.min(n, i + _step);
        final b = level(i - from + _step), up = (b - a) / _step;
        final u = driven ? 0.0 : depth(g, (i - from) / sr);
        final even = 1 / math.sqrt(1 + u * u / 2);
        var v = a * even;
        final dv = up * even;
        for (var k = i, q = off + i - from; k < end; k++, q++) {
          final w = v * (1 + u * wobble[k]);
          toM[k] += m[q & mask] * w;
          toS[k] += d[q & mask] * w;
          v += dv;
        }
        a = b;
      }
    }
  }
  final turns = KickNoise(31 + tone.plate.seed * 7 + tone.piece);
  void line(double f, bool pair, double Function(double ms, bool left) db) {
    final main = f == kMetalHz;
    // (The strongest one stands in the middle, the others all around it.)
    final p = math.pi * turns.next(), aside = math.pi * turns.next();
    final q = main ? p : aside;
    f *= ratio;
    if (f > 0.45 * sr || (pair && s.held)) return;
    final w = 2 * math.pi * f / sr, c = math.cos(w), d = math.sin(w);
    final cr = math.cos(p), sp = math.sin(p);
    final cl = math.cos(q), sl = math.sin(q);
    var x = 1.0, y = 0.0, r0 = 0.0, l0 = 0.0;
    for (var i = 0; i < n; i += _step) {
      final end = math.min(n, i + _step);
      final t = (i + _step) / sr;
      var ms = t * 1000 + tone.early;
      if (s.held) ms = math.min(ms, 320);
      final rise = 1 - math.exp(-t / 0.0012);
      final less =
          tone.lineDb -
          tone.dies * math.min(t, s.held ? still : t) -
          _linesGone * math.max(0, t - _linesUntil) +
          (main
              ? shut(tone.lineShut, t * 1000) +
                    tone.lead * _along(_leadMs, _leads, t * 1000)
              : shut(tone.lineShut, t * 1000) * _otherLines - _otherDb) +
          (driven ? 0 : _along(tone.crashMs, tone.ringDb, written(t * 1000)));
      final r1 = _lin(db(ms, false) + less) * rise;
      final l1 = _lin(db(ms, true) + less) * rise;
      final dr = (r1 - r0) / _step, dl = (l1 - l0) / _step;
      for (var k = i; k < end; k++) {
        final r = r0 * (y * cr + x * sp), l = l0 * (y * cl + x * sl);
        loM[k] += (l + r) / 2;
        loS[k] += (l - r) / 2;
        r0 += dr;
        l0 += dl;
        final z = x * c - y * d;
        y = x * d + y * c;
        x = z;
      }
      r0 = r1;
      l0 = l1;
    }
  }

  if (tone.lineDb > _off) {
    for (final l in _lines) {
      line(l.hz, l.pair, (ms, left) {
        final v = left ? l.left : l.right;
        return ms <= _lineMs.last
            ? _along(_lineMs, v, ms)
            : v.last - 25 * (ms - _lineMs.last) / 1000;
      });
    }
    for (final w in _weak) {
      line(
        w[0],
        w[6] > 0,
        (ms, left) =>
            w[left ? 2 : 1] +
            (w[0] < 700 ? tone.deepDb : 0) -
            w[4] * math.max(0, 1 - ms / w[3]) -
            w[5] * math.max(0, ms - w[3]) / 1000,
      );
    }
  }

  // -- its own drive, the flutter behind it
  if (driven) {
    final k = _lin(tone.drive);
    var out = 0.0;
    for (var i = 0; i < n; i++) {
      if (i % _step == 0) out = _lin(crash(i * 1000 / sr)) / math.sqrt(k);
      final l = _soft((loM[i] + loS[i]) * k) * out;
      final r = _soft((loM[i] - loS[i]) * k) * out;
      loM[i] = (l + r) / 2;
      loS[i] = (l - r) / 2;
      final t = i / sr, u = depth(3, s.held ? math.min(t, still) : t);
      final f = out * (1 + u * wobble[i]) / math.sqrt(1 + u * u / 2);
      final hl = _soft((hiM[i] + hiS[i]) * k) * f;
      final hr = _soft((hiM[i] - hiS[i]) * k) * f;
      hiM[i] = (hl + hr) / 2;
      hiS[i] = (hl - hr) / 2;
    }
  }

  // -- the low tone, and the two together
  // One that stands higher is rounder: its overtones would cover the metal.
  final push =
      tone.push * (1 + 0.25 * s.stepUp) * math.sqrt(42 / hz).clamp(0.55, 1.1);
  final dirt = tone.dirtDb > _off ? _lin(tone.dirtDb) : 0.0;
  final body = tone.bodyDb > _off ? _lin(tone.bodyDb) : 0.0;
  // The resonance is the machine's own, not the note's.
  final res = _Ring(340 * math.pow(2, s.interval / 12).toDouble(), 3, sr);
  // Before a close one the low comes back sooner.
  final hurry = short ? (150 / room).clamp(1.2, 1.8) : 1.0;
  final quick = short ? math.min(1.0, room / 150) : 1.0;
  final metal = _lin(_metalDb + tone.level + 0.7 * s.stepUp);
  final gate = short ? 0.9 * room : double.infinity;
  final dull = 1 - math.exp(-2 * math.pi * tone.lowEnd / sr);
  // Where the metal is no overtone of the low stands out: they go with its
  // note, and the metal has a pitch of its own.
  final rings = tone.lineDb > _off;
  final away = rings && s.cut == KickCut.double ? 20 : 34;
  final shade = _SlamTop(), shadeAt = math.tan(math.pi * _lowStops / sr);
  var turn = 0.0, level = 0.0, round = 0.0;
  // (The sides lose their low end here already: behind the limit that would
  // move the highest points up again.)
  final thin = 1 - math.exp(-2 * math.pi * 140 / sr);
  var under1 = 0.0, under2 = 0.0;
  for (var i = 0; i < n; i += _step) {
    final end = math.min(n, i + _step);
    final ms = i * 1000 / sr, after = (i + _step) * 1000 / sr;
    // The moment in the low's own time.
    double lowAt(double ms) => written(ms > 24 ? 24 + (ms - 24) * hurry : ms);
    double low(double ms) {
      if (s.held && ms > 150) return 1;
      var db = _along(tone.lowMs, tone.lowDb, lowAt(ms));
      if (s.held) return _lin(db);
      // Over the beat it dies away.
      // (Before a stop it is all that is left of the kick.)
      if (ms > beatMs) db -= away * (ms - beatMs) / beatMs;
      if (ms > gate) db -= 2.5 * (ms - gate);
      return _lin(math.max(_off, db));
    }

    final next = low(after);
    if (i == 0) level = low(0);
    final dl = (next - level) / _step;
    final fall =
        tone.fastHz * math.exp(-ms / (tone.fastMs * quick)) +
        38 * math.exp(-ms / (34 * quick));
    final stray = s.held && ms > 200
        ? 0.0
        : _along(tone.strayMs, tone.stray, ms / quick);
    final bent = math.exp((stray + s.bend.at(ms / beatMs)) * math.ln2 / 12);
    final f = (hz * bent + fall) / sr;
    // While it falls it is rounder, or its overtones would fall through the
    // metal.
    final hard = push * (1 - 0.5 * math.exp(-ms / 22));
    final full = _soft(hard * (1 + tone.lean.abs()));
    final wall = _along(tone.wallMs, tone.wall, lowAt(ms));
    final bend = wall * (0.4 / _wall);
    final open0 = _lin(shutNoise(ms));
    final openUp = (_lin(shutNoise(after)) - open0) / _step;
    // A short one leaves air before the next.
    final air = ms > gate ? math.exp(-(ms - gate) / 6) : 1.0;
    for (var k = i; k < end; k++) {
      // The metal meets a wall of its own before it meets the low.
      final heart = _middle * (loM[k] + hiM[k]),
          wide = _wide * (loS[k] + hiS[k]);
      final own = metal * (heart.abs() + wide.abs());
      final open = open0 + openUp * (k - i);
      final m =
          metal *
          air *
          open *
          (own > bend ? _under(own, bend, wall) / own : 1.0);
      final wave = math.sin(2 * math.pi * turn);
      final lies = hard * (wave + tone.lean), clean = _soft(lies);
      var x = clean / full;
      if (body > 0) x += body * res.run(x);
      round += dull * (x - round);
      final grit = _soft(lies + dirt * open * loM[k]) - clean;
      final deep = round * level * tone.lowTop;
      final rough = grit / full * level * tone.lowTop + m * heart;
      level += dl;
      final mid = deep + rough;
      var side = m * wide;
      under1 += thin * (side - under1);
      side -= under1;
      under2 += thin * (side - under2);
      side -= under2;
      // The highest points of the two together are round.
      final p = mid.abs() + side.abs();
      final g = p > tone.knee ? _under(p, tone.knee, 1) / p : 1.0;
      loM[k] = (rings ? shade.run(deep * g, shadeAt) : deep * g) + rough * g;
      loS[k] = side * g;
      turn += f;
      if (turn >= 1) turn -= 1;
    }
    level = next;
  }
  if (!s.held) _level(loM, sr);
  return finishStrike(loM, loS, sr);
}

const _knee = 0.7;

/// What [n] samples of [v] add up to behind the high-pass of [finishStrike].
double _passed(int n, int sr, double Function(int i) v) {
  final dc = math.exp(-2 * math.pi * 4 / sr);
  var was = 0.0, y = 0.0, all = 0.0;
  for (var i = 0; i < n; i++) {
    final a = v(i);
    y = a - was + dc * y;
    was = a;
    all += y;
  }
  return all;
}

/// Takes the mean out of a kick, as it is after the high-pass of
/// [finishStrike]: a short one is over before its low waves add up to nothing.
void _level(Float64List x, int sr) {
  final n = x.length;
  double bump(int i) => 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  final off = _passed(n, sr, (i) => x[i]);
  // (What is left of it is far under what can be heard or seen.)
  final over = off.abs() - 0.005 * n;
  if (!(over > 0)) return;
  final by = off.sign * over / _passed(n, sr, bump);
  for (var i = 0; i < n; i++) {
    x[i] -= by * bump(i);
  }
}

/// [x] as it is up to [knee], round over it, and never past [top].
double _under(double x, double knee, double top) =>
    x <= knee ? x : knee + (top - knee) * _soft((x - knee) / (top - knee));

/// A soft clip at 1.
double _soft(double x) => x > 4
    ? 1
    : x < -4
    ? -1
    : _tanh(x);

double _tanh(double x) {
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

/// A narrow band around one place.
class _Ring {
  final double b, a1, a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;
  _Ring._(this.b, this.a1, this.a2);
  factory _Ring(double hz, double q, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q);
    return _Ring._(
      al / (1 + al),
      -2 * math.cos(w) / (1 + al),
      (1 - al) / (1 + al),
    );
  }
  double run(double x) {
    final y = b * (x - _x2) - a1 * _y1 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    return _y1 = y;
  }
}

// ---- the tones

// The plate and the press have a slab of metal that hardly fades. The low
// leaves room for it: next to the low the metal has a lower wall of its own,
// and the two together stay under the limit.

/// The crash into its wall, and what each part of the noise gets on top.
const _slabMs = <double>[0, 30, 95, 150, 375];
const _slabDb = <double>[11.5, 9.5, 6.6, 10.7, 6.8];
const _slabRing = <double>[2.3, 5.5, -0.7, 8.8, 9.3];
const _slabParts = <List<double>>[
  [2.6, 3, 2.5, 0, 0],
  [2.4, 1.5, 0, 0, -2.3],
  [2, 1.5, 1, 0.8, 0.2],
  [2.5, 1.5, 0.8, 0, 0],
  [0, 0, 0, 0, 0],
  [0, -0.8, -1, -1, -1],
];
const _slabWallMs = <double>[0, 16, 40, 85, 125];
const _slabWall = <double>[0.9, 1, 1.04, 1.04, 0.46];
const _slabLowMs = <double>[0, 18, 34, 62, 114, 340, 375];
const _slabLowDb = <double>[0.8, 0.8, -12, -12, 0, 0, -1.5];

/// How far it closes.
const _slabShut = <double>[0, 0, 7], _slabLineShut = <double>[0, 4, 17];

/// The highest point of their low, and where low and metal together begin to
/// be rounded.
const _slabLow = 0.88, _slabKnee = 0.8;

/// The metal as it is.
const _anvil = _Tone(
  piece: 43,
  flutter: 1.7,
  deepDb: 4.5,
  crashMs: _slabMs,
  crashDb: _slabDb,
  ringDb: _slabRing,
  partDb: _slabParts,
  rise: 2,
  wallMs: _slabWallMs,
  wall: _slabWall,
  lowMs: _slabLowMs,
  lowDb: _slabLowDb,
  lowTop: _slabLow,
  knee: _slabKnee,
  shutDb: _slabShut,
  lineShut: _slabLineShut,
  lead: 3,
);

/// Struck near its edge: over sooner, with more air. One that rings on for
/// longer. And one struck with a bigger hammer, over a harder low.
final _anvilEdge = _anvil.but(dies: 14, air: 3);
final _anvilLong = _anvil.but(dies: -6, air: -1.5, shutDb: const [0, 0, 4]);
final _anvilBig = _anvil.but(level: 1.5, air: -4, push: 1.25);

/// Struck, and pushed again on the half beat, where the low makes room once
/// more.
const _pressLowMs = <double>[0, 18, 34, 60, 108, 172, 188, 204, 246, 340, 375];
const _pressLowDb = <double>[0.8, 0.8, -12, -12, 0, 0, -7, -7, 0, 0, -2];
const _pressWallMs = <double>[0, 16, 40, 85, 118, 172, 188, 210, 246];
const _pressWall = <double>[0.9, 1, 1.04, 1.04, 0.44, 0.44, 0.7, 0.7, 0.44];
const _pressMs = <double>[0, 30, 95, 150, 180, 188, 236, 272, 375];
const _pressDb = <double>[11.5, 9.5, 6.6, 9.9, 9, 10, 8, 8.5, 6];
const _pressRing = <double>[2.3, 5.5, -0.7, 8, 8, 4, 4, 8, 8.5];
const _pressParts = <List<double>>[
  [2.6, 3, 2.5, 0, 0, 0, 0.5, 0, 0],
  [2.4, 1.5, 0, 0, 0, 0, -1, 0, -2.3],
  [1.5, 1.5, 1, 0.8, 0.8, -1, -1, 0.8, 0.2],
  [2.5, 1.5, 0.8, 0, 0, -5, -5, 0, 0],
  [0, 0, 0, 0, 0, -8, -8, 0, 0],
  [0, -0.8, -1, -1, -1, -9, -9, -1, -1],
];
const _pressLow = 0.92;

/// It closes after each of its two blows.
const _pressShutMs = <double>[0, 62, 132, 176, 188, 226, 290];
const _pressShut = <double>[0, 0, 10, 10, 3, 4, 10];
const _pressLineShut = <double>[0, 3, 12, 12, 12, 12, 12];
const _pressBlows = [_Blow(0), _Blow(187.5, db: -8, stays: 0.2, gone: 40)];
const _press = _Tone(
  piece: 89,
  flutter: 1.7,
  deepDb: 4.5,
  blows: _pressBlows,
  lowMs: _pressLowMs,
  lowDb: _pressLowDb,
  crashMs: _pressMs,
  crashDb: _pressDb,
  ringDb: _pressRing,
  partDb: _pressParts,
  rise: 2,
  wallMs: _pressWallMs,
  wall: _pressWall,
  lowTop: _pressLow,
  knee: _slabKnee,
  bodyDb: 5,
  fastHz: 170,
  fastMs: 10,
  shutMs: _pressShutMs,
  shutDb: _pressShut,
  lineShut: _pressLineShut,
  lead: 2.5,
);

/// The same for a shorter time, and one with more air over a harder low.
final _pressDry = _press.but(dies: 14, air: -3);
final _pressSteam = _press.but(air: 3, push: 1.2, dirtDb: 2);

/// Small pieces that rattle, over a low that is short and tight.
const _chainMs = <double>[0, 80, 130, 375];
const _chainDb = <double>[11.5, 11.5, 10, 8];
const _chainRing = <double>[4, 4, 6, 6];
const _chainLowMs = <double>[0, 22, 36, 58, 108, 220, 375];
const _chainLowDb = <double>[-1.5, -1.5, -12, -12, 0, 0, -7];

/// (Small pieces have little body of their own.)
const _chainParts = <List<double>>[
  [8, 8, 5, 3],
  [6, 6, 3, 1],
  [3, 3, 1, 0],
  [0, 0, 0, 0],
  [0, 0, 0, 0],
  [0, 0, 0, 0],
];
const _chainShut = <double>[0, 0, 2.5], _chainLineShut = <double>[0, 5, 22];
const _chainBlows = [
  _Blow(0, stays: 0.3, gone: 11),
  _Blow(28, db: 1, stays: 0, gone: 11),
  _Blow(57, db: 1, stays: 0, gone: 13),
];
const _chain = _Tone(
  plate: _smallPlate,
  piece: 83,
  pitch: 1.32,
  lineDb: -1,
  flutter: 1.3,
  early: 40,
  blows: _chainBlows,
  dies: 5,
  crashMs: _chainMs,
  crashDb: _chainDb,
  ringDb: _chainRing,
  lowMs: _chainLowMs,
  lowDb: _chainLowDb,
  partDb: _chainParts,
  shutDb: _chainShut,
  lineShut: _chainLineShut,
  lead: 5.5,
);

/// Its links fall further apart, or there are more of them.
final _chainLoose = _chain.but(
  air: 2,
  blows: const [
    _Blow(0, stays: 0.3, gone: 14),
    _Blow(41, db: 2, stays: 0, gone: 18),
  ],
);
final _chainLong = _chain.but(
  dies: -5,
  air: -2,
  blows: const [
    _Blow(0, stays: 0.3, gone: 8),
    _Blow(19, stays: 0, gone: 9),
    _Blow(40, db: 2, stays: 0, gone: 11),
    _Blow(66, db: 2, stays: 0, gone: 16),
  ],
);

/// Driven by itself, over a low that strays before it finds its note.
const _rustMs = <double>[0, 104, 150, 375];
const _rustDb = <double>[6, 6, -1, -3];
const _rustLowMs = <double>[0, 24, 40, 74, 130, 330, 375];
const _rustLowDb = <double>[-0.5, -0.5, -12, -12, 0, 0, -2];
const _rust = _Tone(
  piece: 75,
  drive: 16,
  level: -3,
  flutter: 1.4,
  early: 60,
  lineDb: 2,
  crashMs: _rustMs,
  crashDb: _rustDb,
  lowMs: _rustLowMs,
  lowDb: _rustLowDb,
  push: 5,
  lean: 0.2,
  lowEnd: 420,
  dirtDb: 14,
  strayMs: [0, 90, 120, 148, 172, 192],
  stray: [0, 0, 1.9, -1.7, 0.7, 0],
  shutDb: _rustShut,
  lineShut: _rustLineShut,
);

const _rustShut = <double>[0, 0, 5], _rustLineShut = <double>[0, 4, 19];

/// Over a harder low that strays the other way.
final _rustDeep = _rust.but(
  air: -3,
  push: 1.1,
  stray: const [0, 0, -1.9, 1.5, -0.6, 0],
);

const _lowest = 36.7, _breakLowest = 34.6;

/// The hit that opens a break: a short crash without a tone, over a low that is
/// on its note at once and dies away in the dark. (No lines: what rings alone
/// in a break stands against the song.)
const _breakHit = _Tone(
  plate: _bigPlate,
  piece: 2,
  lineDb: _off,
  flutter: 0,
  crashMs: [0, 38, 110, 230, 375],
  crashDb: [10, 8, -8, -22, -34],
  lowMs: [0, 30, 200, 375],
  lowDb: [0, 0, -1, -4],
  push: 2,
  lowEnd: 120,
  dirtDb: 0,
  fastHz: 90,
  fastMs: 32,
);

StrikeFn _of(List<_Tone> tones, double lowest) =>
    (s) => _strike(s, tones[s.variation % tones.length], lowest);

// ---- the rhythms: one machine in different gears. A place is a 16th of the
// bar (0 to 15), a cut kick's length is in 16ths too. (No step has a note:
// these kicks never play a tune.)

/// Kicks that ring up to the next one.
List<KickStep> _on(List<num> at, {int? tone}) => [
  for (final s in at) KickStep((s * 6).round(), variation: tone),
];

/// The same kick cut short, with a little air before the next one.
List<KickStep> _cut(List<num> at, num length, {int? tone}) => [
  for (final s in at)
    KickStep(
      (s * 6).round(),
      beats: length / 4 * (length <= 1 ? 0.8 : 0.88),
      variation: tone,
    ),
];

/// One long note of [beats] kick beats.
KickStep _long(num at, double beats, {int? tone}) =>
    KickStep((at * 6).round(), beats: beats, held: true, variation: tone);

/// Four on the floor.
final _floor = _on([0, 4, 8, 12]);

// (An answer goes through two other tones: whichever tone the drop is in, one
// of them is new.)

/// Two more gears for the metal called [name]: one that leans (three, three
/// and two eighths) and one that stops and starts again, so that eight bars
/// have a shape of their own. [a], [b]: the tones that answer.
List<KickGroove> _gears(String name, int a, int b) => [
  KickGroove(
    '${name}_lean',
    [
      _floor,
      _on([0, 6, 12]),
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2, tone: a),
        ..._on([12]),
      ],
      _floor,
      [
        ..._on([0, 6]),
        ..._cut([12], 2, tone: a),
        ..._cut([14], 2, tone: b),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0, 6]),
        _long(8, 2, tone: a),
      ],
    ],
    smallFills: [
      [
        ..._on([0, 6]),
        ..._on([12], tone: a),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._on([10], tone: a),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2, tone: b),
        ..._on([8]),
        ..._cut([12, 14], 2, tone: a),
      ],
    ],
    bigFills: [
      [
        _long(0, 2),
        ..._on([8]),
        ..._on([14], tone: a),
      ],
      [
        ..._on([0, 6]),
        _long(8, 2, tone: b),
      ],
    ],
  ),
  KickGroove(
    '${name}_stall',
    [
      _floor,
      _floor,
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._cut([12], 2, tone: a),
        ..._cut([14], 2, tone: b),
      ],
      _floor,
      [
        ..._cut([0, 2], 2),
        ..._on([4, 8, 12]),
      ],
      [
        _long(0, 2, tone: a),
        ..._on([8]),
        ..._cut([12, 14], 2),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._on([12], tone: a),
      ],
    ],
    smallFills: [
      [
        ..._on([0, 4]),
        _long(8, 2, tone: a),
      ],
      [
        ..._cut([0, 2], 2),
        _long(4, 2),
        ..._on([12], tone: b),
      ],
      _on([0, 6, 12]),
    ],
    bigFills: [
      [_long(0, 2), _long(8, 2, tone: a)],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8, 10], 2, tone: a),
        ..._on([12], tone: b),
      ],
    ],
  ),
];

final _anvilGrooves = [
  KickGroove(
    'anvil_piston',
    [
      _floor,
      [
        ..._on([0, 4, 8]),
        ..._cut([12, 14], 2),
      ],
      _floor,
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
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
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12, 14], 2),
      ],
    ],
    smallFills: [
      [
        ..._on([0]),
        _long(4, 2, tone: 1),
        ..._on([12]),
      ],
      [
        ..._on([0]),
        ..._on([8]),
        ..._cut([12], 2, tone: 1),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._on([12], tone: 1),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._cut([8, 10], 2),
        ..._cut([12, 13], 1),
        ..._cut([14], 2),
      ],
    ],
    bigFills: [
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      _on([0, 4]),
      [
        ..._on([0, 4]),
        _long(8, 2, tone: 3),
      ],
      [
        _long(0, 2),
        ..._cut([8, 10], 2),
        ..._cut([12, 13], 1),
        ..._cut([14], 2),
      ],
    ],
  ),
  KickGroove(
    'anvil_answer',
    [
      _floor,
      [
        ..._on([0, 4, 8]),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0, 4]),
        ..._on([8], tone: 1),
        ..._on([12], tone: 3),
      ],
    ],
    smallFills: [
      [
        ..._on([0]),
        ..._on([4], tone: 1),
        _long(8, 2, tone: 2),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4], tone: 1),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6], 2, tone: 1),
        ..._on([8]),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
    ],
    bigFills: [
      [_long(0, 2), _long(8, 2, tone: 1)],
      [
        ..._on([0]),
        ..._cut([4], 2, tone: 1),
      ],
      [
        ..._on([0]),
        ..._cut([8, 10], 2),
        ..._on([12], tone: 1),
      ],
    ],
  ),
  KickGroove(
    'anvil_shutter',
    [
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8, 10, 12, 14], 1.5),
      ],
      _floor,
      [
        ..._cut([0, 2], 1.5),
        ..._on([4]),
        ..._cut([8], 1.5),
        ..._cut([10, 11], 1),
        ..._cut([12, 14], 1.5, tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._cut([0, 2, 4, 6], 1.5),
        ..._on([8, 12]),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 1.5),
        _long(8, 2),
      ],
      [
        ..._on([0]),
        ..._on([4, 8]),
        ..._cut([12], 1.5),
      ],
    ],
    bigFills: [
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0]),
        ..._on([4]),
      ],
      [
        ..._on([0]),
        ..._cut([8, 10], 1.5),
        ..._cut([12, 13, 14], 1, tone: 1),
      ],
    ],
  ),
];

final _pressGrooves = [
  KickGroove(
    'press_stamp',
    [
      _floor,
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8, 12]),
      ],
      _floor,
      [
        ..._on([0, 4]),
        _long(8, 2),
      ],
      _floor,
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        _long(8, 2, tone: 1),
      ],
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._on([12]),
      ],
    ],
    smallFills: [
      [
        ..._on([0]),
        _long(4, 2, tone: 1),
        ..._on([12]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8, 10], 2),
        ..._on([12], tone: 1),
      ],
      [
        ..._on([0]),
        ..._on([8]),
        ..._on([12]),
      ],
    ],
    bigFills: [
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
      ],
      [
        _long(0, 2),
        ..._on([8]),
        ..._cut([12, 14], 2),
      ],
    ],
  ),
  KickGroove(
    'press_twin',
    [
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8, 10], 2),
        ..._on([12]),
      ],
      _floor,
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        ..._cut([8, 10], 2),
        ..._on([12]),
      ],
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
        ..._cut([0, 2], 2),
        ..._on([4], tone: 1),
      ],
      [
        ..._on([0]),
        _long(4, 2),
        ..._on([12]),
      ],
      [
        ..._cut([0, 2, 4, 6], 2),
        ..._on([8]),
        ..._on([12], tone: 1),
      ],
    ],
    bigFills: [
      [
        ..._cut([0, 2, 4, 6], 2),
        _long(8, 2, tone: 1),
      ],
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0]),
        ..._cut([8, 10], 2),
        ..._on([12]),
      ],
    ],
  ),
  KickGroove(
    'press_clamp',
    [
      _floor,
      [
        ..._on([0, 4, 8]),
        ..._on([12], tone: 1),
      ],
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._cut([12], 2, tone: 1),
      ],
    ],
    smallFills: [
      [
        _long(0, 2),
        ..._cut([8, 10], 2),
        ..._on([12]),
      ],
      _on([0, 4]),
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        _long(8, 2, tone: 1),
      ],
    ],
    bigFills: [
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
      ],
      [
        ..._on([0]),
        _long(4, 2, tone: 1),
        ..._on([12]),
      ],
    ],
  ),
];

final _chainGrooves = [
  KickGroove(
    'chain_rattle',
    [
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._on([12]),
      ],
      _floor,
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._on([8]),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
      _floor,
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._on([8]),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._on([12], tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._cut([0], 2),
        ..._cut([2, 3], 1),
        ..._on([4]),
      ],
      [
        ..._cut([0, 2, 4, 6], 2),
        ..._cut([8, 9, 10, 11], 1),
        ..._on([12], tone: 1),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        _long(8, 2),
      ],
      [
        ..._on([0]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
    ],
    bigFills: [
      [
        ..._cut([0], 2),
        ..._cut([2, 3], 1),
        _long(4, 2),
        ..._on([12]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
      ],
      [
        ..._cut([0], 2),
        ..._cut([2, 3], 1),
        ..._on([4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._on([12], tone: 1),
      ],
    ],
  ),
  // (It had a gallop once. Its name stays: edits are saved with it.)
  KickGroove(
    'chain_gallop',
    [
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8, 12]),
      ],
      _floor,
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
    ],
    smallFills: [
      [
        ..._cut([0, 2], 2),
        ..._on([4], tone: 1),
      ],
      [
        ..._cut([0, 2], 2),
        _long(4, 2, tone: 1),
        ..._on([12]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._on([8]),
        ..._cut([12, 14], 2, tone: 1),
      ],
    ],
    bigFills: [
      [_long(0, 2, tone: 1)],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        _long(8, 2),
      ],
    ],
  ),
  KickGroove(
    'chain_links',
    [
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
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
    ],
    smallFills: [
      [
        ..._cut([0], 2),
        ..._cut([2, 3], 1),
        ..._on([4], tone: 1),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 9, 10, 11], 1),
        ..._on([12], tone: 2),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6], 2, tone: 1),
        _long(8, 2, tone: 1),
      ],
    ],
    bigFills: [
      [
        ..._on([0, 4]),
        _long(8, 2, tone: 1),
      ],
      [
        ..._cut([0], 2),
        ..._cut([2, 3], 1),
        ..._on([4]),
      ],
      [
        ..._on([0]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._cut([12], 2, tone: 1),
        ..._cut([14], 2, tone: 2),
      ],
    ],
  ),
];

final _rustGrooves = [
  KickGroove(
    'rust_grind',
    [
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 2),
        ..._on([12]),
      ],
      _floor,
      [
        ..._on([0]),
        _long(4, 2),
        ..._on([12], tone: 1),
      ],
      _floor,
      [
        ..._on([0]),
        _long(4, 2),
        ..._on([12], tone: 1),
      ],
      _floor,
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        _long(8, 2),
      ],
    ],
    smallFills: [
      [
        ..._on([0]),
        _long(4, 2),
        ..._on([12]),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
        _long(8, 2, tone: 1),
      ],
    ],
    bigFills: [
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
      [_long(0, 2)],
      [
        ..._on([0, 4]),
        _long(8, 1),
        _long(12, 1, tone: 1),
      ],
    ],
  ),
  KickGroove(
    'rust_mill',
    [
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8, 12]),
      ],
      [
        ..._cut([0, 2], 2),
        ..._on([4, 8, 12]),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8, 12]),
      ],
      [
        ..._on([0]),
        ..._cut([4], 2),
        ..._cut([6, 7], 1),
        ..._cut([8, 10], 1.5),
        ..._cut([12, 14], 1.5, tone: 1),
      ],
    ],
    smallFills: [
      [
        ..._cut([0, 2], 2),
        ..._on([4]),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        _long(8, 2),
      ],
      [
        ..._on([0]),
        ..._cut([8, 10], 1.5),
        ..._on([12]),
      ],
    ],
    bigFills: [
      [
        _long(0, 2, tone: 1),
        ..._on([8, 12]),
      ],
      [
        ..._cut([0, 2], 1.5),
        ..._on([4]),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 2),
        ..._on([8]),
        ..._on([12], tone: 1),
      ],
    ],
  ),
  KickGroove(
    'rust_jam',
    [
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8, 10], 1.5),
        ..._on([12]),
      ],
      _floor,
      [
        ..._cut([0, 1, 2, 3], 1),
        ..._on([4]),
        ..._cut([8], 2, tone: 1),
        ..._cut([10, 11], 1, tone: 1),
        ..._on([12]),
      ],
      _floor,
      [
        ..._cut([0, 1, 2, 3], 1),
        ..._on([4, 8]),
        ..._on([12], tone: 1),
      ],
      _floor,
      [
        ..._on([0, 4]),
        ..._cut([8], 2),
        ..._cut([10, 11], 1),
        ..._on([12]),
      ],
    ],
    smallFills: [
      [
        ..._cut([0, 1, 2, 3], 1),
        ..._on([4]),
      ],
      [
        ..._on([0]),
        ..._cut([4, 6], 1.5),
        _long(8, 2),
      ],
      [
        ..._on([0, 4]),
        ..._cut([8, 9, 10, 11], 1),
        ..._on([12], tone: 1),
      ],
    ],
    bigFills: [
      [
        ..._on([0]),
        _long(4, 2, tone: 1),
        ..._on([12]),
      ],
      [
        ..._cut([0, 1, 2, 3], 1),
        ..._on([4, 8]),
      ],
      [
        ..._on([0]),
        ..._on([4, 8]),
        ..._cut([12, 13, 14], 1),
      ],
    ],
  ),
];

// ---- which song it suits

/// The kick tempos the style can land on, however fast the user wants it.
const _bpm = (90.0, 215.0);

/// Where the kicks stop its low dies away over two beats.
const _len = KickLen(
  most: 2,
  rest: 2,
  tap: 1,
  fill: 0.7,
  stopFade: 0.3,
  ringsOut: true,
);

/// The song stays under them, and its drums do not dip into their metal.
final _mix = _mixAt(11);

/// The same for a kick that is to stand [lead] dB over the song: one whose
/// middle is that much further back leaves the singing where it is.
KickMixRule _mixAt(double lead) => KickMixRule(
  leadDb: lead,
  midDb: 17,
  corrMaxDb: 12,
  duckStay: 0.3,
  masterDb: 1,
  roomDb: 2,
  overDb: 2,
  // (The metal shuts after its blow: a song that ducks under it would come up
  // in every gap. It keeps one level instead, the singing too, and leads where
  // a break is its own.)
  songDuck: 0,
  songOver: 17 - lead,
  breakUnder: 4,
);

/// The industrial kicks, the most typical first.
final List<KickFlavor> industrialFlavors = [
  KickFlavor(
    id: 'industrial_anvil',
    label: 'Anvil',
    help: 'A big metal hit, then a deep, rough low.',
    bpm: _bpm,
    // The sound of the style: it suits every song.
    fit: (f) => 0.94 + 0.06 * f.energy,
    strike: _of([_anvil, _anvilEdge, _anvilLong, _anvilBig], _lowest),
    lowest: _lowest,
    ownMetal: true,
    variations: 4,
    len: _len,
    mix: _mix,
    grooves: _anvilGrooves,
    more: _gears('anvil', 1, 3),
    gainDb: 1.3,
    rings: true,
    roomFrom: 2 * kTicksPerBeat,
    hardness: 0.8,
    main: true,
  ),
  KickFlavor(
    id: 'industrial_press',
    label: 'Press',
    help: 'A machine press: a metal hit on the beat and a second one after it.',
    bpm: _bpm,
    // It works all the time: for full songs with little singing.
    fit: (f) => 0.53 + 0.17 * f.energy + 0.08 * (1 - f.vocals),
    strike: _of([_press, _pressDry, _pressSteam], _lowest),
    lowest: _lowest,
    ownMetal: true,
    variations: 3,
    len: _len,
    mix: _mix,
    grooves: _pressGrooves,
    more: _gears('press', 1, 2),
    gainDb: 1.3,
    rings: true,
    roomFrom: 2 * kTicksPerBeat,
    hardness: 0.8,
  ),
  _pipeKick,
  KickFlavor(
    id: 'industrial_chain',
    label: 'Chain',
    help: 'Small, bright metal that rattles, then a short, tight low.',
    bpm: _bpm,
    // It leaves room for a voice, and is heard over a dark song.
    fit: (f) => 0.52 + 0.14 * f.vocals + 0.1 * (1 - f.brightness),
    strike: _of([_chain, _chainLoose, _chainLong], _lowest),
    lowest: _lowest,
    ownMetal: true,
    variations: 3,
    len: _len,
    mix: _mix,
    grooves: _chainGrooves,
    more: _gears('chain', 1, 2),
    gainDb: 0.9,
    rings: true,
    roomFrom: 2 * kTicksPerBeat,
    hardness: 0.6,
  ),
  KickFlavor(
    id: 'industrial_rust',
    label: 'Rust',
    help: 'The metal hit driven until it is dirty, then a low that wanders.',
    bpm: _bpm,
    fit: (f) => 0.51 + 0.2 * f.energy + (f.minor ? 0.04 : 0),
    strike: _of([_rust, _rustDeep], _lowest),
    lowest: _lowest,
    ownMetal: true,
    variations: 2,
    len: _len,
    mix: _mix,
    grooves: _rustGrooves,
    more: _gears('rust', 1, 0),
    gainDb: 2.2,
    rings: true,
    roomFrom: 2 * kTicksPerBeat,
    hardness: 0.85,
  ),
  _slamKick,
  _grindKick,
];

/// The hit that opens a break.
final KickFlavor industrialBreak = KickFlavor(
  id: 'industrial_break',
  label: 'Break hit',
  help: 'The deep hit that opens a break.',
  bpm: (0, 1000),
  fit: (_) => 0,
  strike: _of(const [_breakHit], _breakLowest),
  lowest: _breakLowest,
  ownMetal: true,
  gainDb: -5,
  grooves: const [],
  // (Gone after two beats: the rest of its break is the song's.)
  len: const KickLen(rest: 2, stopFade: 0.2, fade: 0.02),
);
