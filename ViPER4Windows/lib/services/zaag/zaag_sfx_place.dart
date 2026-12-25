// Where Zaagify's sound FX go: a pure pass over the finished plan. It finds
// the places a sound can play (the drops, the silence before them, the
// stops and breaks, the intro and the ending), fits each sound into them
// (a riser ends on the drop, a hit's transient lands on the downbeat, the
// tail fits before the next drop) and picks a few by how well they fit.
// Its own dice: the kick plan never changes.
import 'dart:math' as math;

import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';

/// What a sound is like, for where it goes.
enum SfxShape { hit, riser, phrase }

/// A sound as measured (see measureSfx in zaag_sfx_fx.dart), seconds from
/// the start of the sound as it plays (its effect included).
class SfxSoundInfo {
  /// The dry body (silence trimmed at -45 dB under its peak).
  final double bodySec;

  /// The main transient.
  final double onsetSec;

  /// The centre of the loudest 50 ms.
  final double peakSec;

  /// The effect's tail after the body, to -60 dB (0 without an effect).
  final double tailSec;
  final SfxShape shape;

  /// Where the loud part ends (the last 10 ms within 20 dB of the peak);
  /// what is after it may be cut. [bodySec] when not given.
  final double loudEndSec;

  const SfxSoundInfo({
    required this.bodySec,
    required this.onsetSec,
    required this.peakSec,
    this.tailSec = 0,
    required this.shape,
    double? loudEndSec,
  }) : loudEndSec = loudEndSec ?? bodySec;
}

/// One sound for [placeSfx].
class SfxPlaceSound {
  /// Its index in SfxJob.sounds.
  final int index;
  final SfxPlacementPreset placement;
  final SfxAmount amount;
  final SfxSoundInfo info;
  const SfxPlaceSound(this.index, this.placement, this.amount, this.info);
}

/// One placed hit, before its audio is fitted (output seconds).
class SfxPlacement {
  final int sound;
  final SfxSlotKind kind;

  /// 1-based drop number, 0 = none.
  final int drop;

  /// The grid time it is placed against (a drop's downbeat, a stop's
  /// start, ...).
  final double anchor;

  /// Where frame 0 of the sound plays.
  final double start;

  /// Seconds cut from the start of the sound (faded in over 30 ms).
  final double headCut;

  /// Where the body ends (after any cut).
  final double bodyEnd;

  /// The hard end of body and tail (the fade ends here).
  final double end;

  /// The slot's level trim (dB).
  final double trimDb;
  final double duckDepth, dipDb;

  /// The body itself is cut at [bodyEnd] (a short fade there), not just
  /// its tail.
  final bool bodyCut;

  /// The sound lands with its end on [anchor] (pre-drop, into the build).
  final bool endMode;

  const SfxPlacement({
    required this.sound,
    required this.kind,
    this.drop = 0,
    required this.anchor,
    required this.start,
    this.headCut = 0,
    required this.bodyEnd,
    required this.end,
    this.trimDb = 0,
    this.duckDepth = 0.3,
    this.dipDb = 0,
    this.bodyCut = false,
    this.endMode = false,
  });

  /// Where its main transient plays.
  double onsetAt(SfxSoundInfo info) =>
      start + math.max(headCut, math.min(info.onsetSec, bodyEnd - start));

  @override
  String toString() =>
      '${kind.name}#$sound@${anchor.toStringAsFixed(3)} '
      '[${start.toStringAsFixed(3)}..${end.toStringAsFixed(3)}]';
}

/// How late a drop hit lands after the drop's downbeat, in bars (an 8th).
const kSfxDropLateBars = 0.125;

/// The room a drop hit wants to the kicks of a flavor's own rhythm on both
/// sides, kick beats (a 16th is a quarter).
const kSfxClearBeats = 0.12;

/// How late a drop hit lands after the drop's downbeat in [plan], in
/// seconds: an 8th ([kSfxDropLateBars]), or half a kick beat when that is
/// sooner. At 8 kicks a bar (x2) an 8th is the drop's second kick, which
/// would take the impact as the first one did; half a kick beat always
/// falls between the first two kicks.
///
/// Where a flavor plays a rhythm of its own ([at]: that downbeat), a kick may
/// fall right there. Then it lands halfway between two others, in the widest
/// gap of the drop's first kick beat.
double sfxDropLate(ZaagPlan plan, [double? at]) {
  final late = math.min(kSfxDropLateBars * plan.barSec, 0.5 * plan.kickBeat);
  if (at == null || plan.flavors.isEmpty) return late;
  final own = [
    for (final h in plan.hits)
      if (h.t > at - 1e-3 &&
          h.t < at + 2 * plan.kickBeat + 1e-3 &&
          plan.flavorOf(h) != null)
        h.t - at,
  ];
  if (!own.any((t) => (t - late).abs() < kSfxClearBeats * plan.kickBeat)) {
    return late;
  }
  var best = late, widest = 0.0;
  for (var i = 0; i + 1 < own.length && own[i] < plan.kickBeat - 1e-3; i++) {
    // (Of gaps as wide as each other the first.)
    if (own[i + 1] - own[i] > widest + 1e-3) {
      widest = own[i + 1] - own[i];
      best = (own[i] + own[i + 1]) / 2;
    }
  }
  return best;
}

/// The placer's own dice constant (see [placeSfx]).
const kSfxSeed = 0x5F3C7A1;

/// All sounds together never play more often than this.
const kSfxMaxHits = 24;

/// Gap kept around each placed hit (s).
const _pad = 0.03;

class _Slot {
  final SfxSlotKind kind;
  final double anchor;
  final bool endMode;
  final double winStart, winEnd;
  final int drop;
  final double importance;
  final double trimDb;

  /// Region for spreading (the drop it belongs to; intro: the first,
  /// ending: the last).
  final int region;
  const _Slot(
    this.kind,
    this.anchor, {
    this.endMode = false,
    required this.winStart,
    required this.winEnd,
    this.drop = 0,
    required this.importance,
    this.trimDb = 0,
    int? region,
  }) : region = region ?? drop;
}

/// The preference of each shape for each kind of place (index: kind).
const _pref = <SfxShape, List<double>>{
  //            intro brkS  brkE  pre   gap   onDr  aftD  chop  outro
  SfxShape.hit: [.5, .7, .4, .4, .8, 1.0, .8, .9, .6],
  SfxShape.riser: [.5, .2, .8, 1.0, .3, .1, .2, .2, .2],
  SfxShape.phrase: [.9, .9, .7, .7, .6, .4, .3, .3, .8],
};

/// The kinds of place [p] uses for a sound of [shape], and the ones it
/// falls back on when those give too few.
(List<SfxSlotKind>, List<SfxSlotKind>) sfxKindsFor(
  SfxPlacementPreset p,
  SfxShape shape,
) {
  const k = SfxSlotKind.values;
  return switch (p) {
    SfxPlacementPreset.auto => (
      switch (shape) {
        SfxShape.hit => [
          SfxSlotKind.onDrop,
          SfxSlotKind.chop,
          SfxSlotKind.afterDrop,
          SfxSlotKind.gap,
          SfxSlotKind.breakStart,
        ],
        SfxShape.riser => [SfxSlotKind.preDrop, SfxSlotKind.breakEnd],
        SfxShape.phrase => [
          SfxSlotKind.intro,
          SfxSlotKind.breakStart,
          SfxSlotKind.preDrop,
          SfxSlotKind.gap,
          SfxSlotKind.outro,
        ],
      },
      k,
    ),
    SfxPlacementPreset.dropTag => (
      [SfxSlotKind.onDrop],
      [SfxSlotKind.afterDrop],
    ),
    SfxPlacementPreset.preDrop => (
      [SfxSlotKind.preDrop],
      [SfxSlotKind.gap, SfxSlotKind.breakEnd],
    ),
    SfxPlacementPreset.buildPeak => ([SfxSlotKind.gap], [SfxSlotKind.preDrop]),
    SfxPlacementPreset.afterDrop => (
      [SfxSlotKind.afterDrop, SfxSlotKind.chop],
      [SfxSlotKind.onDrop],
    ),
    SfxPlacementPreset.breakAccent => (
      [SfxSlotKind.breakStart, SfxSlotKind.breakEnd],
      [SfxSlotKind.intro, SfxSlotKind.outro],
    ),
    SfxPlacementPreset.introOutro => (
      [SfxSlotKind.intro, SfxSlotKind.outro],
      [SfxSlotKind.breakStart],
    ),
    SfxPlacementPreset.signature => (
      [SfxSlotKind.intro, SfxSlotKind.preDrop, SfxSlotKind.onDrop],
      [SfxSlotKind.preDrop],
    ),
    SfxPlacementPreset.sprinkle => (
      [SfxSlotKind.chop, SfxSlotKind.afterDrop, SfxSlotKind.breakStart],
      [SfxSlotKind.gap],
    ),
  };
}

/// How many times a sound plays at [amount] in an edit with [drops] drops,
/// the most per drop and the least time between two of its onsets (bars).
({int count, int perDrop, int spacingBars}) sfxAmountRule(
  SfxAmount amount,
  int drops,
) => switch (amount) {
  SfxAmount.once => (count: 1, perDrop: 1, spacingBars: 0),
  SfxAmount.few => (
    count: ((drops / 2).round() + 1).clamp(2, 4),
    perDrop: 1,
    spacingBars: 16,
  ),
  SfxAmount.some => (count: drops.clamp(3, 6), perDrop: 1, spacingBars: 8),
  SfxAmount.often => (
    count: (2 * drops).clamp(4, 10),
    perDrop: 2,
    spacingBars: 4,
  ),
  SfxAmount.lots => (
    count: (3 * drops).clamp(6, 16),
    perDrop: 2,
    spacingBars: 2,
  ),
};

/// Where an edit's sound FX may play to at the latest: the fade-out's
/// start, 2 s before a tape stop's end, the edit's end (less 50 ms).
double sfxEndCap(ZaagPlan plan, Analysis a, ZaagOptions o) {
  var cap =
      math.min(
        plan.endTime ?? a.duration,
        fadeFrom(o, a.duration, plan.barSec, plan.fadeBars),
      ) -
      0.05;
  if (o.ending == Ending.tapeStop && plan.endTime != null) {
    cap = math.min(cap, plan.endTime! - 2.0);
  }
  return cap;
}

/// The drops of [plan]: each kick part's start that is not the song's
/// start, nor DJ mode's outro that the last drop runs on into.
List<double> sfxDrops(ZaagPlan plan) => [
  for (final (i, s) in plan.kickSections.indexed)
    if (s.start > 0.5 * plan.barSec &&
        (i == 0 || s.start - plan.kickSections[i - 1].end > 0.05))
      s.start,
];

int _mix(int h, int v) {
  var x = (h ^ (v * 0x9E3779B1)) & 0xffffffff;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0xffffffff;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0xffffffff;
  return (x ^ (x >> 16)) & 0xffffffff;
}

/// The places [sounds] play in [plan] (made on [a], the analysis in output
/// time, with [o]), sorted by start. Sounds earlier in the list choose
/// first. No two hits overlap (tails included; a pre-drop sound may end
/// right where another's drop hit begins), nothing plays past the edit's
/// end, in the fade-out or in a gap the music is cut in (but the gap and
/// pre-drop sounds made for it). The same inputs always give the same
/// places; [take] only moves them when the style randomizes.
List<SfxPlacement> placeSfx(
  ZaagPlan plan,
  Analysis a,
  ZaagOptions o,
  List<SfxPlaceSound> sounds, {
  required int take,
}) {
  final drops = sfxDrops(plan);
  if (drops.isEmpty || sounds.isEmpty || a.beats.isEmpty) return const [];
  final endCap = sfxEndCap(plan, a, o);
  final barSec = plan.barSec;
  final beatSec = a.beatSec;
  final secs = plan.kickSections;
  final cutPauses = [
    for (final p in plan.pauses)
      if (p.cutMusic) p,
  ];

  double barT(int b) {
    if (a.bars == 0) return b * barSec;
    if (b < a.bars) return a.barStart(math.max(0, b));
    return a.barStart(a.bars - 1) + (b - a.bars + 1) * barSec;
  }

  double snap(double t) {
    var best = a.beats.first;
    for (final x in a.beats) {
      if ((x - t).abs() < (best - t).abs()) best = x;
    }
    return best;
  }

  final blocking = <double>[
    ...secs.map((s) => s.start),
    ...plan.builds.map((b) => b.start),
    ...cutPauses.map((p) => p.start),
    ...plan.openers.map((op) => op.end),
    ...plan.breakdowns.map((b) => b.start),
    ...plan.latinBars.map((b) => b.start),
    endCap,
  ]..sort();
  double nextBlock(double t) {
    for (final b in blocking) {
      if (b > t + 1e-3) return math.min(b, endCap);
    }
    return endCap;
  }

  bool inSpan(double t, double s, double e) => t >= s - 1e-6 && t < e - 1e-6;
  bool inCut(double t) => cutPauses.any((p) => inSpan(t, p.start, p.end));

  // The end of the last cut-music pause before [t] (or [floor]).
  double afterCuts(double t, double floor) {
    var f = floor;
    for (final p in cutPauses) {
      if (p.end <= t + 1e-6 && p.end > f) f = p.end;
    }
    return f;
  }

  int sectionOf(double d) => secs.indexWhere((s) => (s.start - d).abs() < 1e-6);
  double importanceOf(int n) =>
      n == 1 ? 1.0 : (n == drops.length ? 0.95 : 0.75);

  final slots = <_Slot>[];
  for (var di = 0; di < drops.length; di++) {
    final d = drops[di];
    final n = di + 1;
    final si = sectionOf(d);
    final sec = secs[si];
    final prevEnd = si > 0 ? secs[si - 1].end : 0.0;
    final imp = importanceOf(n);
    final build = plan.builds.where((b) => (b.end - d).abs() < 0.01);
    // Pre-drop: ends exactly on the downbeat; the build and up to 4 bars
    // before the drop are its room (not the part before).
    if (d < endCap) {
      slots.add(
        _Slot(
          SfxSlotKind.preDrop,
          d,
          endMode: true,
          winStart: math.max(
            prevEnd,
            math.min(
              d - 4 * barSec,
              build.isEmpty ? double.infinity : build.first.start,
            ),
          ),
          winEnd: d,
          drop: n,
          importance: imp,
        ),
      );
    }
    // The silent gap before the drop.
    for (final p in cutPauses) {
      if (p.start < d &&
          p.end <= d + 1e-3 &&
          p.end >= d - plan.kickBeat - 1e-3 &&
          p.end - p.start >= 0.25) {
        slots.add(
          _Slot(
            SfxSlotKind.gap,
            p.start,
            // A pre-roll of up to 0.25 s plays over the music before it.
            winStart: math.max(0, p.start - 0.25),
            winEnd: d,
            drop: n,
            importance: imp - 0.05,
            trimDb: -2,
          ),
        );
        break;
      }
    }
    // On the drop (and where an opener gives way to the full drop): an
    // 8th after its downbeat ([sfxDropLate]), so the drop's first
    // kick comes through as it does without sounds (not dipped, ducked or
    // limited harder under an impact on the same beat); nothing of the
    // sound before the downbeat.
    double onDropEnd(double at) {
      var e = math.min(at + 4 * barSec, nextBlock(at));
      for (final p in plan.pauses) {
        if (p.cutKicks && p.start > at + 0.5 * plan.kickBeat) {
          e = math.min(e, p.start);
          break;
        }
      }
      return math.min(e, sec.end + 2 * barSec);
    }

    slots.add(
      _Slot(
        SfxSlotKind.onDrop,
        d + sfxDropLate(plan, d),
        winStart: math.max(prevEnd, d),
        winEnd: onDropEnd(d),
        drop: n,
        importance: imp,
      ),
    );
    for (final op in plan.openers) {
      if ((op.start - d).abs() < 0.01 && op.end < sec.end - barSec) {
        slots.add(
          _Slot(
            SfxSlotKind.onDrop,
            op.end + sfxDropLate(plan, op.end),
            winStart: op.end,
            winEnd: onDropEnd(op.end),
            drop: n,
            importance: imp * 0.9,
          ),
        );
      }
    }
    // A bar or two into the drop.
    final phraseLen = si < plan.scriptParts.length
        ? plan.scriptParts[si].phraseLen
        : 8;
    final b0 = barAt(a, d + 1e-3);
    for (final k in const [2, 4]) {
      final at = barT(b0 + k);
      if (at >= sec.end - 2 * barSec) continue;
      if (plan.pauses.any((p) => inSpan(at, p.start, p.end)) ||
          plan.breakdowns.any((b) => inSpan(at, b.start, b.end)) ||
          plan.latinBars.any((b) => inSpan(at, b.start, b.end))) {
        continue;
      }
      final phraseEnd = barT(b0 + phraseLen * ((k + 1) / phraseLen).ceil());
      slots.add(
        _Slot(
          SfxSlotKind.afterDrop,
          at,
          winStart: at - 0.25,
          winEnd: math.min(phraseEnd, nextBlock(at)),
          drop: n,
          importance: 0.6,
        ),
      );
    }
  }

  // Stops and chops inside the drops, and breakdowns.
  int dropOfTime(double t) {
    var n = 0;
    for (var i = 0; i < drops.length; i++) {
      if (drops[i] <= t + 1e-6) n = i + 1;
    }
    return n;
  }

  bool inDrop(double t) =>
      secs.any((s) => t > s.start + 1e-3 && t < s.end - 1e-3);
  for (final p in plan.pauses) {
    if (!p.cutKicks || p.cutMusic) continue;
    if (p.end - p.start < 0.9 * beatSec || !inDrop(p.start)) continue;
    slots.add(
      _Slot(
        SfxSlotKind.chop,
        p.start,
        winStart: p.start - 0.25,
        winEnd: math.min(p.end + 0.5 * beatSec, nextBlock(p.start)),
        drop: dropOfTime(p.start),
        importance: 0.55,
      ),
    );
  }
  for (final b in plan.breakdowns) {
    if (!inDrop(b.start)) continue;
    slots.add(
      _Slot(
        SfxSlotKind.chop,
        b.start,
        winStart: b.start - 0.25,
        winEnd: math.min(b.end, nextBlock(b.start)),
        drop: dropOfTime(b.start),
        importance: 0.55,
      ),
    );
  }

  // Breaks: where a part ends, and where the build into the next begins.
  for (var si = 0; si < secs.length; si++) {
    final e = secs[si].end;
    final next = si + 1 < secs.length ? secs[si + 1].start : endCap;
    if (next - e < 4 * barSec || e >= endCap) continue;
    final at = snap(e);
    var end = next;
    for (final b in plan.builds) {
      if (b.start > at + 1e-3 && b.start < end) end = b.start;
    }
    end = math.min(end, nextBlock(at));
    final n = dropOfTime(secs[si].start);
    slots.add(
      _Slot(
        SfxSlotKind.breakStart,
        at,
        winStart: math.max(secs[si].start, at - 0.25),
        winEnd: end,
        drop: n,
        importance: 0.65,
        trimDb: -1,
        region: n == 0 ? 1 : n,
      ),
    );
  }
  for (final b in plan.builds) {
    final si = secs.indexWhere((s) => s.start >= b.end - 0.01);
    final prevEnd = si > 0 ? secs[si - 1].end : 0.0;
    if (b.start - prevEnd < 4 * barSec - 1e-3) continue;
    final n = dropOfTime(b.end + 1e-3);
    slots.add(
      _Slot(
        SfxSlotKind.breakEnd,
        b.start,
        endMode: true,
        winStart: afterCuts(b.start, prevEnd),
        winEnd: b.start,
        drop: n,
        importance: 0.6,
        trimDb: -1,
      ),
    );
  }

  // The intro and the ending.
  if (secs.isNotEmpty && secs.first.start >= 4 * barSec - 1e-3) {
    final first = secs.first.start;
    final intro = first >= 12 * barSec - 1e-3 ? 4 : 0;
    var end = first;
    for (final b in plan.builds) {
      if (b.start < end) end = b.start;
    }
    for (final t in plan.teases) {
      if (t.start < end && t.start > barT(intro) + 1e-3) end = t.start;
    }
    end = math.min(end, nextBlock(barT(intro)));
    for (final b in [intro, intro + 1]) {
      final at = barT(b);
      var lv = 1.0;
      for (final g in plan.levels) {
        if (at >= g.start - 1e-6 && at < g.end) lv = g.gainAt(at);
      }
      final trim = (20 * math.log(math.max(lv, 1e-6)) / math.ln10).clamp(
        -9.0,
        0.0,
      );
      slots.add(
        _Slot(
          SfxSlotKind.intro,
          at,
          winStart: 0,
          winEnd: end,
          importance: b == intro ? 0.7 : 0.65,
          trimDb: trim,
          region: 1,
        ),
      );
    }
  }
  if (secs.isNotEmpty) {
    final last = secs.last.end;
    if (endCap - last >= 2 * barSec) {
      final at = snap(last);
      slots.add(
        _Slot(
          SfxSlotKind.outro,
          at,
          winStart: math.max(secs.last.start, at - 0.25),
          winEnd: endCap,
          importance: 0.6,
          trimDb: -1,
          region: drops.length,
        ),
      );
    }
  }

  // Energy per block, for voices (they go where the song is quieter).
  final bd = plan.blockDb;
  double z(double t) {
    if (bd.length < 2) return 0;
    final s = [...bd]..sort();
    double q(double f) => s[((s.length - 1) * f).round()];
    final b = (barAt(a, t) ~/ 4).clamp(0, bd.length - 1);
    return (bd[b] - q(0.5)) / math.max(1.0, q(0.9) - q(0.1));
  }

  final jitterAmp = take == 0 || o.randomize == Randomize.off
      ? 0.0
      : (o.randomize == Randomize.lots ? 0.45 : 0.25);

  final placed = <SfxPlacement>[];
  final placedInfo = <SfxPlacement, SfxSoundInfo>{};

  for (final snd in sounds) {
    if (placed.length >= kSfxMaxHits) break;
    final info = snd.info;
    if (info.bodySec <= 0) continue;
    final seed = runSeed(takeSeed(a, take) ^ kSfxSeed, snd.index, 0);
    double u(SfxSlotKind kind, double anchor) {
      var h = _mix(seed, kind.index + 1);
      h = _mix(h, (anchor * 20).round());
      return h / 4294967296.0;
    }

    final rule = sfxAmountRule(snd.amount, drops.length);
    final spacing =
        (snd.placement == SfxPlacementPreset.sprinkle
            ? math.max(rule.spacingBars, 8)
            : rule.spacingBars) *
        barSec;
    final (kinds, fallback) = sfxKindsFor(snd.placement, info.shape);
    final mine = <SfxPlacement>[];

    // [c] fitted for this sound, its window clipped by what is placed.
    SfxPlacement? fit(_Slot c) {
      var winStart = math.max(0.0, c.winStart);
      var winEnd = math.min(c.winEnd, endCap);
      // Other kinds keep out of the gaps the music is cut in.
      if (c.kind != SfxSlotKind.gap && c.kind != SfxSlotKind.preDrop) {
        if (inCut(c.anchor) && !c.endMode) return null;
        for (final p in cutPauses) {
          if (p.start > c.anchor + 1e-3) winEnd = math.min(winEnd, p.start);
        }
      }
      final onsetLike = !c.endMode;
      for (final q in placed) {
        final qs = q.start + q.headCut - _pad, qe = q.end + _pad;
        // A pre-drop sound and another's drop hit meet at the downbeat.
        if (_meets(q, c, info)) {
          winStart = math.max(winStart, q.end - info.onsetSec);
          continue;
        }
        if (_meets2(c, q)) {
          winEnd = math.min(winEnd, q.anchor);
          continue;
        }
        if (qs >= c.anchor - 1e-6) {
          winEnd = math.min(winEnd, qs);
        } else if (qe <= c.anchor + 1e-6) {
          winStart = math.max(winStart, qe);
        } else {
          return null; // the anchor is inside another hit
        }
      }
      if (winEnd <= winStart) return null;
      final l = info.bodySec;
      if (onsetLike) {
        final start = c.anchor - info.onsetSec;
        if (start < winStart - 1e-9 || start < 0) return null;
        var bodyEnd = start + l;
        var cut = false;
        if (bodyEnd > winEnd) {
          final kept = winEnd - start;
          // Cutting only its quiet decay is fine; else most must stay.
          if (kept < math.max(0.4, 0.7 * l) && kept < info.loudEndSec + 0.03) {
            return null;
          }
          bodyEnd = winEnd;
          cut = true;
        }
        final end = math.min(winEnd, bodyEnd + info.tailSec);
        return SfxPlacement(
          sound: snd.index,
          kind: c.kind,
          drop: c.drop,
          anchor: c.anchor,
          start: start,
          bodyEnd: bodyEnd,
          end: math.max(end, bodyEnd),
          trimDb: c.trimDb,
          duckDepth: _duckDepth(c.kind),
          dipDb: _dipDb(c.kind, info.shape),
          bodyCut: cut,
        );
      }
      // End mode: the body (a riser's peak, else the end of its loud part)
      // ends on the anchor, exactly.
      final reach = info.shape == SfxShape.riser
          ? info.peakSec
          : info.loudEndSec;
      if (reach <= 0) return null;
      final start = c.anchor - reach;
      var head = 0.0;
      if (start < winStart - 1e-9) {
        if (info.shape == SfxShape.hit) return null;
        head = winStart - start;
        if (reach - head < 0.6 * reach) return null;
      }
      if (start + head < 0) return null;
      if (winEnd < c.anchor - 1e-6) return null;
      return SfxPlacement(
        sound: snd.index,
        kind: c.kind,
        drop: c.drop,
        anchor: c.anchor,
        start: start,
        headCut: head,
        bodyEnd: c.anchor,
        end: c.anchor,
        trimDb: c.trimDb,
        duckDepth: _duckDepth(c.kind),
        dipDb: _dipDb(c.kind, info.shape),
        bodyCut: reach < info.bodySec - 1e-3,
        endMode: true,
      );
    }

    double fitScore(SfxPlacement p, _Slot c) {
      final l = info.bodySec;
      final kept = p.endMode
          ? (p.bodyEnd - p.start - p.headCut) /
                math.max(
                  1e-3,
                  info.shape == SfxShape.riser ? info.peakSec : info.loudEndSec,
                )
          : (p.bodyEnd - p.start) / l;
      final tailAvail = c.endMode
          ? 0.0
          : math.min(c.winEnd, endCap) - p.bodyEnd;
      return kept.clamp(0.0, 1.0) *
          (0.6 + 0.4 * math.min(1.0, tailAvail / math.max(0.25, info.tailSec)));
    }

    double score(SfxPlacement p, _Slot c) {
      final pref = _pref[info.shape]![c.kind.index];
      final energy = info.shape == SfxShape.phrase && c.kind != SfxSlotKind.gap
          ? -math.max(0.0, z(c.anchor))
          : 0.0;
      return 0.45 * pref +
          0.25 * c.importance +
          0.20 * fitScore(p, c) +
          0.10 * energy +
          (u(c.kind, c.anchor) - 0.5) * jitterAmp;
    }

    // Whether [p] keeps this sound's and the others' rules.
    bool allowed(SfxPlacement p, {bool spaced = true}) {
      if (p.drop > 0 &&
          mine.where((m) => m.drop == p.drop).length >= rule.perDrop) {
        return false;
      }
      final on = p.onsetAt(info);
      for (final m in mine) {
        if ((m.anchor - p.anchor).abs() < 1e-6) return false;
        if (spaced &&
            spacing > 0 &&
            (m.onsetAt(info) - on).abs() < spacing - 1e-6) {
          return false;
        }
      }
      for (final q in placed) {
        if (q.sound == snd.index) continue;
        if (_meets(q, _slotOf(p), info) || _meets2(_slotOf(p), q)) continue;
        final qi = placedInfo[q]!;
        if ((q.onsetAt(qi) - on).abs() < barSec - 1e-6) return false;
      }
      return true;
    }

    final target = math.min(rule.count, kSfxMaxHits - placed.length);

    void accept(SfxPlacement p) {
      mine.add(p);
      placed.add(p);
      placedInfo[p] = info;
    }

    // Greedy over [pool]; with [spread], the first drop's best first, then
    // the last drop's.
    void greedy(List<_Slot> pool, {required bool spread}) {
      final regions = spread
          ? <int>[1, if (drops.length > 1) drops.length]
          : const <int>[];
      var ri = 0;
      while (mine.length < target) {
        final scored = <(SfxPlacement, _Slot, double)>[];
        for (final c in pool) {
          final p = fit(c);
          if (p == null || !allowed(p)) continue;
          scored.add((p, c, score(p, c)));
        }
        if (scored.isEmpty) return;
        scored.sort(
          (x, y) => x.$3 != y.$3
              ? y.$3.compareTo(x.$3)
              : x.$1.anchor.compareTo(y.$1.anchor),
        );
        var pick = scored.first;
        while (ri < regions.length) {
          final r = regions[ri++];
          final inR = scored.where((s) => s.$2.region == r);
          if (inR.isNotEmpty) {
            pick = inR.first;
            break;
          }
        }
        accept(pick.$1);
        pool.remove(pick.$2);
      }
    }

    List<_Slot> of(List<SfxSlotKind> ks) => [
      for (final c in slots)
        if (ks.contains(c.kind)) c,
    ];

    final spread =
        snd.amount == SfxAmount.few ||
        snd.amount == SfxAmount.some ||
        snd.placement == SfxPlacementPreset.signature;
    if (snd.placement == SfxPlacementPreset.signature) {
      // The intro (else the first drop's pre-drop), the first drop, the
      // last drop, then the other drops.
      _Slot? find(SfxSlotKind k, {int drop = 0}) {
        final c = slots.where((s) => s.kind == k && s.drop == drop);
        return c.isEmpty ? null : c.first;
      }

      // Each step takes its first candidate that fits (an intro slot at
      // the song's very start has no room for the sound's pre-roll).
      final recipe = <List<_Slot>>[
        [
          for (final s in slots)
            if (s.kind == SfxSlotKind.intro) s,
          for (final s in slots)
            if (s.kind == SfxSlotKind.preDrop && s.drop == 1) s,
        ],
        [?find(SfxSlotKind.onDrop, drop: 1)],
        if (drops.length > 1) [?find(SfxSlotKind.onDrop, drop: drops.length)],
      ];
      for (final step in recipe) {
        for (final c in step) {
          if (mine.length >= target) break;
          final p = fit(c);
          if (p != null && allowed(p, spaced: false)) {
            accept(p);
            break;
          }
        }
      }
      greedy([
        for (final c in slots)
          if (c.kind == SfxSlotKind.onDrop && !recipe.any((l) => l.contains(c)))
            c,
      ], spread: false);
    } else {
      greedy(of(kinds), spread: spread);
    }
    if (mine.length < target) greedy(of(fallback), spread: false);
  }
  placed.sort((x, y) => x.start.compareTo(y.start));
  return placed;
}

/// [q] (placed) is a pre-drop or gap sound that ends on the downbeat [c]
/// lands its drop hit on (another sound's), which may start under its
/// last few milliseconds.
bool _meets(SfxPlacement q, _Slot c, SfxSoundInfo info) =>
    (q.kind == SfxSlotKind.preDrop || q.kind == SfxSlotKind.gap) &&
    c.kind == SfxSlotKind.onDrop &&
    q.drop == c.drop &&
    q.drop > 0 &&
    q.end <= c.anchor + 1e-3 &&
    info.onsetSec <= _pad;

/// [c] is a pre-drop or gap slot ending on the downbeat of [q], another
/// sound's drop hit.
bool _meets2(_Slot c, SfxPlacement q) =>
    (c.kind == SfxSlotKind.preDrop || c.kind == SfxSlotKind.gap) &&
    q.kind == SfxSlotKind.onDrop &&
    q.drop == c.drop &&
    c.drop > 0 &&
    q.anchor >= c.winEnd - 1e-3 &&
    q.anchor - q.start <= _pad;

_Slot _slotOf(SfxPlacement p) => _Slot(
  p.kind,
  p.anchor,
  endMode: p.endMode,
  winStart: p.start,
  winEnd: p.end,
  drop: p.drop,
  importance: 0,
);

double _duckDepth(SfxSlotKind k) =>
    k == SfxSlotKind.onDrop ||
        k == SfxSlotKind.afterDrop ||
        k == SfxSlotKind.chop
    ? 0.5
    : 0.3;

double _dipDb(SfxSlotKind k, SfxShape s) => k == SfxSlotKind.gap
    ? 0
    : switch (s) {
        SfxShape.phrase => 3.0,
        SfxShape.hit => 1.5,
        SfxShape.riser => 0.0,
      };
