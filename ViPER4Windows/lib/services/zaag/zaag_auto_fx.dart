// The effects, sounds and claps the app puts on an edit by itself
// ([ZaagOptions.autoFx]): a few, other ones in every take, and only where they
// belong. They are the same things the user can put on in the editor (see
// zaag_studio.dart), so they can be moved and taken out there.
//
// All of them are on the whole edit, never on one track: that would need a
// second mix.

import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_perc.dart' show PercVoice;
import 'zaag_render.dart';
import 'zaag_studio.dart';
import 'zaag_track_mix.dart';

/// How a style wants it.
enum _Mood { hard, big, soft, latin }

_Mood _moodOf(String style) => switch (style) {
  'Terror' ||
  'Uptempo' ||
  'Raw uptempo' ||
  'KRACH' ||
  'Industrial' ||
  'Frenchcore' ||
  'Hard' ||
  'Rawstyle' ||
  'Mix up' ||
  'Oldschool hardcore' => _Mood.hard,
  'Euphoric hardstyle' ||
  'Slowtempo' ||
  'Downtempo' ||
  'Zaagphoric' => _Mood.soft,
  'Latin zaag' || 'Latin Growl' || 'Zaagahton' => _Mood.latin,
  _ => _Mood.big,
};

/// [b] with the ends that fit where it is in [plan]: a quick sweep in, and
/// out too, but for an end at a stop or into a drop (at once is its punch).
/// [others]: the blocks around it.
FxBlock settled(
  FxBlock b,
  ZaagPlan plan,
  EditBeats beats, {
  Iterable<FxBlock> others = const [],
}) {
  bool near(double x, double y) => (x - y).abs() < .3;
  double at(double t) => beats.at(t);
  final stops = [
    for (final p in plan.pauses)
      if (p.cutMusic) at(p.start),
    for (final m in plan.muteSpans) at(m.start),
    for (final o in others)
      if (!identical(o, b) && o.fx == BlockFx.silence) o.from,
  ];
  // (A stop is a stop: it cuts. And a song does not begin with a sweep.)
  final cut = b.fx == BlockFx.silence;
  final drop = plan.kickSections.any((s) => near(at(s.start), b.to));
  final into =
      drop ||
      stops.any((s) => near(s, b.to)) ||
      plan.endTime != null && near(at(plan.endTime!), b.to);
  return b.copyWith(
    smoothIn: b.fx.canEaseIn && !cut && b.from > .3,
    smoothOut: b.fx.canEaseOut && !cut && !into,
  );
}

/// What the song does by itself, for [autoStudio].
class SongFacts {
  const SongFacts({
    this.sung = _never,
    this.claps = false,
    this.hats = false,
    this.sounds = false,
  });

  /// How much of `[from, to)` (seconds) someone sings, 0 to 1.
  final double Function(double from, double to) sung;

  /// Whether the song has claps, or hats, in its drops.
  final bool claps, hats;

  /// Whether the user's own sound effects are on it already.
  final bool sounds;

  static double _never(double _, double _) => 0;
}

/// The effects, sounds and claps for the edit [plan] of the song [a].
StudioEdits autoStudio(
  ZaagPlan plan,
  Analysis a,
  ZaagOptions o, {
  required int seed,
  SongFacts facts = const SongFacts(),
}) {
  final dice = math.Random((seed ^ 0x5f3759df) & 0x3fffffff);
  final beats = EditBeats(a), mood = _moodOf(o.style);
  bool chance(double p) => dice.nextDouble() < p;
  T one<T>(List<T> of) => of[dice.nextInt(of.length)];

  // (A slow song has two kicks on a beat: half the beats last as long.)
  final unit = a.beatSec > .5 ? .5 : 1.0;
  double at(double t) => beats.at(t);

  // The drops, as beats: kick parts that go over into each other are one.
  final drops = <(double, double)>[];
  for (final s in plan.kickSections) {
    final from = at(s.start).roundToDouble(), to = at(s.end).roundToDouble();
    if (drops.isNotEmpty && from - drops.last.$2 < 4 * unit) {
      drops.last = (drops.last.$1, math.max(drops.last.$2, to));
    } else {
      drops.add((from, to));
    }
  }
  drops.removeWhere((d) => d.$1 < 0 || d.$2 - d.$1 < 16 * unit);
  if (drops.isEmpty) return StudioEdits.none;

  final blocks = <FxBlock>[];
  final clips = <SoundClip>[];
  final loops = <BeatLoop>[];
  final used = <BlockFx>{};

  double sung(double from, double to) =>
      facts.sung(beats.secAt(from), beats.secAt(to));
  // (A hair inside: what only touches is not in the way.)
  bool hits(Iterable<Section> of, double from, double to) {
    final t0 = beats.secAt(from) + .03, t1 = beats.secAt(to) - .03;
    return of.any((s) => s.start < t1 && s.end > t0);
  }

  bool free(double from, double to) =>
      to - from > .9 &&
      !hits(plan.pauses, from, to) &&
      !hits(plan.muteSpans, from, to) &&
      !hits(plan.breakdowns, from, to) &&
      !blocks.any((b) => b.from < to && b.to > from);

  // Where the sound stops for what comes at [p] (at [p] where it does not): an
  // effect right before a stop is at its best.
  double stopAt(double p) {
    var end = p;
    for (var again = true; again;) {
      again = false;
      for (final s in plan.pauses) {
        final from = at(s.start), to = at(s.end);
        if (from < end - .05 && to > end - .6 && p - from < 6 * unit) {
          end = from;
          again = true;
        }
      }
    }
    return end;
  }

  void sound(StudioSound s, double at, double beats, double db) {
    if (!facts.sounds) {
      clips.add(SoundClip(sound: s, at: at, beats: beats, db: db));
    }
  }

  void block(BlockFx fx, double from, double to, double amount) {
    used.add(fx);
    blocks.add(FxBlock(fx, from, to, amount: amount));
  }

  final last = drops.length - 1;
  for (final (i, (from, to)) in drops.indexed) {
    final before = i == 0 ? 0.0 : drops[i - 1].$2, gap = from - before;
    final key = i == 0 || i == last;

    // --- into the drop
    if (gap >= 8 * unit && (key || chance(.55))) {
      // (Up to the stop before the drop, where it has one.)
      final end = stopAt(from);
      // (An intro stays quiet: a short one there.)
      final most = (i == 0 ? 8 : 16) * unit;
      final len = math.min(most, (gap / (4 * unit)).floor() * 4 * unit);
      final start = from - len;
      // Does it have a roll of kicks? Then no other drum on top.
      final rolls = hits(plan.builds, from - 8 * unit, end);
      final lead = one([
        StudioSound.riser,
        StudioSound.riser,
        if (mood == _Mood.soft || mood == _Mood.latin) StudioSound.crashBack,
        if (!rolls) StudioSound.roll,
        if (!rolls && mood != _Mood.hard) StudioSound.claps,
        StudioSound.whoosh,
      ]);
      final beatsOf = switch (lead) {
        StudioSound.whoosh => 4 * unit,
        StudioSound.crashBack => math.min(4 * unit, 2 / a.beatSec),
        StudioSound.roll || StudioSound.claps => math.min(len, 8 * unit),
        _ => len,
      };
      if (end - (from - beatsOf) > .5) {
        sound(lead, from - beatsOf, end - (from - beatsOf), i == 0 ? -5 : -2.5);
      }
      // The song gives way as it comes, where the plan has no filter of its own
      // there; else the last beats before the drop are cut up.
      if (!hits(plan.filters, start, end)) {
        if (chance(.6) && sung(start, end) < .55 && free(start, end)) {
          block(
            rolls || chance(.5) ? BlockFx.rise : BlockFx.close,
            start,
            end,
            .5,
          );
        }
      } else if (i > 0 && chance(.5) && sung(end - 4 * unit, end) < .7) {
        final (fx, n) = one(const [
          (BlockFx.stutter, 2),
          (BlockFx.stutter, 4),
          (BlockFx.gate, 4),
          (BlockFx.gate, 8),
        ]);
        if (free(end - n * unit, end)) {
          block(fx, end - n * unit, end, fx == BlockFx.gate ? .6 : .7);
        }
      }
    }

    // --- the drop lands
    final crash = plan.perc.any(
      (h) => h.voice.name == 'crash' && (at(h.t) - from).abs() < .6,
    );
    if (gap >= 4 * unit && (key || chance(.5))) {
      if (mood == _Mood.hard || (mood == _Mood.big && chance(.6))) {
        sound(StudioSound.impact, from, 3.2 / a.beatSec, -2);
      } else if (!crash) {
        sound(StudioSound.crash, from, 2 / a.beatSec, -2);
        if (mood == _Mood.big) {
          sound(StudioSound.sub, from, 1.8 / a.beatSec, -4);
        }
      }
    }

    // --- at the end of a phrase
    final phrase = 32 * unit, turns = <double>[];
    for (var p = from + phrase; p < to - 8 * unit; p += phrase) {
      turns.add(p);
    }
    turns.shuffle(dice);
    for (final p in turns.take(chance(.85) ? turns.length : 0)) {
      final end = stopAt(p), stops = end < p - .1;
      final tricks = [
        BlockFx.stutter,
        if (mood == _Mood.hard) BlockFx.crunch,
        if (mood == _Mood.latin) BlockFx.echo,
        if (stops) BlockFx.reverse,
        if (stops && mood != _Mood.hard) BlockFx.tapeStop,
      ];
      final fresh = [
        for (final t in tricks)
          if (!used.contains(t)) t,
      ];
      final fx = one(fresh.isEmpty ? const [BlockFx.stutter] : fresh);
      final len = switch (fx) {
        BlockFx.stutter => one(const [2.0, 2.0, 4.0]),
        BlockFx.crunch => 4.0,
        _ => 2.0,
      };
      final start = end - len * unit;
      if (!free(start, end) || sung(start, end) > .7) continue;
      block(fx, start, end, fx == BlockFx.crunch ? .35 : .6);
      // (Something comes after it: now and then a horn.)
      if (mood != _Mood.soft &&
          sung(p, p + 2) < .5 &&
          !clips.any((c) => c.sound == StudioSound.horn) &&
          chance(.3)) {
        sound(StudioSound.horn, p, .55 / a.beatSec, -4);
      }
      break;
    }

    // --- out of the drop, into the break after it
    if (i < last && drops[i + 1].$1 - to >= 8 * unit && chance(.45)) {
      final fx = one([
        BlockFx.echo,
        BlockFx.hall,
        if (mood != _Mood.hard && !used.contains(BlockFx.tapeStop))
          BlockFx.tapeStop,
      ]);
      final end = stopAt(to), start = end - 2 * unit;
      if (free(start, end) && sung(start, end) < .7) {
        block(fx, start, end, .5);
      }
    }
  }

  // --- a break that sounds different (one, or two in a long edit)
  final breaks = [
    for (var i = 0; i < last; i++)
      if (drops[i + 1].$1 - drops[i].$2 >= 32 * unit)
        (drops[i].$2, drops[i + 1].$1),
  ]..shuffle(dice);
  var left = breaks.length > 2 ? 2 : 1;
  for (final (from, to) in breaks) {
    if (left == 0) break;
    final len = math.min(16 * unit, (to - from) / 2), till = from + len;
    if (sung(from, till) > .55 || !free(from, till)) continue;
    final fx = one(
      // (Where the plan has a filter of its own, another one is not heard.)
      hits(plan.filters, from + 2, till)
          ? [
              if (!used.contains(BlockFx.radio)) BlockFx.radio,
              BlockFx.spin,
              BlockFx.spin,
            ]
          : [
              BlockFx.open,
              BlockFx.underwater,
              if (!used.contains(BlockFx.radio)) BlockFx.radio,
            ],
    );
    block(fx, from, till, switch (fx) {
      BlockFx.open => .6,
      BlockFx.spin => .55,
      _ => .45,
    });
    left--;
  }

  // --- claps and hats in the last drop, so that it is bigger than the first:
  // what neither the style's drums nor the song play there.
  if (last > 0) {
    final (from, to) = drops[last];
    final t0 = beats.secAt(from), t1 = beats.secAt(to);
    final has = {
      for (final h in plan.perc)
        if (h.t >= t0 && h.t < t1) h.voice,
    };
    bool any(List<PercVoice> of) => of.any(has.contains);
    final claps =
        facts.claps ||
        any(const [PercVoice.clap]) ||
        mood == _Mood.latin && has.any((v) => v.name.startsWith('snare'));
    final closed = facts.hats || any(const [PercVoice.closedHat]);
    final open = any(const [PercVoice.openHat, PercVoice.ride]);
    final rows = {
      if (!claps) BeatVoice.clap: BeatPreset.claps.rows[BeatVoice.clap]!,
      // (Between the open hats of the style, where it has them.)
      if (!closed)
        if (open)
          BeatVoice.hat: BeatPreset.busy.rows[BeatVoice.hat]!
        else
          BeatVoice.hat: BeatPreset.march.rows[BeatVoice.hat]!,
      if (closed && mood == _Mood.latin)
        BeatVoice.shaker: BeatPreset.latin.rows[BeatVoice.shaker]!,
    };
    if (rows.isNotEmpty && chance(.8)) {
      // (A long one gets them for its second half.)
      final half = to - from >= 64 * unit && chance(.5);
      loops.add(BeatLoop(half ? from + 32 * unit : from, to, rows));
    }
  }

  blocks.sort((a, b) => a.from.compareTo(b.from));
  clips.sort((a, b) => a.at.compareTo(b.at));
  return StudioEdits.none
      .withBlocks([for (final b in blocks) settled(b, plan, beats)])
      .withClips(clips)
      .withLoops(loops)
      .asGiven;
}
