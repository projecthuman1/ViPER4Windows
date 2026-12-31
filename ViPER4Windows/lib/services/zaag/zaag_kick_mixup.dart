// The mix up kicks: eight sounds that are made to follow each other, one per
// 8 bars. What makes the style is that the sound changes and the grid does
// not: a rough low that swells out of air, two sweeps that fall onto the
// note, three hard squares with their grit in different places, and two short
// ones for the bar where the sound changes.
//
// All of them are built the same way. A low wave ([MixUpTone.drive] times a
// sine) and a noise in bands go into ONE hard clip together. Where the wave
// lies against the clip the noise is swallowed, so it is only heard while the
// wave crosses from one side to the other: the low note chops its own grit.
// Noise that has to run through goes in behind that clip.
//
// Rules it keeps: only the low tone falls, everything else stands at fixed
// places; the low end is mono; nothing is read from a file, and the same
// strike gives the same samples.
//
// The levels were found by a search against levels per band and moment, not
// set one by one: what each list does is written at [MixUpTone].

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_kick_snarl.dart';

/// Where the bands of the noise stand, Hz, and how narrow they are. They
/// never move, whatever the note does.
const mixUpBands = <double>[
  150, 290, 420, 620, 850, 1250, 2000, 3200, 5200, 8500, 13000, //
];
const _bandQ = 1.7;

/// Nothing at all.
const _off = -90.0;

/// The kick beat all times in the tones are written for, ms.
const _modelBeat = 375.0;

/// One tone. Times are ms after the hit at a beat of 375 ms: the first
/// [warpMs] of them always take as long as written, the later ones stretch
/// with the beat, so that what comes on the half beat stays on it.
class MixUpTone {
  final double warpMs;

  /// The low tone: how many Hz it is over the note.
  final List<double> fallAt, fall;

  /// Where its wave starts, turns, and how long its first half wave takes,
  /// ms (0: as long as the note says). A long first half wave is the push of
  /// the squares.
  final double turn, firstMs;

  /// A quick half wave the other way before all of that, ms (0: none): the
  /// knock a square opens with. Without it a hit after a silence starts with
  /// next to no low end for its first 25 ms.
  final double pushMs;

  /// How far it is driven into the clip (1 just touches it), and how far the
  /// whole wave leans to one side.
  final List<double> driveAt, drive, lean;

  /// Where the clip starts to bend, 0 to 1: 1 is a wall.
  final double knee;

  /// How loud all of it comes out of the clip, before the second one.
  final double under;

  /// The noise into the clip: levels per band of [mixUpBands] and moment, dB.
  final List<double> gritAt;
  final List<List<double>> grit;

  /// The noise behind the clip, and what is left of both while a long kick
  /// is held: one level per band.
  final List<double> airAt;
  final List<List<double>> air;
  final List<double> gritHold, airHold;

  /// How far a long kick is driven while it is held, and the level of its
  /// growl then, dB (null: as at the end of its first beat).
  final double? driveHold, growlHold;

  /// A growl that repeats with every wave of the note, so that it is a tone
  /// and not a hiss: (Hz, width in octaves, dB) of its formants, which stay
  /// where they are, and its level into the clip, dB.
  final List<(double, double, double)> formants;
  final List<double> growlAt, growl;

  /// The crack at every crossing of the wave: where it rings, how narrow it
  /// is and how loud.
  final double crackHz, crackQ;
  final List<double> crackAt, crack;

  /// Above this nothing comes through, Hz (0: everything does).
  final double topHz;

  /// How wide the noise is: 1 is two separate sides.
  final double wide;

  /// The note its levels were found on, Hz.
  final double atHz;

  const MixUpTone({
    this.warpMs = 110,
    this.fallAt = const [0],
    this.fall = const [0],
    this.turn = 0,
    this.firstMs = 0,
    this.pushMs = 0,
    required this.driveAt,
    required this.drive,
    this.lean = const [],
    this.knee = 0.9,
    this.under = 0.96,
    this.gritAt = const [],
    this.grit = const [],
    this.airAt = const [],
    this.air = const [],
    this.gritHold = const [],
    this.airHold = const [],
    this.driveHold,
    this.growlHold,
    this.formants = const [],
    this.growlAt = const [],
    this.growl = const [],
    this.crackHz = 0,
    this.crackQ = 0.7,
    this.crackAt = const [],
    this.crack = const [],
    this.topHz = 0,
    this.wide = 1,
    this.atHz = 41.2,
  });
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

/// A second order filter.
class _Biquad {
  _Biquad.band(double hz, double q, double sr) {
    final w = 2 * math.pi * math.min(hz, sr * 0.45) / sr;
    final al = math.sin(w) / (2 * q);
    _set(al, 0, -al, 1 + al, -2 * math.cos(w), 1 - al);
  }
  _Biquad.low(double hz, double q, double sr) {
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

  @pragma('vm:prefer-inline')
  double run(double x) {
    final y = _b0 * x + _z1;
    _z1 = _b1 * x - _a1 * y + _z2;
    _z2 = _b2 * x - _a2 * y;
    return y;
  }
}

/// Levels change slowly, so they are worked out once per this many samples.
const _step = 16;

/// The filter between the two rates: 48 parts and a middle one, so that what
/// goes up and down again is exactly where it was.
const _half = 24;
final Float64List _fir = () {
  final h = Float64List(2 * _half + 1);
  var sum = 0.0;
  for (var i = -_half; i <= _half; i++) {
    final s = i == 0 ? 0.228 : math.sin(math.pi * i * 0.228) / (math.pi * i);
    final w =
        0.42 +
        0.5 * math.cos(math.pi * i / (_half + 1)) +
        0.08 * math.cos(2 * math.pi * i / (_half + 1));
    h[i + _half] = s * w;
    sum += h[i + _half];
  }
  for (var i = 0; i < h.length; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// [x] at four times its rate.
Float64List _up(Float64List x) {
  final n = x.length, o = Float64List(4 * n), h = _fir;
  for (var j = 0; j < 4 * n; j++) {
    // The samples of x under the filter: 4 k = j - m, m from -24 to 24.
    var k = (j - _half + 3) >> 2;
    if (k < 0) k = 0;
    final last = math.min(n - 1, (j + _half) >> 2);
    var s = 0.0;
    for (var m = 4 * k - j + _half; k <= last; k++, m += 4) {
      s += x[k] * h[m];
    }
    o[j] = 4 * s;
  }
  return o;
}

/// A quarter of the rate of [x].
Float64List _down(Float64List x) {
  final n = x.length ~/ 4, o = Float64List(n), h = _fir;
  for (var i = 0; i < n; i++) {
    final from = math.max(0, 4 * i - _half);
    final to = math.min(x.length - 1, 4 * i + _half);
    var s = 0.0;
    for (var j = from, m = from - 4 * i + _half; j <= to; j++, m++) {
      s += x[j] * h[m];
    }
    o[i] = s;
  }
  return o;
}

/// A clip that is straight up to [k], round for a moment, and flat.
@pragma('vm:prefer-inline')
double _clip(double x, double k) {
  final a = x.abs();
  if (a <= k) return x;
  if (a >= 2 - k) return x < 0 ? -1 : 1;
  final d = a - k, y = a - d * d / (4 * (1 - k));
  return x < 0 ? -y : y;
}

/// Noise in the bands of [mixUpBands], each at its own level over time:
/// [at] and [levels] as in a tone, read at the tone's own time [u] of each step.
Float64List _noise(
  int n,
  int sr,
  int seed,
  int take,
  List<double> at,
  List<List<double>> levels,
  Float64List u,
  List<double> hold,
  Float64List held,
  double add,
) {
  final white = Float64List(n), o = Float64List(n);
  final a = KickNoise(seed);
  if (take == 0) {
    for (var i = 0; i < n; i++) {
      white[i] = a.next();
    }
  } else {
    // Another hit is nearly the same one: this kick hardly changes.
    final b = KickNoise(seed + 977 * take);
    for (var i = 0; i < n; i++) {
      white[i] = 0.94 * a.next() + 0.34 * b.next();
    }
  }
  final steps = u.length;
  final g = Float64List(steps);
  for (var b = 0; b < mixUpBands.length; b++) {
    // A band that is silent all the time is written as a single level.
    if (levels[b].length == 1) continue;
    final f = mixUpBands[b];
    // The level is that of the band itself, at every rate.
    final norm = math.sqrt(3 * sr * _bandQ / (math.pi * f));
    var any = false;
    for (var s = 0; s < steps; s++) {
      var v = _along(at, levels[b], u[s]);
      if (held[s] > 0) v += (hold[b] - v) * held[s];
      g[s] = v <= -80 ? 0 : _lin(v + add) * norm;
      if (g[s] > 0) any = true;
    }
    if (!any) continue;
    final band = _Biquad.band(f, _bandQ, sr.toDouble());
    for (var s = 0, i = 0; i < n; s++) {
      var k = g[s];
      final d = (g[s + 1] - k) / _step;
      final to = math.min(n, i + _step);
      for (; i < to; i++) {
        o[i] += band.run(white[i]) * k;
        k += d;
      }
    }
  }
  return o;
}

/// One wave of the growl on [note], written with whole multiples of it: the
/// formants stay where they are and the lines between them follow the note.
Float64List mixUpGrowlWave(
  List<(double, double, double)> formants,
  double note,
  int seed,
) {
  const size = 2048;
  final o = Float64List(size), r = KickNoise(seed);
  final wave = Float64List(size);
  for (var i = 0; i < size; i++) {
    wave[i] = math.sin(2 * math.pi * i / size);
  }
  // As many lines in a formant as the note gives it: more lines, each softer.
  final each = math.sqrt(note / 41.2);
  for (var k = 1; k * note < 5000 && k < size / 8; k++) {
    var a = 0.0;
    for (final (hz, wide, db) in formants) {
      final d = math.log(k * note / hz) / math.ln2 / wide;
      a += _lin(db) * math.exp(-0.5 * d * d);
    }
    final p = ((r.next() * 0.5 + 0.5) * size).floor();
    a *= each * (0.8 + 0.4 * (r.next() * 0.5 + 0.5));
    if (a < 1e-4) continue;
    for (var i = 0; i < size; i++) {
      o[i] += a * wave[(k * i + p) & (size - 1)];
    }
  }
  return o;
}

/// Strikes [tone] on [hz], the low note the kick lands on.
///
/// [wander]: the pitch of the low tone at a model time instead of a fall onto
/// the note, as a share of [hz] (the rough swell has no note of its own while
/// it swells; held, it finds one).
/// [knock]: the least drive of the half wave a square opens with. After a
/// gap there is no wave of the hit before for it to land on, so it has to be
/// whole there.
/// [levelDb]: 0 or less; the tones of one flavor differ in how much of their
/// peak the ear hears, and a change of tone is not to be a change of level.
Float32List strikeMixUp(
  BeatStrike s,
  MixUpTone tone, {
  required double hz,
  double driveBy = 1,
  double Function(double u)? wander,
  double squeeze = 1,
  double knock = 0,
  double levelDb = 0,
  int seed = 1,
}) {
  s.check();
  final n = s.frames, sr = s.sr, ms = 1000 / sr;
  final beat = s.beat * 1000;
  final harder = s.stepUp.clamp(0, 2).toDouble();

  // The tone's own time of a moment: the start as it is, the rest with the beat.
  final w = tone.warpMs * squeeze;
  double model(double t) {
    if (squeeze != 1) return t / squeeze;
    if (t <= w) return t;
    const mid = _modelBeat / 2;
    if (w < mid && beat / 2 > w + 5) {
      if (t < beat / 2) return w + (t - w) * (mid - w) / (beat / 2 - w);
      return mid + (t - beat / 2) * mid / (beat / 2);
    }
    return w + (t - w) * (_modelBeat - w) / math.max(20, beat - w);
  }

  final steps = n ~/ _step + 3;
  final u = Float64List(steps), held = Float64List(steps);
  for (var i = 0; i < steps; i++) {
    final t = i * _step * ms;
    u[i] = model(t);
    // A long kick is on its steady sound when its first beat is over.
    if (s.held) held[i] = ((t / beat - 0.7) / 0.3).clamp(0.0, 1.0);
  }

  // ---- the noise, middle and side
  Float64List? pre, preSide, post, postSide;
  if (tone.grit.isNotEmpty) {
    final hold = tone.gritHold.isEmpty
        ? [for (final b in tone.grit) b.last]
        : tone.gritHold;
    Float64List make(int k) => _noise(
      n,
      sr,
      seed + k,
      s.take,
      tone.gritAt,
      tone.grit,
      u,
      hold,
      held, //
      2 * harder,
    );
    pre = make(1);
    if (tone.wide > 0) preSide = make(2);
  }
  if (tone.air.isNotEmpty) {
    final hold = tone.airHold.isEmpty
        ? [for (final b in tone.air) b.last]
        : tone.airHold;
    Float64List make(int k) => _noise(
      n,
      sr,
      seed + k,
      s.take,
      tone.airAt,
      tone.air,
      u,
      hold,
      held, //
      1.5 * harder,
    );
    post = make(3);
    if (tone.wide > 0) postSide = make(4);
  }
  if (tone.formants.isNotEmpty) {
    pre ??= Float64List(n);
    preSide ??= Float64List(n);
    // One wave per semitone of a bend: the lines go with the low note, the
    // formants stay where they are, so nothing slides in the middle.
    final waves = <int, (Float64List, Float64List)>{};
    (Float64List, Float64List) on(int semis) => waves[semis] ??= () {
      final note = hz * math.exp(semis * math.ln2 / 12);
      return (
        mixUpGrowlWave(tone.formants, note, 137),
        mixUpGrowlWave(tone.formants, note, 98),
      );
    }();
    final bends = s.held && s.bend.points.isNotEmpty;
    var (a, b) = on(0);
    var (a1, b1) = (a, b);
    var over = 0.0, by = 1.0;
    final lift = _lin(1.5 * harder);
    var turn = 0.0;
    for (var i = 0; i < n; i++) {
      final k = i ~/ _step;
      final g = i % _step / _step;
      if (bends && i % _step == 0) {
        final v = s.bend.at(i * ms / beat), down = v.floor();
        (a, b) = on(down);
        over = v - down;
        (a1, b1) = over > 0 ? on(down + 1) : (a, b);
        by = math.exp(v * math.ln2 / 12);
      }
      var level = _along(
        tone.growlAt,
        tone.growl,
        u[k] + (u[k + 1] - u[k]) * g,
      );
      final hold = tone.growlHold;
      if (hold != null) level += (hold - level) * held[k];
      final p = turn * 2048;
      final j = p.floor(), f = p - j;
      if (level > -80) {
        final v = _lin(level) * lift;
        double read(Float64List x) => x[j] + (x[(j + 1) & 2047] - x[j]) * f;
        pre[i] += v * (read(a) * (1 - over) + read(a1) * over);
        preSide[i] += v * (read(b) * (1 - over) + read(b1) * over);
      }
      turn += hz * by / sr;
      turn -= turn.floorToDouble();
    }
  }

  // ---- the low wave, at four times the rate
  final body = Float64List(4 * n);
  final crack = tone.crackHz > 0 ? Float64List(4 * n) : null;
  final ring = tone.crackHz > 0
      ? _Biquad.band(tone.crackHz, tone.crackQ, 4.0 * sr)
      : null;
  // With a long first half wave the tone starts on it: half a turn at its
  // own slow speed, then the note.
  var knocks = tone.pushMs > 0;
  var turn = knocks
      ? 0.5
      : tone.firstMs > 0
      ? 0.0
      : tone.turn;
  // (A higher note has a shorter one, the knock before it is always as long.)
  final first = tone.firstMs * squeeze * tone.atHz / hz;
  var pushing = first > 0;
  final jitter = wander != null && s.held;
  final fallBy = squeeze;
  double pitch(double t) {
    final bend = s.bend.points.isEmpty
        ? 1.0
        : math.exp(s.bend.at(t / beat) * math.ln2 / 12);
    if (knocks) {
      if (turn >= 0.5) return 500 / tone.pushMs;
      knocks = false;
    }
    if (pushing) {
      if (turn < 0.5) return 500 / first;
      pushing = false;
    }
    if (wander == null) {
      return hz * bend + _along(tone.fallAt, tone.fall, t / fallBy);
    }
    // The swell looks for its note: held, it finds it in its first beat and
    // keeps only a small, quick shake.
    final far = ((t / beat - 0.8) / 0.3).clamp(0.0, 1.0);
    final way = s.held || t > beat ? far : 0.0;
    var f = math.log(wander(model(t))) * (1 - way);
    if (jitter && way > 0) {
      final sec = t / 1000;
      f +=
          way *
          0.035 *
          (math.sin(2 * math.pi * 23 * sec) +
              math.sin(2 * math.pi * 37.3 * sec));
    }
    return hz * bend * math.exp(f);
  }

  final hard = driveBy * (1 + 0.12 * harder);
  final open = 0.0006 * sr;
  var p0 = pitch(0);
  for (var i = 0; i < n; i++) {
    final t = i * ms, k = i ~/ _step, g = i % _step / _step;
    final um = u[k] + (u[k + 1] - u[k]) * g;
    final h = held[k];
    final asked = _along(tone.driveAt, tone.drive, um);
    var drive = (asked + ((tone.driveHold ?? asked) - asked) * h) * hard;
    if (knocks && drive < knock) drive = knock;
    final lean = tone.lean.isEmpty
        ? 0.0
        : _along(tone.driveAt, tone.lean, um) * (1 - h);
    final cr = crack == null
        ? 0.0
        : _along(tone.crackAt, tone.crack, um) * _lin(1.5 * harder);
    final p1 = pitch(t + ms);
    final fade = i < open ? i / open : 1.0;
    for (var q = 0; q < 4; q++) {
      final wave = math.sin(2 * math.pi * turn);
      body[4 * i + q] = (drive * wave + lean) * fade;
      if (crack != null) {
        crack[4 * i + q] = cr * ring!.run(wave >= 0 ? 1 : -1);
      }
      turn += (p0 + (p1 - p0) * q / 4) / (4 * sr);
      if (turn >= 1) turn -= 1;
    }
    p0 = p1;
  }

  // ---- all of it through the clip, left and right
  final preM = pre == null ? null : _up(pre);
  final preS = preSide == null ? null : _up(preSide);
  final postM = post == null ? null : _up(post);
  final postS = postSide == null ? null : _up(postSide);
  final knee = tone.knee, under = tone.under;
  Float64List out(double sign) {
    final x = Float64List(4 * n), side = sign * tone.wide;
    for (var j = 0; j < 4 * n; j++) {
      var v = body[j];
      if (preM != null) v += preM[j];
      if (preS != null) v += side * preS[j];
      v = under * _clip(v, knee);
      if (crack != null) v += crack[j];
      if (postM != null) v += postM[j];
      if (postS != null) v += side * postS[j];
      x[j] = _clip(v, 0.94);
    }
    return _down(x);
  }

  final left = out(1);
  final right = preS == null && postS == null ? left : out(-1);
  final mid = Float64List(n), side = Float64List(n);
  _Biquad? low() =>
      tone.topHz > 0 ? _Biquad.low(tone.topHz, 0.6, sr.toDouble()) : null;
  final top = low(), topSide = low();
  for (var i = 0; i < n; i++) {
    final m = (left[i] + right[i]) / 2;
    mid[i] = top == null ? m : top.run(m);
    final d = (left[i] - right[i]) / 2;
    side[i] = topSide == null ? d : topSide.run(d);
  }
  _hold(mid, side, sr);
  _keepFlat(mid, sr);
  // The sides are free of lows already.
  return finishStrike(mid, side, sr, monoBelow: 40, peak: 0.89 * _lin(levelDb));
}

/// Keeps the few single peaks that stand out of the wave from setting the
/// level of all of it: nothing gets far over what the wave itself reaches.
/// The sides lose their low end here already, because taking it out later
/// would lift them out of the clip again.
void _hold(Float64List mid, Float64List side, int sr) {
  final n = mid.length;
  final k = 1 - math.exp(-2 * math.pi * 225 / sr);
  var l1 = 0.0, l2 = 0.0;
  // How often each level comes: 200 steps for what the clip lets through.
  final count = Int32List(401);
  for (var i = 0; i < n; i++) {
    var s = side[i];
    l1 += k * (s - l1);
    s -= l1;
    l2 += k * (s - l2);
    side[i] = s - l2;
    count[math.min(400, (mid[i].abs() * 200).floor())]++;
  }
  var over = 0, top = 400;
  while (top > 1 && over < n * 0.04) {
    over += count[top--];
  }
  final most = 1.07 * (top + 1.5) / 200;
  for (var i = 0; i < n; i++) {
    final l = most * _clip((mid[i] + side[i]) / most, 0.93);
    final r = most * _clip((mid[i] - side[i]) / most, 0.93);
    mid[i] = (l + r) / 2;
    side[i] = (l - r) / 2;
  }
}

/// Takes the DC out slowly, and makes up for the quicker filter that every
/// strike ends with: that one would let the flat tops of a low square sink
/// by a quarter, and a square with sunken tops has to be played softer.
void _keepFlat(Float64List x, int sr) {
  final n = x.length;
  // A short hit is over before a slow filter has done its work.
  if (n > 0.3 * sr) {
    final slow = math.exp(-2 * math.pi * 0.5 / sr);
    var x1 = 0.0, y = 0.0;
    for (var i = 0; i < n; i++) {
      y = x[i] - x1 + slow * y;
      x1 = x[i];
      x[i] = y;
    }
  }
  // What is left goes out as one slow wave under the part that sounds, so
  // that a hit with silence behind it does not drift in that silence.
  var long = n;
  while (long > 64 && x[long - 1].abs() < 0.06) {
    long--;
  }
  // The end is about to be closed over 2 ms, which counts too.
  final close = math.min(n, (0.002 * sr).round());
  double end(int i) => math.min(1, (n - 1 - i) / close);
  double slowWave(int i) => 1 - math.cos(2 * math.pi * i / long);
  var sum = 0.0, by = 1e-9;
  for (var i = 0; i < n; i++) {
    sum += x[i] * end(i);
    if (i < long) by += slowWave(i) * end(i);
  }
  final off = sum / by;
  final quick = 1 - math.exp(-2 * math.pi * 4 / sr);
  sum = 0;
  for (var i = 0; i < n; i++) {
    final v = i < long ? x[i] - off * slowWave(i) : x[i];
    x[i] = v + quick * sum;
    sum += v;
  }
}

/// The way of the rough swell's low tone, Hz on a low E, and those of its
/// two short forms. It turns every 15 to 40 ms and stays nowhere.
const _wanderMs = <double>[
  0, 14, 27, 44, 58, 76, 92, 108, 122, 137, 152, 172, 188, 203, 219, 232, //
  251, 270, 286, 303, 314, 330, 347, 362, 375,
];
const _wanderHz = <double>[
  50, 62, 78, 64, 61, 58, 46, 31, 30, 47, 72, 50, 60, 86, 70, 118, //
  92, 42, 47, 130, 122, 48, 60, 84, 66,
];
const _wanderLateHz = <double>[
  50, 62, 80, 62, 60, 56, 49, 53, 58, 54, 66, 112, 70, 86, 70, 118, //
  92, 42, 47, 130, 122, 48, 60, 84, 66,
];
const _gateMs = <double>[0, 14, 26, 36, 47, 62, 80, 100];
const _gateHz = <double>[52, 70, 86, 66, 54, 70, 84, 46];
const _rollMs = <double>[0, 9, 18, 30, 45];
const _rollHz = <double>[95, 100, 68, 46, 40];
double mixUpWander(double u, {int how = 0}) => switch (how) {
  1 => _along(_wanderMs, _wanderLateHz, u % 375) / 41.2,
  2 => _along(_gateMs, _gateHz, u) / 41.2,
  3 => _along(_rollMs, _rollHz, u) / 41.2,
  _ => _along(_wanderMs, _wanderHz, u % 375) / 41.2,
};

/// The rough swell: air first, then a low that finds no note and fills the clip.
const _swellEarly = MixUpTone(
  turn: 0.75,
  driveAt: [
    0, 12, 40, 70, 85, 100, 115, 130, //
    145, 160, 175, 190, 206, 222, 238, 254,
    270, 286, 302, 318, 334, 350, 372,
  ],
  drive: [
    0.05, 0.39, 0.27, 0.89, 0.83, 0.05, 0.74, 0.94, //
    1.54, 1.55, 1.5, 1.44, 1.25, 0.05, 1.41, 2.04,
    3.51, 3.92, 0.33, 1.61, 3.92, 1.58, 0.66,
  ],
  lean: [
    0.24, 0.04, -0.23, -0.14, -0.04, 0.71, -0.02, 0.24, //
    0.24, -0.36, 0.44, 0.06, 0.14, 0.44, 0.71, 0.24,
    0.14, 0.44, 0.44, 0.71, 0.12, 0.14, 0.16,
  ],
  knee: 0.54,
  under: 0.83,
  gritAt: [1, 20, 60, 110, 135, 160, 200, 260, 330, 372],
  grit: [
    [
      -72.7, -61.8, -32.6, -41.6, -20.4, //
      -21.4, -20, -33.4, -9.7, -30.3,
    ],
    [-74.3, -31.6, -32.6, -35.1, -20.4, -29.6, -20, -28.1, -22, -22],
    [-65.8, -42.6, -32.6, -30.4, -26, -24, -20, -28.1, -17.8, -33.4],
    [-40.1, -27.6, -24, -28.4, -43.4, -30.5, -27, -44.4, -55.4, -33.5],
    [-24, -28.5, -28.6, -29.4, -26, -36.5, -33.4, -57.4, -57.4, -57.4],
    [-21.4, -31.4, -50.4, -35.5, -21, -34, -45.4, -42.1, -50.4, -39.5],
    [-27, -19, -26, -23.9, -32.6, -36.6, -33, -22.7, -34.9, -47.4],
    [-27, -32.6, -28, -31.4, -33.6, -56.4, -45.4, -28.4, -63.4, -63.4],
    [
      -35.6, -24.6, -33.6, -44.4, -44.4, //
      -59.4, -57.4, -59.4, -66.4, -66.4,
    ],
    [
      -43.4, -30.4, -44.4, -57.4, -57.4, //
      -52.4, -60.4, -51.4, -72.4, -53.2,
    ],
    [
      -58.4, -45.4, -58.4, -63.4, -63.4, //
      -38.3, -49.1, -67.4, -43.9, -46.2,
    ],
  ],
  airAt: [1, 20, 60, 110, 135, 160, 200, 260, 330, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [-62.4, -51.4, -33.4, -33.6, -38.3, -43.5, -31, -34.1, -32, -43.5],
    [
      -41.5, -51.4, -61.4, -53.4, -29.9, //
      -49.4, -52.4, -36.6, -45.5, -63.4,
    ],
    [-24.6, -26.3, -26, -27, -27, -24.4, -32.4, -37.8, -48.6, -51.7],
    [-27, -32.1, -18.4, -29, -27, -47.3, -40.4, -25.4, -37.6, -37.6],
    [
      -57.4, -46.4, -56.4, -34, -39.6, //
      -43.6, -51.4, -36.6, -58.4, -69.4,
    ],
    [
      -60.4, -33.5, -34, -50.4, -50.4, //
      -65.4, -63.4, -49.7, -61.4, -61.4,
    ],
    [
      -24.6, -23, -42.6, -52.4, -63.4, //
      -58.4, -66.4, -52.7, -56.5, -70.4,
    ],
    [
      -64.4, -62.4, -64.4, -58.4, -69.4, //
      -51.1, -39, -73.4, -59.7, -59.7,
    ],
  ],
  driveHold: 2.4,
  gritHold: [
    -20.4, -20, -21.8, -37.1, -48.4, -41.4, //
    -31.5, -47.2, -59.4, -56.4, -48.7,
  ],
  airHold: [
    _off, _off, _off, -35.1, -49.5, -42.6, //
    -35.2, -54, -59, -61.5, -57.9,
  ],
);

/// The same, coming in later and at once.
const _swellLate = MixUpTone(
  turn: 0.75,
  driveAt: [
    0, 12, 40, 70, 85, 100, 115, 130, //
    145, 160, 175, 190, 206, 222, 238, 254,
    270, 286, 302, 318, 334, 350, 372,
  ],
  drive: [
    0.08, 0.05, 0.48, 0.57, 0.26, 0.49, 0.05, 0.77, //
    0.85, 0.42, 0.84, 1.44, 1.51, 2.15, 0.62, 2.48,
    2.81, 1.98, 1.5, 1.72, 3.6, 1.27, 1.04,
  ],
  lean: [
    0.24, 0.3, -0.02, 0.24, 0.04, 0.11, -0.1, 0.23, //
    0.71, -0.16, 0.44, 0.18, 0.14, 0.71, 0.26, 0.44,
    0.24, 0.44, 0.71, 0.71, 0.24, 0.04, 0.1,
  ],
  knee: 0.68,
  under: 0.83,
  gritAt: [1, 20, 60, 110, 135, 160, 200, 260, 330, 372],
  grit: [
    [
      -50.6, -61.8, -56.5, -39.4, -28.2, //
      -19.4, -16.6, -23.4, -18, -28.7,
    ],
    [-72.1, -31.6, -32.6, -22.6, -20.4, -29.6, -20, -20, -20, -22],
    [-61.4, -42.6, -32.6, -30.4, -28, -26, -20, -23.4, -20, -20.9],
    [
      -30.5, -25.6, -23, -26.6, -31.5, //
      -40.3, -36.3, -33.4, -37.1, -34.6,
    ],
    [
      -25.6, -32.4, -28.4, -30, -33.4, //
      -34.6, -34.2, -37.6, -56.4, -56.4,
    ],
    [-20, -26.5, -39.4, -24.9, -20, -31.3, -26.4, -47.4, -49.4, -38.5],
    [
      -23.9, -20.6, -21.6, -24.4, -24.8, //
      -34.6, -35.6, -32, -46.3, -49.4,
    ],
    [
      -27, -32.6, -39.4, -33.6, -41.4, //
      -55.4, -44.4, -51.4, -47.3, -61.4,
    ],
    [
      -35.6, -30, -41.4, -43.4, -43.4, //
      -58.4, -56.4, -39.9, -53.2, -64.4,
    ],
    [
      -38.1, -21.4, -43.4, -57.4, -57.4, //
      -51.4, -59.4, -56.4, -57.2, -45.3,
    ],
    [
      -58.4, -45.4, -58.4, -44.5, -62.4, //
      -44.1, -47.9, -72.4, -63.4, -52.2,
    ],
  ],
  airAt: [1, 20, 60, 110, 135, 160, 200, 260, 330, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [
      -61.4, -35.6, -48.4, -30.4, -59.4, //
      -26, -35.4, -22.4, -34.5, -34.5,
    ],
    [-48.4, -23.6, -49.4, -60.4, -30, -38.4, -51.2, -38, -46.1, -62.4],
    [-26.6, -30, -29.6, -28.4, -28, -26, -32.4, -38, -50.7, -66.4],
    [
      -35.3, -28, -18.4, -38.6, -32.7, //
      -45.3, -33.4, -29.4, -28.6, -39.6,
    ],
    [
      -41.1, -35.3, -35.4, -30.6, -47.4, //
      -50.4, -50.4, -46.2, -48.4, -43.1,
    ],
    [
      -49.4, -22.6, -39.6, -49.4, -60.4, //
      -64.4, -62.4, -47.5, -41.4, -51.4,
    ],
    [
      -24.6, -39.5, -33.8, -52.4, -63.4, //
      -57.4, -43.5, -51.5, -74.4, -55.4,
    ],
    [
      -64.4, -62.4, -64.4, -57.4, -68.4, //
      -45.4, -50.8, _off, -69.4, -59.5,
    ],
  ],
  driveHold: 2.4,
  gritHold: [
    -18.7, -17.5, -18.1, -32.3, -43.2, -37.4, //
    -37.8, -48.1, -50.5, -51.6, -56,
  ],
  airHold: [
    _off, _off, _off, -31.7, -49.4, -46.9, //
    -32.8, -47, -50.7, -56.2, -64.5,
  ],
);

/// The same with less air and a softer low.
const _swellTame = MixUpTone(
  turn: 0.725,
  driveAt: [
    0, 12, 40, 70, 85, 100, 115, 130, //
    145, 160, 175, 190, 206, 222, 238, 254,
    270, 286, 302, 318, 334, 350, 372,
  ],
  drive: [
    0.05, 0.34, 0.3, 0.77, 0.95, 0.19, 0.51, 1.16, //
    1.54, 1.27, 1.61, 0.94, 1.95, 1.54, 1.3, 1.82,
    2.37, 3.92, 0.33, 1.66, 2.65, 1.58, 0.66,
  ],
  lean: [
    0.24, 0.26, 0.44, -0.14, -0.44, 0.44, -0.1, -0.23, //
    0.18, -0.15, 0.44, 0.02, 0.44, 0.44, 0.14, -0.44,
    0.24, 0.44, 0.44, 0.3, 0.24, 0.04, 0.16,
  ],
  knee: 0.78,
  under: 0.75,
  gritAt: [1, 20, 60, 110, 135, 160, 200, 260, 330, 372],
  grit: [
    [
      -72.7, -50.6, -32.6, -39.4, -22.6, //
      -27.4, -23.4, -33.4, -14.4, -33.4,
    ],
    [-64.4, -42.6, -32.6, -30.4, -20.4, -29.6, -20.9, -20, -16.6, -22],
    [-69.4, -42.6, -32.6, -30.4, -34.1, -20, -20, -44.4, -20, -33.4],
    [
      -32.4, -21.4, -28, -36.8, -59.4, //
      -26.6, -36.4, -46.4, -58.4, -47.4,
    ],
    [-26, -44.4, -30.6, -39.5, -25, -27.9, -40.6, -48.4, -60.4, -60.4],
    [-23.4, -35.5, -25.4, -23, -23, -27, -31.4, -51.4, -51.4, -40.5],
    [-36.5, -21, -28.4, -23, -27.4, -31.9, -41.6, -38.6, -51.4, -24.6],
    [
      -24.1, -34.6, -27.5, -43.4, -28.4, //
      -39.5, -48.4, -26.4, -44.4, -25.6,
    ],
    [
      -32, -25.6, -40.3, -35.5, -46.4, //
      -50.4, -47.7, -37.4, -27.4, -35.2,
    ],
    [
      -26.6, -25, -38.6, -59.4, -59.4, //
      -53.4, -66.4, -39.4, -39.2, -23.6,
    ],
    [
      -49.4, -47.4, -60.4, -66.4, -43.8, //
      -69.4, -71.4, -33.8, -30.3, -41.2,
    ],
  ],
  airAt: [1, 20, 60, 110, 135, 160, 200, 260, 330, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [-54.4, -42.8, -34, -33, -57.4, -34.4, -34.4, -44.4, -29.8, -45.4],
    [
      -53.4, -37.1, -55.4, -63.4, -31.9, //
      -32.4, -36, -30.8, -44.3, -58.4,
    ],
    [
      -24, -21.4, -31.6, -32.4, -26.8, //
      -42.4, -34.1, -44.1, -50.5, -57.4,
    ],
    [-26, -30.6, -20.4, -31.6, -30.4, -31, -28.4, -52.4, -46.3, -41],
    [
      -36.3, -51.4, -31.4, -30.4, -41.6, //
      -52.4, -49.7, -32.4, -31.4, -42.5,
    ],
    [
      -51.4, -29.4, -39.4, -52.4, -40.8, //
      -56.4, -53.1, -53.2, -40.6, -33.4,
    ],
    [
      -32, -40.4, -36.8, -54.4, -54.4, //
      -59.4, -72.4, -40.7, -29.6, -29.6,
    ],
    [
      -55.4, -64.4, -45.4, -61.4, -61.4, //
      -64.4, -54.8, -56.4, -55.2, -53,
    ],
  ],
  driveHold: 2.4,
  gritHold: [
    -23.2, -16.9, -26.5, -44.2, -49.5, -40.7, //
    -36, -33.2, -33.9, -39.2, -41.2,
  ],
  airHold: [
    _off, _off, _off, -38.5, -42.4, -46.5, //
    -42, -39, -45.1, -43.1, -54.8,
  ],
);

/// The rough swell before a close hit: it fills up at once and is cut dead.
const _swellHalf = MixUpTone(
  warpMs: 0,
  turn: 0.108,
  driveAt: [0, 8, 25, 45, 55, 65, 75, 85, 95, 101, 104, 185],
  drive: [0.42, 0.05, 0.45, 1.15, 0.73, 0.43, 2.49, 3.16, 2.05, 0.05, 0, 0],
  lean: [
    -0.02, 0.07, 0.69, -0.22, 1, 0.78, //
    0.33, 0.39, 0.58, -0.01, 0.01, 0.03,
  ],
  knee: 0.8,
  under: 0.78,
  gritAt: [1, 12, 25, 35, 48, 62, 80, 95, 103, 110],
  grit: [
    [_off, -24.3, -19.9, -17.9, -11.9, -17.5, -6.3, -46.4, _off, _off],
    [-26.7, -34, -63.2, _off, _off, -40.4, -18.4, _off, _off, _off],
    [-46.5, -34.4, -33.9, -22.5, _off, -63.1, -26.9, _off, _off, _off],
    [
      -64.7, -33.5, -56.7, -23.6, -67.9, //
      -24.1, -34.1, _off, _off, _off,
    ],
    [-23.4, -22, _off, -65.8, -64.8, -26, _off, _off, _off, _off],
    [-19.5, -22, -45.8, -31.8, -35.1, -28.1, _off, _off, _off, _off],
    [
      -25.7, -25.8, -17.3, -22.2, -32.7, //
      _off, -25.6, -65.9, _off, _off,
    ],
    [
      -25.2, -28.2, -28.5, _off, -29.7, //
      -76.6, -68.6, -62.6, _off, _off,
    ],
    [
      -46.2, -31.8, -29.4, -31.1, -23.2, //
      -62.5, _off, -55.5, _off, _off,
    ],
    [-30.9, -27.3, -35.7, -25.3, -45.3, -53.2, _off, _off, _off, _off],
    [_off, -72.8, _off, -23.9, -64, -65.5, -37.5, _off, _off, _off],
  ],
  airAt: [1, 12, 25, 35, 48, 62, 80, 95, 103, 110],
  air: [
    [_off],
    [_off],
    [_off],
    [_off, _off, -36.2, -64.3, -36.7, _off, _off, _off, _off, _off],
    [_off, -34.3, -41.2, -43.8, -26.4, -57.4, _off, _off, _off, _off],
    [-28.3, -33.2, -25, -63.5, -31.2, _off, _off, _off, _off, _off],
    [_off, -31.3, -37.6, -38.2, -24.6, _off, _off, _off, _off, _off],
    [_off, _off, -40.8, -20.3, -57.5, _off, _off, _off, _off, _off],
    [_off, -18.4, -54.6, -57.4, -34.7, _off, _off, _off, _off, _off],
    [-28.7, -21.5, -55.3, -48.2, -76.7, _off, _off, _off, _off, _off],
    [_off, _off, -68.4, -52.8, -61.5, -73, -62.6, _off, _off, _off],
  ],
);

/// And in a roll: a puff of air and one low push.
const _swellRoll = MixUpTone(
  warpMs: 0,
  turn: 0.111,
  driveAt: [0, 6, 12, 20, 30, 40, 50, 60, 92],
  drive: [0.18, 0.26, 0.21, 0.42, 0.16, 0.28, 0.36, 0, 0],
  lean: [-0.24, 0.06, -0.46, 0.29, -0.06, -0.1, 0, 0, 0],
  knee: 0.99,
  under: 0.7,
  gritAt: [1, 8, 18, 26, 35, 45, 55],
  grit: [
    [-14.6, -58.6, -38.3, -57, -27, _off, _off],
    [-53.3, -70.6, -38.9, _off, -68.2, _off, _off],
    [-37.4, -56.8, -38.2, -37.5, -35.8, _off, _off],
    [-41.2, -36.7, -28.4, -39.3, -42.2, _off, _off],
    [-22.2, -28.8, -39.9, -67.6, -38.7, _off, _off],
    [-17.9, -31.1, -36.8, -35.1, -45.4, _off, _off],
    [-15.6, -64.3, -26.6, -27.1, -35.2, _off, _off],
    [-24.9, -23.2, -68.9, -48.9, -33.6, _off, _off],
    [-76.5, -77.2, -52.2, -39.3, -43.3, _off, _off],
    [-41.7, -29.5, -36.8, -48.3, -36.6, _off, _off],
    [_off, _off, -49.6, -63.1, _off, _off, _off],
  ],
  airAt: [1, 8, 18, 26, 35, 45, 55],
  air: [
    [_off],
    [_off],
    [_off],
    [_off, -39.1, -66.1, _off, -48.8, _off, _off],
    [-33.3, -35.1, -29.7, _off, -56.8, _off, _off],
    [-65.7, -33.6, -32.9, -44.9, -71.2, _off, _off],
    [_off, -43.3, -22.4, -37.3, -33.9, _off, _off],
    [_off, -35.3, -31, -31.9, -46.9, _off, _off],
    [-77.8, -27.3, -37.2, -48.7, -38.2, _off, _off],
    [-29.2, -30.5, -46.2, -38, -47.2, _off, _off],
    [_off, _off, -63.5, _off, -76.4, _off, _off],
  ],
);

/// The round sweep: a low that falls onto the note, with soft corners.
const _roundDark = MixUpTone(
  fallAt: [
    0, 3, 6, 10, 16, 22, 25, 29, //
    38, 44, 50, 58, 74, 92, 111, 131,
    152, 175, 199,
  ],
  fall: [
    288.8, 220.8, 173.8, 163.8, 130.8, 117.2, 95.8, 80.2, //
    54, 39.3, 26.2, 20.2, 17.5, 14, 11.3, 7,
    4.4, 1.2, 0,
  ],
  turn: 0.018,
  driveAt: [0, 30, 70, 150, 372],
  drive: [0.76, 1.28, 3.23, 3.6, 3.6],
  lean: [0.38, 0.06, -0.04, 0.12, 0],
  knee: 0.99,
  under: 0.83,
  gritAt: [1, 16, 40, 110, 372],
  grit: [
    [_off, -75, -75, _off, _off],
    [_off, -75, -75, -72.5, -69.4],
    [-31.1, -19.2, -25, -16.6, -15.7],
    [-29.7, -27.2, -27.2, -26.3, -21.3],
    [-21.7, -22.7, -32.8, -27.9, _off],
    [_off, -48.4, -30.7, _off, _off],
    [-5.6, -46.1, -26.6, -66.4, _off],
    [-35.2, -24.5, -22.4, -77.3, -67.7],
    [-13.6, -19.6, -20.6, -29.1, -34.8],
    [-34.6, -18.5, _off, -20.3, -32.3],
    [-60.3, -66.4, _off, -12.3, -35.4],
  ],
  airAt: [1, 5, 9, 16, 40, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [_off, _off, -60.7, -71.2, -33.3, -32.6],
    [_off, _off, _off, -39.1, -38.7, -43.5],
    [-18.5, -11.6, _off, -44.8, -39.3, _off],
    [-18.1, 6, _off, _off, -42.8, -35.6],
    [-75.1, -31.2, -69.6, -73.4, -25.9, -65.3],
    [_off, -64.6, -69, -75, _off, _off],
  ],
  topHz: 1761,
  wide: 0.7,
);

/// The same with more edge.
const _roundBright = MixUpTone(
  fallAt: [
    0, 3, 6, 10, 16, 22, 25, 29, //
    38, 44, 50, 58, 74, 92, 111, 131,
    152, 175, 199,
  ],
  fall: [
    288.8, 214.2, 173.8, 163.8, 130.8, 120, 96.8, 78.8, //
    50, 39.3, 27, 20.1, 16.3, 14.3, 11.6, 6.8,
    3.1, 1.3, 0,
  ],
  driveAt: [0, 30, 70, 150, 372],
  drive: [1.59, 2.45, 3.6, 3.6, 3.6],
  lean: [-0.31, 0.07, 0.11, -0.1, -0.05],
  knee: 0.99,
  under: 0.7,
  gritAt: [1, 16, 40, 110, 372],
  grit: [
    [_off, -35.2, _off, -13.7, _off],
    [_off, -74.6, -77.2, -62.5, -45.9],
    [-71.3, -36.6, -20.3, -9.3, -10],
    [-37.6, -15.5, -29.9, -31.6, -66.5],
    [_off, -15.1, -24.9, -28.5, _off],
    [-15.1, -33, _off, _off, _off],
    [-55.8, -32.8, -35.3, _off, _off],
    [-36.8, -67.3, -43.8, -32.7, _off],
    [-32.4, -9.6, -20.3, -34.6, -56.5],
    [-71, -16.2, -19.9, -23.9, -47.5],
    [-62.4, -62, -61.4, _off, -25.6],
  ],
  airAt: [1, 5, 9, 16, 40, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-58, -11.1, -63.6, -35.3, -32.5, -43.5],
    [-55, -4, -17.6, -31.9, -42, -35.1],
    [-15.7, _off, _off, -22.9, -29.6, -66.5],
    [-19.9, -28.7, -43.4, -18.3, -33.4, -52.1],
    [6, -13.4, -1.9, -24.7, -77.6, -53],
    [-45, -73.4, -75.4, -68, _off, _off],
  ],
  topHz: 3000,
  wide: 0.7,
);

/// The same with a rougher start.
const _roundRough = MixUpTone(
  fallAt: [
    0, 3, 6, 10, 16, 22, 25, 29, //
    38, 44, 50, 58, 74, 92, 111, 131,
    152, 175, 199,
  ],
  fall: [
    288.8, 224.8, 173.8, 160.9, 126.9, 123, 97.4, 79.3, //
    55.1, 38, 25.3, 21.2, 17.9, 14.8, 11.5, 6.4,
    3.5, 1.1, 0,
  ],
  turn: 0.011,
  driveAt: [0, 30, 70, 150, 372],
  drive: [0.35, 0.86, 3.6, 3.6, 2.98],
  lean: [-0.28, 0.76, -0.79, -0.21, 0.17],
  knee: 0.99,
  under: 0.76,
  gritAt: [1, 16, 40, 110, 372],
  grit: [
    [_off, -74.1, -77.2, _off, _off],
    [_off, -44.4, -13.7, -35, -72.9],
    [6, -12.6, -5.6, -10.6, -13.6],
    [-18.3, -5.6, -36.8, -17.2, -52.5],
    [_off, -53.3, -61.8, _off, -30.7],
    [-51, -68.4, _off, _off, _off],
    [-1, -28.6, -23.9, -39.5, -34.7],
    [-25.3, -18.8, -24.8, -40.8, -34.8],
    [6, -26.3, -19.4, -75, -32.6],
    [6, -7.6, -13.6, -32.2, -8.5],
    [-62.4, -66.4, -61.1, -44.1, _off],
  ],
  airAt: [1, 5, 9, 16, 40, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-2.1, _off, -21.8, -33.4, -25.6, -48.7],
    [-19.9, -26.6, -17, -50.2, -36.3, -37.6],
    [-33, -40.7, -34.8, -24.1, -30.6, -70.8],
    [-0.2, _off, -24.5, -25.7, -22.2, -22.2],
    [-24.2, 6, -60.2, -60.4, -64.9, _off],
    [-59.9, _off, -64.6, -61, _off, _off],
  ],
  topHz: 3000,
  wide: 0.7,
);

/// The long sweep: a clean fall with a knee in it, and a crack at every
/// crossing of the wave, up to the next kick.
const _longSweep = MixUpTone(
  fallAt: [
    0, 0.8, 2, 4, 7, 11.5, 15.7, 21, //
    27.5, 33, 39, 47, 55, 69, 84, 96,
    111, 128, 138, 150, 161,
  ],
  fall: [
    1658.8, 958.8, 648.8, 530.9, 428.8, 348.8, 260.1, 216.8, //
    163.8, 131.8, 102.9, 83.8, 77.6, 60.6, 48.8, 35.8,
    22.8, 10.9, 4.7, 1.5, 0,
  ],
  driveAt: [0, 40, 70, 110, 150, 372],
  drive: [0.05, 0.56, 0.88, 1.24, 2.3, 2.48],
  lean: [-0.3, 0.09, 0, -0.14, 0.04, 0.06],
  knee: 0.84,
  under: 0.92,
  airAt: [1, 10, 25, 45, 70, 90, 120, 160, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-40, -13.4, -20.5, -17.4, -41, -46.9, -44.6, -35.7, -40],
    [-27.1, -31, -36.9, -37.9, -30.6, -27.8, -36.6, -44.6, -39],
    [-27.3, -32.6, -32.9, -29.9, -34.8, -35.5, -56.2, -47.1, -52.4],
    [-38.5, -49.6, -51.8, -34.6, -33.1, -50.8, -40.2, -49.9, -69.8],
    [-54.4, -50.5, _off, -65.9, -43.5, -74.3, -69.1, -63.8, -50.4],
  ],
  crackHz: 975,
  crackQ: 0.7,
  crackAt: [0, 30, 50, 80, 110, 150, 372],
  crack: [0.3, 1.22, 0.93, 0.64, 0.32, 1.28, 0.69],
  wide: 0.8,
);

/// The bare square, with grit that grows from the half beat on.
const _squareCrackle = MixUpTone(
  pushMs: 6.8,
  firstMs: 18,
  driveAt: [0, 6, 14, 22, 25, 60, 372],
  drive: [1.35, 0.2, 0.15, 1.4, 2.79, 2.87, 2.29],
  lean: [0, 0.1, -0.07, 0.06, 0.14, -0.02, -0.18],
  knee: 0.8,
  under: 0.92,
  gritAt: [2, 8, 16, 23, 28, 40, 48, 110, 180, 190, 230, 260, 300, 340, 372],
  grit: [
    [
      _off, -9.7, -17.1, -13.9, -8.7, -18.4, -29.2, -23.8, //
      -22.4, _off, -21, -19.4, -53.4, -16.5, -61.9,
    ],
    [
      -15.8, -25.9, -60.5, -55, -22.4, _off, -53.5, -28.6, //
      -40.6, -27, -22.7, _off, -12.1, -21.2, -23.1,
    ],
    [
      -18.1, -17.4, -16.1, -15.8, -31.1, -29.6, _off, -60.2, //
      -66.4, -24.3, -33.4, -15.5, -12.4, -18.5, -17.6,
    ],
    [
      _off, -35.8, -22.6, -44, -21.4, -17.9, -45.9, -36.9, //
      -64.1, -27.3, -30.4, _off, _off, -71.6, -18.6,
    ],
    [
      _off, _off, _off, -40.6, -13.3, -63.2, -40.7, -36.8, //
      -51.9, -48.2, -39.9, -22.3, _off, -69.3, -40.1,
    ],
    [
      _off, -76.4, -72.4, -72.3, -47.9, _off, -36.1, -44.2, //
      -71.1, -30.2, -48.9, -46, _off, -16.4, _off,
    ],
    [
      -70.1, -55.4, -40.5, -67.6, _off, _off, -37.7, -65.2, //
      -40, -37.5, -67.4, -76.4, _off, _off, _off,
    ],
    [
      -31.6, -32.5, _off, -70.8, -77.8, _off, -38.2, -51.6, //
      -44.9, -57.2, _off, -47.5, -37.1, -35.2, -31.7,
    ],
    [
      -37, -46, -27.8, -44, -38.8, -38.8, -71.3, -38.8, //
      _off, -40, -68.6, -28.6, -37.3, -56.4, -59.4,
    ],
    [
      -29.3, -33.8, -30.8, -31.9, -36, -35.7, -41.6, -47, //
      -37.7, -45.9, -42.6, -41.1, _off, -34.6, -26.2,
    ],
    [
      -40.3, -66.6, -37, -43.1, -62.2, -34.5, -31.5, -70.6, //
      -58.3, -37, -58.9, -62.9, -28.7, -35.5, -31.8,
    ],
  ],
  airAt: [0, 30, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-77.6, -56.6, -45.4],
    [-75.2, _off, -67.5],
    [_off, -61, -41.2],
    [-64.1, -77.6, -63.7],
    [-56.8, _off, -77.2],
    [-54.1, -51.3, -36.7],
  ],
);

/// The bare square, with one burst of grit on the half beat.
const _squareOffbeat = MixUpTone(
  pushMs: 6.8,
  firstMs: 18,
  driveAt: [0, 6, 14, 22, 25, 60, 372],
  drive: [1.35, 0.2, 0.58, 0.9, 2.32, 3.2, 3.2],
  lean: [0, 0.1, -0.13, 0.58, 0.2, -0.13, 0.1],
  knee: 0.8,
  under: 0.81,
  gritAt: [2, 8, 16, 23, 28, 40, 48, 110, 180, 190, 225, 262, 272, 330, 372],
  grit: [
    [
      -53, -28.4, -4.9, -23.2, -13.1, -16.8, -43.6, -31, //
      -26.7, -39.8, -20.7, -13.1, -27.3, -67.6, -44.4,
    ],
    [
      _off, -64.6, -15, -30.1, -36.7, -37.7, -46.5, -30.8, //
      _off, -17, -15.4, -24.8, -31.9, -42.9, -35.2,
    ],
    [
      -16.2, -26, -22.3, -44.9, -21.3, -34.4, -41, -30.5, //
      _off, -48.3, -20.8, -32.9, -36.7, -40.9, -39.2,
    ],
    [
      -22.4, -20, -25.8, -29.4, -17.9, -21.5, _off, _off, //
      -25.8, -16.5, -19.9, -20.8, -39.9, -47, -50.4,
    ],
    [
      -26.1, -30.7, -38.2, -21.2, -28.2, -46.6, -40.4, -30.2, //
      -41.8, -34, _off, -34.6, -32.9, -55.3, -24.9,
    ],
    [
      -70.9, -76.4, -70.8, -69.2, _off, -61.3, -38.1, -45.5, //
      -36.3, -32.8, _off, -34.1, -32.4, -36.7, -37.3,
    ],
    [
      -29.4, -62.2, _off, _off, -55.5, -26.2, -38.3, -47.1, //
      -28.3, -26.7, -29.8, -70.5, -41, -42.8, -29.9,
    ],
    [
      -60.7, -76.8, -77.1, -71.2, _off, _off, -47.6, -35.4, //
      -44.4, -33.5, -33.9, -17.5, -42.9, -31, -66.1,
    ],
    [
      -36.9, -41, -19.2, -67.6, -44.1, -35.7, -44.5, -33.3, //
      -31.4, -53.9, -38.9, -16.8, -25.7, -29.6, -57.4,
    ],
    [
      -31.9, -39.4, -26.9, -33.7, -36.3, -29.7, -34.3, -65.5, //
      -57.7, -19.7, -40.4, -29.3, -24.2, _off, -66,
    ],
    [
      -75.3, -73.8, -27.5, -52.4, -35.5, -63.6, -70, -42.9, //
      -31.8, -25, -34.8, -68.8, _off, -63.2, -58,
    ],
  ],
  airAt: [0, 30, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-75.9, -56.6, -45.4],
    [_off, -55.8, -55],
    [-74.6, -58.4, -41.4],
    [-76.8, -55, -38.6],
    [_off, -52.8, -40.7],
    [-67.7, -49.9, -75.9],
  ],
  gritHold: [
    -25.1, -36.8, -44.9, -32.8, -46.6, -46.1, //
    _off, -29.5, -28.8, -41.3, _off,
  ],
);

/// A growl on fixed formants over a soft low, then at once the square.
const _noiseHead = MixUpTone(
  pushMs: 6.5,
  firstMs: 17.5,
  driveAt: [0, 6, 30, 86, 89, 372],
  drive: [1.2, 0.2, 0.54, 0.86, 2.33, 2.17],
  lean: [0, 0.1, 0, -0.14, 0.12, 0.07],
  knee: 0.99,
  under: 0.79,
  gritAt: [2, 40, 84, 90, 150, 176, 186, 230, 262, 276, 284, 372],
  grit: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [
      -22.6, -20.3, -24.8, -30.4, -36.8, -39.3, //
      -30.9, -12.6, -14.7, -14, -23, -52.6,
    ],
    [
      -35.4, -32.1, -26.3, -29.7, -40.6, -45.1, //
      -25.4, -34.3, -33.9, -27.5, -32.6, -53.9,
    ],
    [
      -31, -24.6, -31.7, -34.3, -29.6, _off, //
      -23.4, -21.9, -21.7, -28.9, -15.1, -47.3,
    ],
    [
      -33.6, -40.5, -31.1, -45.8, -43.6, -74.5, //
      -24.6, -15.4, -42.8, -22.1, -17.1, -67.8,
    ],
    [
      -52.9, -49.4, -63.3, _off, -49.6, -26.5, //
      -28.9, -46, _off, -59.2, -77.2, -75.6,
    ],
  ],
  airAt: [0, 30, 372],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-28.4, -42.3, -47],
    [-54.9, -50.7, -55.3],
    [-41.9, -42.6, -36.7],
    [-48.8, -47.1, -32.7],
    [-78, -41.8, _off],
    [_off, -41.1, -73.9],
  ],
  growlHold: -8,
  formants: [
    (1001, 0.19, -24.4),
    (713, 0.08, -28.5),
    (468, 0.15, -25.8),
    (305, 0.19, -25.4),
    (117, 0.92, -28),
    (2363, 0.06, -33.7),
    (1134, 0.34, -40.8),
  ],
  growlAt: [0, 3, 86, 89, 176, 188, 262, 276, 284, 372],
  growl: [6, 3.5, 4, -29.1, -7.6, 0.7, 6, 5.1, -45.3, -10.6],
);

/// The square an octave up, rounder, with the same short head.
const _stab = MixUpTone(
  pushMs: 5,
  firstMs: 8.2,
  driveAt: [0, 6, 14, 22, 30, 60, 186],
  drive: [2.43, 0.05, 0.55, 1.06, 1.26, 1.21, 1.23],
  lean: [-1, -0.64, 0.72, -0.22, 0.12, -0.01, -0.04],
  knee: 0.87,
  under: 0.82,
  gritAt: [2, 8, 16, 23, 28, 40, 48, 110, 186],
  grit: [
    [_off, -76, _off, _off, -21.7, -29.7, _off, -32.4, -31.9],
    [-4.8, -18.1, -30.6, -11.5, -77.7, -39.7, -30.2, -26, -22.9],
    [_off, -57.6, -35.7, -12.6, -23.3, -23.6, -19.6, -24.9, -35.1],
    [_off, -13.5, -20.2, -23.4, -35.6, -34.8, _off, -36.5, -47.2],
    [_off, _off, _off, -77.8, _off, _off, _off, -48.8, -51.5],
    [-53.5, -15.9, _off, -26.9, -50.1, -41.4, -42.6, -43.6, -31.6],
    [_off, _off, _off, -76.3, _off, -50.8, _off, _off, _off],
    [_off, _off, _off, _off, -76.3, _off, _off, _off, _off],
    [-37.9, -39.4, -28, -51.3, -45.7, -39.7, -37.2, -41.4, -37.4],
    [-31.3, -39, -28.7, -37.6, -44.1, -31.6, -52.5, -44.5, -39.6],
    [-32.4, _off, -61.6, _off, -76.8, _off, -46.9, -48.2, -65.4],
  ],
  atHz: 82.4,
);

/// The growl an octave up over nearly nothing, then a soft tone.
const _noiseOctave = MixUpTone(
  pushMs: 4.5,
  firstMs: 8.6,
  driveAt: [0, 6, 30, 86, 90, 186],
  drive: [0.05, 0.05, 0.16, 0.35, 1.07, 0.74],
  lean: [-0.1, 0.1, 0.13, 0.29, 0.27, 0.06],
  knee: 0.41,
  under: 0.73,
  gritAt: [2, 40, 84, 90, 150, 186],
  grit: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-33.2, -25.6, -39.2, -33.2, -37.2, -32],
    [-29.8, -30.5, -25.2, -30, -68.8, -30],
    [-36.7, -32.5, -36.6, _off, -54.4, -24.8],
    [-32.1, -33.2, -28.9, _off, -35.5, -32],
    [-41, -47.2, _off, -24, -44.1, _off],
  ],
  airAt: [0, 30, 186],
  air: [
    [_off],
    [_off],
    [_off],
    [_off],
    [_off],
    [-34.9, -22.9, -42],
    [-53, -45.7, -77],
    [-37.4, -39.6, -40.6],
    [-46.2, -44.6, -52],
    [-68.1, _off, -33.3],
    [_off, -31.3, _off],
  ],
  formants: [
    (1043, 0.09, -21.8),
    (715, 0.06, -23.1),
    (509, 0.47, -28.4),
    (274, 0.43, -23.5),
    (142, 0.77, -32),
    (2412, 0.06, -41),
    (1506, 0.43, -36.4),
  ],
  growlAt: [0, 3, 86, 90, 186],
  growl: [-2.7, -1.4, -1.5, -4.5, -11.2],
  atHz: 82.4,
);

/// Another tone of the same kick: its noise tilted (dB added to the lowest
/// band and to the highest, straight between) or moved by whole bands, its
/// formants and its crack
/// moved too. The low wave stays what it is.
MixUpTone _other(
  MixUpTone t, {
  double lows = 0,
  double highs = 0,
  double formantBy = 1,
  double? crackHz,
  double crackBy = 1,
  int bands = 0,
}) {
  final last = mixUpBands.length - 1;
  // Whole bands up or down first: each takes the level of the one it was.
  List<List<double>> moved(List<List<double>> g) => [
    for (var b = 0; b < g.length; b++)
      b - bands < 0 || b - bands > last
          ? (bands > 0 ? const [_off] : g[last])
          : g[b - bands],
  ];
  List<List<double>> tilt(List<List<double>> g) => [
    for (final (b, row) in g.indexed)
      [
        for (final v in row)
          v <= -80 ? v : v + lows + (highs - lows) * b / last,
      ],
  ];
  return MixUpTone(
    warpMs: t.warpMs,
    fallAt: t.fallAt,
    fall: t.fall,
    turn: t.turn,
    firstMs: t.firstMs,
    pushMs: t.pushMs,
    driveAt: t.driveAt,
    drive: t.drive,
    lean: t.lean,
    knee: t.knee,
    under: t.under,
    gritAt: t.gritAt,
    grit: tilt(moved(t.grit)),
    airAt: t.airAt,
    air: tilt(t.air),
    gritHold: t.gritHold.isEmpty
        ? const []
        : [
            for (final row in tilt(
              moved([
                for (final v in t.gritHold) [v],
              ]),
            ))
              row.first,
          ],
    airHold: t.airHold,
    driveHold: t.driveHold,
    growlHold: t.growlHold,
    formants: [
      for (final (hz, wide, db) in t.formants) (hz * formantBy, wide, db),
    ],
    growlAt: t.growlAt,
    growl: t.growl,
    crackHz: crackHz ?? t.crackHz,
    crackQ: t.crackQ,
    crackAt: t.crackAt,
    crack: [for (final c in t.crack) c * crackBy],
    topHz: t.topHz,
    wide: t.wide,
    atHz: t.atHz,
  );
}

final _longSweepDeep = _other(
  _longSweep,
  crackHz: 520,
  crackBy: 0.9,
  highs: -10,
);
final _squareCrackleSharp = _other(_squareCrackle, bands: 2, highs: 4);
final _squareOffbeatDeep = _other(
  _squareOffbeat,
  bands: -1,
  lows: 5,
  highs: -4,
);
final _noiseHeadLow = _other(_noiseHead, formantBy: 0.72, highs: -4);

// ---- the strikes

/// The lowest note of the home octave: from C#1 up to C2, where a square is
/// felt and still has a pitch.
const _lowest = 34.65;

/// The lowest middle of the rough swell: it swings an octave to both sides,
/// so its middle is kept lower than a note would be.
const _swellLowest = 30.87;

double _note(BeatStrike s) =>
    foldHome(s.homeHz, lowest: _lowest) * math.exp(s.interval * math.ln2 / 12);

/// ms up to the next hit.
double _room(BeatStrike s) => s.cut.beats * s.beat * 1000;

/// Whether [s] is a stab of a bar where the sound changes: an octave up and
/// not held. (They stand a whole beat apart and are cut after half of one, so
/// the next hit does not tell.)
bool _stabs8(BeatStrike s) => s.interval >= 10 && !s.held;

/// Short hits stand between gaps, and so do those on another note: theirs is
/// a whole knock.
double _knock(BeatStrike s) =>
    !s.held && (s.cut.beats < 1 || s.interval != 0) ? 1.3 : 0;

/// A square that stands higher is played rounder, or it would only buzz.
double _rounder(BeatStrike s) =>
    1 - 0.5 * ((s.interval - 4) / 8).clamp(0.0, 1.0);

Float32List _strikeSwell(BeatStrike s) {
  s.check();
  if (_stabs8(s)) return _strikeStab(s);
  final hz = _note(s), room = _room(s);
  final by =
      foldHome(s.homeHz, lowest: _swellLowest) *
      math.exp(s.interval * math.ln2 / 12) /
      hz /
      41.2;
  // Before a close hit there is no time to swell: these are its two short
  // forms, which fill up at once and are over before the next one.
  if (!s.held && s.cut.beats <= 1 / 4) {
    return strikeMixUp(
      s,
      _swellRoll,
      hz: hz,
      seed: 11,
      squeeze: math.max(0.35, room / 94),
      wander: (u) => _along(_rollMs, _rollHz, u) * by,
    );
  }
  if (!s.held && s.cut.beats < 1) {
    return strikeMixUp(
      s,
      _swellHalf,
      hz: hz,
      seed: 11,
      squeeze: room / 187.5,
      wander: (u) => _along(_gateMs, _gateHz, u) * by,
    );
  }
  final late = s.variation % 3 == 1;
  return strikeMixUp(
    s,
    [_swellEarly, _swellLate, _swellTame][s.variation % 3],
    hz: hz,
    seed: 1,
    levelDb: const [-0.3, 0.0, -0.8][s.variation % 3],
    wander: (u) =>
        _along(_wanderMs, late ? _wanderLateHz : _wanderHz, u % 375) * by,
  );
}

Float32List _strikeRound(BeatStrike s) => _stabs8(s)
    ? _strikeStab(s)
    : strikeMixUp(
        s,
        [_roundDark, _roundBright, _roundRough][s.variation % 3],
        hz: _note(s),
        levelDb: const [-0.8, -0.7, 0.0][s.variation % 3],
        driveBy: _rounder(s),
        squeeze: math.min(1, _room(s) / 120),
      );

Float32List _strikeSweep(BeatStrike s) => _stabs8(s)
    ? _strikeStab(s)
    : strikeMixUp(
        s,
        s.variation.isOdd ? _longSweepDeep : _longSweep,
        hz: _note(s),
        levelDb: s.variation.isOdd ? -0.4 : 0,
        driveBy: _rounder(s),
        // In a roll the fall is quicker, so that every hit gets to its low.
        squeeze: math.min(1, math.max(0.25, _room(s) / 185)),
      );

Float32List _strikeCrackle(BeatStrike s) =>
    _strikeSquare(s, s.variation.isOdd ? _squareCrackleSharp : _squareCrackle);

Float32List _strikeOffbeat(BeatStrike s) =>
    _strikeSquare(s, s.variation.isOdd ? _squareOffbeatDeep : _squareOffbeat);

/// A square; as a short hit an octave up it is the stab of the switch bars.
Float32List _strikeSquare(BeatStrike s, MixUpTone tone) {
  final stab = _stabs8(s);
  return strikeMixUp(
    s,
    stab ? _stab : tone,
    hz: _note(s),
    driveBy: stab ? 1 : _rounder(s),
    knock: _knock(s),
  );
}

Float32List _strikeStab(BeatStrike s) => strikeMixUp(
  s,
  s.interval >= 5 ? _stab : _squareOffbeat,
  hz: _note(s),
  knock: 1.3,
);

Float32List _strikeHead(BeatStrike s) {
  // The head and the square after it share the room there is.
  final squeeze = math.min(1.0, 0.47 * _room(s) / 88);
  if (_stabs8(s)) {
    return strikeMixUp(
      s,
      _noiseOctave,
      hz: _note(s),
      squeeze: squeeze,
      knock: 1.3,
    );
  }
  return strikeMixUp(
    s,
    s.variation.isOdd ? _noiseHeadLow : _noiseHead,
    hz: _note(s),
    driveBy: _rounder(s),
    squeeze: squeeze,
    knock: _knock(s),
  );
}

Float32List _strikeOctave(BeatStrike s) => strikeMixUp(
  s,
  _noiseOctave,
  hz: _note(s),
  squeeze: math.min(1.0, 0.47 * _room(s) / 88),
  knock: 1.3,
);

/// The way of the break's low note: kick beats, and its pitch over the note.
const _dropAt = <double>[
  0, 0.02, 0.035, 0.05, 0.07, 0.27, 0.53, 0.8, 1.07, //
  1.33, 1.87, 2.67, 3.47, 4.53,
];
const _dropBy = <double>[
  3.6, 3.2, 2.5, 2.13, 2.04, 1.84, 1.72, 1.6, 1.5, //
  1.41, 1.29, 1.14, 1.05, 1,
];
const _dropLevelAt = <double>[0, 0.67, 1.07, 1.87, 2.67, 4.27, 5.33, 6.67, 8];
const _dropLevel = <double>[1, 1, 0.92, 0.75, 0.6, 0.39, 0.27, 0.16, 0];

/// The long low note that opens a break: nearly a sine that sinks onto the
/// note over four kick beats and is gone after eight.
Float32List _strikeBreakDrop(BeatStrike s) {
  s.check();
  final n = s.frames, sr = s.sr, hz = _note(s);
  final mid = Float64List(n), side = Float64List(n);
  final noise = KickNoise(41 + s.take);
  final band = _Biquad.band(900, 0.6, sr.toDouble());
  var turn = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sr, beats = t / s.beat;
    final p = 2 * math.pi * turn;
    // A little of the second and third wave, so that it is also heard on
    // small speakers.
    final wave = math.sin(p) - 0.16 * math.cos(2 * p) + 0.035 * math.sin(3 * p);
    final tick = band.run(noise.next()) * 1.6 * math.exp(-t / 0.004);
    // It opens over its first three waves: a push and not a knock.
    final open = 0.25 + 0.75 * math.min(1.0, t / 0.03);
    mid[i] = open * wave * _along(_dropLevelAt, _dropLevel, beats) + tick;
    turn += hz * _along(_dropAt, _dropBy, beats) / sr;
    turn -= turn.floorToDouble();
  }
  // It ends by itself; cut earlier, it needs a soft end.
  return finishStrike(mid, side, sr, close: math.min(0.03, s.sec / 4));
}

StrikeFn? mixUpBreakDrop = _strikeBreakDrop;

// ---- the rhythms

const _b = 24;

/// Four on the floor, which is what the style plays unless it plays a fill.
final _plain = bar16([0, 4, 8, 12]);
const _stop = <KickStep>[];

/// One last kick, a beat long, and the song alone after it.
const _oneHit = [KickStep(0, beats: 1)];

/// The last beat of the bar left out.
const _lastOff = [KickStep(0), KickStep(_b), KickStep(2 * _b, beats: 1)];

List<KickStep> _then(List<num> at, List<KickStep> more) => [
  ...bar16(at),
  ...more,
];

/// Four short ones a third up on the last two beats.
List<KickStep> _eighths(int rise, {double beats = 0.375}) => _then(
  [0, 4],
  [
    for (var i = 0; i < 4; i++)
      KickStep(2 * _b + i * 12, rise: rise, beats: beats),
  ],
);

/// A long one over the last two beats.
List<KickStep> _long(KickBend bend) =>
    _then([0, 4], [KickStep(2 * _b, beats: 2, held: true, bend: bend)]);

List<KickStep> _stabs(List<int> rises) => [
  for (final (i, r) in rises.indexed) KickStep(i * _b, rise: r, beats: 0.5),
];

const _dive = [
  KickStep(0, beats: 2, held: true, bend: KickBend.dive),
  KickStep(2 * _b, beats: 2, held: true, bend: KickBend.diveOn),
];

/// The four of [_plain] in another tone of the kick.
List<KickStep> _plainIn(int variation) => [
  for (var i = 0; i < 4; i++) KickStep(i * _b, variation: variation),
];

/// A roll of four on the last beat, softer than the beat itself.
final _roll = _then(
  [0, 4, 8],
  [for (var i = 0; i < 4; i++) KickStep(3 * _b + i * 6, gain: 0.45)],
);

final _swellGrooves = [
  KickGroove(
    'swell_script',
    [
      // It comes in late at first and a little earlier later on.
      _plainIn(1), _roll, _plain, bar16([0, 4, 8, 12, 14]), //
      _plain, bar16([0, 4, 8, 10, 12, 14]), _plain, _plain,
    ],
    smallFills: [
      _stop,
      _stop,
      _oneHit,
      bar16([0, 4, 8, 10, 12, 14]),
    ],
    bigFills: [
      _stop,
      _stop,
      _oneHit,
      bar16([0, 4, 8, 10, 12, 14]),
    ],
  ),
  KickGroove(
    'swell_answer',
    [
      _plain,
      bar16([0, 4, 8, 12, 14]),
      _plain,
      _roll,
    ],
    smallFills: [_stop, _lastOff, _roll],
    bigFills: [_stop, _stop, _oneHit],
  ),
  KickGroove(
    'swell_push',
    [
      _plain,
      bar16([0, 4, 8, 10, 12, 14]),
    ],
    smallFills: [_stop, _roll, _oneHit],
    bigFills: [_stop, _lastOff, _oneHit],
  ),
];

final _roundGrooves = [
  KickGroove(
    'round_script',
    [
      _plain, _plain, _plain, _lastOff, //
      // It gets its edge back half way through.
      _plainIn(1), _plainIn(1), _plainIn(1), _plainIn(1),
    ],
    smallFills: [_stop, _stop, _lastOff, _oneHit],
    bigFills: [_stop, _stop, _oneHit],
  ),
  KickGroove(
    'round_steps',
    [
      _plain,
      _plain,
      _plain,
      bar16([0, 4, 8, 12, 14]),
    ],
    smallFills: [
      _stop,
      _lastOff,
      bar16([0, 4, 8, 10, 12]),
    ],
    bigFills: [_stop, _oneHit, _lastOff],
  ),
];

final _sweepGrooves = [
  KickGroove(
    'sweep_script',
    [
      _plain, bar16([0, 4, 8, 12, 14]), //
      _plain, bar16([0, 2, 4, 8, 10, 12]), //
      _plain, bar16([0, 4, 8, 12, 14]), //
      _plain, _plain,
    ],
    smallFills: [
      _stabs([12, 12, 3, 3]), _stop, //
      bar16([0, 2, 4, 8, 10, 12, 14]), _stabs([12, 12, 12, 12]),
    ],
    bigFills: [
      _stop,
      _stabs([12, 12, 3, 3]),
      _oneHit,
    ],
  ),
  KickGroove(
    'sweep_gallop',
    [
      _plain,
      bar16([0, 4, 6, 8, 12]),
      _plain,
      bar16([0, 4, 6, 8, 12, 14]),
    ],
    smallFills: [
      _stop,
      _stabs([12, 12, 3, 3]),
      bar16([0, 4, 8, 10, 12, 14]),
    ],
    bigFills: [
      _stop,
      _oneHit,
      _stabs([12, 12, 12, 12]),
    ],
  ),
];

/// The three squares share one script, as they share one body.
List<KickGroove> _squareGrooves(String id) => [
  KickGroove(
    '${id}_script',
    [
      _plain, _long(KickBend.up), //
      _plain, _eighths(3), //
      _plain, _long(KickBend.upDown), //
      _plain, _plain,
    ],
    smallFills: [
      _stabs([12, 12, 3, 3]),
      _dive,
      _stop,
      _eighths(3),
    ],
    bigFills: [_dive, _dive, _stop, _oneHit],
  ),
  KickGroove(
    '${id}_answer',
    [
      _plain, _eighths(0), //
      _plain, _long(KickBend.upDown), //
    ],
    smallFills: [
      _stop,
      _stabs([12, 12, 12, 12]),
      _long(KickBend.up),
    ],
    bigFills: [
      _dive,
      _stop,
      _stabs([12, 12, 3, 3]),
    ],
  ),
  KickGroove(
    '${id}_straight',
    [
      _plain, bar16([0, 4, 8, 12, 14]), //
      _plain, _long(KickBend.none), //
    ],
    smallFills: [_stop, _eighths(3), _long(KickBend.up)],
    bigFills: [_stop, _dive, _oneHit],
  ),
];

final _stabGrooves = [
  KickGroove(
    'stabs_pairs',
    [
      _stabs([12, 12, 3, 3]),
    ],
    smallFills: [
      _stop,
      _oneHit,
      _stabs([12, 12, 0, 0]),
    ],
    bigFills: [_stop, _oneHit, _dive],
  ),
  KickGroove(
    'stabs_high',
    [
      _stabs([12, 12, 12, 12]),
      _stabs([12, 12, 3, 3]),
    ],
    smallFills: [
      _stop,
      _oneHit,
      _stabs([3, 3, 0, 0]),
    ],
    bigFills: [_stop, _oneHit, _dive],
  ),
];

final _octaveGrooves = [
  KickGroove(
    'octave_four',
    [
      _stabs([12, 12, 12, 12]),
    ],
    smallFills: [
      _stop,
      _oneHit,
      _stabs([12, 12, 3, 3]),
    ],
    bigFills: [
      _stop,
      _oneHit,
      _stabs([12, 12, 0, 0]),
    ],
  ),
  KickGroove(
    'octave_pairs',
    [
      _stabs([12, 12, 12, 12]),
      _stabs([12, 12, 3, 3]),
    ],
    smallFills: [
      _stop,
      _oneHit,
      _stabs([12, 12, 12, 12]),
    ],
    bigFills: [
      _stop,
      _oneHit,
      _stabs([12, 12, 0, 0]),
    ],
  ),
];

// ---- which song it suits

const _bpm = (120.0, 205.0);

/// 1 at the tempos the style plays, less far away from them.
double _tempo(SongFacts f) {
  final off = f.kickBpm < 150
      ? 150 - f.kickBpm
      : f.kickBpm > 175
      ? f.kickBpm - 175
      : 0.0;
  return (1 - off / 45).clamp(0.0, 1.0);
}

double _fit(SongFacts f, double v) => (v * _tempo(f)).clamp(0.0, 1.0);

/// 0 to 1: how low the song's note stands in the home octave.
double _low(SongFacts f) =>
    1 - math.log(foldHome(f.homeHz, lowest: _lowest) / _lowest) / math.ln2;

const _keepsRinging = KickLen(most: 2, rest: 1, tap: 1, fill: 0.7);
const _short = KickLen(most: 0.5, rest: 0.5, tap: 0.5, fill: 0.9);

/// The numbers of the squares: they stand alone, with next to nothing of the
/// song between two of them.
const _squareMix = KickMixRule(
  leadDb: 11.5,
  midDb: 17,
  corrMaxDb: 12,
  duckStay: 0.85,
  masterDb: 2,
  roomDb: 3,
  overDb: 2,
);

final List<KickFlavor> mixUpFlavors = [
  KickFlavor(
    id: 'mixup_swell',
    label: 'Rough swell',
    help: 'Air first, then a rough low that swells up to the next kick.',
    bpm: _bpm,
    // It has no note of its own: best where the bass line is hard to tell
    // and the song is full.
    fit: (f) =>
        _fit(f, 0.52 + 0.4 * f.energy * (1 - f.bassClarity) + 0.12 * f.energy),
    strike: _strikeSwell,
    lowest: _lowest,
    variations: 3,
    len: const KickLen(most: 1, rest: 1, tap: 1, fill: 0.7),
    mix: const KickMixRule(
      leadDb: 11.5,
      midDb: 17,
      corrMaxDb: 12,
      duckStay: 0.5,
      masterDb: 2,
      overDb: 1,
    ),
    grooves: _swellGrooves,
    hardness: 0.5,
  ),
  KickFlavor(
    id: 'mixup_round',
    label: 'Round sweep',
    help: 'A round, dark kick that falls onto the note and leaves room.',
    bpm: _bpm,
    // The only one with room for music over it: for songs that sing.
    fit: (f) => _fit(
      f,
      0.37 + 0.35 * f.vocals + 0.15 * f.bassClarity + 0.12 * (1 - f.energy),
    ),
    strike: _strikeRound,
    lowest: _lowest,
    variations: 3,
    len: _keepsRinging,
    mix: const KickMixRule(
      leadDb: 11.5,
      midDb: 17,
      corrMaxDb: 12,
      duckStay: 0.3,
      masterDb: 2,
    ),
    grooves: _roundGrooves,
    gainDb: -2.5,
    hardness: 0.25,
  ),
  KickFlavor(
    id: 'mixup_sweep',
    label: 'Long sweep',
    help: 'A clean, long fall with a sharp crack in every wave.',
    bpm: _bpm,
    // A clear note under a clear bass line.
    fit: (f) => _fit(f, 0.53 + 0.27 * f.bassClarity + 0.1 * f.brightness),
    strike: _strikeSweep,
    lowest: _lowest,
    variations: 2,
    len: _keepsRinging,
    mix: const KickMixRule(
      leadDb: 11.5,
      midDb: 17,
      corrMaxDb: 12,
      duckStay: 0.75,
      masterDb: 2,
      roomDb: 3,
      overDb: 2,
    ),
    grooves: _sweepGrooves,
    gainDb: -2.4,
    hardness: 0.6,
  ),
  KickFlavor(
    id: 'mixup_crackle',
    label: 'Square crackle',
    help: 'A hard, square low with crackle that grows up to the next kick.',
    bpm: _bpm,
    fit: (f) => _fit(
      f,
      0.5 + 0.28 * f.energy + (f.minor ? 0.06 : 0) + 0.08 * (1 - f.vocals),
    ),
    strike: _strikeCrackle,
    lowest: _lowest,
    variations: 2,
    len: _keepsRinging,
    mix: _squareMix,
    grooves: _squareGrooves('crackle'),
    gainDb: -0.9,
    hardness: 0.9,
  ),
  KickFlavor(
    id: 'mixup_head',
    label: 'Noise head',
    help: 'A growling head that snaps into a hard, square low.',
    bpm: _bpm,
    // Its growl needs a bright song around it, or it stands out alone.
    fit: (f) => _fit(
      f,
      0.46 + 0.34 * f.brightness + (f.minor ? 0.06 : 0) + 0.05 * f.energy,
    ),
    strike: _strikeHead,
    lowest: _lowest,
    variations: 2,
    len: _keepsRinging,
    mix: _squareMix,
    grooves: _squareGrooves('head'),
    gainDb: -0.8,
    hardness: 0.8,
  ),
  KickFlavor(
    id: 'mixup_offbeat',
    label: 'Square off-beat',
    help: 'A hard, square low with one burst of grit between two kicks.',
    bpm: _bpm,
    // The barest one: the lower the note, the better it carries alone.
    fit: (f) =>
        _fit(f, 0.48 + 0.24 * _low(f) + 0.15 * f.energy + 0.1 * (1 - f.vocals)),
    strike: _strikeOffbeat,
    lowest: _lowest,
    variations: 2,
    len: _keepsRinging,
    mix: _squareMix,
    grooves: _squareGrooves('offbeat'),
    gainDb: -1.2,
    hardness: 1,
  ),
  KickFlavor(
    id: 'mixup_stabs',
    label: 'Stabs',
    help: 'Short, round hits for the bar where the sound changes.',
    bpm: _bpm,
    // Only for the switch bars: it never leads a song.
    fit: (f) => 0,
    strike: _strikeStab,
    lowest: _lowest,
    len: _short,
    mix: _squareMix,
    grooves: _stabGrooves,
    gainDb: -1.9,
    hardness: 0.6,
  ),
  KickFlavor(
    id: 'mixup_octave',
    label: 'Noise octave',
    help: 'A short growl an octave up, for the bar where the sound changes.',
    bpm: _bpm,
    fit: (f) => 0,
    strike: _strikeOctave,
    lowest: _lowest,
    len: _short,
    mix: _squareMix,
    grooves: _octaveGrooves,
    gainDb: -0.8,
    hardness: 0.5,
  ),
];

/// The one that came after them.
final snarlKick = KickFlavor(
  id: _snarl,
  label: 'Snarl',
  help: 'A hard punch, then a nasal growl that opens up between two kicks.',
  bpm: _bpm,
  fit: (f) => _fit(f, 0.5 + 0.3 * f.energy + (f.minor ? 0.06 : 0)),
  strike: strikeSnarl,
  lowest: _lowest,
  variations: snarlTones.length,
  len: _keepsRinging,
  mix: _squareMix,
  grooves: _squareGrooves('snarl'),
  gainDb: -2,
  hardness: 0.85,
);

// ---- the order of the sounds

const _swell = 'mixup_swell', _round = 'mixup_round', _sweep = 'mixup_sweep';
const _crackle = 'mixup_crackle', _head = 'mixup_head';
const _offbeat = 'mixup_offbeat', _snarl = 'mixup_snarl';

final _stabBars = [
  _stabs([12, 12, 3, 3]),
  _stabs([12, 12, 12, 12]),
  _stabs([12, 12, 7, 7]),
  _stabs([12, 3, 12, 0]),
];
const _diveBars = [
  _dive,
  [
    KickStep(0),
    KickStep(_b),
    KickStep(2 * _b, beats: 2, held: true, bend: KickBend.dive),
  ],
];

KickPlan _plan(
  String id,
  String label,
  String help,
  List<List<KickBlock>> drops,
) => KickPlan(id, label, help, drops, stabs: _stabBars, dives: _diveBars);

/// The order the snarling kick comes in: a different one goes before or after it
/// in every drop.
final snarlPlan = _plan(
  'mixup_snarling',
  'Snarl',
  'The nasal, snarling kick takes turns with a different one in every drop.',
  const [
    [KickBlock(_round), KickBlock(_snarl, end: BlockEnd.stabs)],
    [
      KickBlock(_sweep, end: BlockEnd.stabs),
      KickBlock(_snarl, end: BlockEnd.dive),
    ],
    [
      KickBlock(_snarl, end: BlockEnd.stabs),
      KickBlock(_swell, end: BlockEnd.stabs),
      KickBlock(_crackle, end: BlockEnd.dive),
    ],
  ],
);

/// Rough or round first, squares last, and never the same sound twice in a
/// row: not where a drop goes round again either.
final List<KickPlan> mixUpPlans = [
  _plan(
    'mixup_story',
    'Rough to square',
    'Rough, then round, then clean, then hard squares. A long song starts '
        'over.',
    const [
      [KickBlock(_swell), KickBlock(_round)],
      [
        KickBlock(_sweep, end: BlockEnd.stabs),
        KickBlock(_crackle, end: BlockEnd.dive),
      ],
      [
        KickBlock(_swell, end: BlockEnd.stabs),
        KickBlock(_head, end: BlockEnd.stabs),
        KickBlock(_offbeat, end: BlockEnd.dive),
      ],
    ],
  ),
  _plan(
    'mixup_round_first',
    'Round to rough',
    'Opens round and musical, then brings in rougher kicks and squares.',
    const [
      [KickBlock(_round), KickBlock(_sweep), KickBlock(_swell)],
      [
        KickBlock(_round, end: BlockEnd.stabs),
        KickBlock(_offbeat, end: BlockEnd.dive),
      ],
      [
        KickBlock(_sweep, end: BlockEnd.stabs),
        KickBlock(_head),
        KickBlock(_crackle, end: BlockEnd.dive),
      ],
    ],
  ),
  _plan(
    'mixup_two_faces',
    'Two faces',
    'Two sounds take turns in every drop, and the pair changes.',
    const [
      [KickBlock(_swell), KickBlock(_sweep, end: BlockEnd.stabs)],
      [
        KickBlock(_round, end: BlockEnd.stabs),
        KickBlock(_crackle, end: BlockEnd.dive),
      ],
      [
        KickBlock(_head, end: BlockEnd.stabs),
        KickBlock(_offbeat, end: BlockEnd.dive),
      ],
    ],
  ),
  _plan(
    'mixup_growl',
    'Growl in the middle',
    'The growling kick comes in early, with clean sounds and squares '
        'around it.',
    const [
      [
        KickBlock(_swell, end: BlockEnd.stabs),
        KickBlock(_head),
        KickBlock(_sweep),
      ],
      [
        KickBlock(_round, end: BlockEnd.stabs),
        KickBlock(_head, end: BlockEnd.dive),
        KickBlock(_offbeat),
      ],
      [
        KickBlock(_sweep, end: BlockEnd.stabs),
        KickBlock(_crackle, end: BlockEnd.dive),
      ],
    ],
  ),
  _plan(
    'mixup_all',
    'All of them',
    'All six sounds are in it. Short drops only get to the first of them.',
    const [
      [
        KickBlock(_swell),
        KickBlock(_round, end: BlockEnd.stabs),
        KickBlock(_crackle, end: BlockEnd.dive),
      ],
      [
        KickBlock(_sweep, end: BlockEnd.stabs),
        KickBlock(_head, end: BlockEnd.stabs),
        KickBlock(_offbeat, end: BlockEnd.dive),
      ],
      [
        KickBlock(_round),
        KickBlock(_swell, end: BlockEnd.stabs),
        KickBlock(_head, end: BlockEnd.stabs),
        KickBlock(_crackle, end: BlockEnd.dive),
      ],
    ],
  ),
  _plan(
    'mixup_clean_start',
    'Clean start',
    'Begins with the clean sweep and lets the rough one break it up.',
    const [
      [
        KickBlock(_sweep),
        KickBlock(_swell, end: BlockEnd.stabs),
        KickBlock(_offbeat, end: BlockEnd.dive),
      ],
      [
        KickBlock(_swell, end: BlockEnd.stabs),
        KickBlock(_crackle, end: BlockEnd.dive),
      ],
      [
        KickBlock(_round),
        KickBlock(_sweep, end: BlockEnd.stabs),
        KickBlock(_head, end: BlockEnd.dive),
      ],
    ],
  ),
];
