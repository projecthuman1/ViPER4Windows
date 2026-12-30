// A kick or a collection of the user's as a style: one sound whose tones are
// the places of the collection, with the rhythms that give every place its
// job. What it does not say itself (how it sits in the mix, which tempos it is
// made for) it has from the kick of the app its first main kick starts from.

import 'dart:math' as math;

import 'zaag_beat_kick.dart';
import 'zaag_design.dart';
import 'zaag_design_kick.dart';
import 'zaag_flavor.dart' show OwnKick, kIndustrialStyle;
import 'zaag_kick_levels.dart';
import 'zaag_kick_tekk.dart' show isTekkStyle;
import 'zaag_move_fit.dart' show kickFitOf;
import 'zaag_render.dart' show kTekkMix;

/// The one sound of such a style. Its tones are the jobs of [KickJob], in
/// their order (a single kick has one tone).
class DesignFlavor extends KickFlavor {
  /// The kick that plays each tone. An empty place has the one of the place
  /// nearest to its job.
  final List<KickDesign> places;

  DesignFlavor._(
    this.places, {
    required String style,
    required super.label,
    required super.help,
    required super.grooves,
    required KickFlavor? like,
  }) : super(
         id: style,
         bpm: like?.bpm ?? const (60, 320),
         fit: _always,
         strike: ((s) => strikeDesign(places[s.variation % places.length], s)),
         lowest: like?.lowest ?? 36.7,
         ownMetal: places.any((d) => flavorOfBase(d.base)?.ownMetal ?? false),
         variations: places.length,
         len: _longer(like?.len ?? const KickLen()),
         mix:
             like?.mix ??
             (isTekkStyle(places.first.base.style)
                 ? kTekkMix
                 : const KickMixRule()),
         // (The level a kick has in the app is in its strike.)
         slow: true,
         hardness: like?.hardness ?? 0.5,
         melodic: like?.melodic ?? false,
         rings: like?.rings ?? false,
         roomFrom: like?.roomFrom ?? 0,
         stopsClean: like?.stopsClean ?? false,
       );

  static double _always(SongFacts _) => 1;

  static KickLen _longer(KickLen l) => KickLen(
    most: l.most,
    rest: l.rest,
    tap: l.tap,
    fill: l.fill,
    earlyFrom: l.earlyFrom,
    fade: l.fade,
    stopFade: l.stopFade,
    lastFade: l.lastFade,
    ringsOut: l.ringsOut,
    longHolds: true,
  );

  bool get single => places.length == 1;

  /// The kick a hit of tone [variation] is.
  KickDesign place(int variation) => places[variation.abs() % places.length];

  /// Every other tone is another kick: a hit that names none is the main one.
  @override
  int get turning => 1;

  @override
  int harderTone(int tone) => tone;
}

/// What stands in for an empty place, the nearest first (then any there is).
const _instead = <KickJob, List<KickJob>>{
  KickJob.main: [KickJob.answer, KickJob.long],
  KickJob.answer: [KickJob.main],
  KickJob.long: [KickJob.main],
  KickJob.quick: [KickJob.fill, KickJob.main],
  KickJob.fill: [KickJob.quick, KickJob.main],
  KickJob.last: [KickJob.main],
  KickJob.extra: [KickJob.main],
  KickJob.extra2: [KickJob.extra, KickJob.main],
};

/// The kicks of the places of [pack], every one filled; empty where [kick]
/// (by its version) finds none at all.
List<KickDesign> placesOf(
  KickCollection pack,
  KickDesign? Function(String ref) kick,
) {
  final there = [
    for (var i = 0; i < kPlaces; i++)
      if (pack.kicks[i] case final ref?) kick(ref) else null,
  ];
  final any = there.nonNulls.firstOrNull;
  if (any == null) return const [];
  return [
    for (final job in KickJob.values)
      there[job.index] ??
          [
            for (final j in _instead[job]!) there[j.index],
          ].nonNulls.firstOrNull ??
          any,
  ];
}

/// [places] so that none is much louder or softer to the ear than the first
/// one: half of what is between their bases is made up for ([evenDb]). The first
/// one stays as it is, and so does every one on a kick as loud as its.
List<KickDesign> evenPlaces(List<KickDesign> places) {
  final first = places.first;
  final to = kickLevelsOf(first.base, driven: first.driven).ear;
  return [
    for (final k in places)
      switch (k.base == places.first.base
          ? 0.0
          : evenDb(k.base, to: to, driven: k.driven)) {
        0 => k,
        final by => k.copyWith(loud: k.loud + by),
      },
  ];
}

/// The style [name] (see [ownStyleName]) made of [places]: one kick, or those
/// of a collection. [label]: what the user called it.
OwnKick designStyle(String name, String label, List<KickDesign> places) {
  places = evenPlaces(places);
  final main = places.first, base = baseKickOf(main.base);
  final own = DesignFlavor._(
    List.unmodifiable(places),
    style: name,
    label: label,
    help: 'Your own.',
    grooves: places.length == 1
        ? [singleGroove(main)]
        : collectionGrooves(places),
    like: base == null
        ? flavorOfBase(baseKicks.first.base)
        : flavorOfBase(base.base),
  );
  return OwnKick(
    name,
    [own],
    // (Struck metal has a hard edge, see [OwnKick.evenGrid].)
    evenGrid: places.any((d) => d.base.style == kIndustrialStyle),
  );
}

// ---------------------------------------------------------------------------
// The rhythms

/// Writes rhythms: every hit is a place's own kick, as long as it is or as the
/// room up to the next one lets it.
class _Writer {
  final List<KickDesign> places;
  final _steps = <KickStep>[];
  _Writer(this.places);

  int _tone(KickJob job) => places.length == 1 ? 0 : job.index;
  KickDesign _of(KickJob job) => places[_tone(job)];

  /// One hit of [job] on kick beat [at], with [room] beats up to the next one.
  void hit(KickJob job, double at, double room) {
    final k = _of(job), len = math.min(k.beats, room);
    // (From a beat on its gallops play, and these are in its long form. One
    // of a beat without any is a plain kick.)
    final held = len >= 2 || len >= 1 && k.asMove != null;
    _steps.add(
      KickStep(
        (at * kTicksPerBeat).round(),
        beats: held || len < room - 1e-6 ? len : null,
        held: held,
        variation: _tone(job),
      ),
    );
  }

  /// [job] from [from] to [to], struck again whenever it is over (one that is
  /// shorter than a beat: on every beat, with its air).
  void fill(KickJob job, double from, double to) {
    final step = math.max(1.0, _of(job).beats);
    for (var t = from; t < to - 1e-6; t += step) {
      hit(job, t, math.min(step, to - t));
    }
  }

  /// [count] quick ones, [apart] beats from each other, with a little air.
  /// (Fewer and slower ones of a kick whose low is too thin for that.)
  void run(KickJob job, double from, int count, double apart) {
    final least = _least(job);
    if (apart < least) {
      count = math.max(1, (count * apart / least + 1e-6).floor());
      apart = least;
    }
    for (var i = 0; i < count; i++) {
      _steps.add(
        KickStep(
          ((from + i * apart) * kTicksPerBeat).round(),
          beats: 0.9 * math.min(apart, _of(job).beats),
          variation: _tone(job),
        ),
      );
    }
  }

  /// How near its hits may be, beats.
  double _least(KickJob job) {
    final fit = kickFitOf(_of(job).base, driven: _of(job).driven);
    return fit.weakRow
        ? 1 / 2
        : fit.thirdsOnly
        ? 1 / 3
        : 0;
  }

  /// t-t-t-t-ttt, from [from] on: a beat and a half. (A kick with a thin low
  /// plays it in thirds, or in halves.)
  void row(KickJob job, double from) {
    if (_least(job) > 0) {
      run(job, from, 1, 1 / 2);
      run(job, from + 0.5, 3, 1 / 3);
      return;
    }
    run(job, from, 4, 1 / 4);
    run(job, from + 1, 3, 1 / 6);
  }

  /// What was written, as [count] bars.
  List<List<KickStep>> bars(int count) => [
    for (var b = 0; b < count; b++)
      [
        for (final s in _steps)
          if (s.tick ~/ kTicksPerBar == b)
            KickStep(
              s.tick - b * kTicksPerBar,
              beats: s.beats,
              held: s.held,
              variation: s.variation,
            ),
      ],
  ];
}

List<List<KickStep>> _bars(
  List<KickDesign> places,
  int count,
  void Function(_Writer w) write,
) {
  final w = _Writer(places);
  write(w);
  return w.bars(count);
}

/// The rhythm of a kick that is used alone ([KickDesign.rhythm]), over two
/// bars.
KickGroove singleGroove(KickDesign k) {
  final places = [k];
  const m = KickJob.main;
  List<KickStep> bar(void Function(_Writer w) write) =>
      _bars(places, 1, write).single;
  return KickGroove(
    k.rhythm.id,
    _bars(places, 2, (w) {
      switch (k.rhythm) {
        case KickRhythm.straight:
          w.fill(m, 0, 8);
        case KickRhythm.longOne:
          w
            ..fill(m, 0, 7)
            ..hit(m, 7, 1);
        case KickRhythm.taa:
          w
            ..fill(m, 0, 7)
            ..hit(m, 7, 0.5)
            ..run(m, 7.5, 2, 1 / 4);
        case KickRhythm.speedUp:
          w
            ..fill(m, 0, 4)
            ..run(m, 4, 6, 1 / 3)
            ..run(m, 6, 10, 1 / 6);
        case KickRhythm.ttt:
          w
            ..fill(m, 0, 6.5)
            ..row(m, 6.5);
      }
    }),
    smallFills: [
      bar(
        (w) => w
          ..fill(m, 0, 3)
          ..run(m, 3, 2, 1 / 2),
      ),
      bar(
        (w) => w
          ..fill(m, 0, 2)
          ..run(m, 2, 4, 1 / 2),
      ),
    ],
    bigFills: [
      bar(
        (w) => w
          ..fill(m, 0, 2.5)
          ..row(m, 2.5),
      ),
    ],
  );
}

/// The drop patterns of a collection, four bars each.
List<KickGroove> collectionGrooves(List<KickDesign> places) {
  const main = KickJob.main, answer = KickJob.answer, long = KickJob.long;
  const quick = KickJob.quick, fill = KickJob.fill, last = KickJob.last;
  const extra = KickJob.extra, extra2 = KickJob.extra2;
  List<KickStep> bar(void Function(_Writer w) write) =>
      _bars(places, 1, write).single;
  // The call into the next line: a kick, and two quick ones after it.
  void call(_Writer w, double at) => w
    ..run(quick, at, 1, 1 / 2)
    ..run(quick, at + 0.5, 2, 1 / 4);
  final row = bar(
    (w) => w
      ..fill(main, 0, 2.5)
      ..row(fill, 2.5),
  );
  final small = [
    bar(
      (w) => w
        ..fill(main, 0, 3)
        ..run(fill, 3, 2, 1 / 2),
    ),
    bar(
      (w) => w
        ..fill(main, 0, 2)
        ..run(fill, 2, 4, 1 / 2),
    ),
  ];
  final big = [
    row,
    bar(
      (w) => w
        ..fill(main, 0, 2)
        ..fill(last, 2, 4),
    ),
  ];
  KickGroove four(String id, void Function(_Writer w) write) =>
      KickGroove(id, _bars(places, 4, write), smallFills: small, bigFills: big);
  return [
    four('own_seven', (w) {
      w
        ..fill(main, 0, 7)
        ..hit(answer, 7, 1)
        ..fill(main, 8, 15);
      call(w, 15);
    }),
    four('own_straight', (w) {
      w
        ..fill(main, 0, 7)
        ..hit(answer, 7, 1)
        ..fill(main, 8, 14)
        ..fill(answer, 14, 16);
    }),
    four('own_pairs', (w) {
      for (var b = 0; b < 16; b += 4) {
        w.fill(main, b + 0, b + 2);
        if (b < 12) {
          w.fill(answer, b + 2, b + 4);
        } else {
          w.hit(answer, 14, 1);
          call(w, 15);
        }
      }
    }),
    four('own_long', (w) {
      w
        ..fill(long, 0, 4)
        ..fill(main, 4, 7)
        ..hit(answer, 7, 1)
        ..fill(long, 8, 12)
        ..fill(main, 12, 15);
      call(w, 15);
    }),
    four('own_thirds', (w) {
      w
        ..fill(main, 0, 3)
        ..run(quick, 3, 3, 1 / 3)
        ..fill(main, 4, 6)
        ..fill(answer, 6, 8)
        ..fill(main, 8, 11)
        ..run(quick, 11, 3, 1 / 3)
        ..fill(extra, 12, 14)
        ..run(quick, 14, 6, 1 / 3);
    }),
    four('own_runs', (w) {
      w
        ..fill(extra, 0, 4)
        ..fill(main, 4, 6)
        ..run(quick, 6, 2, 1 / 2)
        ..run(quick, 7, 4, 1 / 4)
        ..fill(extra2, 8, 12)
        ..fill(answer, 12, 14.5)
        ..row(quick, 14.5);
    }),
  ];
}
