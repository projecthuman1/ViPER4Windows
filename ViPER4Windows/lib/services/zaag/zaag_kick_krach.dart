// The krach kicks: one deep note and a standing metal squeal, pushed into the
// same hard clip. They are struck rarely and held long, and the order of
// their sounds is a plan.
//
// Every tone is built the same way. A low sine and one wave of squeal per
// side go into the clip together. The squeal is made of whole multiples of
// the note, so it repeats with every wave of the low: the low chops it at its
// own rate, and that is its growl. At the hit the squeal is louder for a
// moment while the low comes in under it.
//
// Rules it keeps: the squeal never slides, it only gets quieter after the
// hit; only the low may fall, in its first 40 ms; a long kick is one wave
// that repeats, so nothing in it can pump; the low end is mono; nothing is
// read from a file, and the same strike gives the same samples.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_stretch.dart' show FastFft;

/// The lowest note of all of them, Hz.
const _lowest = 36.7;

/// A group of squeal tones that peak together: [at], where in the wave of the
/// low (0 to 1, the low starts upwards at 0). [hz] and [db]: where each of
/// them stands and its level before the clip (which is at 0 dB); they go on
/// the multiples of the note next to that. [right] and [atRight]: the levels
/// and the place on the other side, where that is another one.
class KrachTones {
  final double at;
  final double? atRight;
  final List<double> hz, db;
  final List<double>? right;
  const KrachTones(this.at, this.hz, this.db, {this.atRight, this.right});
}

/// One tone of a kick. Times are ms, the same at every tempo.
class KrachTone {
  /// How far the low is driven into the clip (1 just touches it).
  final double drive;

  /// The low at the hit (0 to 1), how long it stays there, how long it takes
  /// to come in, and how late in that time most of it comes.
  final double start, wait, rise, curve;

  /// How much more of it there is in the first moment: the thump of the 1.
  final double thump;

  /// How many semitones over its note the low starts, and how fast it falls;
  /// [fallHz]: the note its squeal was placed for.
  final double fall, fallMs, fallHz;

  /// How much louder the squeal is at the hit, dB, how long it stays so, and
  /// how fast it gets back.
  final double head, stays, fades;

  /// Every multiple from [gritHz] on, dB, and dB less per octave: the rough
  /// part, another one on each side.
  final double gritHz, grit, gritFall;
  final int seed;

  /// A knock at the very start: its level, where it settles, how long it is.
  final double knock, knockHz, knockMs;
  final List<KrachTones> squeal;

  /// How much harder all of its squeal goes into the clip than its tones say,
  /// dB: a song plays over it, and on a small speaker it is all there is of
  /// the kick. (The grit goes half as far.)
  final double push;

  /// How wide it is (1: as its two sides are), and its level, dB (0 or less),
  /// so that the tones of a flavor are equally loud.
  final double wide, levelDb;

  const KrachTone({
    required this.drive,
    required this.start,
    required this.wait,
    required this.rise,
    required this.curve,
    this.thump = 0,
    this.fall = 0,
    this.fallMs = 10,
    this.fallHz = 0,
    required this.head,
    required this.stays,
    required this.fades,
    required this.gritHz,
    required this.grit,
    required this.gritFall,
    required this.seed,
    this.knock = 0,
    this.knockHz = 500,
    this.knockMs = 15,
    required this.squeal,
    this.push = 0,
    this.wide = 1,
    this.levelDb = 0,
  });
}

double _lin(double db) => math.exp(db * 0.11512925464970229);

/// How many points a wave has.
const _size = 8192;

/// The highest multiple that goes into a wave, Hz.
const _topHz = 19000.0;

/// A sine, with one point more than it needs so that it can be read between
/// two of them.
final Float64List _sine = Float64List.fromList([
  for (var i = 0; i <= _size; i++) math.sin(2 * math.pi * i / _size),
]);

final _fft = FastFft(_size);

/// How often the clip runs per sample, and the filter back to one: a middle
/// part and [_half] on each side of it.
const _over = 4, _half = 40;

/// Where the filter turns, as a part of the high rate.
const _turn = 0.108;

final Float64List _fir = () {
  final h = Float64List(_half + 1);
  var sum = 0.0;
  for (var i = 0; i <= _half; i++) {
    final s = i == 0
        ? 2 * _turn
        : math.sin(2 * math.pi * _turn * i) / (math.pi * i);
    final x = math.pi * i / (_half + 1);
    h[i] = s * (0.42 + 0.5 * math.cos(x) + 0.08 * math.cos(2 * x));
    sum += i == 0 ? h[i] : 2 * h[i];
  }
  for (var i = 0; i <= _half; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// What the filter leaves of a tone of [hz] at the rate [sr].
double _passes(double hz, int sr) {
  final w = 2 * math.pi * hz / (sr * _over), c = 2 * math.cos(w);
  var a = 1.0, b = c / 2, sum = _fir[0];
  for (var i = 1; i <= _half; i++) {
    sum += 2 * _fir[i] * b;
    final next = c * b - a;
    a = b;
    b = next;
  }
  return sum;
}

/// Where a tone goes that would stand on the major third of the note, which
/// half of all songs do not have: next to it, on the ninth or the seventh.
int _aside(int multiple) => switch (multiple) {
  10 => 9,
  20 => 21,
  40 => 42,
  _ => multiple,
};

/// The squeal and the grit of a tone on one note, as waves of the note, one
/// per side, with their first point again at the end.
class _Wave {
  final Float64List left, right;
  _Wave(this.left, this.right);

  /// What comes out of the clip once everything stands still.
  Float64List? doneLeft, doneRight;
}

typedef _WaveKey = (KrachTone, double, double, int, int, int);

/// The last few waves: a drop strikes the same few notes again and again.
final _waves = <_WaveKey, _Wave>{};
const _keeps = 40;

/// The waves of [t] on [hz]. [by]: how much higher its squeal stands than
/// written; [take] and [up]: see [BeatStrike]; [sr]: what [_finishWave] makes
/// it for.
_Wave _waveOf(KrachTone t, double hz, double by, int take, int up, int sr) {
  final key = (t, hz, by, take, up, sr);
  final had = _waves.remove(key);
  if (had != null) return _waves[key] = had;
  final re = Float64List(_size), im = Float64List(_size);
  final top = (_topHz / hz).floor();

  /// Adds the multiple [n] to one side. (The left side is the real part of
  /// the whole, the right side the other.)
  void put(int n, double level, double turn, bool right) {
    if (n < 2 || n > top) return;
    final c = level / 2 * math.cos(2 * math.pi * turn);
    final s = level / 2 * math.sin(2 * math.pi * turn);
    if (right) {
      re[n] -= s;
      im[n] += c;
      re[_size - n] += s;
      im[_size - n] += c;
    } else {
      re[n] += c;
      im[n] += s;
      re[_size - n] += c;
      im[_size - n] -= s;
    }
  }

  final harder = _lin(t.push + 1.5 * up);
  for (final g in t.squeal) {
    for (final right in const [false, true]) {
      final db = right ? g.right ?? g.db : g.db;
      final at = right ? g.atRight ?? g.at : g.at;
      // A tone between two multiples is shared by them, so that its colour
      // stays where it is on every note. (Added up as power: two that meet on
      // one multiple are not one that is twice as high.)
      final power = <int, double>{};
      void add(int n, double p) {
        final m = _aside(n);
        power[m] = (power[m] ?? 0) + p;
      }

      for (var i = 0; i < g.hz.length; i++) {
        final x = g.hz[i] * by / hz, n = x.floor();
        final a = _lin(db[i]);
        add(n, a * a * (n + 1 - x));
        add(n + 1, a * a * (x - n));
      }
      for (final e in power.entries) {
        put(e.key, harder * math.sqrt(e.value), -e.key * at, right);
      }
    }
  }
  final noise = KickNoise(t.seed * 7 + take * 31);
  final gritBy = _lin(t.grit + 0.5 * t.push + 2.0 * up) * math.sqrt(hz / 41.2);
  for (var n = math.max(2, (t.gritHz / hz).round()); n <= top; n++) {
    final a =
        gritBy * _lin(-t.gritFall * math.log(n * hz / t.gritHz) / math.ln2);
    put(n, a, noise.next(), false);
    put(n, a, noise.next(), true);
  }
  // (The other way round: from the multiples to the wave.)
  _fft.run(im, re);
  Float64List closed(Float64List x) {
    final o = Float64List(_size + 1)..setAll(0, x);
    o[_size] = o[0];
    return o;
  }

  if (_waves.length >= _keeps) _waves.remove(_waves.keys.first);
  return _waves[key] = _Wave(closed(re), closed(im));
}

/// The clip.
const _clip = 0.985;

/// Makes the waves of [w] as they come out of the clip when the low has all
/// of its [drive], [ahead] of the squeal by a part of a wave. [wide]: see
/// [KrachTone].
void _finishWave(
  _Wave w,
  double drive,
  double ahead,
  double wide,
  double hz,
  int sr,
) {
  if (w.doneLeft != null) return;
  const n = _size, half = _size ~/ 2;
  final re = Float64List(n), im = Float64List(n);
  // What is over the range of the file must not come back from its top.
  final top = math.min(half - 1, (0.5 * sr / hz).floor());
  final passes = [for (var k = 0; k <= top; k++) _passes(k * hz, sr)];
  void filter() {
    _fft.run(re, im);
    for (var k = 0; k <= half; k++) {
      final g = k > top ? 0.0 : passes[k] / n;
      re[k] *= g;
      im[k] *= g;
      if (k > 0 && k < half) {
        re[n - k] *= g;
        im[n - k] *= g;
      }
    }
    _fft.run(im, re);
  }

  for (var i = 0; i < n; i++) {
    final low = drive * math.sin(2 * math.pi * (i / n + ahead));
    re[i] = (low + w.left[i]).clamp(-_clip, _clip);
    im[i] = (low + w.right[i]).clamp(-_clip, _clip);
  }
  filter();
  for (var i = 0; i < n; i++) {
    final m = (re[i] + im[i]) / 2, d = (re[i] - im[i]) / 2 * wide;
    re[i] = _held(m + d);
    im[i] = _held(m - d);
  }
  filter();
  // One point before and two after, for a smooth line through four.
  Float64List round(Float64List x) => Float64List(n + 3)
    ..setRange(1, n + 1, x)
    ..[0] = x[n - 1]
    ..[n + 1] = x[0]
    ..[n + 2] = x[1];
  w.doneLeft = round(re);
  w.doneRight = round(im);
}

/// How far ahead of an even wave the low of [t] gets in its fall, seconds of
/// its note.
double _fallAhead(KrachTone t) {
  if (t.fall <= 0) return 0;
  var sum = 0.0;
  for (var ms = 0.025; ms < 14 * t.fallMs; ms += 0.05) {
    sum += math.exp(math.ln2 * t.fall / 12 * math.exp(-ms / t.fallMs)) - 1;
  }
  return sum * 0.05 / 1000;
}

/// Levels change slowly: they are worked out once per this many steps of the
/// clip.
const _step = 16;

/// How long the thump of a hit is, ms.
const _thumpMs = 26.0;

/// Before a hit closer than this, ms, all of a kick is quicker.
const _whole = 320.0;

/// Strikes [t]. [follows]: how much of the way its squeal goes along when the
/// kick is on another note than the bass of the song.
Float32List strikeKrach(BeatStrike s, KrachTone t, {double follows = 1}) {
  s.check();
  final n = s.frames, sr = s.sr, rate = sr * _over;
  final home = foldHome(s.homeHz, lowest: _lowest);
  final hz = home * math.exp(s.interval * math.ln2 / 12);
  final by = math.exp(s.interval * follows * math.ln2 / 12);
  final room = s.cut.beats * s.beat * 1000;
  final q = s.held ? 1.0 : (room / _whole).clamp(0.2, 1.0);
  final wait = t.wait * q * q, rise = math.max(12.0, t.rise * q);
  final stays = t.stays * q, fades = t.fades * q;
  final drive = t.drive * (1 + 0.12 * s.stepUp);
  final bent = s.held && s.bend != KickBend.none;

  final ahead = _fallAhead(t);
  // How far the low is before the squeal once it has fallen: the same part of a
  // wave on every note, or each would have a colour of its own.
  final before = t.fallHz * ahead, turn = hz * ahead - before;

  // From here on it only repeats.
  final headEnds = t.head > 0 ? stays + 5.2 * fades : 0.0;
  final stands = [
    wait + rise,
    headEnds,
    if (t.thump > 0) 4 * _thumpMs,
    t.fall > 0 ? 10 * t.fallMs : 0.0,
    t.knock > 0 ? 2.2 * t.knockMs : 0.0,
  ].reduce(math.max);
  const joins = 96;
  final from = bent ? n : math.min(n, (stands * sr / 1000).ceil() + _half);
  final made = math.min(n, from + joins);

  final mid = Float64List(n), side = Float64List(n);
  final wave = _waveOf(t, hz, by, s.take, s.stepUp, sr);

  // ---- the hit, through the clip at the high rate
  final count = made * _over;
  final outL = Float64List(count + 2 * _half);
  final outR = Float64List(count + 2 * _half);
  var way = 0.0, extra = 0.0, knockAt = 0.0;
  final squealFrom = turn - turn.floorToDouble();
  final perStep = hz / rate;
  final endsAt = math.exp(-5.2);
  // Its levels at the start and the end of a step.
  double lowAt(double ms) {
    final u = ((ms - wait) / rise).clamp(0.0, 1.0);
    final up = 0.5 - 0.5 * math.cos(math.pi * u);
    final e = ms / _thumpMs;
    return drive *
        (t.start +
            (1 - t.start) * math.pow(up, t.curve) +
            (e < 4 ? t.thump * math.exp(-e * e) : 0));
  }

  double headAt(double ms) {
    if (t.head <= 0 || ms >= headEnds) return 1;
    final left = ms <= stays
        ? 1.0
        : (math.exp(-(ms - stays) / fades) - endsAt) / (1 - endsAt);
    return _lin(t.head * left);
  }

  double fallAt(double ms) => t.fall <= 0 || ms > 14 * t.fallMs
      ? 0
      : math.exp(math.ln2 * t.fall / 12 * math.exp(-ms / t.fallMs)) - 1;
  double bendAt(double ms) =>
      !bent ? 0 : math.exp(math.ln2 / 12 * s.bend.at(ms / 1000 / s.beat)) - 1;

  var l0 = lowAt(0), g0 = headAt(0), f0 = fallAt(0), b0 = bendAt(0);
  // While its note bends, the squeal stays where it is: it is read from the
  // waves of the two notes next to it.
  var a = wave, b = wave;
  for (var i = 0; i < count; i += _step) {
    final ms = (i + _step) * 1000 / rate;
    final l1 = lowAt(ms), g1 = headAt(ms), f1 = fallAt(ms), b1 = bendAt(ms);
    var part = 0.0;
    if (bent) {
      final semis = 12 * math.log(1 + b0) / math.ln2, k = semis.floor();
      _Wave at(int k) => k == 0
          ? wave
          : _waveOf(
              t,
              hz * math.exp(k * math.ln2 / 12),
              by,
              s.take,
              s.stepUp,
              sr,
            );
      part = semis - k;
      a = at(k);
      b = part < 1e-9 ? a : at(k + 1);
    }
    final end = math.min(_step, count - i);
    for (var j = 0; j < end; j++) {
      final u = j / _step;
      var x = way + squealFrom;
      x -= x.floorToDouble();
      var y = way + extra;
      y -= y.floorToDouble();
      way += perStep * (1 + b0 + (b1 - b0) * u);
      extra += perStep * (f0 + (f1 - f0) * u);
      if (way >= 1) way -= 1;
      var v = _read(_sine, y) * (l0 + (l1 - l0) * u);
      if (t.knock > 0) {
        final at = (i + j) * 1000 / rate;
        if (at < 2.2 * t.knockMs) {
          final e = at / t.knockMs;
          v -= t.knock * math.exp(-e * e * e) * math.cos(2 * math.pi * knockAt);
          knockAt += t.knockHz * (1 + 2 * math.exp(-at / 1.2)) / rate;
        }
      }
      final g = g0 + (g1 - g0) * u;
      var l = _read(a.left, x), r = _read(a.right, x);
      if (part > 0) {
        l += part * (_read(b.left, x) - l);
        r += part * (_read(b.right, x) - r);
      }
      l = v + g * l;
      r = v + g * r;
      outL[i + j + _half] = l > _clip ? _clip : (l < -_clip ? -_clip : l);
      outR[i + j + _half] = r > _clip ? _clip : (r < -_clip ? -_clip : r);
    }
    (l0, g0, f0, b0) = (l1, g1, f1, b1);
  }
  // (Past its end it goes on as it was, or the last samples would sink.)
  for (var i = count + _half; i < outL.length; i++) {
    outL[i] = outL[count + _half - 1];
    outR[i] = outR[count + _half - 1];
  }
  for (var i = 0; i < made; i++) {
    final c = i * _over + _half;
    var l = _fir[0] * outL[c], r = _fir[0] * outR[c];
    for (var k = 1; k <= _half; k++) {
      final h = _fir[k];
      l += h * (outL[c - k] + outL[c + k]);
      r += h * (outR[c - k] + outR[c + k]);
    }
    // What the filter let swing over the clip is held back: it would only
    // take level away from all the rest.
    final m = (l + r) / 2, d = (l - r) / 2 * t.wide;
    l = _held(m + d);
    r = _held(m - d);
    mid[i] = (l + r) / 2;
    side[i] = (l - r) / 2;
  }

  // ---- the rest: the same wave over and over
  if (from < n) {
    _finishWave(wave, drive, before, t.wide, hz, sr);
    final wl = wave.doneLeft!, wr = wave.doneRight!;
    final per = hz / sr;
    for (var i = from; i < n; i++) {
      var x = i * per + turn;
      x -= x.floorToDouble();
      final l = _smooth(wl, x), r = _smooth(wr, x);
      final m = (l + r) / 2, d = (l - r) / 2;
      if (i < made) {
        final w = (i - from + 1) / (joins + 1);
        mid[i] += w * (m - mid[i]);
        side[i] += w * (d - side[i]);
      } else {
        mid[i] = m;
        side[i] = d;
      }
    }
  }

  // A kick before a close one leaves a little air in front of it. (Closed
  // twice: the end of the strike takes the middle of its last wave out, which
  // must not be left in the air.)
  final air = !s.held && s.cut.beats < 1 ? _airOf(room) : 0.0;
  final shuts = air > 0 ? (room - air) * sr / 1000 : double.infinity;
  final fade = 0.006 * sr;
  double open(int i) => i >= shuts
      ? 0
      : 0.5 - 0.5 * math.cos(math.pi * math.min(1, (shuts - i) / fade));
  final closes = air > 0 ? math.max(0, (shuts - fade).ceil()) : n;
  for (var i = closes; i < n; i++) {
    mid[i] *= open(i);
    side[i] *= open(i);
  }
  final out = finishStrike(
    mid,
    side,
    sr,
    // The low is in the middle already; more would turn the squeal against it.
    monoBelow: _monoHz,
    // (A higher one is louder to the ear.)
    peak: 0.89 * _lin((t.levelDb - 0.1 * s.interval).clamp(-0.9, 0.0)),
  );
  for (var i = closes; i < n; i++) {
    out[2 * i] *= open(i);
    out[2 * i + 1] *= open(i);
  }
  return out;
}

const _monoHz = 120.0;

/// [x], and little of what is over the clip.
double _held(double x) {
  final a = x.abs();
  if (a <= _clip) return x;
  final y = _clip + 0.25 * (a - _clip);
  return x < 0 ? -y : y;
}

/// How much air there is before the next hit when that is [room] ms away, ms.
double _airOf(double room) => math.min(24, 0.16 * room);

/// The wave [w] at [x] (0 to 1) of it, on a straight line between two points.
@pragma('vm:prefer-inline')
double _read(Float64List w, double x) {
  final p = x * _size;
  final i = p.toInt();
  final a = w[i];
  return a + (w[i + 1] - a) * (p - i);
}

/// The same on a curve through four points ([w] starts one early).
@pragma('vm:prefer-inline')
double _smooth(Float64List w, double x) {
  final p = x * _size;
  final i = p.toInt(), f = p - i;
  final a = w[i], b = w[i + 1], c = w[i + 2], d = w[i + 3];
  final c1 = 0.5 * (c - a), c2 = a - 2.5 * b + 2 * c - 0.5 * d;
  final c3 = 0.5 * (d - a) + 1.5 * (b - c);
  return ((c3 * f + c2) * f + c1) * f + b;
}

// ---- the tones

const _wall = KrachTone(
  push: 3.5,
  drive: 2.35,
  start: 0.95,
  wait: 20,
  rise: 140,
  curve: 2,
  thump: 1.2,
  fall: 24,
  fallMs: 9,
  head: 12.5,
  stays: 55,
  fades: 45,
  gritHz: 1550,
  grit: -29,
  gritFall: 1,
  seed: 2,
  knock: 3.9,
  knockHz: 500,
  knockMs: 24,
  wide: 0.54,
  squeal: [
    KrachTones(0.5, [742], [-20], atRight: 0.25, right: [-14]),
    KrachTones(
      0.4375,
      [948, 989, 1030, 1071, 1112],
      [-45, -18, -12, -45, -45],
      atRight: 0.6875,
      right: [-11, -16, -5, -20, -9],
    ),
    KrachTones(0.75, [1236], [-14], atRight: 0.5625, right: [-21]),
    KrachTones(
      0.0,
      [1401, 1442, 1483, 1566, 1648],
      [-26, -22, -11, -45, -45],
      atRight: 0.8125,
      right: [-10, -21, -7, -7, -12],
    ),
    KrachTones(
      0.1875,
      [1731, 1854],
      [-13, -22],
      atRight: 0.75,
      right: [-26, -19],
    ),
  ],
);

const _wallPlain = KrachTone(
  push: 3,
  drive: 2,
  start: 0.65,
  wait: 7,
  rise: 55,
  curve: 1.4,
  fall: 24,
  fallMs: 10,
  fallHz: 46.25,
  head: 7,
  stays: 10,
  fades: 15,
  gritHz: 2400,
  grit: -24,
  gritFall: 5,
  seed: 16,
  levelDb: -0.9,
  squeal: [
    KrachTones(0.5, [231, 463, 509, 555], [-19, -18, -16, -22]),
    KrachTones(
      0.625,
      [971, 1018, 1295, 1388, 1434, 1480],
      [-19, -12, -22, -15, -15, -21],
    ),
    KrachTones(0.6875, [1619, 1665, 1758], [-17, -17, -17]),
  ],
);

const _wallOne = KrachTone(
  push: 3.5,
  drive: 2.35,
  start: 0.95,
  wait: 20,
  rise: 140,
  curve: 2,
  thump: 1.2,
  fall: 24,
  fallMs: 9,
  head: 12.5,
  stays: 55,
  fades: 45,
  gritHz: 1550,
  grit: -29,
  gritFall: 1,
  seed: 2,
  knock: 3.9,
  knockHz: 500,
  knockMs: 24,
  wide: 0.6,
  levelDb: -0.6,
  squeal: [
    KrachTones(0.5, [742], [-20], atRight: 0.25, right: [-12]),
    KrachTones(0.4375, [989], [-22], atRight: 0.6875, right: [-19]),
    KrachTones(0.75, [1236], [-16], atRight: 0.5625, right: [-24]),
    KrachTones(0.0, [1401, 1483], [-5, -20], atRight: 0.8125, right: [-4, -24]),
    KrachTones(
      0.1875,
      [1566, 1854],
      [-9, -12],
      atRight: 0.75,
      right: [-12, -14],
    ),
  ],
);

const _dark = KrachTone(
  push: 3.5,
  drive: 1.85,
  start: 0.45,
  wait: 26,
  rise: 48,
  curve: 3.2,
  thump: 0.3,
  fall: 24,
  fallMs: 10,
  head: 8,
  stays: 25,
  fades: 20,
  gritHz: 1250,
  grit: -27,
  gritFall: 4,
  seed: 2,
  knock: 0.9,
  knockHz: 410,
  knockMs: 11,
  squeal: [
    KrachTones(
      0.8125,
      [324, 370, 416, 463, 509, 555],
      [-17, -20, -20, -12, -18, -15],
    ),
    KrachTones(0.625, [833, 879, 971, 1064], [-18, -32, -21, -30]),
    KrachTones(0.125, [1249, 1341, 1388], [-18, -24, -23]),
  ],
);

const _darkMid = KrachTone(
  push: 3.5,
  drive: 2.45,
  start: 0.55,
  wait: 13,
  rise: 32,
  curve: 2.2,
  thump: 0.1,
  head: 7,
  stays: 22,
  fades: 8,
  gritHz: 1750,
  grit: -29.5,
  gritFall: 3.5,
  seed: 1,
  knock: 0.5,
  knockHz: 300,
  knockMs: 30,
  squeal: [
    KrachTones(0.1875, [262, 306], [-24, -15]),
    KrachTones(
      0.8125,
      [524, 567, 611, 655, 698, 742, 786, 829, 1266, 1659],
      [-18, -18, -10, -11, -9, -12, -15, -19, -33, -20],
    ),
  ],
);

const _darkDeep = KrachTone(
  push: 3.5,
  drive: 2.8,
  start: 0.1,
  wait: 19,
  rise: 15,
  curve: 4,
  thump: 0.45,
  head: 4.5,
  stays: 20,
  fades: 10,
  gritHz: 900,
  grit: -27,
  gritFall: 3.5,
  seed: 15,
  knock: 0.4,
  knockHz: 300,
  knockMs: 30,
  squeal: [
    KrachTones(0.75, [262, 306, 393], [-16, -9, -33]),
    KrachTones(
      0.0625,
      [437, 480, 567, 611, 655, 698, 786, 829, 960, 1135],
      [-17, -12, -31, -19, -26, -31, -17, -18, -22, -22],
    ),
  ],
);

const _tone = KrachTone(
  push: 3,
  drive: 2.35,
  start: 0.45,
  wait: 25,
  rise: 40,
  curve: 2,
  head: 0,
  stays: 40,
  fades: 30,
  gritHz: 2800,
  grit: -27,
  gritFall: 4.5,
  seed: 13,
  knock: 3.6,
  knockHz: 790,
  knockMs: 13,
  squeal: [
    KrachTones(0.8125, [262, 349, 567], [-19, -16, -19]),
    KrachTones(
      0.1875,
      [829, 873, 917, 960, 1048, 1091, 1135, 1179],
      [-14, -15, -17, -8, -5, -14, -10, -15],
    ),
    KrachTones(0.0, [1921], [-16]),
    KrachTones(0.4375, [2925], [-18]),
  ],
);

const _toneBright = KrachTone(
  push: 1,
  drive: 4,
  start: 0.7,
  wait: 42,
  rise: 45,
  curve: 2.2,
  thump: 0.3,
  fall: 24,
  fallMs: 10,
  head: 6,
  stays: 30,
  fades: 20,
  gritHz: 1100,
  grit: -18,
  gritFall: 3,
  seed: 13,
  knock: 1.6,
  knockHz: 580,
  knockMs: 9,
  levelDb: -0.9,
  squeal: [
    KrachTones(0.4375, [980, 1029, 2009, 2058, 2107], [-4, 0, -35, -18, -7]),
    KrachTones(0.5625, [3038, 3087, 3332, 3577], [-2, -10, -12, -23]),
    KrachTones(0.0, [4116, 4165], [-6, -28]),
  ],
);

const _twin = KrachTone(
  drive: 1.6,
  start: 0.65,
  wait: 26,
  rise: 45,
  curve: 3.2,
  thump: 1,
  fall: 24,
  fallMs: 10,
  fallHz: 47.61,
  head: 5.5,
  stays: 15,
  fades: 8,
  gritHz: 3150,
  grit: -31,
  gritFall: 2.5,
  seed: 14,
  levelDb: -0.3,
  squeal: [
    KrachTones(0.3125, [1238, 1285, 1333, 1381, 1428], [-8, -18, -14, -12, -9]),
    KrachTones(
      0.8125,
      [1524, 1571, 1619, 1666, 1714, 1762, 1809, 1904],
      [-9, -12, -8, -9, -8, -14, -8, -19],
    ),
  ],
);

const _twinLow = KrachTone(
  drive: 1.6,
  start: 0.65,
  wait: 26,
  rise: 45,
  curve: 3.2,
  thump: 1,
  fall: 24,
  fallMs: 10,
  fallHz: 47.61,
  head: 5.5,
  stays: 15,
  fades: 8,
  gritHz: 3150,
  grit: -31,
  gritFall: 2.5,
  seed: 14,
  squeal: [
    KrachTones(0.3125, [1061, 1101, 1143, 1184, 1224], [-8, -18, -14, -12, -9]),
    KrachTones(
      0.8125,
      [1306, 1347, 1388, 1428, 1469, 1510, 1551, 1632],
      [-9, -12, -8, -9, -8, -14, -8, -19],
    ),
  ],
);

const _bark = KrachTone(
  drive: 2.1,
  start: 0.4,
  wait: 38,
  rise: 95,
  curve: 3,
  thump: 0.35,
  head: 6,
  stays: 70,
  fades: 60,
  gritHz: 2400,
  grit: -27.5,
  gritFall: 3,
  seed: 3,
  knock: 4,
  knockHz: 810,
  knockMs: 8,
  levelDb: -0.9,
  squeal: [
    KrachTones(
      0.375,
      [648, 694, 740, 786, 833, 879, 925],
      [-20, -13, -25, -10, -10, -11, -9],
    ),
    KrachTones(
      0.875,
      [1203, 1295, 1341, 1388, 1434, 1480, 1526],
      [-34, -11, -9, -5, -9, -24, -20],
    ),
  ],
);

const _barkOne = KrachTone(
  push: 1.5,
  drive: 3.2,
  start: 0.2,
  wait: 40,
  rise: 90,
  curve: 3.1,
  thump: 0.3,
  fall: 24,
  fallMs: 10,
  head: 0,
  stays: 0,
  fades: 0,
  gritHz: 550,
  grit: -15,
  gritFall: 5,
  seed: 10,
  knock: 0.5,
  knockHz: 380,
  knockMs: 10,
  squeal: [
    KrachTones(0.5, [232, 464, 510, 557], [-23, -33, -15, -17]),
    KrachTones(0.375, [742], [-11]),
    KrachTones(0.5625, [928], [-4]),
    KrachTones(0.625, [1021, 1114, 1206, 1485], [-4, -14, -8, -23]),
  ],
);

const _triplet = KrachTone(
  drive: 2.8,
  start: 0.4,
  wait: 60,
  rise: 60,
  curve: 1.2,
  thump: 1.35,
  fall: 24,
  fallMs: 10.5,
  fallHz: 46.25,
  head: 8,
  stays: 70,
  fades: 28,
  gritHz: 1250,
  grit: -21,
  gritFall: 5.5,
  seed: 7,
  knock: 1,
  knockHz: 300,
  knockMs: 15,
  levelDb: -0.2,
  squeal: [
    KrachTones(0.0, [463, 509, 555, 648, 694], [-11, -6, -7, -17, -7]),
    KrachTones(
      0.625,
      [786, 833, 879, 925, 971, 1018, 1064],
      [-3, -10, -9, -6, -7, -4, -13],
    ),
  ],
);

const _tripletLow = KrachTone(
  drive: 2.8,
  start: 0.4,
  wait: 60,
  rise: 60,
  curve: 1.2,
  thump: 1.35,
  fall: 24,
  fallMs: 10.5,
  fallHz: 46.25,
  head: 8,
  stays: 70,
  fades: 28,
  gritHz: 1250,
  grit: -21,
  gritFall: 5.5,
  seed: 7,
  knock: 1,
  knockHz: 300,
  knockMs: 15,
  squeal: [
    KrachTones(0.0, [417, 458, 500, 583, 625], [-11, -6, -7, -17, -7]),
    KrachTones(
      0.625,
      [707, 750, 791, 833, 874, 916, 958],
      [-3, -10, -9, -6, -7, -4, -13],
    ),
  ],
);

const _high = KrachTone(
  push: 2.5,
  drive: 2.4,
  start: 0.5,
  wait: 0,
  rise: 60,
  curve: 2.6,
  fall: 24,
  fallMs: 11,
  fallHz: 43.65,
  head: 0.5,
  stays: 20,
  fades: 10,
  gritHz: 750,
  grit: -23,
  gritFall: 3,
  seed: 12,
  squeal: [
    KrachTones(0.0, [262, 349, 393], [-29, -17, -19]),
    KrachTones(0.75, [1353], [-15]),
    KrachTones(0.3125, [1528, 1571, 1615, 1659, 1746], [-12, -5, -8, -5, -26]),
    KrachTones(0.6875, [3099, 4932], [-15, -15]),
  ],
);

const _highTop = KrachTone(
  push: -1.5,
  drive: 2.4,
  start: 0.8,
  wait: 11,
  rise: 33,
  curve: 1.6,
  thump: 0.8,
  head: 4,
  stays: 10,
  fades: 70,
  gritHz: 800,
  grit: -22,
  gritFall: 2.5,
  seed: 6,
  knock: 0.7,
  knockHz: 740,
  knockMs: 30,
  levelDb: -0.9,
  squeal: [
    KrachTones(
      0.0,
      [
        300,
        1929,
        2014,
        2057,
        2100,
        2186,
        2272,
        2357,
        3986,
        4072,
        4157,
        4243,
        4329,
        4500,
      ],
      [-21, -6, -3, -4, -3, -3, -8, -6, -13, -12, -12, -15, -7, -7],
    ),
  ],
);

// ---- how each kick is struck

StrikeFn _of(List<KrachTone> tones, {double follows = 1}) =>
    (s) => strikeKrach(s, tones[s.variation % tones.length], follows: follows);

/// The way of the break's low note: ms, and its pitch over the note.
const _subAt = <double>[0, 230, 560, 860, 1150];
const _subBy = <double>[2.12, 1.73, 1.3, 1.08, 1];
const _subLevelAt = <double>[0, 900, 1500, 2200, 2700, 3000];
const _subLevel = <double>[1, 1, 0.72, 0.36, 0.12, 0];

double _along(List<double> at, List<double> v, double t) {
  for (var i = 1; i < at.length; i++) {
    if (t < at[i]) {
      final u = (t - at[i - 1]) / (at[i] - at[i - 1]);
      return v[i - 1] + (v[i] - v[i - 1]) * u;
    }
  }
  return v.last;
}

/// The low alone, without its squeal: it sinks onto its note and dies away.
Float32List _strikeSub(BeatStrike s) {
  s.check();
  final n = s.frames, sr = s.sr;
  final hz =
      foldHome(s.homeHz, lowest: _lowest) *
      math.exp(s.interval * math.ln2 / 12);
  final mid = Float64List(n), side = Float64List(n);
  // (It starts at the top of a wave: the push of the hit.)
  var turn = 0.25;
  for (var i = 0; i < n; i++) {
    final ms = i * 1000 / sr;
    final x = 1.5 * math.sin(2 * math.pi * turn);
    // A little rounder than a sine, so that small speakers have some of it.
    final wave = 1.2 * x / math.sqrt(1 + x * x);
    mid[i] = wave * _along(_subLevelAt, _subLevel, ms) * math.min(1, ms / 1.5);
    turn += hz * _along(_subAt, _subBy, ms) / sr;
    turn -= turn.floorToDouble();
  }
  return finishStrike(mid, side, sr, close: math.min(0.03, s.sec / 4));
}

// ---- the rhythms

/// How much of the way to the next kick a short one leaves free: without a
/// little air in between, a row of them is one long noise.
const _air = 0.14;

/// Struck on [at], sixteenths of a bar; each rings up to a little before the
/// next one, the last one to the end of the bar or [to].
List<KickStep> _on(
  List<num> at, {
  num to = 16,
  int rise = 0,
  double gain = 1,
}) => [
  for (final (i, s) in at.indexed)
    KickStep(
      (s * 6).round(),
      beats: ((i + 1 < at.length ? at[i + 1] : to) - s) / 4 * (1 - _air),
      rise: rise,
      gain: gain,
    ),
];

/// The same, each cut after [length] sixteenths.
List<KickStep> _cut(List<num> at, num length, {int rise = 0}) => [
  for (final s in at)
    KickStep((s * 6).round(), beats: length / 4 * (1 - _air), rise: rise),
];

/// Struck once and held for [beats] kick beats, over the end of its bar where
/// that is longer. (Two ticks of them are the air before the next hit.)
KickStep _long(num at, double beats, {int rise = 0}) => KickStep(
  (at * 6).round(),
  beats: beats - 2 / kTicksPerBeat,
  held: true,
  rise: rise,
);

final _floor = _on([0, 4, 8, 12]);

/// Three short ones into the next sound, straight and in triplets.
final _call = _cut([12, 14, 15], 1);
final _callTriplet = _cut([12, 13.33, 14.67], 1);

// The last bar of a block that calls the next one: room for the song first.
final _calls = [
  _call,
  _callTriplet,
  [_long(0, 1.5), ..._call],
  [_long(0, 2), ..._call],
];

// ---- fills, one bar each

final _longCall = [_long(0, 2), ..._call];
final _longTriplets = [_long(0, 2), ..._callTriplet];
final _longRoll = [
  _long(0, 2.5),
  ..._on([12, 13, 14, 15], gain: 0.85),
];
final _shortLong = [
  ..._on([0], to: 4),
  ..._cut([4], 2),
  _long(8, 1),
];
final _pairsRoll = [
  ..._on([0, 4], to: 8),
  ..._cut([8, 10], 1.5),
  ..._on([12, 13, 14, 15], gain: 0.85),
];
final _roll = [
  ..._on([0, 4], to: 8),
  ..._on([8, 9, 10, 11], to: 12, gain: 0.85),
  ..._on([12, 13, 14, 15], gain: 0.9),
];
final _tripletRoll = [
  ..._on([0, 1.33, 2.67, 4, 5.33, 6.67], to: 8, gain: 0.9),
  ..._on([for (var i = 0; i < 12; i++) 8 + i * 2 / 3], gain: 0.8),
];

/// Down the chord onto the note, which stays.
final _runDown = [
  ..._cut([0], 2, rise: 12),
  ..._cut([2], 2, rise: 7),
  ..._cut([4], 2, rise: 3),
  ..._cut([6], 2),
  _long(8, 2),
];

/// Up the chord in steps, one whole kick each.
final _runUp = [
  _long(0, 2),
  ..._cut([8], 2),
  ..._cut([10], 2, rise: 3),
  ..._cut([12], 2, rise: 7),
  ..._cut([14], 2, rise: 12),
];

final _wallGrooves = [
  KickGroove(
    'wall_long',
    [
      [
        ..._cut([0], 2),
        _long(4, 6),
      ],
      _call,
      [_long(0, 7)],
      _on([12]),
    ],
    smallFills: [_longCall, _longRoll, _shortLong],
    bigFills: [_longCall, _runDown, _longRoll],
  ),
  KickGroove(
    'wall_answer',
    [
      [_long(0, 6)],
      _cut([8, 12], 2.67),
      [_long(0, 4)],
      [
        ..._on([0], to: 4),
        ..._cut([4], 2),
        _long(8, 2),
      ],
    ],
    smallFills: [_shortLong, _longCall, _longRoll],
    bigFills: [_longRoll, _longCall, _runDown],
  ),
  KickGroove(
    'wall_bars',
    [
      [_long(0, 4)],
      [
        _long(0, 2),
        ..._on([8], to: 12),
        ..._cut([12], 2),
        ..._on([14, 15]),
      ],
      [_long(0, 4)],
      [
        _long(0, 2),
        ..._on([8, 11, 14]),
      ],
    ],
    smallFills: [_longCall, _pairsRoll, _shortLong],
    bigFills: [_longCall, _longRoll, _runUp],
  ),
];

final _darkGrooves = [
  KickGroove(
    'dark_pairs',
    [
      [_long(0, 7)],
      _on([12]),
      [_long(0, 7)],
      _call,
      [_long(0, 7)],
      _on([12]),
      [
        ..._cut([0], 2),
        _long(4, 6),
      ],
      _cut([12], 2),
    ],
    smallFills: [_longCall, _shortLong, _runDown],
    bigFills: [_longCall, _longRoll, _runDown],
  ),
  KickGroove(
    'dark_run',
    [
      [
        ..._on([0], to: 4),
        ..._cut([4], 2),
        _long(8, 4),
      ],
      [
        ..._cut([8], 4, rise: 7),
        ..._cut([12], 2),
      ],
      _runDown,
      [
        _long(0, 2),
        ..._on([8, 12]),
      ],
    ],
    smallFills: [_longRoll, _shortLong, _longCall],
    bigFills: [_runUp, _longCall, _longRoll],
  ),
  KickGroove(
    'dark_step',
    [
      _floor,
      [
        ..._on([0, 4], to: 8),
        _long(8, 2),
      ],
      [
        ..._on([0, 4], to: 8),
        ..._cut([8, 10], 1.67),
        ..._on([12]),
      ],
      [_long(0, 4)],
    ],
    smallFills: [_shortLong, _longCall, _runDown],
    bigFills: [_longCall, _pairsRoll, _runDown],
  ),
];

final _toneGrooves = [
  KickGroove(
    'tone_two',
    [
      [
        ..._cut([0, 4], 2),
        _long(8, 5),
      ],
      [_long(12, 1, rise: 7)],
      [_long(0, 6)],
      _cut([8, 12], 2.67),
    ],
    smallFills: [_longCall, _shortLong, _runDown],
    bigFills: [_longCall, _longRoll, _runUp],
  ),
  KickGroove(
    'tone_roll',
    [
      [_long(0, 7)],
      _on([12, 14]),
      [
        _long(0, 3),
        ..._on([12]),
      ],
      [
        ..._on([0, 4], to: 8),
        _long(8, 2),
      ],
    ],
    smallFills: [_longRoll, _longCall, _runDown],
    bigFills: [_longCall, _pairsRoll, _runUp],
  ),
  KickGroove(
    'tone_beat',
    [
      _floor,
      [
        ..._on([0, 4, 8], to: 12),
        ..._on([12, 13, 14, 15], gain: 0.85),
      ],
      [_long(0, 4)],
      [
        ..._cut([0, 2], 2),
        ..._on([4], to: 8),
        _long(8, 2),
      ],
    ],
    smallFills: [_shortLong, _longRoll, _runDown],
    bigFills: [_roll, _longCall, _runUp],
  ),
];

final _twinGrooves = [
  KickGroove(
    'twin_rolls',
    [
      _floor,
      [
        ..._on([0, 4, 8], to: 12),
        ..._on([12, 13, 14, 15], gain: 0.85),
      ],
      [
        _long(0, 3),
        ..._on([12]),
      ],
      [
        ..._on([0, 2, 4, 8], to: 12),
        ..._on([12, 13, 15], gain: 0.9),
      ],
    ],
    smallFills: [_pairsRoll, _longCall, _runDown],
    bigFills: [_roll, _longCall, _runUp],
  ),
  KickGroove(
    'twin_hold',
    [
      _floor,
      [
        ..._on([0, 4], to: 8),
        _long(8, 2),
      ],
      _floor,
      [
        _long(0, 3),
        ..._on([12, 14]),
      ],
    ],
    smallFills: [_longCall, _shortLong, _pairsRoll],
    bigFills: [_roll, _longRoll, _runDown],
  ),
  KickGroove(
    'twin_air',
    [
      [
        ..._cut([0, 4], 2.33),
        ..._on([8, 12]),
      ],
      [
        ..._on([0, 4, 8], to: 12),
        ..._cut([12, 14], 1.33),
      ],
      [_long(0, 4)],
      [
        ..._on([0], to: 4),
        ..._cut([4], 2.33),
        _long(8, 2),
      ],
    ],
    smallFills: [_pairsRoll, _shortLong, _longCall],
    bigFills: [_longCall, _roll, _runDown],
  ),
];

final _barkGrooves = [
  KickGroove(
    'bark_call',
    [
      [_long(0, 6)],
      _on([8, 9.33, 10.67, 12, 14.67]),
      [_long(0, 4)],
      [
        ..._on([0, 1.33, 2.67, 4, 6.67], to: 8),
        ..._on([8], to: 12, rise: 12),
        ..._on([12], to: 14.67, rise: 7),
        ..._on([14.67]),
      ],
    ],
    smallFills: [_longCall, _longTriplets, _shortLong],
    bigFills: [_tripletRoll, _longTriplets, _runDown],
  ),
  KickGroove(
    'bark_swing',
    [
      _floor,
      _on([0, 4, 8, 10.67, 12, 14.67]),
      [_long(0, 4)],
      [
        ..._on([0, 2.67, 4, 6.67], to: 8),
        _long(8, 2),
      ],
    ],
    smallFills: [_shortLong, _longTriplets, _runDown],
    bigFills: [_tripletRoll, _longCall, _runDown],
  ),
  KickGroove(
    'bark_long',
    [
      [_long(0, 7)],
      _callTriplet,
      [_long(0, 7)],
      _on([12]),
    ],
    smallFills: [_longTriplets, _shortLong, _longCall],
    bigFills: [_longCall, _tripletRoll, _runDown],
  ),
];

final _tripletGrooves = [
  KickGroove(
    'triplet_answer',
    [
      [
        _long(0, 3),
        ..._on([12, 14.67]),
      ],
      [
        _long(0, 2),
        ..._on([8, 9.33], to: 10.67),
        ..._on([10.67], to: 12, rise: 7),
        ..._on([12], to: 14.67),
        ..._on([14.67], rise: 7),
      ],
      [
        ..._on([0, 2.67, 4], to: 6.67),
        ..._on([6.67], to: 8, rise: 7),
        ..._on([8, 10.67, 12], to: 14.67),
        ..._on([14.67], rise: 7),
      ],
      [
        ..._on([0, 1.33], to: 2.67),
        ..._on([2.67], to: 4, rise: 7),
        ..._on([4, 5.33], to: 6.67),
        ..._on([6.67], to: 8, rise: 7),
        _long(8, 2),
      ],
    ],
    smallFills: [_longTriplets, _tripletRoll, _shortLong],
    bigFills: [_tripletRoll, _longTriplets, _runDown],
  ),
  KickGroove(
    'triplet_walk',
    [
      _on([0, 4, 6.67, 8, 12, 14.67]),
      [
        ..._on([0, 2.67, 4, 6.67], to: 8),
        _long(8, 2),
      ],
      [_long(0, 4)],
      [
        ..._on([0, 2.67, 4, 6.67, 8, 10.67], to: 12),
        ..._on([12, 13.33, 14.67], gain: 0.9),
      ],
    ],
    smallFills: [_longTriplets, _tripletRoll, _longCall],
    bigFills: [_tripletRoll, _longTriplets, _runDown],
  ),
  KickGroove(
    'triplet_hold',
    [
      [_long(0, 6)],
      _on([8, 10.67, 12, 14.67]),
      [_long(0, 4)],
      [
        ..._on([0, 1.33, 2.67, 4, 6.67], to: 8),
        _long(8, 2, rise: 3),
      ],
    ],
    smallFills: [_longTriplets, _shortLong, _longCall],
    bigFills: [_tripletRoll, _longTriplets, _longCall],
  ),
];

final _highGrooves = [
  KickGroove(
    'high_bars',
    [
      [_long(0, 4)],
      [
        _long(0, 2),
        ..._cut([8], 4),
        ..._on([15]),
      ],
      [_long(0, 4)],
      [
        _long(0, 2),
        ..._on([8, 11, 14]),
      ],
    ],
    smallFills: [_longCall, _longRoll, _shortLong],
    bigFills: [_longCall, _roll, _runDown],
  ),
  KickGroove(
    'high_two',
    [
      [
        ..._cut([0, 4], 2),
        _long(8, 5),
      ],
      _on([12]),
      [_long(0, 6)],
      _cut([8, 12], 2.67),
    ],
    smallFills: [_longCall, _shortLong, _runDown],
    bigFills: [_longCall, _longRoll, _runDown],
  ),
  KickGroove(
    'high_wall',
    [
      [_long(0, 7)],
      _call,
      [_long(0, 7)],
      _on([12, 13, 14, 15], gain: 0.85),
    ],
    smallFills: [_longCall, _shortLong, _longRoll],
    bigFills: [_longCall, _roll, _longRoll],
  ),
];

// ---- which song it suits

const _bpm = (145.0, 190.0);

/// 1 at the tempos the style plays, less far away from them.
double _tempo(SongFacts f) {
  final off = f.kickBpm < 150
      ? 150 - f.kickBpm
      : f.kickBpm > 185
      ? f.kickBpm - 185
      : 0.0;
  return (1 - off / 45).clamp(0.0, 1.0);
}

double _fit(SongFacts f, double v) => (v * _tempo(f)).clamp(0.0, 1.0);

const _len = KickLen(most: 2, rest: 1, tap: 1, fill: 0.7, longHolds: true);

/// They stand far over the song while they ring, and [stay] is how much of
/// that the song leaves them up to the next one.
KickMixRule _mix(double stay) => KickMixRule(
  leadDb: 11,
  midDb: 17,
  corrMaxDb: 12,
  duckStay: stay,
  masterDb: 0.5,
  roomDb: 2.5,
  overDb: 1,
  offDuck: 0.6,
  gapUnder: 4, // dB: the song keeps playing in a stop
  // The squeal stands where the singing is.
  sungDb: 3,
);

/// The krach kicks, the most typical first.
final List<KickFlavor> krachFlavors = [
  KickFlavor(
    id: 'krach_wall',
    label: 'Wall',
    help: 'A roar first, then a deep note with a metal squeal that stays on.',
    bpm: _bpm,
    // The sound of the style.
    fit: (f) => _fit(f, 0.64 + 0.2 * f.energy + (f.minor ? 0.05 : 0)),
    strike: _of(const [_wall, _wallPlain, _wallOne]),
    lowest: _lowest,
    variations: 3,
    len: _len,
    mix: _mix(0.7),
    grooves: _wallGrooves,
    hardness: 0.8,
  ),
  KickFlavor(
    id: 'krach_dark',
    label: 'Dark wall',
    help: 'The same deep note with a low growl on it and little on top.',
    bpm: _bpm,
    // It leaves the most room for a voice, and for a bright song.
    fit: (f) => _fit(f, 0.52 + 0.32 * f.vocals + 0.1 * f.brightness),
    strike: _of(const [_dark, _darkMid, _darkDeep]),
    lowest: _lowest,
    variations: 3,
    len: _len,
    mix: _mix(0.7),
    grooves: _darkGrooves,
    hardness: 0.5,
  ),
  KickFlavor(
    id: 'krach_tone',
    label: 'One tone',
    help: 'One clear metal tone that stands over the deep note.',
    bpm: _bpm,
    // A clear tone over a clear bass line.
    fit: (f) =>
        _fit(f, 0.52 + 0.28 * f.bassClarity + 0.08 * (1 - f.brightness)),
    strike: _of(const [_tone, _toneBright]),
    lowest: _lowest,
    variations: 2,
    len: _len,
    mix: _mix(0.7),
    grooves: _toneGrooves,
    gainDb: -1,
    hardness: 0.65,
  ),
  KickFlavor(
    id: 'krach_twin',
    label: 'Two tones',
    help: 'Two metal tones that take turns, on every beat and in fast rolls.',
    bpm: _bpm,
    fit: (f) => _fit(f, 0.55 + 0.3 * f.energy + 0.05 * f.brightness),
    strike: _of(const [_twin, _twinLow]),
    lowest: _lowest,
    variations: 2,
    len: _len,
    mix: _mix(0.8),
    grooves: _twinGrooves,
    gainDb: -1.4,
    hardness: 0.75,
  ),
  KickFlavor(
    id: 'krach_bark',
    label: 'Bark',
    help: 'A hoarse, loud head that barks before the low is there.',
    bpm: _bpm,
    // It is where a voice would be.
    fit: (f) => _fit(f, 0.52 + 0.28 * (1 - f.vocals) + (f.minor ? 0.05 : 0)),
    strike: _of(const [_bark, _barkOne]),
    lowest: _lowest,
    variations: 2,
    len: _len,
    mix: _mix(0.8),
    grooves: _barkGrooves,
    gainDb: -0.9,
    hardness: 0.85,
  ),
  KickFlavor(
    id: 'krach_triplet',
    label: 'Triplets',
    help: 'A broad growl that swings, three kicks where others have two.',
    bpm: _bpm,
    // Best where no bass line of the song argues with its swing.
    fit: (f) => _fit(f, 0.58 + 0.2 * (1 - f.bassClarity) + 0.12 * f.energy),
    strike: _of(const [_triplet, _tripletLow]),
    lowest: _lowest,
    variations: 2,
    len: _len,
    mix: _mix(0.8),
    grooves: _tripletGrooves,
    gainDb: -1.2,
    hardness: 0.9,
  ),
  KickFlavor(
    id: 'krach_high',
    label: 'High metal',
    help: 'The deep note with bright, hard metal high over it.',
    bpm: _bpm,
    // Over the singing and not in it; a dark song has room for it.
    fit: (f) => _fit(f, 0.52 + 0.24 * (1 - f.brightness) + 0.1 * f.vocals),
    // (An octave up it would only be sharp.)
    strike: _of(const [_high, _highTop], follows: 0.5),
    lowest: _lowest,
    variations: 2,
    len: _len,
    mix: _mix(0.75),
    grooves: _highGrooves,
    gainDb: -1.1,
    hardness: 1,
  ),
];

/// The long low note that opens a break.
final KickFlavor krachSub = KickFlavor(
  id: 'krach_sub',
  label: 'Long sub',
  help: 'The long low note that opens a break.',
  bpm: (0, 1000),
  fit: (_) => 0,
  strike: _strikeSub,
  lowest: _lowest,
  grooves: const [],
  len: const KickLen(most: 16, rest: 16, stopFade: 0.05, fade: 0.02),
);

// ---- the order of the sounds

const _w = 'krach_wall', _d = 'krach_dark', _o = 'krach_tone';
const _t = 'krach_twin', _b = 'krach_bark', _s = 'krach_triplet';
const _h = 'krach_high';

/// 8 bars on [flavor], and 8 that end with a call into the next sound.
KickBlock _block(String flavor) => KickBlock(flavor, end: BlockEnd.none);
KickBlock _calling(String flavor) => KickBlock(flavor, end: BlockEnd.stabs);

KickPlan _plan(
  String id,
  String label,
  String help,
  List<List<KickBlock>> drops,
) => KickPlan(id, label, help, drops, stabs: _calls);

/// Never the same sound twice in a row, not where a drop goes round again
/// either.
final List<KickPlan> krachPlans = [
  _plan(
    'krach_wall_first',
    'Wall first',
    'Opens with the long kick, then brighter ones.',
    [
      [_block(_w), _calling(_o)],
      [_block(_w), _calling(_t), _block(_h)],
      [_block(_d), _calling(_w), _block(_h)],
    ],
  ),
  _plan(
    'krach_dark_up',
    'Dark to bright',
    'Starts dark and gets brighter with every sound.',
    [
      [_block(_d), _calling(_w)],
      [_block(_d), _calling(_o), _block(_h)],
      [_block(_w), _calling(_t), _block(_h)],
    ],
  ),
  _plan(
    'krach_rolling',
    'Rolling',
    'Kicks on every beat with rolls, and long ones between them.',
    [
      [_block(_t), _calling(_w)],
      [_block(_o), _calling(_s)],
      [_block(_t), _calling(_w), _block(_b)],
    ],
  ),
  _plan(
    'krach_shuffle',
    'Into triplets',
    'Straight at first, then the kicks swing in triplets.',
    [
      [_block(_w), _calling(_b)],
      [_block(_t), _calling(_b), _block(_s)],
      [_block(_w), _calling(_s), _block(_h)],
    ],
  ),
  _plan('krach_long', 'Mostly long ones', 'Long kicks most of the time.', [
    [_block(_o), _calling(_w)],
    [_block(_d), _calling(_h)],
    [_block(_w), _calling(_o), _block(_h)],
  ]),
  _plan(
    'krach_all',
    'All of them',
    'All seven sounds are in it. A short song only gets to the first ones.',
    [
      [_block(_b), _calling(_w), _block(_t)],
      [_block(_d), _calling(_o), _block(_s), _calling(_h)],
      [_block(_w), _calling(_h)],
    ],
  ),
];
