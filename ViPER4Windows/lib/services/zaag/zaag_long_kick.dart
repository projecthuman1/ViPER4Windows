// Long kicks: a kick that keeps ringing on its note for several beats, its
// own growl in time with the kicks. Two halves: the sound ([loopKick]:
// a recorded kick that holds, for as long as asked) // take plays them ([planLongKicks]: two bars of the style's kicks answered
// by two held, in some of the drops).

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_kick_voice.dart';
import 'zaag_render.dart' show KickHit, Section, kickTailHz;
import 'zaag_script.dart';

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
  dive('Dive');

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

/// The longest hold, song beats (two bars).
const kMaxHoldBeats = 8.0;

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
  const KickHold(
    this.beats, {
    this.k = 1,
    this.growl = HoldGrowl.beat,
    this.end = HoldEnd.cut,
    this.beatSec = 0.5,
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
  }) => KickHold(
    beats ?? this.beats,
    k: k,
    growl: growl ?? this.growl,
    end: end ?? this.end,
    beatSec: beatSec ?? this.beatSec,
  );

  List<num> toJson() => [beats, k, growl.index, end.index];

  /// null when [j] (four numbers) isn't a hold.
  static KickHold? fromJson(List<Object?> j) {
    if (j.length < 4 || j.any((v) => v is! num || !v.isFinite)) return null;
    final beats = (j[0] as num).toDouble(), k = (j[1] as num).toDouble();
    if (beats <= 0 || k <= 0) return null;
    T named<T>(List<T> v, Object? i) {
      final n = (i as num).toInt();
      return n >= 0 && n < v.length ? v[n] : v.first;
    }

    return KickHold(
      math.min(beats, kMaxHoldBeats),
      k: k.clamp(0.25, 4.0),
      growl: named(HoldGrowl.values, j[2]),
      end: named(HoldEnd.values, j[3]),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KickHold &&
      other.beats == beats &&
      other.k == k &&
      other.growl == growl &&
      other.end == end &&
      other.beatSec == beatSec;

  @override
  int get hashCode => Object.hash(beats, k, growl, end, beatSec);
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
  };
  if (tail <= 0) return x;
  final out = Float32List.fromList(x);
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
  /// it gives none, [kick] itself is held).
  Float32List of(
    Float32List kick,
    int sr,
    KickHit h,
    double? hz, {
    LongSound sound = LongSound.recorded,
    HeldKick? held,
  }) {
    final hold = h.hold!;
    final frames = (h.maxLen * sr).round();
    final key =
        '${hz?.toStringAsFixed(3)}|$frames|${hold.growl.name}|'
        '${hold.end.name}|${hold.kickBeat.toStringAsFixed(6)}|${sound.name}';
    return _made.putIfAbsent(kick, () => {}).putIfAbsent(key, () {
      var f = hz ?? kickTailHz(kick, sr) ?? 49;
      while (f > 74) {
        f /= 2;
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

  /// Its first block, and the editor's count of new ideas.
  final int first, reroll;

  /// The bars (from its first) that keep their own kicks: fills, stops,
  /// openings, breakdowns, the last one.
  final Set<int> keep;
  const LongPart({
    required this.b0,
    required this.bars,
    required this.k,
    required this.level,
    required this.o,
    required this.mode,
    required this.first,
    required this.reroll,
    required this.keep,
  });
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
}) {
  final spans = <Section>[];
  bool may(LongPart p) => p.mode != LongKicks.off && p.bars >= 4;
  // One draw per take, then which of its drops.
  final autos = [
    for (final p in parts)
      if (may(p) && p.mode == LongKicks.auto) p,
  ];
  final takeHas =
      dice.on &&
      autos.isNotEmpty &&
      dice.chance(
        DiceTag.longTake,
        0,
        longKickChance(autos.first.o, lots: dice.lots),
      );
  // At least one drop plays them then.
  final sure = takeHas
      ? autos[(dice.unit(DiceTag.longTake, 1) * autos.length).floor()]
      : null;
  for (final p in parts) {
    if (!may(p)) continue;
    final d = dice.on ? dice : fallback;
    final at = p.first * 256;
    double u(int sub) => d.unit(DiceTag.longPart, at + sub, reroll: p.reroll);
    int pick(int sub, List<double> w) =>
        d.pick(DiceTag.longPart, at + sub, w, reroll: p.reroll);
    // (Auto: only on the take's dice, but under the low motion melody,
    // whose sound they are.)
    if (!low && p.mode == LongKicks.auto) {
      if (!dice.on) continue;
      // (The editor's "new idea" draws the part again on its own.)
      final on = p.reroll > 0
          ? u(0) < longKickChance(p.o, lots: dice.lots)
          : takeHas && (identical(p, sure) || u(0) < (dice.lots ? 0.9 : 0.75));
      if (!on) continue;
    }
    // A part made of long kicks (Long zaag's) holds them as the low motion
    // melody does, whatever the melody: mostly long notes. Every other
    // part answers two bars of its own kicks with two held.
    spans.addAll(
      _holdPart(
        hits,
        p,
        u: u,
        pick: pick,
        beatSec: beatSec,
        beatTime: beatTime,
        barOfBeat: barOfBeat,
        chordAt: chordAt,
        inEight: low || p.o.whole
            ? (lowBars == null ? null : [lowBars])
            : kAnswerBars,
      ),
    );
  }
  hits.sort((x, y) => x.t.compareTo(y.t));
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
/// struck again where the note changes.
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
          made.add(
            KickHit(
              beatTime(pos),
              p.level,
              len / p.k * beatSec,
              p.o.sidechain,
              bank: sound.bank,
              step: chordAt(barOfBeat(pos + 1e-6)),
              lp: p.o.lp,
              gateFade: kHoldFade,
              lift: true,
              hold: KickHold(len / p.k, k: p.k, growl: g, beatSec: beatSec),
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
  // The part's last hold rounds it off.
  if (added.isNotEmpty) {
    added[added.length - 1] = added.last.withHold(
      added.last.hold!.copyWith(end: lastEnd),
    );
  }
  hits.addAll(added);
  return spans;
}
