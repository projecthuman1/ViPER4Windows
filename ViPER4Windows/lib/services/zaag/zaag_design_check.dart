// Whether a kick of the user's is a good one, by measuring it: every kick that
// luck or magic made is checked before anybody hears it, and the sign over the
// kick says what is wrong with one made by hand.
//
// All of it is measured against the kick it starts from, so that a kick of the
// app as it is always passes. (No Flutter in here: the tools run it too.)

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_design.dart';
import 'zaag_design_kick.dart';
import 'zaag_move.dart';

/// What can be wrong with a kick.
enum KickFault {
  /// Less low than its base has, on the first beat or in its short hits.
  thin('The low is thin. Fix it'),

  /// The low of a long one swells up and down.
  pumps('The low is not steady. Fix it'),

  /// It can't be brought to the level of its base.
  level('It is not as loud as the others. Fix it'),

  /// More than one attack at the hit, or too many strokes in a drawn beat.
  attacks('There is more than one hit in it. Fix it'),

  /// Clicks, or too much on top.
  sharp('Very sharp. Soften it'),

  /// Its short hits leave no air.
  air('Its short hits run together. Fix it');

  /// What the sign says; a click on it repairs the kick ([repairKick]).
  final String sign;
  const KickFault(this.sign);
}

/// The tempo and the note a kick is tried on: kick beats per minute, and Hz in
/// any octave.
typedef KickAt = ({double bpm, double homeHz});

/// Where no song is open.
const KickAt kUsualAt = (bpm: 170, homeHz: 46.25);

/// What came out of [checkKick].
class KickCheck {
  /// By how much each limit is passed, in the unit of that limit, the worst
  /// first; empty: a good kick.
  final Map<KickFault, double> faults;

  /// The [KickDesign.loud] that brings it to the level of its base. Every
  /// limit is measured with this one, whatever the design says.
  final double loud;
  const KickCheck({this.faults = const {}, this.loud = 0});

  bool get good => faults.isEmpty;
  KickFault? get worst => faults.keys.firstOrNull;

  /// What the sign over the kick says.
  String get sign => worst?.sign ?? 'Solid kick';

  /// How far it is from a good one: of several that fail, the least is taken.
  double get miss => faults.values.fold(0, (s, x) => s + x);
}

/// How far a kick may go from its base. (Set by what the kicks of the app and
/// 10 000 thrown ones measure.)
abstract final class KickLimit {
  /// The low of the first beat under the base's, and that of a short hit under
  /// a whole kick, dB.
  static const low = 1.0, shortLow = 5.0;

  /// How far the low of a held beat may swing, dB, or as far as the base's own
  /// and this much more.
  static const swing = 1.5, swingMore = 0.3;

  /// How far from the level of its base it may stay, dB, and its peak.
  static const level = 1.0, peak = 0.89;

  /// A rise of the metal that counts as an attack of its own, dB, in the first
  /// [hitSec], heard over one wave of the low (within one it always opens and
  /// shuts); for how long the low may be gone meanwhile, and in how many strokes
  /// a drawn beat may come.
  static const rise = 6.0, hitSec = 0.08, lowGapSec = 0.010;
  static const strokes = 4;

  /// How much further a click may stand over what is around it than in the base,
  /// dB, and how far in any kick (as in the middle one of the app).
  static const click = 1.0, clickOf = 5.0;

  /// How much more there may be over 4 kHz than in the base, dB (what the hit
  /// adds comes on top), and up to where nothing is too sharp whatever the base
  /// has: as sharp as the sharper ones of the app are, dB against its level.
  static const top = 2.0, topOf = -3.5;

  /// How far under its peak a short hit must be where its air starts, dB.
  static const air = 26.0;
}

/// The air a hit of [len] seconds leaves before the next one, seconds.
double airOf(double len) => math.min(0.012, 0.16 * len);

/// Strikes [design] as [at] asks, whole, held and short, and measures it
/// against its base. The same design gives the same answer.
///
/// It takes up to a few tenths of a second: not for the isolate that draws.
KickCheck checkKick(KickDesign design, {KickAt at = kUsualAt, int sr = 44100}) {
  if (design.loud != 0) design = design.copyWith(loud: 0);
  final beat = 60 / at.bpm;
  final hz = baseNoteHz(design.base, at.homeHz);
  final shorts = _shortCuts(design);
  final faults = <KickFault, double>{};
  void over(KickFault f, double by) {
    if (by > 1e-6) faults[f] = math.max(faults[f] ?? 0, by);
  }

  final form = _Form.of(design, beat);
  final was = _base(design, form, at, sr);
  final now = design.isNeutral
      ? was.sound
      : _Sound(
          _strike(design, form, beat, at.homeHz, sr, raw: was.raw),
          form,
          beat,
          hz,
          sr,
          drawn: design.canGallop && design.move.any((m) => m.isDrawn),
        );
  // Its level, as far as its peak lets it.
  final want = was.sound.level - now.level;
  final room = _db(math.max(KickLimit.peak, was.sound.peak)) - _db(now.peak);
  final loud = (math.min(want, room) * 1000 + 1e-6).floorToDouble() / 1000;
  over(KickFault.level, want - loud - KickLimit.level);

  over(KickFault.thin, was.sound.low - now.low - loud - KickLimit.low);
  over(
    KickFault.pumps,
    now.swing -
        math.max(KickLimit.swing, was.sound.swing + KickLimit.swingMore),
  );
  over(
    KickFault.attacks,
    (now.attacks - math.max(1, was.sound.attacks)).toDouble(),
  );
  over(KickFault.attacks, (now.strokes - KickLimit.strokes).toDouble());
  over(
    KickFault.attacks,
    (now.lowGone - math.max(KickLimit.lowGapSec, was.sound.lowGone + 0.002)) *
        200,
  );
  over(
    KickFault.sharp,
    now.click - math.max(was.sound.click + KickLimit.click, KickLimit.clickOf),
  );
  over(
    KickFault.sharp,
    now.top +
        loud -
        math.max(
          was.sound.top + KickLimit.top,
          was.sound.level + KickLimit.topOf,
        ) -
        math.max(0, design.hitDb),
  );
  // Its short hits.
  for (final cut in shorts) {
    final f = _Form.short(cut, beat);
    final b = _base(design, f, at, sr);
    final x = design.isNeutral
        ? b.sound
        : _Sound(
            _strike(design, f, beat, at.homeHz, sr, raw: b.raw),
            f,
            beat,
            hz,
            sr,
          );
    final whole = design.isNeutral ? was.sound : now;
    over(KickFault.thin, whole.steadyLow - x.low - KickLimit.shortLow);
    over(KickFault.air, x.tail - math.max(b.sound.tail + 1, -KickLimit.air));
  }
  final sorted = faults.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return KickCheck(
    faults: Map.fromEntries(sorted),
    loud: loud == 0 ? 0 : loud.clamp(-24, 24).toDouble(),
  );
}

/// How far apart two kicks are to the ear, dB: how much its low, its middle,
/// its metal and its top differ on average, the one that differs most. (Each
/// in twelve parts of its beats, down to where nobody hears it any more.)
/// Under about [kHeard] it is the same kick.
double heardApart(
  KickDesign a,
  KickDesign b, {
  KickAt at = kUsualAt,
  int sr = 44100,
}) {
  final x = _bandsOf(a, at, sr), y = _bandsOf(b, at, sr);
  final n = math.min(x.first.length, y.first.length);
  var most = [...x, ...y].expand((v) => v).fold(-200.0, math.max);
  most -= 40;
  var far = 0.0;
  for (var i = 0; i < x.length; i++) {
    final top = math.max(most, [...x[i], ...y[i]].fold(-200.0, math.max) - 20);
    var s = 0.0;
    for (var j = 0; j < n; j++) {
      s += (math.max(top, x[i][j]) - math.max(top, y[i][j])).abs();
    }
    far = math.max(far, s / n);
  }
  return far;
}

/// See [heardApart].
const kHeard = 0.3;

/// The level of the low, the middle, the metal and the top of [k] in every
/// twelfth of its beats (two at most), dB.
List<List<double>> _bandsOf(KickDesign k, KickAt at, int sr) {
  final beat = 60 / at.bpm, form = _Form.of(k, beat);
  final x = _strike(k, form, beat, at.homeHz, sr);
  final n = x.length ~/ 2, mid = Float64List(n);
  for (var i = 0; i < n; i++) {
    mid[i] = (x[2 * i] + x[2 * i + 1]) / 2;
  }
  final low = _pass(_pass(mid, 130, sr, high: false), 130, sr, high: false);
  final metal = _pass(mid, 700, sr), top = _pass(metal, 3000, sr);
  final middle = _pass(_pass(mid, 130, sr), 700, sr, high: false);
  final step = beat * sr / 12, parts = math.min(24, n ~/ step);
  return [
    for (final b in [low, middle, metal, top])
      [
        for (var j = 0; j < parts; j++)
          10 *
              math.log(
                _power(b, (j * step).round(), ((j + 1) * step).round()) + 1e-12,
              ) /
              math.ln10,
      ],
  ];
}

/// The short hits [k] is played in: its own length, and those of its rhythm.
Set<KickCut> _shortCuts(KickDesign k) => {
  if (k.beats < 0.5) KickCut.quarter,
  ...switch (k.rhythm) {
    KickRhythm.ttt => const [KickCut.quarter, KickCut.sixth],
    KickRhythm.speedUp => const [KickCut.third, KickCut.sixth],
    _ => const <KickCut>[],
  },
};

/// One way a kick is struck.
class _Form {
  final double sec;
  final KickCut cut;
  final bool held;
  final String key;
  const _Form(this.sec, this.cut, this.held, this.key);

  /// The one that is most of it: held (never more than four beats of it: the
  /// gallops go round), or as short as it is.
  static _Form of(KickDesign k, double beat) {
    if (!k.canGallop) return whole(beat);
    final n = k.beats.clamp(2, 4).toDouble();
    return _Form(n * beat + 0.08, KickCut.double, true, 'h$n');
  }

  static _Form whole(double beat) => _Form(beat, KickCut.whole, false, 'w');

  static _Form short(KickCut cut, double beat) {
    final len = cut.beats * beat;
    return _Form(len - airOf(len), cut, false, cut.name);
  }
}

double _db(double x) => 20 * math.log(math.max(1e-9, x)) / math.ln10;

Float32List _strike(
  KickDesign design,
  _Form f,
  double beat,
  double homeHz,
  int sr, {
  Float32List? raw,
}) {
  BeatStrike s(double sec) => BeatStrike(
    homeHz: homeHz,
    beat: beat,
    sec: sec,
    sr: sr,
    cut: f.cut,
    held: f.held,
  );
  // (What strikeDesign does, with the strike of the base used again.)
  if (raw == null || movesInRecipe(design.base)) {
    return strikeDesign(design, s(f.sec));
  }
  return shapeKick(
    raw,
    design,
    beat: beat,
    hz: baseNoteHz(design.base, homeHz),
    frames: s(f.sec).frames,
    sr: sr,
    held: f.held,
  );
}

/// A base as it was struck and measured last; the last few are kept, since the
/// dice stay near one kick.
final Map<String, ({Float32List raw, _Sound sound})> _bases = {};

({Float32List raw, _Sound sound}) _base(
  KickDesign design,
  _Form f,
  KickAt at,
  int sr,
) {
  final base = design.base, calm = design.calm;
  final driven = design.driven;
  final key = '$calm|$driven|$base|${f.key}|${at.bpm}|${at.homeHz}|$sr';
  final got = _bases.remove(key);
  if (got != null) return _bases[key] = got;
  final beat = 60 / at.bpm;
  final raw = strikeRaw(
    KickDesign(id: 'base', base: base, calm: calm, driven: driven),
    BeatStrike(
      homeHz: at.homeHz,
      beat: beat,
      sec: f.sec + kShapeAhead,
      sr: sr,
      cut: f.cut,
      held: f.held,
    ),
  );
  final hz = baseNoteHz(base, at.homeHz);
  final plain = strikeBase(
    base,
    BeatStrike(
      homeHz: at.homeHz,
      beat: beat,
      sec: f.sec,
      sr: sr,
      cut: f.cut,
      held: f.held,
      calm: calm,
      driven: driven,
    ),
  );
  while (_bases.length >= 32) {
    _bases.remove(_bases.keys.first);
  }
  return _bases[key] = (raw: raw, sound: _Sound(plain, f, beat, hz, sr));
}

/// What is measured of one strike, all in dB unless it says otherwise.
class _Sound {
  /// To the ear, over its louder half (a gallop does not make it quieter).
  late final double level;

  /// Its peak, 0 to 1.
  late final double peak;

  /// The low of the first beat, and from .15 to .65 of it.
  late final double low, steadyLow;

  /// How far the low moves within a held beat.
  late final double swing;

  /// How often the metal rises at the hit, and for how long the low is gone
  /// there, seconds.
  late final int attacks;
  late final double lowGone;

  /// The most strokes in one beat of a drawn gallop.
  late final int strokes;

  /// The loudest millisecond over 4 kHz, and how far it is over the loudest
  /// twelve in a row.
  late final double top, click;

  /// Its very end against its peak.
  late final double tail;

  _Sound(
    Float32List x,
    _Form form,
    double beat,
    double hz,
    int sr, {
    bool drawn = false,
  }) {
    final n = x.length ~/ 2;
    final mid = Float64List(n), side = Float64List(n);
    var pk = 0.0;
    for (var i = 0; i < n; i++) {
      final l = x[2 * i], r = x[2 * i + 1];
      mid[i] = (l + r) / 2;
      side[i] = (l - r) / 2;
      pk = math.max(pk, math.max(l.abs(), r.abs()));
    }
    peak = pk;
    int at(double sec) => (sec * sr).round().clamp(0, n);

    // The level: weighted as the ear does, the louder half of 40 ms pieces.
    final a = _ear(mid, sr), b = _ear(side, sr);
    final piece = math.max(1, (0.04 * sr).round()), powers = <double>[];
    for (var i = 0; i + piece <= n || i == 0; i += piece) {
      final to = math.min(n, i + piece);
      powers.add((_power(a, i, to) + _power(b, i, to)));
    }
    powers.sort((x, y) => y.compareTo(x));
    final half = powers.take((powers.length + 1) ~/ 2);
    level =
        10 *
        math.log(half.fold(1e-12, (s, p) => s + p) / half.length) /
        math.ln10;

    // The low.
    final lo = _pass(_pass(mid, 130, sr, high: false), 130, sr, high: false);
    double lowOf(double from, double to) =>
        10 * math.log(_power(lo, at(from), at(to)) + 1e-12) / math.ln10;
    final first = math.min(beat, n / sr);
    low = lowOf(0, first);
    steadyLow = lowOf(0.15 * beat, math.min(0.65 * beat, n / sr));
    swing = form.held ? _swing(lo, beat, hz, sr) : 0;
    var gone = 0.0, most = 0.0;
    final win = math.max(1, (sr / hz).round());
    // (A fall starts far over the note: it is a part of the low.)
    final deep = _pass(_pass(mid, 300, sr, high: false), 300, sr, high: false);
    final ref = _power(deep, 0, at(math.min(0.2, first)));
    for (var t = 0.01; t < math.min(0.12, n / sr - win / sr); t += 0.002) {
      final i = at(t);
      // (15 dB under the rest of it.)
      if (_power(deep, i, i + win) < 0.03 * ref) {
        gone += 0.002;
        most = math.max(most, gone);
      } else {
        gone = 0;
      }
    }
    lowGone = most;

    // The metal.
    final metal = _pass(mid, 700, sr);
    attacks = _rises(
      metal,
      0,
      at(KickLimit.hitSec),
      sr,
      1 / hz,
      KickLimit.rise,
    );
    var beats = 0;
    if (drawn) {
      for (var q = 1; at((q + 1) * beat) < n; q++) {
        beats = math.max(
          beats,
          _rises(
            metal,
            at(q * beat - 0.004),
            at((q + 1) * beat - 0.004),
            sr,
            0.010,
            10,
          ),
        );
      }
    }
    strokes = beats;
    final hiss = _pass(_pass(mid, 4000, sr), 4000, sr);
    final ms = math.max(1, sr ~/ 1000);
    var one = 0.0, all = 0.0;
    final each = <double>[
      for (var i = 0; i + ms <= n; i += ms) _power(hiss, i, i + ms),
    ];
    for (var i = 0; i < each.length; i++) {
      one = math.max(one, each[i]);
      var s = 0.0;
      final to = math.min(each.length, i + 12);
      for (var j = i; j < to; j++) {
        s += each[j];
      }
      all = math.max(all, s / 12);
    }
    top = 10 * math.log(one + 1e-12) / math.ln10;
    click = 10 * math.log((one + 1e-12) / (all + 1e-12)) / math.ln10;
    tail =
        10 * math.log(_power(mid, n - math.min(n, 4), n) + 1e-12) / math.ln10 -
        _db(pk);
  }
}

double _power(Float64List x, int from, int to) {
  if (to > x.length) to = x.length;
  if (to <= from) return 0;
  var s = 0.0;
  for (var i = from; i < to; i++) {
    s += x[i] * x[i];
  }
  return s / (to - from);
}

/// Second order, over [hz] or ([high] off) under it.
Float64List _pass(Float64List x, double hz, int sr, {bool high = true}) {
  final w = 2 * math.pi * hz / sr, c = math.cos(w);
  final al = math.sin(w) / math.sqrt2, a0 = 1 + al;
  final b1 = (high ? -1 - c : 1 - c) / a0, b0 = b1.abs() / 2;
  return _run(x, b0, b1, b0, -2 * c / a0, (1 - al) / a0);
}

Float64List _run(
  Float64List x,
  double b0,
  double b1,
  double b2,
  double a1,
  double a2,
) {
  final y = Float64List(x.length);
  var z1 = 0.0, z2 = 0.0;
  for (var i = 0; i < x.length; i++) {
    final v = x[i], o = b0 * v + z1;
    z1 = b1 * v - a1 * o + z2;
    z2 = b2 * v - a2 * o;
    y[i] = o;
  }
  return y;
}

/// As loud as the ear hears it: less under 60 Hz, more over 2 kHz.
Float64List _ear(Float64List x, int sr) {
  var k = math.tan(math.pi * 1681.97 / sr);
  final vh = math.pow(10, 3.99984 / 20).toDouble();
  final vb = math.pow(vh, 0.4996667).toDouble();
  var q = 0.7071752, a0 = 1 + k / q + k * k;
  final y = _run(
    x,
    (vh + vb * k / q + k * k) / a0,
    2 * (k * k - vh) / a0,
    (vh - vb * k / q + k * k) / a0,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  );
  k = math.tan(math.pi * 38.1355 / sr);
  q = 0.500327;
  a0 = 1 + k / q + k * k;
  return _run(
    y,
    1 / a0,
    -2 / a0,
    1 / a0,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  );
}

/// How far the low note [hz] of the held [lo] swings over the 24 steps of a
/// beat, all its beats but the first laid over each other, dB.
double _swing(Float64List lo, double beat, double hz, int sr) {
  // (Every eighth sample is enough of it.)
  const step = 8;
  final rate = sr / step, m = lo.length ~/ step;
  final wide = (3 * rate / hz).round();
  final beats = ((m - wide / 2) / rate / beat + 0.02).floor();
  if (beats < 2) return 0;
  var lowest = double.infinity, highest = 0.0;
  for (var s = 0; s < kMoveSteps; s++) {
    var p = 0.0;
    for (var q = 1; q < beats; q++) {
      final from =
          ((q + (s + 0.5) / kMoveSteps) * beat * rate).round() - wide ~/ 2;
      var re = 0.0, im = 0.0, w0 = 0.0;
      for (var k = 0; k < wide; k++) {
        final i = from + k;
        if (i < 0 || i >= m) continue;
        final w = 0.5 - 0.5 * math.cos(2 * math.pi * k / wide);
        final ph = 2 * math.pi * hz * i / rate, v = lo[i * step] * w;
        re += v * math.cos(ph);
        im += v * math.sin(ph);
        w0 += w;
      }
      if (w0 > 0) p += (re * re + im * im) / (w0 * w0);
    }
    lowest = math.min(lowest, p);
    highest = math.max(highest, p);
  }
  return 10 * math.log((highest + 1e-12) / (lowest + 1e-12)) / math.ln10;
}

/// How often [x] comes up by [rise] dB between two samples, heard in pieces of
/// [win] seconds.
int _rises(Float64List x, int from, int to, int sr, double win, double rise) {
  final w = math.max(1, (win * sr).round()), hop = math.max(1, w ~/ 6);
  var count = 0, up = false;
  var least = 0.0, most = 0.0, first = true;
  for (var i = from; i < to; i += hop) {
    final v = 10 * math.log(_power(x, i, i + w) + 1e-7) / math.ln10;
    if (first) {
      // (What starts loud has started.)
      first = false;
      least = most = v;
      up = true;
      count = 1;
      continue;
    }
    if (up) {
      most = math.max(most, v);
      if (v < most - rise) {
        up = false;
        least = v;
      }
    } else {
      least = math.min(least, v);
      if (v > least + rise) {
        up = true;
        most = v;
        count++;
      }
    }
  }
  return count;
}

/// [design] with as little changed as makes it a good one, and with its
/// [KickDesign.loud] set; the parts in [stays] are left alone. The best that
/// was found where none is good. (Its id and name stay.)
KickDesign repairKick(
  KickDesign design, {
  KickAt at = kUsualAt,
  Set<KickStay> stays = const {},
  int sr = 44100,
}) {
  final hit = !stays.contains(KickStay.hit);
  final metal = !stays.contains(KickStay.metal);
  final low = !stays.contains(KickStay.low);
  final gallops = !stays.contains(KickStay.gallops);
  final length = !stays.contains(KickStay.length);
  var k = design, best = design;
  var bestLoud = 0.0, least = double.infinity;
  // [k], and whether it is a good one.
  KickCheck tried(KickDesign x) {
    final c = checkKick(x, at: at, sr: sr);
    if (c.miss < least) {
      least = c.miss;
      best = x;
      bestLoud = c.loud;
    }
    return c;
  }

  // What is wrong, a step at a time.
  for (var i = 0; i < 6; i++) {
    final c = tried(k);
    if (c.good) return k.copyWith(loud: c.loud);
    final was = k.sound;
    for (final MapEntry(key: fault, value: by) in c.faults.entries) {
      switch (fault) {
        case KickFault.thin:
          if (low && k.lowDb < KickRange.lowDb.$2) {
            k = k.copyWith(lowDb: k.lowDb + math.max(0.3, by + 0.1));
          } else {
            k = k.copyWith(
              metalDb: metal ? _toZero(k.metalDb, by + 0.5, up: true) : null,
              dirt: metal ? _toZero(k.dirt, 0.2) : null,
              hitDb: hit ? _toZero(k.hitDb, by, up: true) : null,
            );
          }
          // (Fast hits of a kick that has no low in them.)
          if (i >= 3 && length && _shortCuts(k).isNotEmpty) {
            k = k.copyWith(
              rhythmId: KickRhythm.straight.id,
              beats: math.max(0.5, k.beats),
            );
          }
        case KickFault.pumps:
          k = k.copyWith(
            fall: low ? k.fall * 0.6 : null,
            fallMs: low ? _toward(k.fallMs, 40, 0.5) : null,
            depth: gallops ? k.depth * 0.75 : null,
            dirt: metal ? k.dirt * 0.7 : null,
          );
        case KickFault.level:
          k = k.copyWith(
            hitDb: hit ? _toZero(k.hitDb, by + 0.5) : null,
            lowDb: low ? _toZero(k.lowDb, by + 0.3, up: true) : null,
            metalDb: metal ? _toZero(k.metalDb, by + 0.5) : null,
            bright: metal ? k.bright * 0.7 : null,
          );
        case KickFault.attacks:
          k = k.copyWith(
            hitDb: hit ? k.hitDb * 0.6 : null,
            hitMs: hit && k.hitMs != null
                ? _toward(k.hitMs!, KickRange.hitMs.$3, 0.5)
                : k.hitMs,
            fall: low ? k.fall * 0.6 : null,
            dirt: metal ? k.dirt * 0.7 : null,
            move: gallops && k.move.any((m) => m.isDrawn)
                ? [for (final m in k.move) _calmer(m)]
                : null,
          );
        case KickFault.sharp:
          k = k.copyWith(
            bright: metal && k.bright > 0
                ? math.max(0, k.bright - 0.1 - by / 12)
                : null,
            metalDb: metal ? _toZero(k.metalDb, by / 2, up: true) : null,
            dirt: metal ? k.dirt * 0.85 : null,
            hitDb: hit ? _toZero(k.hitDb, by / 2, up: true) : null,
            ticks: gallops && k.ticks != null ? k.ticks! * 0.7 : k.ticks,
          );
        case KickFault.air:
          if (length) k = k.copyWith(rhythmId: KickRhythm.straight.id);
          if (metal) k = k.copyWith(dirt: k.dirt * 0.5);
      }
    }
    if (k.sound == was) break;
  }
  // Else everything that may goes back to what the kick was.
  for (final much in const [0.6, 0.3, 0.0]) {
    final x = design.copyWith(
      hitDb: hit ? design.hitDb * much : null,
      lowDb: low ? design.lowDb * much : null,
      fall: low ? design.fall * much : null,
      metalDb: metal ? design.metalDb * much : null,
      bright: metal ? design.bright * much : null,
      dirt: metal ? design.dirt * much : null,
      depth: gallops ? design.depth * (0.4 + 0.6 * much) : null,
      ticks: gallops && much == 0 ? null : design.ticks,
      rhythmId: length ? KickRhythm.straight.id : null,
      beats: length ? math.max(0.5, design.beats) : null,
      move: gallops && much < 0.5
          ? [for (final m in design.move) _calmer(m)]
          : null,
    );
    if (tried(x).good) break;
    if (much == 0 && gallops) tried(x.copyWith(move: const [BeatMove.own]));
  }
  return best.copyWith(loud: bestLoud);
}

double _toward(double x, double to, double much) => x + (to - x) * much;

/// [x] with [by] less of it, never past nothing; [up]: only one over nothing.
double _toZero(double x, double by, {bool up = false}) => x > 0
    ? math.max(0, x - by)
    : up
    ? x
    : math.min(0, x + by);

/// A drawn beat without its finest steps.
BeatMove _calmer(BeatMove m) => m.steps == null
    ? m
    : BeatMove.drawn([
        for (var i = 0; i < kMoveSteps; i++)
          (m.steps![(i - 1) % kMoveSteps] +
                  2 * m.steps![i] +
                  m.steps![(i + 1) % kMoveSteps]) /
              4,
      ]);
