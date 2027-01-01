// Long kicks: a kick that keeps ringing on its note for several beats, its
// own growl in time with the kicks. Two halves: the sound ([loopKick]:
// a recorded kick that holds, for as long as asked) and where a take plays
// them ([planLongKicks]: two bars of the style's kicks answered by two held,
// in some of the drops).

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_design_registry.dart' show styleTitle;
import 'zaag_figures.dart';
import 'zaag_high.dart';
import 'zaag_kick_voice.dart';
import 'zaag_melody.dart' show KickMelody;
import 'zaag_render.dart'
    show
        KickHit,
        KickKind,
        KickPattern,
        Randomize,
        Section,
        Structure,
        ZaagOptions,
        kChokeFade,
        kickTailHz;
import 'zaag_script.dart';
import 'zaag_style_voice.dart' show kHighStyle;

/// Whether an edit plays long kicks (see [planLongKicks]).
enum LongKicks {
  auto('Auto'),
  off('Off'),
  always('Always');

  final String label;
  const LongKicks(this.label);
}

/// How often a long kick growls (its recording's own growl, see [loopKick]).
enum HoldGrowl {
  /// Once per kick beat.
  beat('Growl on the beat'),

  /// Twice per kick beat.
  half('Double growl'),

  /// Three times per kick beat.
  triplet('Triplet growl');

  final String label;
  const HoldGrowl(this.label);
}

/// How a long kick ends.
enum HoldEnd {
  /// Stops dead.
  cut('Hard cut'),

  /// The low end fades out over the last beats, the growl stays.
  fade('Fade'),

  /// Falls off its note over the last beat and a half.
  dive('Dive'),

  /// Its last half beat (a whole one of a long kick over three) breaks into
  /// fast pulses, two turns of its note each.
  stutter('Stutters out');

  final String label;
  const HoldEnd(this.label);
}

/// Ways to cut a long kick into pieces, like a DJ chopping it up.
enum ChopStyle {
  halves('In two', 'Struck again halfway'),
  beats('On every beat', 'Struck again on every beat'),
  stutter('Stutter', 'Fast re-hits, two per beat'),
  gate('On / off', 'Half a beat on, half a beat of silence'),
  swing('3-3-2 bounce', 'Pieces of three, three and two 16ths'),
  build('Speeds up', 'Pieces that get shorter and shorter'),
  tail('Long, then chops', 'Held for the first half, stuttered after');

  final String label;
  final String help;
  const ChopStyle(this.label, this.help);
}

/// The pieces a kick of [beats] beats is chopped into with [style]: where
/// each starts and how long it rings, in beats from the kick's start, on
/// the 16th grid, in order, none past the kick's end. A gap between two
/// pieces is silence. Empty when the kick is too short to chop.
List<({double at, double len})> chopPieces(ChopStyle style, double beats) {
  const q = 0.25;
  final total = (beats / q).round() * q;
  if (total < 1) return const [];
  final out = <({double at, double len})>[];
  void fill(double from, double to, double piece, {double? on}) {
    for (var t = from; t < to - 1e-9; t += piece) {
      out.add((at: t, len: math.min(on ?? piece, to - t)));
    }
  }

  double grid(double x) => math.max(q, (x / q).round() * q);
  switch (style) {
    case ChopStyle.halves:
      final half = grid(total / 2);
      fill(0, half, half);
      fill(half, total, total - half);
    case ChopStyle.beats:
      fill(0, total, total >= 2 ? 1 : 0.5);
    case ChopStyle.stutter:
      fill(0, total, 0.5);
    case ChopStyle.gate:
      fill(0, total, 1, on: 0.5);
    case ChopStyle.swing:
      var t = 0.0;
      for (var i = 0; t < total - 1e-9; i++) {
        final len = math.min(i % 3 == 2 ? 0.5 : 0.75, total - t);
        out.add((at: t, len: len));
        t += len;
      }
    case ChopStyle.build:
      // Half of what is left, every time.
      var t = 0.0;
      while (t < total - 1e-9) {
        final left = total - t;
        final l = left <= q ? left : math.min(left, grid(left / 2));
        out.add((at: t, len: l));
        t += l;
      }
    case ChopStyle.tail:
      final half = grid(total / 2);
      fill(0, half, half);
      fill(half, total, 0.5);
  }
  return out;
}

/// The fade at the end of a long kick, seconds: long enough that a 40 Hz
/// sub stops without a click.
const kHoldFade = 0.012;

/// The longest hold the editor makes of a kick, song beats (two bars).
const kMaxHoldBeats = 8.0;

/// The longest there is: the planner holds one note over up to four bars
/// of a fast song (see [_holdPart]).
const kLongestHoldBeats = 16.0;

/// What makes a kick a long one ([KickHit.hold]).
class KickHold {
  /// Its length in song beats (so it holds at any tempo).
  final double beats;

  /// Kick beats per song beat: the growl moves with the kicks.
  final double k;
  final HoldGrowl growl;
  final HoldEnd end;

  /// Seconds per song beat, set by the planner; not saved.
  final double beatSec;

  /// The synth that sings in it (see [strikeHigh]), and the overtone of the
  /// kick's note it sings (0: one near its home).
  final HighTone high;
  final double at;

  /// A step of a rhythm that is made of long kicks ([KickLen.longHolds]), and
  /// not one that was put in among its kicks.
  final bool own;
  const KickHold(
    this.beats, {
    this.k = 1,
    this.growl = HoldGrowl.beat,
    this.end = HoldEnd.cut,
    this.beatSec = 0.5,
    this.high = HighTone.none,
    this.at = 0,
    this.own = false,
  });

  /// Seconds it rings.
  double get len => beats * beatSec;

  /// Seconds per kick beat.
  double get kickBeat => beatSec / k;

  KickHold copyWith({
    double? beats,
    double? beatSec,
    HoldGrowl? growl,
    HoldEnd? end,
    HighTone? high,
    double? at,
    bool? own,
  }) => KickHold(
    beats ?? this.beats,
    k: k,
    growl: growl ?? this.growl,
    end: end ?? this.end,
    beatSec: beatSec ?? this.beatSec,
    high: high ?? this.high,
    at: at ?? this.at,
    own: own ?? this.own,
  );

  List<num> toJson() => [
    beats,
    k,
    growl.index,
    end.index,
    if (high != HighTone.none || own) ...[high.index, at],
    if (own) 1,
  ];

  /// null when [j] (four numbers, six with a synth, seven for one of a
  /// rhythm's [own]) isn't a hold.
  static KickHold? fromJson(List<Object?> j) {
    if (j.length < 4 || j.any((v) => v is! num || !v.isFinite)) return null;
    final beats = (j[0] as num).toDouble(), k = (j[1] as num).toDouble();
    if (beats <= 0 || k <= 0) return null;
    T named<T>(List<T> v, Object? i) {
      final n = (i as num).toInt();
      return n >= 0 && n < v.length ? v[n] : v.first;
    }

    return KickHold(
      math.min(beats, kLongestHoldBeats),
      k: k.clamp(0.25, 4.0),
      growl: named(HoldGrowl.values, j[2]),
      end: named(HoldEnd.values, j[3]),
      high: j.length > 4 ? named(HighTone.values, j[4]) : HighTone.none,
      at: j.length > 5 ? (j[5] as num).toDouble().clamp(0.0, 64.0) : 0,
      own: j.length > 6 && j[6] == 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KickHold &&
      other.beats == beats &&
      other.k == k &&
      other.growl == growl &&
      other.end == end &&
      other.beatSec == beatSec &&
      other.high == high &&
      other.at == at &&
      other.own == own;

  @override
  int get hashCode => Object.hash(beats, k, growl, end, beatSec, high, at, own);
}

// ------------------------------------------------------------- the sound

/// How long (frames) [kick]'s tail holds [hz] at (nearly) its full level:
/// its level there in steps of 20 ms, up to the first one 4 dB under its
/// loudest.
int heldFrames(Float32List kick, int sr, double hz) {
  final frames = kick.length ~/ 2;
  final step = sr ~/ 50, win = (2 * sr / hz).round();
  final w = 2 * math.pi * hz / sr;
  final level = <double>[];
  for (var at = 0; at + win <= frames; at += step) {
    var re = 0.0, im = 0.0;
    for (var i = 0; i < win; i++) {
      final g = 0.5 - 0.5 * math.cos(2 * math.pi * i / win);
      final x = (kick[2 * (at + i)] + kick[2 * (at + i) + 1]) * 0.5 * g;
      re += x * math.cos(w * i);
      im += x * math.sin(w * i);
    }
    level.add(math.sqrt(re * re + im * im) / win);
  }
  if (level.isEmpty) return 0;
  final top = level.reduce(math.max);
  if (top <= 0) return 0;
  final first = level.indexWhere((v) => v >= 0.63 * top);
  var last = first;
  while (last + 1 < level.length && level[last + 1] >= 0.63 * top) {
    last++;
  }
  return math.min(frames, last * step + win);
}

/// The shortest tail (s) that makes a kick a long one of its own: it is
/// held as it is (see [loopKick]); a shorter one is struck
/// again on the beat ([restrikeKick]).
const kOwnHold = 0.7;

/// How often a held tail growls, seconds (null: it doesn't, or not evenly):
/// the beat in the level of its top, a cycle at a time, from 0.25 s in.
double? growlPeriod(Float32List kick, int sr, double hz, int held) {
  final cycle = sr / hz;
  final level = <double>[];
  for (var at = 0.25 * sr; at + cycle < held; at += cycle) {
    var e = 0.0;
    for (var i = at.round(); i < at + cycle; i++) {
      // (The change from frame to frame: the top, not the sub.)
      final d = kick[2 * i] - kick[2 * i - 2];
      e += d * d;
    }
    level.add(10 * math.log(e + 1e-9) / math.ln10);
  }
  final mean = level.isEmpty
      ? 0.0
      : level.reduce((a, b) => a + b) / level.length;
  // (A growl is heard: half a dB of it at least.)
  final swing = level.fold(0.0, (s, v) => s + (v - mean) * (v - mean));
  if (swing < 0.25 * level.length) return null;
  final match = <double>[];
  final least = (0.15 * hz).ceil();
  for (var lag = least; lag <= 0.6 * hz; lag++) {
    if (level.length < 1.8 * lag) break;
    var xy = 0.0, xx = 0.0, yy = 0.0;
    for (var i = lag; i < level.length; i++) {
      final x = level[i] - mean, y = level[i - lag] - mean;
      xy += x * y;
      xx += x * x;
      yy += y * y;
    }
    match.add(xy / math.sqrt(xx * yy + 1e-9));
  }
  double? best;
  var top = 0.45;
  for (var k = 1; k + 1 < match.length; k++) {
    final a = match[k - 1], b = match[k], c = match[k + 1];
    // (A clear margin for a longer one: not two growls for one.)
    if (b < a || b < c || b <= top + (best == null ? 0 : 0.05)) continue;
    top = b;
    // Between whole cycles: the peak of the parabola through the three.
    final bend = a - 2 * b + c;
    best = (least + k + (bend < 0 ? 0.5 * (a - c) / bend : 0)) / hz;
  }
  return best;
}

/// [kick], which holds [hz] for its first [held] frames, for [len] seconds:
/// its own sound throughout, nothing filtered or made up. Its growl is put
/// on the kick beat by playing some cycles of the tail twice, or leaving
/// some out (the pitch stays); where the tail has run out, it goes on from
/// the place earlier in it whose sound is nearest.
Float32List loopKick(
  Float32List kick,
  int sr, {
  required double hz,
  required int held,
  required double len,
  required KickHold hold,
}) {
  final n = math.max(0, (len * sr).round());
  final frames = kick.length ~/ 2;
  final cycle = sr / hz;
  final fade = (4 * cycle).round();
  // Out of the kick's own last 30 ms (it may fade there).
  final end = held - (0.03 * sr).round();
  double at(int i, int c) => i < 0 || i >= frames ? 0 : kick[2 * i + c];

  // The tail's first 0.25 s (the attack) is played once, as it is.
  final start = math.min((0.25 * sr).round(), end);
  final from = end - cycle;
  final wait = growlPeriod(kick, sr, hz, held);
  // Tail seconds per second: its growls on the beat (or halves, thirds).
  var speed = 1.0;
  if (wait != null) {
    final want =
        hold.kickBeat /
        switch (hold.growl) {
          HoldGrowl.beat => 1,
          HoldGrowl.half => 2,
          HoldGrowl.triplet => 3,
        };
    speed = [
      wait / want,
      2 * wait / want,
      0.5 * wait / want,
    ].reduce((a, b) => math.log(a).abs() <= math.log(b).abs() ? a : b);
    speed = speed.clamp(0.6, 1.6);
    if ((speed - 1).abs() < 0.01) speed = 1;
  }

  // How far back it goes on from at its end.
  var back = 0.0, best = -2.0;
  for (var c = math.max(1, (0.2 * sr / cycle).ceil()); ; c++) {
    final lag = c * cycle;
    if (from - lag < start) break;
    var xy = 0.0, xx = 0.0, yy = 0.0;
    final shift = lag.round();
    for (var i = 1; i < 2 * fade && from - i > lag; i += 2) {
      final j = from.round() - i;
      final x = at(j, 0) - at(j - 1, 0);
      final y = at(j - shift, 0) - at(j - shift - 1, 0);
      xy += x * y;
      xx += x * x;
      yy += y * y;
    }
    final r = xy / math.sqrt(xx * yy + 1e-20);
    if (r > best) {
      best = r;
      back = lag;
    }
  }
  if (back == 0) back = cycle;

  // Two cycles at a time (Hann), a cycle apart: each from a whole number of
  // cycles away, so the sub runs straight through.
  final out = Float32List(2 * n);
  for (var i = 0; i < math.min(n, start + cycle.ceil()); i++) {
    final g = i <= start
        ? 1.0
        : math.max(0.0, 0.5 + 0.5 * math.cos(math.pi * (i - start) / cycle));
    out[2 * i] = at(i, 0) * g;
    out[2 * i + 1] = at(i, 1) * g;
  }
  var src = start.toDouble();
  for (var k = 1; start + (k - 1) * cycle < n; k++) {
    src += cycle * speed;
    while (src > from && src - back > 0) {
      src -= back;
    }
    final centre = start + k * cycle;
    final shift = (((src - start) / cycle).round() * cycle - k * cycle).round();
    for (
      var i = (centre - cycle).ceil();
      i < math.min(n.toDouble(), centre + cycle);
      i++
    ) {
      if (i <= start) continue;
      final g = 0.5 + 0.5 * math.cos(math.pi * (i - centre) / cycle);
      out[2 * i] += at(i + shift, 0) * g;
      out[2 * i + 1] += at(i + shift, 1) * g;
    }
  }
  return _ending(out, sr, hz, hold);
}

/// [kick] struck again on every kick beat for [len] seconds: how a kick
/// too short to hold fills a long one.
Float32List restrikeKick(
  Float32List kick,
  int sr, {
  required double hz,
  required double len,
  required KickHold hold,
}) {
  final n = math.max(0, (len * sr).round());
  final out = Float32List(2 * n);
  final fade = (0.004 * sr).round();
  for (var b = 0; b * hold.kickBeat < len - 0.03; b++) {
    final a = (b * hold.kickBeat * sr).round();
    final z = math.min(n, ((b + 1) * hold.kickBeat * sr).round());
    for (var i = a; i < math.min(z, a + kick.length ~/ 2); i++) {
      final g = math.min(1.0, (z - i) / fade);
      out[2 * i] = kick[2 * (i - a)] * g;
      out[2 * i + 1] = kick[2 * (i - a) + 1] * g;
    }
  }
  return _ending(out, sr, hz, hold);
}

/// The loudest quarter second of [x] (RMS), and its peak.
(double, double) _level(Float32List x, int sr) {
  final n = x.length ~/ 2, win = math.min(n, sr ~/ 4);
  if (n == 0) return (0, 0);
  var sum = 0.0, top = 0.0, peak = 0.0;
  for (var i = 0; i < n; i++) {
    final l = x[2 * i], r = x[2 * i + 1];
    sum += l * l + r * r;
    if (i >= win) {
      final a = x[2 * (i - win)], b = x[2 * (i - win) + 1];
      sum -= a * a + b * b;
    }
    if (i >= win - 1 && sum > top) top = sum;
    peak = math.max(peak, math.max(l.abs(), r.abs()));
  }
  return (math.sqrt(top / (2 * win)), peak);
}

/// A synthesized long kick ([synthZaagVoice]) of [frames] frames on [hz]
/// in place of [kick]: as loud as [kick]'s loudest quarter second and
/// peaking no higher, its vowel on the kick beat (or halves, thirds), with
/// the hold's ending.
Float32List voicedKick(
  Float32List kick,
  int sr,
  double hz,
  int frames,
  KickHold hold,
  LongSound sound,
) {
  final out = synthZaagVoice(
    hz: hz,
    sec: frames / sr,
    sr: sr,
    p: sound.controls,
    beat: growlBeat(hold),
  );
  return _ending(_asLoudAs(out, kick, sr), sr, hz, hold);
}

/// Seconds between a hold's growls: its kick beat, or a half or a third
/// of it.
double growlBeat(KickHold hold) =>
    hold.kickBeat /
    switch (hold.growl) {
      HoldGrowl.beat => 1,
      HoldGrowl.half => 2,
      HoldGrowl.triplet => 3,
    };

/// [out] as loud as [kick]'s loudest quarter second, peaking no higher.
Float32List _asLoudAs(Float32List out, Float32List kick, int sr) {
  final (want, wantPeak) = _level(kick, sr);
  final (has, hasPeak) = _level(out, sr);
  if (want > 0 && has > 0 && hasPeak > 0) {
    final g = math.min(want / has, wantPeak / hasPeak);
    for (var i = 0; i < out.length; i++) {
      out[i] *= g;
    }
  }
  return out;
}

/// The kick engine's own kick held on a note: ([hz], frames, seconds
/// between its growls) to the kick, null where the engine can't hold one.
typedef HeldKick = Float32List? Function(double hz, int frames, double pulse);

/// [x] with the hold's ending on it.
Float32List _ending(Float32List x, int sr, double hz, KickHold hold) {
  final n = x.length ~/ 2;
  final tail = switch (hold.end) {
    HoldEnd.cut => 0.0,
    HoldEnd.fade => math.min(2 * hold.kickBeat * sr, 0.4 * n),
    HoldEnd.dive => math.min(1.5 * hold.kickBeat * sr, 0.4 * n),
    HoldEnd.stutter => math.min(
      (hold.beats * hold.k > 3 ? 1 : 0.5) * hold.kickBeat * sr,
      0.5 * n,
    ),
  };
  if (tail <= 0) return x;
  final out = Float32List.fromList(x);
  if (hold.end == HoldEnd.stutter) {
    // On and off in turn, a turn of the note each (so no pulse cuts into
    // one), from the off; 8 ms from one to the other.
    final turn = sr / hz, edge = 0.008 * sr;
    for (var i = (n - tail).ceil(); i < n; i++) {
      final at = (i - (n - tail)) % (2 * turn);
      final off = at < turn
          ? math.min(1.0, at / edge)
          : math.max(0.0, 1 - (at - turn) / edge);
      final g = 1 - 0.85 * off * off * (3 - 2 * off);
      out[2 * i] *= g;
      out[2 * i + 1] *= g;
    }
    return out;
  }
  var pos = n - tail;
  for (var i = (n - tail).ceil(); i < n; i++) {
    final u = (i - (n - tail)) / tail;
    final double g;
    if (hold.end == HoldEnd.fade) {
      g = math.pow(10, -18 * u / 20).toDouble();
      pos = i.toDouble();
    } else {
      g = math.pow(10, -9 * u * u / 20).toDouble();
      pos += math.max(28 / hz, math.pow(2, -10 * u * u / 12).toDouble());
    }
    final j = math.min(n - 2, pos.floor()), f = (pos - j).clamp(0.0, 1.0);
    for (var c = 0; c < 2; c++) {
      out[2 * i + c] = g * (x[2 * j + c] * (1 - f) + x[2 * j + 2 + c] * f);
    }
  }
  return out;
}

/// The note a kick plays its planned hit on, Hz: [kickPc] (semitones above
/// C1, null: unknown) moved by [semis] (see kickSemis, the song's cents
/// included); with no note of its own, [notePc]
/// (from C) between D1 and C#2.
double holdHz({
  required int? kickPc,
  required double semis,
  required double notePc,
  required double cents,
}) {
  var s = kickPc != null ? kickPc + semis : notePc % 12 + cents / 100;
  if (kickPc == null && s < 1.5) s += 12;
  // Long kicks stay where a sub is felt: C1 to F2.
  while (s > 17.5) {
    s -= 12;
  }
  while (s < -0.7) {
    s += 12;
  }
  return 440 * math.pow(2, (s + 24 - 69) / 12).toDouble();
}

/// Held kicks by what they play, so a figure that repeats is made once.
class HoldCache {
  final _made = Map<Float32List, Map<String, Float32List>>.identity();

  /// [kick] held as [h] asks, for as long as it rings, on [hz] (null: the
  /// kick's own tail's note). A synthesized [sound] is played in its place,
  /// as loud as [kick] is; so is [held]'s kick for [LongSound.kick] (where
  /// it gives none, [kick] itself is held). [heldHigh]: [held] makes the
  /// ones that sing too, in place of a synth (the flavors, see [ownKicks]).
  Float32List of(
    Float32List kick,
    int sr,
    KickHit h,
    double? hz, {
    LongSound sound = LongSound.recorded,
    HeldKick? held,
    bool heldHigh = false,
  }) {
    final hold = h.hold!;
    final frames = (h.maxLen * sr).round();
    final key =
        '${hz?.toStringAsFixed(3)}|$frames|${hold.growl.name}|'
        '${hold.end.name}|${hold.kickBeat.toStringAsFixed(6)}|${sound.name}|'
        '${hold.high.name}|${hold.at.toStringAsFixed(3)}';
    return _made.putIfAbsent(kick, () => {}).putIfAbsent(key, () {
      var f = hz ?? kickTailHz(kick, sr) ?? 49;
      // (A stutter ends a bar of chops, in the octave of its other kicks: up
      // to F2, see [kickSemis].)
      while (f > (hold.end == HoldEnd.stutter ? 90 : 74)) {
        f /= 2;
      }
      // With a synth in it: one sound, whatever makes the other kicks.
      if (hold.high != HighTone.none) {
        final own = heldHigh ? held?.call(f, frames, growlBeat(hold)) : null;
        if (own != null) return _ending(_asLoudAs(own, kick, sr), sr, f, hold);
        final out = strikeHigh(
          hold.high,
          hz: f,
          beat: hold.kickBeat,
          sec: frames / sr,
          sr: sr,
          at: hold.at,
        );
        return _ending(_asLoudAs(out, kick, sr), sr, f, hold);
      }
      if (sound.synthesized) {
        return voicedKick(kick, sr, f, frames, hold, sound);
      }
      if (sound == LongSound.kick) {
        final out = held?.call(f, frames, growlBeat(hold));
        if (out != null) return _ending(_asLoudAs(out, kick, sr), sr, f, hold);
      }
      // Long enough as it is: played as it was recorded.
      if (kick.length ~/ 2 >= frames) {
        return _ending(
          Float32List.sublistView(
            kick,
            0,
            2 * math.min(frames, kick.length ~/ 2),
          ),
          sr,
          f,
          hold,
        );
      }
      final own = heldFrames(kick, sr, f);
      if (own >= kOwnHold * sr) {
        return loopKick(kick, sr, hz: f, held: own, len: h.maxLen, hold: hold);
      }
      return restrikeKick(kick, sr, hz: f, len: h.maxLen, hold: hold);
    });
  }
}

/// What [planLongKicks] knows about one kick part.
class LongPart {
  /// The beat index its first bar starts on, and its bars.
  final int b0, bars;

  /// Kick beats per song beat.
  final double k;

  /// Its level against the main style's kicks.
  final double level;
  final ZaagOptionsView o;

  /// Auto: only where the take's dice say so.
  final LongKicks mode;

  /// [mode] without the editor's own pick for the part: what the draws of
  /// the other parts go by.
  final LongKicks planned;

  /// Its first block, and the editor's count of new ideas.
  final int first, reroll;

  /// The bars (from its first) that keep their own kicks: fills, stops,
  /// openings, breakdowns, the last one.
  final Set<int> keep;

  /// The bars that end four, in [keep] only for a fill if at all: a figure
  /// or a few chops may play there instead (see zaag_figures.dart).
  final Set<int> ends;

  /// The bars of DJ mode's mixable intro or outro: plain kicks, no figures
  /// and no chops.
  final Set<int> edge;

  /// How often its long kicks sing high, and its kicks are chopped.
  final HighZaag high;
  final KickChops chops;

  /// Its kicks are made of the high zaag: every long one sings.
  final bool sings;

  /// Its own kicks are a bass line already (the tekk kick): no long ones but
  /// a high one at the end of every sixteen bars (see [_accents]).
  final bool accents;

  /// The bars of every eight its long kicks answer in.
  final List<(int, int)> answers;
  const LongPart({
    required this.b0,
    required this.bars,
    required this.k,
    required this.level,
    required this.o,
    required this.mode,
    LongKicks? planned,
    required this.first,
    required this.reroll,
    required this.keep,
    this.ends = const {},
    this.edge = const {},
    this.high = HighZaag.off,
    this.chops = KickChops.off,
    this.sings = false,
    this.accents = false,
    this.answers = kAnswerBars,
  }) : planned = planned ?? mode;

  /// Kick beats in a bar.
  int get perBar => (4 * k).round();
}

/// What of a part's style the long kicks need.
typedef ZaagOptionsView = ({
  StyleGroup group,
  bool dembow,
  double sidechain,
  double lp,

  /// Long kicks through the whole drop (the Long zaag kicks).
  bool whole,
});

/// The chance that a randomized take plays long kicks at all: always in
/// the fast, hard styles they come from (the zaag kick's own sound, held:
/// a drop of every take has it), less in the hardstyle and slow ones;
/// half the takes where the kicks play a dembow or the Latin chops (their
/// groove is the style, which the held kicks answer).
double longKickChance(ZaagOptionsView o, {required bool lots}) =>
    o.group == StyleGroup.latin || o.dembow
    ? (lots ? 0.75 : 0.5)
    : switch (o.group) {
        StyleGroup.uptempo || StyleGroup.hard || StyleGroup.rolling => 1,
        StyleGroup.hardstyle => lots ? 0.75 : 0.4,
        StyleGroup.slow => lots ? 0.6 : 0.3,
        StyleGroup.latin => 0,
      };

/// Where [LongKicks.auto] puts long kicks, as [planLongKicks] has it.
enum AutoLong {
  drops('in every drop'),
  takes('on every take'),
  some('on some takes'),

  /// In every part of the high zaag, on some takes in others.
  high('in every $kHighStyle part'),

  /// The styles whose own kick leads (tekk, and the ones with flavors), with
  /// a high zaag for an accent.
  accents('one high one every 16 bars'),

  /// The same with the high notes off.
  beat('none: the kick has its own bass'),
  none('none: nothing is randomized');

  final String label;
  const AutoLong(this.label);

  /// For what is made of [o] and the styles [mix], by turns.
  static AutoLong of(ZaagOptions o, [List<String> mix = const []]) {
    if (o.melody == KickMelody.low || _flavored(o)) return drops;
    if (o.leadsWithKick(o) &&
        (!o.switchUp || o.ownKickOf(o) != null) &&
        mix.isEmpty) {
      final open = o.tone.lowPassHz <= 0 || o.tone.lowPassHz >= kHighLeastLp;
      if (o.highZaag == HighZaag.auto) return open ? accents : beat;
      if (o.highZaag == HighZaag.off) return beat;
    }
    // (A lot of high notes asks for them, but in muffled kicks: a switch-up
    // has a part of those.)
    final lots =
        o.highNotes.everyDrop &&
        (o.tone.lowPassHz <= 0 || o.tone.lowPassHz >= kHighLeastLp);
    if (lots && !o.switchUp) return drops;
    if (o.style == kHighStyle) {
      return o.switchUp || mix.isNotEmpty ? high : drops;
    }
    // (The styles mixed in have open kicks, whatever these are.)
    if (o.highNotes.everyDrop && (o.switchUp || mix.isNotEmpty)) {
      return takes;
    }
    // (Nothing draws a take's long kicks without them; a switch-up still has
    // a part of the high zaag, with high notes.)
    if (o.randomize == Randomize.off || o.structure == Structure.off) {
      final has = o.switchUp
          ? o.highZaag != HighZaag.off
          : mix.contains(kHighStyle);
      return has ? high : none;
    }
    // (The take's draw is the main style's.)
    final chance = longKickChance((
      group: styleGroupOf(o, o),
      dembow:
          o.pattern == KickPattern.dembow || o.pattern == KickPattern.bounce,
      sidechain: o.sidechain,
      lp: o.tone.lowPassHz,
      whole: false,
    ), lots: o.randomize == Randomize.lots);
    if (chance >= 1) return takes;
    return !o.switchUp && mix.contains(kHighStyle) ? high : some;
  }

  /// [label], for a style that is made of long kicks as well.
  static String says(ZaagOptions o, [List<String> mix = const []]) {
    final auto = of(o, mix);
    return auto == beat && (o.ownKickOf(o)?.longHolds ?? false)
        ? 'no more: the style is made of them'
        : auto.label;
  }

  /// A remix made of long kicks, whatever they are set to.
  static bool _flavored(ZaagOptions o) =>
      o.melody == KickMelody.remix && o.remixFlavor.longBars != null;

  /// What the page says under the choice.
  static String help(ZaagOptions o, [List<String> mix = const []]) {
    // (A style made of long kicks leaves the ones mixed into it theirs.)
    final its = o.kickKind == KickKind.long && (o.switchUp || mix.isNotEmpty)
        ? ' of its own'
        : '';
    final always = 'Always puts them in every drop$its.';
    final long = o.ownKickOf(o)?.longHolds ?? false;
    const rest = 'Off keeps the ones it is made of.';
    return switch (of(o, mix)) {
      accents when long =>
        '${styleTitle(o.style)} is made of long kicks. Auto only adds one high zaag at '
            'the end of every 16 bars. Always adds more in every drop. $rest',
      beat when long =>
        '${styleTitle(o.style)} is made of long kicks, so Auto adds no more. Always adds '
            'more in every drop. $rest',
      drops when _flavored(o) =>
        'The remix is made of them: they play in every drop, whatever is '
            'picked here.',
      drops when o.melody == KickMelody.low =>
        'The melody these kicks play is made of them: they play in every '
            'drop unless this is Off.',
      drops || high when o.style == kHighStyle =>
        '$kHighStyle is made of them: they play in every drop$its unless '
            'this is Off.',
      drops when o.highZaag != HighZaag.lots =>
        'High notes ask for them: Auto puts them in every drop.',
      drops => 'With High notes on A lot Auto puts them in every drop.',
      accents =>
        'In ${styleTitle(o.style)} the kick has a bass of its own, so Auto only puts one '
            'high zaag at the end of every 16 bars. $always',
      beat =>
        'In ${styleTitle(o.style)} the kick has a bass of its own, so Auto puts in '
            'none. $always',
      takes => 'Auto puts them in most drops of every take; $always',
      some => 'Auto lets Randomize put them in some takes; $always',
      high => 'Auto puts them in every $kHighStyle part; $always',
      none => 'Auto needs Randomize and a Structure to put them in; $always',
    };
  }
}

/// How long a long kick of the low motion melody lasts, about, in
/// seconds: whole bars of the kick grid, the count that comes closest.
const kLowHoldSec = 3.5;

/// Puts the take's long kicks into [hits] (in place, in time order) and
/// returns where they play. [parts]: the kick parts; [dice]: the take's
/// (off: only parts set to always, on dice of their own: [fallback]).
/// Every long kick is one continuous held note (see [_holdPart]), on the
/// bars of a part that hold no fill, stop, opening or breakdown; a hold
/// never rings on over a change of chord ([chordAt], per song bar): it is
/// struck again on the new note. A part plays two bars of its own kicks,
/// then two of held ones (bars 3-4 and 7-8 of every eight).
///
/// [low]: the kicks play the low motion melody (a part made of long kicks,
/// Long zaag's, always plays them so). Long kicks are then what the drops
/// are mostly made of, in every part that may have them and on every
/// take: holds of about [kLowHoldSec] seconds, with the style's own kicks
/// in the last two bars of every eight, or with [lowBars] in those bars of
/// every eight (first, one past the last).
///
/// A part whose long kicks sing high ([LongPart.high]: every part, or at
/// least one of the take, a later one rather than the first) phrases those
/// bars in figures instead (see [_figurePart]), and some phrases of every
/// other part end on chops ([LongPart.chops], see [_chopEnds]). Where they
/// play goes into [figures]. [song]: what they know of the song.
List<Section> planLongKicks(
  List<KickHit> hits,
  List<LongPart> parts, {
  required StructureDice dice,
  required StructureDice fallback,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
  bool low = false,
  (int, int)? lowBars,
  FigureSong? song,
  List<Section>? figures,
}) {
  final spans = <Section>[];
  final made = <Section>[]; // where the figures play
  // (Not muffled kicks: they would take the high note with them.)
  bool clear(LongPart p) => p.o.lp <= 0 || p.o.lp >= kHighLeastLp;
  // (Asking for a lot of high notes is asking for the long kicks they are
  // in: every drop has them then, whatever the take draws.)
  bool wanted(LongPart p) => song != null && p.high.everyDrop && clear(p);
  final lots = parts.any(wanted);
  // One draw per take, then which of its drops plays them at least. [mode]:
  // each part's.
  ({bool has, LongPart? sure}) take(LongKicks Function(LongPart p) mode) {
    final autos = [
      for (final p in parts)
        if (p.bars >= 4 && mode(p) == LongKicks.auto) p,
    ];
    final has =
        dice.on &&
        autos.isNotEmpty &&
        dice.chance(
          DiceTag.longTake,
          0,
          longKickChance(autos.first.o, lots: dice.lots),
        );
    return (
      has: has,
      sure: has
          ? autos[(dice.unit(DiceTag.longTake, 1) * autos.length).floor()]
          : null,
    );
  }

  // As planned, and with what the editor set a part to. (With a lot of high
  // notes that moves nothing in the other parts.)
  final before = take((p) => p.planned);
  final now = lots ? before : take((p) => p.mode);
  final d = dice.on ? dice : fallback;
  // [edited]: with the editor's pick and its new ideas for the part.
  bool plays(LongPart p, {bool edited = true}) {
    final mode = edited ? p.mode : p.planned;
    final its = edited ? now : before;
    final reroll = edited ? p.reroll : 0;
    if (mode == LongKicks.off || p.bars < 4) return false;
    // (Auto: only on the take's dice, but under the low motion melody,
    // whose sound they are.)
    if (low || mode != LongKicks.auto || wanted(p)) return true;
    if (!dice.on) return false;
    // (DJ mode's mixable outro stays plain, however many the drops have.)
    if (lots && p.edge.length >= p.bars) return false;
    final u = d.unit(DiceTag.longPart, p.first * 256, reroll: reroll);
    // (The editor's "new idea" draws the part again on its own, and so does
    // its Auto for one the take's draw left out.)
    return reroll > 0 || lots && p.planned != mode
        ? u < longKickChance(p.o, lots: dice.lots)
        : its.has && (identical(p, its.sure) || u < (dice.lots ? 0.9 : 0.75));
  }

  // The part that sings high at least, a later one rather than the first:
  // each draws its own number, so a new idea for one part (or its long kicks
  // switched off) leaves the others as they are. (Not one with muffled
  // kicks, nor DJ mode's mixable intro, all plain kicks.)
  LongPart? leadOf({required bool edited}) {
    LongPart? lead;
    var most = -1.0;
    for (final (i, p) in parts.indexed) {
      if (song == null ||
          p.high == HighZaag.off ||
          p.sings ||
          !clear(p) ||
          p.edge.length >= p.bars ||
          !plays(p, edited: edited)) {
        continue;
      }
      final draw = math
          .pow(d.unit(DiceTag.highTake, 256 + p.first), 1 / (i + 1))
          .toDouble();
      if (draw > most) {
        most = draw;
        lead = p;
      }
    }
    return lead;
  }

  // (A take without long kicks of its own: one the editor gave some.)
  final lead = leadOf(edited: false) ?? leadOf(edited: true);
  bool sings(LongPart p) =>
      song != null &&
      (p.sings ||
          switch (p.high) {
            _ when !clear(p) => false,
            HighZaag.off => false,
            HighZaag.some =>
              identical(p, lead) ||
                  d.chance(
                    DiceTag.highPart,
                    p.first * 256,
                    0.4,
                    reroll: p.reroll,
                  ),
            HighZaag.ends || HighZaag.lots || HighZaag.auto => true,
          });
  var phrases = d.unit(DiceTag.highTake, 1) < 0.5 ? 0 : 2;
  for (final p in parts) {
    // (Which synth is next: counted over every part, whatever it plays.)
    final phrase = phrases;
    phrases += (p.bars / _toneBars(p)).ceil();
    if (!plays(p)) continue;
    if (p.accents) {
      final own = !sings(p)
          ? const <Section>[]
          : _accents(
              hits,
              p,
              song: song!,
              beatSec: beatSec,
              beatTime: beatTime,
              barOfBeat: barOfBeat,
              chordAt: chordAt,
              phrase: phrase,
            );
      spans.addAll(own);
      made.addAll(own);
      continue;
    }
    final at = p.first * 256;
    // A part made of long kicks (Long zaag's) holds them as the low motion
    // melody does, whatever the melody: mostly long notes. Every other
    // part answers two bars of its own kicks with two held.
    final inEight = low || p.o.whole
        ? (lowBars == null ? null : [lowBars])
        : p.answers;
    // (Where nearly all of it is held, the high note is in those long ones:
    // the figures of the high zaag are its own.)
    final sung = sings(p);
    if (sung && (p.sings || !(low || p.o.whole))) {
      final own = _figurePart(
        hits,
        p,
        dice: d,
        song: song!,
        beatSec: beatSec,
        beatTime: beatTime,
        barOfBeat: barOfBeat,
        chordAt: chordAt,
        inEight: inEight,
        phrase: phrase,
      );
      spans.addAll(own);
      made.addAll(own);
      continue;
    }
    spans.addAll(
      _holdPart(
        hits,
        p,
        u: (sub) => d.unit(DiceTag.longPart, at + sub, reroll: p.reroll),
        pick: (sub, w) =>
            d.pick(DiceTag.longPart, at + sub, w, reroll: p.reroll),
        beatSec: beatSec,
        beatTime: beatTime,
        barOfBeat: barOfBeat,
        chordAt: chordAt,
        inEight: inEight,
        sing: sung ? _singer(p, song!, d, phrase) : null,
      ),
    );
  }
  if (song != null) {
    for (final p in parts) {
      if (p.chops == KickChops.off) continue;
      made.addAll(
        _chopEnds(
          hits,
          p,
          dice: d,
          song: song,
          busy: [...spans, ...made],
          beatSec: beatSec,
          beatTime: beatTime,
          barOfBeat: barOfBeat,
          chordAt: chordAt,
        ),
      );
    }
  }
  hits.sort((x, y) => x.t.compareTo(y.t));
  figures?.addAll(made..sort((x, y) => x.start.compareTo(y.start)));
  return spans;
}

/// What the figures know of the song, for a note [step] semitones over its
/// root.
class FigureSong {
  /// How well a kick held on [step] carries bar [bar] (see [kickFit]).
  final double Function(int bar, int step) fit;

  /// Whether [step] is a note of the key bar [bar] is in.
  final bool Function(int bar, int step) inKey;

  /// The note a kick on [step] holds, Hz.
  final double Function(int step) hz;

  /// Whether the style's own kicks play [step] an octave over that (see
  /// [kickSemis]).
  final bool Function(int step) over;
  const FigureSong({
    required this.fit,
    required this.inKey,
    required this.hz,
    required this.over,
  });
}

/// Whether [h] is a chopped kick (see [FigureKick.chop]).
bool choppedKick(KickHit h) =>
    h.hold == null && h.gate > 0 && h.gateFade == kChopFade;

/// The side each of [hits] (in time order) leans to: -1 left, 1 right, 0
/// neither. Four chopped kicks or more in an even row (see
/// [FigureKick.roll]) go from side to side, the left one first; by how much:
/// [kRollSide].
List<int> rollSides(List<KickHit> hits) {
  final out = List<int>.filled(hits.length, 0);
  for (var i = 0; i < hits.length;) {
    var end = i + 1;
    if (choppedKick(hits[i])) {
      while (end < hits.length && choppedKick(hits[end])) {
        final step = hits[i + 1].t - hits[i].t;
        final now = hits[end].t - hits[end - 1].t;
        if (step <= 0 || (now - step).abs() > 0.05 * step) break;
        end++;
      }
    }
    if (end - i >= 4) {
      for (var k = i; k < end; k++) {
        out[k] = (k - i).isEven ? -1 : 1;
      }
    } else if (end - i > 1) {
      end--; // (The last of these may be the first of four.)
    }
    i = end;
  }
  return out;
}

/// The quiet side of a chopped kick that leans to the other one, sample by
/// sample: [kRollSide] of it, and all of its low end (under
/// [kRollMonoHz]).
class QuietSide {
  final double _k;
  double _low = 0;
  QuietSide(int sr) : _k = 1 - math.exp(-2 * math.pi * kRollMonoHz / sr);

  double run(double v) {
    _low += _k * (v - _low);
    return _low + kRollSide * (v - _low);
  }
}

/// The bars of a part one of its synths sings through: eight of the kick
/// grid.
int _toneBars(LongPart p) => p.perBar >= 6 ? 4 : 8;

/// A kick that rings on into a bar of another chord fits it at least so well
/// (see [kickFit]).
const kRingOnFit = 0.4;

/// The darkest kicks a part may have to sing high, their low-pass in Hz.
const kHighLeastLp = 2000.0;

/// The highest note a kick goes an octave up from, Hz (G1: over G2 it would
/// come back down, see [kickTuningWithRise]).
const kOctaveFrom = 50.5;

/// The kicks of figure [steps] that starts at song beat [from], made of the
/// kick [like] of the part [p]. [low]: in the octave of the long kicks (see
/// [KickHit.low]); else where the part's own kicks play.
List<KickHit> _figureKicks(
  List<FigureStep> steps,
  LongPart p,
  KickHit like, {
  required double from,
  required FigureSong song,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
  bool low = true,
  HighTone high = HighTone.none,
  double Function(int bar, int last, int step)? ringAt,
}) {
  final out = <KickHit>[];
  final kick = beatSec / p.k; // seconds per kick beat
  int stepAt(double at) => chordAt(barOfBeat(from + at / p.k + 1e-6));
  KickHit hit(
    double at,
    FigureKick what, {
    int? step,
    double gate = 0,
    KickHold? hold,
  }) {
    final note = step ?? stepAt(at);
    // (A note too high to go up from is struck like the others.)
    final up =
        what == FigureKick.octave &&
        song.hz(note) < kOctaveFrom &&
        (low || !song.over(note));
    return KickHit(
      beatTime(from + at / p.k),
      p.level * (what == FigureKick.octave && !up ? 1 : figureGain(what)),
      hold?.len ?? 0,
      what == FigureKick.tone ? 0 : p.o.sidechain,
      bank: like.bank,
      step: note,
      rise: up ? 12 : 0,
      lp: p.o.lp,
      hp: what == FigureKick.tone ? kToneHp : 0,
      gate: gate,
      gateFade: hold != null
          ? kHoldFade
          : gate > 0
          ? kChopFade
          : kChokeFade,
      lift: true,
      low: low,
      hold: hold,
    );
  }

  int barAt(double at) => barOfBeat(from + at / p.k + 1e-6);
  KickHold held(double len, double at, int step, {HoldEnd end = HoldEnd.cut}) =>
      KickHold(
        len / p.k,
        k: p.k,
        end: end,
        beatSec: beatSec,
        high: end == HoldEnd.stutter ? HighTone.none : high,
        at: end == HoldEnd.stutter
            ? 0
            : ringAt?.call(barAt(at), barAt(at + len - 0.05), step) ?? 0,
      );
  for (final s in steps) {
    switch (s.kick) {
      case FigureKick.plain:
        out.add(hit(s.at, s.kick));
      case FigureKick.pick || FigureKick.chop || FigureKick.roll:
        out.add(hit(s.at, s.kick, gate: chopLen(s.kick, kick / 4)));
      case FigureKick.octave:
        out.add(hit(s.at, s.kick, gate: 0.94 * s.len * kick));
      case FigureKick.stutter || FigureKick.tone:
        final step = out.isEmpty ? stepAt(s.at) : out.last.step;
        out.add(
          hit(
            s.at,
            s.kick,
            step: s.kick == FigureKick.tone ? step : null,
            hold: held(
              s.len,
              s.at,
              s.kick == FigureKick.tone ? step : stepAt(s.at),
              end: s.kick == FigureKick.stutter ? HoldEnd.stutter : HoldEnd.cut,
            ),
          ),
        );
      case FigureKick.held:
        // One note, rung on over a bar of another chord it fits; into one
        // it doesn't, a plain kick on the new note and held again.
        // (With too little of the figure left for a long one: plain kicks.)
        final end = s.at + s.len;
        var at = s.at;
        void ring(double to) {
          if (at > s.at && to - at < 1.5) {
            for (; to - at > 0.45; at++) {
              out.add(hit(at, FigureKick.plain));
            }
            return;
          }
          if (to - at < 0.75) return;
          final step = stepAt(at);
          out.add(hit(at, s.kick, step: step, hold: held(to - at, at, step)));
        }

        for (var bar = barAt(at) + 1; ; bar++) {
          // (Where that bar starts, in kick beats from the figure's start.)
          final line =
              (p.b0 + 4.0 * (bar - barOfBeat(p.b0 + 1e-6)) - from) * p.k;
          if (line > end - 0.5) break;
          if (at >= line) continue;
          final now = stepAt(at), next = chordAt(bar);
          if (now == next || song.fit(bar, now) >= kRingOnFit) continue;
          ring(line);
          out.add(hit(line, FigureKick.plain));
          at = line + 1;
        }
        ring(end);
    }
  }
  return out;
}

/// The long kicks of a part that sings: its bars (all but the ones in
/// [LongPart.keep]; [inEight]: these of every eight) in figures of two bars
/// of the kick grid (see [Figure]), each a plain kick, a long one with a
/// synth in it (see [HighTone]), and chops or a beat of the song alone. The
/// same synth sings for eight bars, on one note where the kick keeps its own
/// (at most it goes to the next one and comes back), and moves as little as
/// it can where the chord changes. [phrase]: how many such eight bars the
/// parts before it had.
List<Section> _figurePart(
  List<KickHit> hits,
  LongPart p, {
  required StructureDice dice,
  required FigureSong song,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
  required List<(int, int)>? inEight,
  required int phrase,
}) {
  final perBar = p.perBar;
  if (perBar <= 0) return const [];
  final unit = (8 / perBar).round().clamp(1, 2); // bars per figure
  final toneBars = _toneBars(p);
  final from0 = p.first * 256;
  double u(int sub) =>
      dice.unit(DiceTag.highPart, from0 + sub % 256, reroll: p.reroll);
  double chop(int sub) =>
      dice.unit(DiceTag.chopPart, from0 + 128 + sub % 128, reroll: p.reroll);
  final spans = <Section>[];
  final line = _HighLine(song);
  Figure? before;
  for (var eight = 0; eight < p.bars; eight += 8) {
    final bars = math.min(8, p.bars - eight);
    for (final span in inEight ?? const <(int, int)?>[null]) {
      final until =
          eight +
          (span != null
              ? math.min(span.$2, bars)
              : p.o.whole || bars < 6
              ? bars
              : bars - 2);
      var bar = eight + (span?.$1 ?? 0);
      bool free(int b) =>
          !p.edge.contains(b) && (!p.keep.contains(b) || p.ends.contains(b));
      while (bar < until) {
        if (!free(bar)) {
          bar++;
          continue;
        }
        var take = 1;
        while (take < unit - bar % unit &&
            bar + take < until &&
            free(bar + take)) {
          take++;
        }
        final start = bar;
        bar += take;
        final from = p.b0 + 4.0 * start;
        final t0 = beatTime(from) - 1e-3, t1 = beatTime(from + 4 * take) - 1e-3;
        final own = [
          for (final h in hits)
            if (h.t >= t0 && h.t < t1) h,
        ];
        if (own.isEmpty) continue;
        final n = start ~/ unit;
        final figure = pickFigure(
          p.o.whole || inEight == null
              ? n % 4
              : (start + take) % (4 * unit) == 0
              ? 1
              : 0,
          u(16 + 2 * n),
          before: before,
          answer: !(p.o.whole || inEight == null),
        );
        before = figure;
        final sung = start ~/ toneBars;
        final tone = _toneOrder[(phrase + sung) % _toneOrder.length];
        // The last figures of its eight bars may sing the next note up.
        final away = u(8 + sung % 8) < 0.4 && start % toneBars >= toneBars / 2;
        final sings = _singsAt(p, start);
        final kicks = _figureKicks(
          figureSteps(
            figure,
            take * perBar,
            chops: switch (p.chops) {
              KickChops.off => false,
              KickChops.some => chop(n) < 0.75,
              KickChops.lots => true,
            },
            tone: sings && u(17 + 2 * n) < 0.35,
          ),
          p,
          own.firstWhere(
            (h) => h.duck > 0 && h.rise == 0,
            orElse: () => own.first,
          ),
          from: from,
          song: song,
          beatSec: beatSec,
          beatTime: beatTime,
          barOfBeat: barOfBeat,
          chordAt: chordAt,
          high: sings ? tone : HighTone.none,
          ringAt: (bar, last, step) =>
              sings ? line.at(tone, bar, step, last: last, away: away) : 0,
        );
        if (kicks.isEmpty) continue;
        hits.removeWhere((h) => h.t >= t0 && h.t < t1);
        hits.addAll(kicks);
        final a = beatTime(from), b = t1 + 1e-3;
        if (spans.isNotEmpty && (spans.last.end - a).abs() < 1e-3) {
          spans[spans.length - 1] = Section(spans.last.start, b);
        } else {
          spans.add(Section(a, b));
        }
      }
    }
  }
  return spans;
}

/// The high zaag in a part whose own kicks lead ([LongPart.accents]): one
/// long kick at the end of every sixteen kick bars, from the second beat of
/// the last bar up to the first of its own kicks after the half of the
/// fourth, which lead on into the next phrase.
List<Section> _accents(
  List<KickHit> hits,
  LongPart p, {
  required FigureSong song,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
  required int phrase,
}) {
  final spans = <Section>[];
  final eight = _toneBars(p), line = _HighLine(song);
  if (p.perBar < 4) return spans;
  // (Where the sixteenth has a stop, as at the end of a drop, the eighth,
  // and the twelfth where that has one too.)
  bool free(int bar) =>
      bar < p.bars &&
      !p.edge.contains(bar) &&
      (!p.keep.contains(bar) || p.ends.contains(bar));
  for (var at16 = 0; at16 < p.bars; at16 += 2 * eight) {
    final bar = [
      at16 + 2 * eight - 1,
      at16 + eight - 1,
      at16 + eight + eight ~/ 2 - 1,
    ].firstWhere(free, orElse: () => -1);
    if (bar < 0) continue;
    // (In song beats: the bar's last four kick beats.)
    final from = p.b0 + 4.0 * bar + 4 - 4 / p.k;
    double at(double beats) => beatTime(from + beats / p.k);
    final own = [
      for (final h in hits)
        if (h.t >= at(0) - 1e-3 && h.t < at(4) - 1e-3) h,
    ]..sort((x, y) => x.t.compareTo(y.t));
    if (own.isEmpty || own.first.t > at(0) + 1e-3) continue;
    var to = 4.0;
    for (final h in own) {
      if (h.t < at(3.5) - 1e-3) continue;
      to = (h.t - at(0)) / (at(4) - at(0)) * 4;
      break;
    }
    final sung = bar ~/ eight;
    final tone = _toneOrder[(phrase + sung) % _toneOrder.length];
    final made = _figureKicks(
      [(kick: FigureKick.held, at: 1, len: to - 1)],
      p,
      own.first,
      from: from,
      song: song,
      beatSec: beatSec,
      beatTime: beatTime,
      barOfBeat: barOfBeat,
      chordAt: chordAt,
      high: tone,
      ringAt: (bar, last, step) => line.at(tone, bar, step, last: last),
    );
    if (made.isEmpty) continue;
    hits
      ..removeWhere((h) => h.t >= at(1) - 1e-3 && h.t < at(to) - 1e-3)
      ..addAll(made);
    spans.add(Section(at(1), at(to)));
  }
  return spans;
}

/// Whether the long kicks from bar [bar] of part [p] on sing, in a part that
/// does: at phrase ends only the ones in the last two bars of every sixteen
/// and of the part's last eight.
bool _singsAt(LongPart p, int bar) =>
    p.sings ||
    p.high != HighZaag.ends ||
    bar % 8 >= 6 && (bar % 16 >= 14 || bar + 8 >= p.bars);

/// What a kick held on [step] from bar [bar] of the part to song bar [last]
/// sings (see [KickHold.high] and [KickHold.at]); [first]: its song bar.
typedef Sing =
    (HighTone, double) Function(int bar, int step, int first, int last);

/// The notes the held kicks of part [p] sing where they are most of it: the
/// synths and the line of [_figurePart].
Sing _singer(LongPart p, FigureSong song, StructureDice dice, int phrase) {
  final line = _HighLine(song);
  final toneBars = _toneBars(p);
  return (bar, step, first, last) {
    if (!_singsAt(p, bar)) return (HighTone.none, 0);
    final sung = bar ~/ toneBars;
    final tone = _toneOrder[(phrase + sung) % _toneOrder.length];
    final u = dice.unit(
      DiceTag.highPart,
      p.first * 256 + 8 + sung % 8,
      reroll: p.reroll,
    );
    final away = u < 0.4 && bar % toneBars >= toneBars / 2;
    return (tone, line.at(tone, first, step, last: last, away: away));
  };
}

/// The synths of a take's high long kicks, eight bars each, in turn.
const _toneOrder = [HighTone.ring, HighTone.cry, HighTone.ring, HighTone.open];

/// The line a part's high long kicks sing, one note after the other.
class _HighLine {
  final FigureSong song;
  _HighLine(this.song);
  HighTone? _tone;
  int? _step, _home;
  double _last = 0;

  /// The overtone the synth of [tone] sings in a kick on [step] that rings
  /// from bar [bar] into bar [last]: the one it sang before where that kick
  /// has it, else the nearest note that suits it (the third and the ninth
  /// only in the key of all those bars). [away]: the next one up (or down)
  /// from there, if there is one.
  double at(
    HighTone tone,
    int bar,
    int step, {
    required int last,
    bool away = false,
  }) {
    final hz = song.hz(step);
    bool inKey(int note) {
      for (var b = bar; b <= math.max(bar, last); b++) {
        if (!song.inKey(b, note)) return false;
      }
      return true;
    }

    bool suits(int m) => switch (m ~/ (m & -m)) {
      1 || 3 => true,
      _ => inKey(step + overtoneStep(m)),
    };
    final own = [
      for (final m in highNotes(tone, hz))
        if (suits(m)) m,
    ];
    if (own.isEmpty) return 0;
    double octaves(int m, double to) =>
        (math.log(m * hz / to) / math.ln2).abs();
    // (The third and the ninth of the kick's note only where they are
    // clearly nearer; the whistle's own note is the ninth.)
    double colour(int m) => switch (m ~/ (m & -m)) {
      5 => 0.12,
      9 => tone == HighTone.cry ? 0 : 0.12,
      _ => 0,
    };
    if (tone != _tone || _home == null) {
      _last = highHome(tone);
      _step = null;
    }
    var m = _home ?? own.first;
    if (_step != step || !own.contains(m)) {
      m = own.reduce(
        (a, b) => octaves(a, _last) + colour(a) <= octaves(b, _last) + colour(b)
            ? a
            : b,
      );
    }
    _tone = tone;
    _step = step;
    _home = m;
    _last = m * hz;
    if (away) {
      final i = own.indexOf(m);
      final up = i + 1 < own.length ? own[i + 1] : null;
      final down = i > 0 ? own[i - 1] : null;
      bool near(int? x) => x != null && octaves(x, m * hz) <= 0.6;
      if (near(up)) {
        m = up!;
      } else if (near(down)) {
        m = down!;
      }
    }
    return m.toDouble();
  }
}

/// The phrases of part [p] that end on chops: some of its [LongPart.ends]
/// (more of the ones that end eight bars, none of the [busy] ones), over the
/// bar's last beats (see [chopEnd]). A kick follows on the next bar's first
/// beat, as the part plays it.
List<Section> _chopEnds(
  List<KickHit> hits,
  LongPart p, {
  required StructureDice dice,
  required FigureSong song,
  required List<Section> busy,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
}) {
  final spans = <Section>[];
  for (final bar in p.ends) {
    final at = p.first * 256 + bar % 128;
    if (!dice.chance(DiceTag.chopPart, at, switch (bar % 8 == 7) {
      true => p.chops == KickChops.lots ? 0.85 : 0.45,
      false => p.chops == KickChops.lots ? 0.6 : 0.25,
    }, reroll: p.reroll)) {
      continue;
    }
    final from = p.b0 + 4.0 * bar;
    final steps = chopEnd(
      p.perBar,
      dice.unit(DiceTag.chopKind, at, reroll: p.reroll),
    );
    if (steps.isEmpty) continue;
    final t0 = beatTime(from + steps.first.at / p.k), t1 = beatTime(from + 4);
    if (busy.any((s) => s.start < t1 - 1e-3 && s.end > t0 + 1e-3)) continue;
    // (Only where kicks play: made of the bar's own.)
    final own = [
      for (final h in hits)
        if (h.t >= beatTime(from) - 1e-3 && h.t < t1 - 1e-3) h,
    ];
    if (own.isEmpty || !own.any((h) => h.t >= t0 - 1e-3)) continue;
    hits.removeWhere((h) => h.t >= t0 - 1e-3 && h.t < t1 - 1e-3);
    hits.addAll(
      _figureKicks(
        steps,
        p,
        own.firstWhere(
          (h) => h.duck > 0 && h.rise == 0,
          orElse: () => own.first,
        ),
        from: from,
        song: song,
        beatSec: beatSec,
        beatTime: beatTime,
        barOfBeat: barOfBeat,
        chordAt: chordAt,
        low: false,
      ),
    );
    spans.add(Section(t0, t1));
  }
  return spans;
}

/// The bars of every eight a part answers with held kicks (first, one past
/// the last): two of its own kicks, two held, and again.
const kAnswerBars = [(2, 4), (6, 8)];

/// The long kicks of a part: one hold after the other, each one
/// continuous note over as many bars as come closest to [kLowHoldSec]
/// (with a short rest before the next). [inEight]: the bars of every eight
/// they take (first, one past the last); null: the first six, the last two
/// keeping the style's own kicks so the drop still drives (a part of long
/// kicks all through, Long zaag's, holds there too). Bars with a fill, a
/// stop, an opening or a breakdown keep their own kicks, and a hold is
/// struck again where the note changes. [sing]: what they sing, if they do.
List<Section> _holdPart(
  List<KickHit> hits,
  LongPart p, {
  required double Function(int sub) u,
  required int Function(int sub, List<double> weights) pick,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
  List<(int, int)>? inEight,
  Sing? sing,
}) {
  final perBar = (4 * p.k).round();
  if (perBar <= 0) return const [];
  final kb = beatSec / p.k;
  final holdBars = (kLowHoldSec / (perBar * kb)).round().clamp(1, 4);
  final n = p.bars;
  const weights = {
    HoldGrowl.beat: 3.0,
    HoldGrowl.half: 2.0,
    HoldGrowl.triplet: 1.0,
  };
  final growl = HoldGrowl
      .values[pick(7, [for (final g in HoldGrowl.values) weights[g]!])];
  final other = u(8) < 0.5
      ? growl
      : HoldGrowl.values[pick(9, [
          for (final g in HoldGrowl.values) g == growl ? 0 : weights[g]!,
        ])];
  final lastEnd = HoldEnd.values[pick(10, const [1.5, 1, 0])];
  final added = <KickHit>[];
  final spans = <Section>[];
  var turn = 0;
  for (var phrase = 0; phrase < n; phrase += 8) {
    final bars = math.min(8, n - phrase);
    // ([span]: the bars of every eight the holds take, in place of the
    // first six.)
    for (final span in inEight ?? const <(int, int)?>[null]) {
      final until =
          phrase +
          (span != null
              ? math.min(span.$2, bars)
              : p.o.whole || bars < 6
              ? bars
              : bars - 2);
      var bar = phrase + (span?.$1 ?? 0);
      while (bar < until) {
        if (p.keep.contains(bar)) {
          bar++;
          continue;
        }
        var take = 1;
        while (take < holdBars &&
            bar + take < until &&
            !p.keep.contains(bar + take)) {
          take++;
        }
        final from = p.b0 + 4.0 * bar;
        final t0 = beatTime(from) - 1e-3, t1 = beatTime(from + 4 * take) - 1e-3;
        final own = [
          for (final h in hits)
            if (h.t >= t0 && h.t < t1) h,
        ];
        final start = bar;
        bar += take;
        if (own.isEmpty) continue;
        // Mostly the whole of it; some end a beat early on the style's own
        // kicks, and some give their last bar to them.
        final v = u(64 + (start % 128));
        final beat = perBar / 4;
        final cut = v < 0.3
            ? beat
            : v < 0.45 && take >= 2
            ? perBar.toDouble()
            : 0.0;
        final t2 = cut > 0 ? beatTime(from + 4 * take - cut / p.k) - 1e-3 : t1;
        final sound = own.firstWhere(
          (h) => h.duck > 0 && h.rise == 0,
          orElse: () => own.first,
        );
        final g = (turn ~/ 2).isOdd ? other : growl;
        final made = <KickHit>[];
        void put(double at, double len) {
          final pos = from + at / p.k;
          final in0 = barOfBeat(pos + 1e-6);
          // (No high note in DJ mode's mixable bars.)
          final plain = p.edge.contains(start + (at / perBar + 1e-6).floor());
          final (high, ring) =
              (plain ? null : sing)?.call(
                start + (at / perBar + 1e-6).floor(),
                chordAt(in0),
                in0,
                barOfBeat(pos + (len - 0.05) / p.k),
              ) ??
              (HighTone.none, 0.0);
          made.add(
            KickHit(
              beatTime(pos),
              p.level,
              len / p.k * beatSec,
              p.o.sidechain,
              bank: sound.bank,
              step: chordAt(in0),
              lp: p.o.lp,
              gateFade: kHoldFade,
              lift: true,
              hold: KickHold(
                len / p.k,
                k: p.k,
                growl: g,
                beatSec: beatSec,
                high: high,
                at: ring,
              ),
            ),
          );
        }

        // Up to a short rest before the next one, struck again at each bar
        // that moves to another note.
        final end = take * perBar - (cut > 0 ? cut : 0.25);
        var at = 0.0;
        for (var line = perBar.toDouble(); line < end - 1e-6; line += perBar) {
          final a = chordAt(barOfBeat(from + at / p.k + 1e-6));
          final b = chordAt(barOfBeat(from + line / p.k + 1e-6));
          if (a == b) continue;
          put(at, line - at);
          at = line;
        }
        if (end - at >= 0.75) put(at, end - at);
        if (made.isEmpty) continue;
        hits.removeWhere((h) => h.t >= t0 && h.t < t2);
        added.addAll(made);
        turn++;
        final a = beatTime(p.b0 + 4.0 * start), b = t1 + 1e-3;
        if (spans.isNotEmpty && (spans.last.end - a).abs() < 1e-3) {
          spans[spans.length - 1] = Section(spans.last.start, b);
        } else {
          spans.add(Section(a, b));
        }
      }
    }
  }
  // The part's last hold rounds it off. (One that sings is held out.)
  if (added.isNotEmpty && sing == null) {
    added[added.length - 1] = added.last.withHold(
      added.last.hold!.copyWith(end: lastEnd),
    );
  }
  hits.addAll(added);
  return spans;
}
