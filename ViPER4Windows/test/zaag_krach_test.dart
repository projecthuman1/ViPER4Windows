// KRACH: long kicks that ring over the bar line. One hit each, struck again
// only where their note has to move, one sound per 8 bars. (What the style shares
// with the others that have flavors is in zaag_flavor_test.dart.)
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_pedal.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';

import 'zaag_flavor_test.dart' show fresh, hitsOf, planOf, song;
import 'zaag_golden_test.dart' show goldenPlan, goldenSongs;
import 'zaag_plan_checks.dart' show before44;

/// Drops of 24, 32 and 40 bars with breaks of 8 at 170 BPM in A minor, on
/// [chords], one after the other, each for [every] bars.
Analysis _song({
  List<int> chords = const [9],
  int every = 1,
  double bpm = 170,
}) {
  final barDb = [
    ...List.filled(8, -30.0),
    for (final n in [24, 32, 40]) ...[
      ...List.filled(n, -11.0),
      ...List.filled(8, -28.0),
    ],
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++) chords[b ~/ every % chords.length],
    ],
    duration: beats.last,
  );
}

/// A minor, F, C, G: a new chord on every bar.
const _moving = [9, 5, 0, 7];

/// A minor and G, eight bars of each (with `every: 8`).
const _slow = [9, 7];

OwnKick get _own => ownKicks[kKrachStyle]!;

ZaagPlan _plan(
  String flavor, {
  int take = 1,
  Analysis? on,
  void Function(ZaagOptions o)? set,
  ZaagEdits? edits,
}) {
  final o = fresh(kKrachStyle)..kickFlavor = flavor;
  set?.call(o);
  return planOf(o, take: take, on: on ?? _song(), edits: edits);
}

/// Kick beats from the start of [s] to [t].
double _at(ZaagPlan p, Section s, double t) => (t - s.start) / p.kickBeat;

/// Whether [h] rings over a bar line of its part [s].
bool _over(ZaagPlan p, Section s, KickHit h) {
  final from = _at(p, s, h.t), to = _at(p, s, h.t + h.maxLen);
  return (to - 0.05) ~/ 4 > (from + 0.01) ~/ 4;
}

void main() {
  group('the style', () {
    test('after Mix up, about 170 BPM, no drums, a picture and a help', () {
      final names = [for (final p in zaagPresets) p.name];
      expect(names.indexOf(kKrachStyle), names.indexOf(kMixUpStyle) + 1);
      expect(ownKicks.keys, contains(kKrachStyle));
      expect(presetNamed(kKrachStyle)!.help, contains('every 8 bars'));
      final o = fresh(kKrachStyle);
      expect((o.targetBpm, o.minBpm, o.maxBpm), (170.0, 150.0, 185.0));
      expect(o.percKit, Percussion.off);
      expect(o.pattern, ownPattern(kKrachStyle));
      expect(o.highNotes, HighZaag.ends);
      expect(styleGroupOf(o, o), StyleGroup.hard);
      final icon = styleIcon(kKrachStyle);
      expect(File('assets/icons3d/$icon.png').existsSync(), isTrue);
      for (final p in zaagPresets) {
        if (p.name != kKrachStyle) expect(styleIcon(p.name), isNot(icon));
      }
      final icons = kickIcons(_own.choices);
      expect(icons.toSet().length, icons.length);
      for (final i in icons) {
        expect(File('assets/icons3d/$i.png').existsSync(), isTrue, reason: i);
      }
    });

    test('a song gets faster by a stretch alone, never higher', () {
      final o = fresh(kKrachStyle);
      for (var bpm = 62.0; bpm <= 200; bpm++) {
        final p = tempoPlanFor(bpm, o);
        expect(p.semitones, 0, reason: '$bpm BPM');
        expect(p.speed, inInclusiveRange(0.85, 1.6), reason: '$bpm BPM');
      }
    });

    test('eight sounds, six ways through them', () {
      expect(_own.flavors.length, 8);
      expect(_own.plans.length, 6);
      expect(_own.between, isEmpty);
      expect(_own.longHolds, isTrue);
      for (final f in _own.flavors) {
        expect(f.len.longHolds, isTrue, reason: f.id);
        expect(f.lowest, inInclusiveRange(30, 40));
      }
      // The others hold theirs within a bar, as before (but Frenchcore's).
      for (final own in ownKicks.values) {
        if (own.voice != kKrachStyle && own.voice != kFrenchStyle) {
          expect(own.longHolds, isFalse, reason: own.voice);
        }
      }
      for (final p in _own.plans) {
        for (final d in p.drops) {
          for (var i = 1; i < d.length; i++) {
            expect(d[i].flavor, isNot(d[i - 1].flavor), reason: p.id);
          }
        }
      }
    });

    test('its melody: dark stabs and room', () {
      expect(remixRecipe(kKrachStyle).synths, {RemixKind.stab});
      expect(remixRecipe(kKrachStyle).pad, isFalse);
    });

    test('older kicks: a hard one of its own', () {
      expect(before44(fresh(kKrachStyle)).ownPools, isFalse);
      Float32List kick(String voice) => strikeV3(
        voice,
        hz: 49,
        beat: 0.353,
        rev: KickEngine.p43.rev,
        take: 2,
      );
      for (final other in ['Uptempo', 'Terror', kIndustrialStyle]) {
        expect(kick(kKrachStyle), isNot(kick(other)));
      }
      final p = goldenPlan(
        goldenSongs['G']!,
        presetNamed(kKrachStyle)!,
        1,
        engine: KickEngine.p43,
      );
      expect(p.flavors, isEmpty);
      expect(p.hits, isNotEmpty);
    });
  });

  group('the kicks into a drop', () {
    test('a build is made of the falling kicks, the drop is not', () {
      final into = _own.intoDrop!;
      final sounds = SynthBank.of(_own);
      final tones = <int>{};
      for (final plan in _own.plans) {
        for (var take = 0; take < 4; take++) {
          final p = _plan(plan.id, take: take);
          for (final h in p.hits) {
            final why = '${plan.id}|$take: ${h.t}';
            final inDrop = p.kickSections.any(
              (s) => h.t > s.start - 1e-3 && h.t < s.end - 1e-3,
            );
            if (p.flavorOf(h)?.id == into.id) {
              expect(inDrop, isFalse, reason: why);
              expect(h.hold, isNull, reason: why);
              tones.add(sounds[h.bank].local);
            }
          }
        }
      }
      expect(tones, {0, 1, 2});
    });

    test('no other style has them', () {
      for (final own in ownKicks.values) {
        if (own.voice != kKrachStyle) expect(own.intoDrop, isNull);
      }
      expect(_own.flavors, isNot(contains(_own.intoDrop)));
      expect(_own.choices.map((c) => c.id), isNot(contains('krach_drop')));
    });
  });

  group('the long kicks', () {
    test('ring over the bar line, with no hit inside them', () {
      for (final plan in _own.plans) {
        var over = 0, longest = 0.0;
        for (var take = 1; take <= 4; take++) {
          final p = _plan(plan.id, take: take);
          for (final s in p.kickSections) {
            final hits = hitsOf(p, s);
            for (final (i, h) in hits.indexed) {
              final why = '${plan.id} $take at ${_at(p, s, h.t)}';
              // Cut by the next one at the latest.
              if (i + 1 < hits.length) {
                expect(
                  h.t + h.maxLen,
                  lessThan(hits[i + 1].t + 1e-3),
                  reason: why,
                );
              }
              if (!p.ownHold(h)) continue;
              expect(h.sustain, isFalse, reason: why);
              expect(h.hold!.end, HoldEnd.cut, reason: why);
              longest = math.max(longest, h.maxLen / p.kickBeat);
              if (_over(p, s, h)) over++;
            }
          }
        }
        expect(over, greaterThan(20), reason: plan.id);
        expect(longest, inInclusiveRange(5.9, 7.01), reason: plan.id);
      }
    });

    test('stay on one note while the chords of the song go round', () {
      final a = _song(chords: _moving);
      for (final plan in _own.plans) {
        // (Its home, or in A, where that is too high, the note that is under
        // all of them.)
        for (final (on, step) in [(a.scaled(1, semitones: -2), 0), (a, -2)]) {
          final p = _plan(
            plan.id,
            on: on,
            set: (o) => o.highZaag = HighZaag.off,
          );
          expect(
            {
              for (final s in p.kickSections)
                for (final h in hitsOf(p, s)) h.step,
            },
            {step},
            reason: plan.id,
          );
        }
      }
      // (Another style goes with them, bar by bar.)
      final o = fresh(kIndustrialStyle)..highZaag = HighZaag.off;
      final p = planOf(o, take: 1, on: a);
      expect(
        {
          for (final s in p.kickSections)
            for (final h in hitsOf(p, s)) h.step,
        }.length,
        greaterThan(2),
      );
    });

    test('are struck again on the 1 where another chord comes to stay', () {
      final a = _song(chords: _slow, every: 8);
      for (final plan in _own.plans) {
        final still = _plan(plan.id, set: (o) => o.highZaag = HighZaag.off);
        final p = _plan(plan.id, on: a, set: (o) => o.highZaag = HighZaag.off);
        final notes = <int>{};
        for (final (si, s) in p.kickSections.indexed) {
          final was = [
            for (final h in hitsOf(still, still.kickSections[si])) h.t,
          ];
          for (final h in hitsOf(p, s)) {
            final from = _at(p, s, h.t), to = _at(p, s, h.t + h.maxLen);
            expect(
              (to - 0.05) ~/ 32,
              (from + 0.01) ~/ 32,
              reason: '${plan.id} at ${h.t}',
            );
            if (was.any((t) => (t - h.t).abs() < 1e-3)) continue;
            // (Only there, and on the note of the bar.)
            expect((_at(p, s, h.t) + 1e-4) % 32, closeTo(0, 1e-3));
            expect(h.hold, isNotNull);
          }
          for (final h in hitsOf(p, s)) {
            final bar = (h.t / (4 * p.kickBeat) + 1e-4).floor();
            notes.add(h.step);
            expect(
              ((h.step + 9) % 12 + 12) % 12,
              pedalNote(_slow[bar ~/ 8 % 2]),
              reason: '${plan.id} bar $bar',
            );
          }
        }
        expect(notes, {-5, -2}, reason: plan.id);
      }
      // A chord every two bars: only the ones that ring into a new one.
      final two = _plan('krach_long', on: _song(chords: _moving, every: 2));
      expect([
        for (final s in two.kickSections)
          for (final h in hitsOf(two, s))
            if (_over(two, s, h)) h,
      ], isNotEmpty);
    });

    test('most of the time, and the song is never alone for long', () {
      for (final plan in _own.plans) {
        for (final chords in const [
          [9],
          _moving,
        ]) {
          var held = 0.0, all = 0.0;
          for (var take = 1; take <= 6; take++) {
            final p = _plan(
              plan.id,
              take: take,
              on: _song(chords: chords),
            );
            for (final s in p.kickSections) {
              all += s.end - s.start;
              var rung = s.start;
              for (final h in hitsOf(p, s)) {
                expect(
                  (h.t - rung) / p.kickBeat,
                  lessThan(4.01),
                  reason: '${plan.id} $take, before ${_at(p, s, h.t)}',
                );
                rung = h.t + h.maxLen;
                if (h.hold != null) held += h.maxLen;
              }
              expect((s.end - rung) / p.kickBeat, lessThan(4.01));
            }
            // The song itself plays on through the stops in a drop.
            for (final x in p.pauses) {
              if (!x.cutMusic) continue;
              for (final s in p.kickSections) {
                expect(
                  x.start > s.start + 1 && x.end < s.end - 1,
                  isFalse,
                  reason: '${plan.id} $take at ${x.start}',
                );
              }
            }
          }
          expect(
            held / all,
            inInclusiveRange(0.5, 0.9),
            reason: '${plan.id} $chords',
          );
        }
      }
    });

    test('leave the song alone only now and then', () {
      for (final plan in _own.plans) {
        var alone = 0.0, all = 0.0, stops = 0;
        for (var take = 0; take < 8; take++) {
          final p = _plan(plan.id, take: take);
          for (final s in p.kickSections) {
            all += s.end - s.start;
            final hits = hitsOf(p, s);
            for (final (i, h) in hits.indexed) {
              final next = i + 1 < hits.length ? hits[i + 1].t : s.end;
              final gap = (next - h.t - h.maxLen) / p.kickBeat;
              expect(
                gap,
                lessThan(1.6),
                reason: '${plan.id} $take after ${_at(p, s, h.t)}',
              );
              if (gap < 0.2) continue;
              alone += next - h.t - h.maxLen;
              stops++;
            }
          }
        }
        // (But a drop has a stop.)
        expect(alone / all, inInclusiveRange(0.002, 0.05), reason: plan.id);
        expect(stops, greaterThan(20), reason: plan.id);
      }
    });

    test('a drop never starts as the one before it', () {
      final ways = <String>{};
      var held = 0, all = 0;
      for (final plan in _own.plans) {
        for (var take = 0; take < 12; take++) {
          final p = _plan(plan.id, take: take);
          var before = '';
          for (final s in p.kickSections) {
            final why = '${plan.id} $take at ${s.start}';
            final bar = [
              for (final h in hitsOf(p, s))
                if (_at(p, s, h.t) < 4 - 1e-3) h,
            ];
            expect(bar.first.t, closeTo(s.start, 1e-3), reason: why);
            // No stop in its first bar.
            for (var i = 1; i < bar.length; i++) {
              final h = bar[i - 1];
              expect(
                (bar[i].t - h.t - h.maxLen) / p.kickBeat,
                lessThan(0.1),
                reason: why,
              );
            }
            // Where its kicks are in its first two beats, and which are long.
            final way = [
              for (final h in bar)
                if (_at(p, s, h.t) < 2.01)
                  '${_at(p, s, h.t).toStringAsFixed(2)}'
                      '${h.hold == null ? '' : 'h'}',
            ].join(' ');
            expect(way, isNot(before), reason: why);
            before = way;
            ways.add(way);
            if (bar.first.hold != null) held++;
            all++;
          }
        }
      }
      expect(ways.length, greaterThan(6));
      expect(held / all, inInclusiveRange(0.1, 0.5));
    });

    test('without stops nothing waits for a kick that is not there', () {
      for (final plan in _own.plans) {
        for (var take = 1; take <= 3; take++) {
          final p = _plan(
            plan.id,
            take: take,
            set: (o) => o
              ..pauses = Pauses.off
              ..highZaag = HighZaag.off,
          );
          for (final s in p.kickSections) {
            var rung = s.start;
            for (final h in hitsOf(p, s)) {
              expect(
                (h.t - rung) / p.kickBeat,
                lessThan(1.8),
                reason: '${plan.id} $take before ${_at(p, s, h.t)}',
              );
              rung = h.t + h.maxLen;
            }
          }
        }
      }
    });

    test('three kicks to two beats of the song: the same', () {
      final o = fresh(kKrachStyle)
        ..kickFlavor = 'krach_long'
        ..ratio = TempoRatio.triplet;
      final a = _song(bpm: 170 / 1.5);
      final p = planKicks(a, 1.5, o, take: 1);
      var over = 0;
      for (final s in p.kickSections) {
        final hits = hitsOf(p, s);
        expect(hits.first.t, closeTo(s.start, 1e-3));
        for (final h in hits) {
          if (h.hold == null) continue;
          expect(h.maxLen / p.kickBeat, lessThan(7.01));
          if (_over(p, s, h)) over++;
        }
      }
      expect(over, greaterThan(5));
    });

    test('one part on one sound: the other drops go on as they were', () {
      final was = _plan('krach_long');
      final s = was.kickSections[1];
      final a = _song();
      final from = (s.start / (16 * a.beatSec)).round();
      final to = (s.end / (16 * a.beatSec)).round();
      final p = _plan(
        'krach_long',
        edits: ZaagEdits(
          input: 'song',
          blocks: a.bars ~/ 4,
          parts: {
            for (var b = from; b < to; b++) b: BlockEdit(flavor: 'krach_dark'),
          },
        ),
      );
      for (final i in [0, 2]) {
        List<(double, double)> kicks(ZaagPlan x) => [
          for (final h in hitsOf(x, x.kickSections[i])) (h.t, h.maxLen),
        ];
        expect(kicks(p), kicks(was));
      }
      expect(
        {for (final h in hitsOf(p, p.kickSections[1])) p.flavorOf(h)!.id},
        {'krach_dark'},
      );
    });

    test('a hold is cut by what comes next, and by no line it may cross', () {
      final f = _own.flavors.first, other = ownKicks['Terror']!.flavors.first;
      FlavorBar bar(List<KickStep> steps, [KickFlavor? of]) =>
          (steps: steps, flavor: of ?? f, variation: 0, special: false);
      const long = KickStep(24, beats: 6, held: true);
      GrooveHolds of(List<FlavorBar?> bars) => GrooveHolds(
        bars,
        end: bars.length * kTicksPerBar,
        songBar: kTicksPerBar,
      );
      List<(int, int)> play(GrooveHolds h, int Function(int) noteOf) => [
        for (final p in h.pieces(0, long, noteOf)) (p.from, p.to),
      ];
      // One note over the line; two notes: a hit each; the next kick.
      final two = of([
        bar(const [KickStep(0), long]),
        bar(const [KickStep(72)]),
      ]);
      expect(play(two, (_) => 0), [(24, 168)]);
      expect(play(two, (b) => b), [(24, 96), (96, 168)]);
      final cut = of([
        bar(const [long]),
        bar(const [KickStep(48)]),
      ]);
      expect(play(cut, (_) => 0), [(24, 144)]);
      // Up to the end of the part, and up to a bar with kicks of its own.
      expect(
        play(
          of([
            bar(const [long]),
          ]),
          (_) => 0,
        ),
        [(24, 96)],
      );
      expect(
        play(
          of([
            bar(const [long]),
            null,
          ]),
          (_) => 0,
        ),
        [(24, 96)],
      );
      // A bar that has no kick at its start plays its beats where nothing
      // rings into it, and only there.
      List<int> ticks(GrooveHolds h, int n) => [
        for (final s in h.stepsOf(n)) s.tick,
      ];
      expect(ticks(two, 1), [72]);
      final alone = of([
        null,
        bar(const [KickStep(72)]),
      ]);
      expect(ticks(alone, 1), [0, 24, 48, 72]);
      final through = of([
        bar(const [KickStep(0, beats: 8, held: true)]),
        bar(const []),
      ]);
      expect(through.heldOver(1), isTrue);
      expect(through.stepsOf(1), isEmpty);
      // (The other styles' bars are what they are.)
      final plain = of([
        null,
        bar(const [KickStep(72)], other),
      ]);
      expect(ticks(plain, 1), [72]);
      expect(plain.heldOver(1), isFalse);
    });

    test('a drop is never muffled by itself, only when asked', () {
      Iterable<DropOpen> openers(void Function(ZaagOptions o) set) sync* {
        for (var take = 0; take < 40; take++) {
          final o = fresh(kKrachStyle);
          set(o);
          final p = planOf(o, take: take, on: _song(bpm: 170));
          yield* p.openers.map((x) => x.kind);
        }
      }

      expect(openers((o) {}), isNot(contains(DropOpen.filtered)));
      expect(
        openers((o) => o.opener = DropOpen.filtered),
        contains(DropOpen.filtered),
      );
      expect(
        openers((o) => o.variation = Variation.wild),
        isNot(contains(DropOpen.filtered)),
      );
    });

    test('an opening ends on a full kick, whatever rings over it', () {
      for (final open in const [
        DropOpen.kickSolo,
        DropOpen.filtered,
        DropOpen.mutedBass,
        DropOpen.halfTime,
      ]) {
        for (final ratio in const [1.0, 2.0, 1.5]) {
          var seen = 0;
          for (final (i, id) in _own.choices.map((c) => c.id).indexed) {
            final o = fresh(kKrachStyle)
              ..kickFlavor = id
              ..opener = open;
            if (ratio == 1.5) o.ratio = TempoRatio.triplet;
            for (final bpm in const [120.0, 170.0]) {
              final p = planKicks(_song(bpm: bpm / ratio), ratio, o, take: i);
              for (final x in p.openers) {
                final why = '$id, ${open.name}, $ratio, $bpm: ${x.end}';
                final at = p.hits.where((h) => (h.t - x.end).abs() < 1e-3);
                expect(at, hasLength(1), reason: why);
                expect(at.single.hp, 0, reason: why);
                expect(at.single.gain, 1, reason: why);
                seen++;
              }
            }
          }
          expect(seen, greaterThan(5), reason: '${open.name} $ratio');
        }
      }
    });

    test('go on after a stop the user asked for in them', () {
      final s = song(85);
      final a = Analysis(
        bpm: s.bpm,
        beats: s.beats,
        downbeat: 0,
        key: s.key,
        barDb: s.barDb,
        barRoots: List.filled(s.barDb.length, 9),
        duration: s.duration,
      );
      final o = fresh(kKrachStyle)..kickFlavor = 'krach_dark_up';
      var seen = 0;
      for (final take in const [12, 25, 31]) {
        final p = planKicks(
          a,
          2,
          o,
          take: take,
          edits: ZaagEdits(
            input: 'song',
            blocks: a.bars ~/ 4,
            parts: {
              for (var b = 0; b < a.bars ~/ 4; b++)
                b: const BlockEdit(stopCount: 3),
            },
          ),
        );
        for (final x in p.pauses) {
          for (final s in p.kickSections) {
            if (x.cutMusic || x.start < s.start || x.end > s.end - 0.1) {
              continue;
            }
            final next = p.hits.firstWhere((h) => h.t > x.end - 1e-3);
            expect(
              (next.t - x.end) / p.kickBeat,
              lessThan(1.01),
              reason: '$take at ${x.end}',
            );
            seen++;
          }
        }
      }
      expect(seen, greaterThan(9));
    });

    test('go on after a bar the user played over', () {
      final a = _song();
      final was = _plan('krach_long');
      var again = 0;
      for (final k in planKicksOf(was, a)) {
        final h = k.planned;
        final end = k.pos + k.hit.maxLen / a.beatSec;
        final next = 4.0 * (k.bar + 1);
        if (!was.ownHold(h) || end < next + 1) continue;
        // One tap on the last beat of the bar it starts in.
        ZaagPlan plan(KickEdits x) => _plan(
          'krach_long',
          edits: ZaagEdits.empty('song', a.bars ~/ 4).withKicks(x),
        );
        final tap = KickEdit(next - 1, snap: const KickSnap(duck: 1), take: 1);
        final mine = KickEdits.none.put(tap).withPlayed({k.bar});
        final p = plan(mine);
        final at = p.hits
            .where((h) => (h.t - next * a.beatSec).abs() < 1e-3)
            .toList();
        expect(at, hasLength(1), reason: 'bar ${k.bar}');
        expect(p.ownHold(at.single), isTrue);
        expect(
          at.single.t + at.single.maxLen,
          closeTo(end * a.beatSec, 0.02),
          reason: 'bar ${k.bar}',
        );
        // (Not where the user's own long one rings, nor once it is deleted.)
        final long = mine.put(
          KickEdit(
            next - 1,
            snap: const KickSnap(
              duck: 1,
            ).withHold(KickHold(3, beatSec: a.beatSec)),
            take: 1,
          ),
        );
        final gone = mine.put(KickEdit(next, deleted: true));
        for (final x in [long, gone]) {
          expect(
            plan(x).hits.where((h) => (h.t - next * a.beatSec).abs() < 1e-3),
            isEmpty,
          );
        }
        if (++again == 6) break;
      }
      expect(again, 6);
    });

    test('a kick added in one is the rest of it', () {
      final tmp = Directory.systemTemp.createTempSync('zaag_krach');
      final z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
      final o = fresh(kKrachStyle)..kickFlavor = 'krach_long';
      z
        ..options = o
        ..edits = null
        ..error = null
        ..result = ZaagResult(
          output: '${tmp.path}/out.mp3',
          songBpm: 170,
          kickBpm: 170,
          speed: 1,
          kicksPerBeat: 1,
          key: 'Am',
          kickName: 'Kick',
          kickSemitones: 0,
          sections: 3,
          drops: 3,
          seconds: 1,
          stats: const RenderStats(0, 0, 0, 0, 0),
          input: '${tmp.path}/song.mp3',
          analysis: _song().toJson(),
          options: o.toJson(),
          envelope: const [],
          banks: _own.banks.length,
          bankNames: [for (final b in SynthBank.of(_own)) b.name],
          take: 1,
        );
      final c = ZaagEditorController(z);
      addTearDown(() {
        c.dispose();
        z
          ..result = null
          ..edits = null;
        tmp.deleteSync(recursive: true);
      });
      final long = c.kicks.firstWhere(
        (k) => c.plan.ownHold(k.hit) && c.lengthOf(k) >= 3.9,
      );
      final end = long.hit.t + long.hit.maxLen;
      final n = c.kicks.length;
      expect(c.addKickAt(long.hit.t + 2 * c.a.beatSec), isTrue);
      expect(c.kicks.length, n + 1);
      final added = c.kicks.firstWhere((k) => k.pos > long.pos + 0.1);
      expect(added.pos, closeTo(long.pos + 2, 0.01));
      expect(c.plan.ownHold(added.hit), isTrue);
      expect(added.hit.bank, long.hit.bank);
      expect(added.hit.t + added.hit.maxLen, closeTo(end, 0.02));
      c.undo();
      expect(c.kicks.length, n);
      // Beside them one is as short as ever.
      final short = c.kicks.firstWhere(
        (k) =>
            k.hit.hold == null &&
            k.hit.t > c.plan.kickSections[1].start &&
            c.kicks[k.index + 1].pos > k.pos + 0.9,
      );
      expect(c.addKickAt(short.hit.t + 0.5 * c.a.beatSec), isTrue);
      expect(c.selectedKicks.single.hit.hold, isNull);
    });

    test('an ending of one is heard to its end', () {
      const sr = 22050;
      final p = _plan('krach_long', set: (o) => o.kickEngine = KickEngine.auto);
      const s = Section(0, 4);
      final long = p.hits.firstWhere(p.ownHold);
      final o = fresh(kKrachStyle);
      final striker = BankStriker(o, kickBeat: p.kickBeat, sr: sr);
      final bank = SynthBank.of(_own)[long.bank];
      for (final beats in const [1.92, 4.0, 5.92]) {
        for (final end in HoldEnd.values) {
          // (Soft, so that nothing holds the mix down.)
          final h = long
              .copyAt(0.5, gainMul: 0.1)
              .withHold(long.hold!.copyWith(beats: beats, end: end));
          final one = ZaagPlan(
            [h],
            [s],
            const [],
            p.kickBeat,
            flavors: p.flavors,
            barSec: p.barSec,
          );
          final song = Float32List(2 * ((s.end + 1) * sr).round());
          renderZaag(
            song,
            sr,
            one,
            (h) => striker.strike(bank, h, 0, 9),
            o,
            noteHz: (_) => 55,
            heldKick: (h, hz, frames, _) =>
                striker.held(bank, h, hz, 9, frames)!,
            adaptiveMix: false,
          );
          final whole = HoldCache().of(
            striker.strike(bank, h, 0, 9),
            sr,
            h,
            55,
            sound: LongSound.kick,
            held: (hz, frames, _) => striker.held(bank, h, hz, 9, frames),
            heldHigh: true,
          );
          double level(Float32List x, double from) {
            var sum = 0.0;
            final a = (from * sr).round(),
                n = (0.125 * p.kickBeat * sr).round();
            for (var i = a; i < a + n; i++) {
              sum += x[2 * i] * x[2 * i];
            }
            return 10 * math.log(sum / n + 1e-20) / math.ln10;
          }

          // Its last moments against its middle, as when it is made alone.
          double fall(Float32List x, double from) =>
              level(x, from + h.maxLen - 0.16 * p.kickBeat) -
              level(x, from + 0.4 * h.maxLen);
          expect(
            fall(song, h.t),
            closeTo(fall(whole, 0), 1.5),
            reason: '$beats beats, ${end.name}',
          );
        }
      }
    });

    test('added ones are made of what is picked for them', () async {
      ZaagPlan plan(LongSound sound) => _plan(
        'krach_wall_first',
        set: (o) => o
          ..highZaag = HighZaag.off
          ..longKicks = LongKicks.always
          ..longSound = sound,
      );
      final kick = plan(LongSound.kick), other = plan(LongSound.screech);
      final own = [
        for (final h in other.hits)
          if (h.hold?.own ?? false) h,
      ];
      final added = [
        for (final h in other.hits)
          if (h.hold != null && !h.hold!.own) h,
      ];
      expect(own, isNotEmpty);
      expect(added, isNotEmpty);
      expect(own.every(other.ownHold), isTrue);
      expect(added.any(other.ownHold), isFalse);
      // (Made of the kick itself they are its kicks too.)
      expect(
        kick.hits.where((h) => h.hold != null).every(kick.ownHold),
        isTrue,
      );
      Future<int> heard(LongSound sound) async {
        final t = await makeTaste(
          fresh(kKrachStyle)
            ..highZaag = HighZaag.off
            ..longKicks = LongKicks.always
            ..longSound = sound,
          base: fresh(kKrachStyle),
        );
        return Object.hashAll(t.pcm);
      }

      expect(
        await heard(LongSound.screech),
        isNot(await heard(LongSound.kick)),
      );
      // What tells them apart is kept in a saved edit.
      for (final h in own.take(3).followedBy(added.take(3))) {
        final snap = KickSnap.fromJson(KickSnap.of(h).toJson())!;
        expect(snap.hold!.own, h.hold!.own);
        expect(snap.hold!.beats, h.hold!.beats);
      }
    });

    test('no control says they can be switched off', () {
      final base = fresh(kKrachStyle);
      final o = fresh(kKrachStyle)..longKicks = LongKicks.off;
      expect(
        _plan(
          'auto',
          set: (o) => o.longKicks = LongKicks.off,
        ).hits.any((h) => h.hold != null),
        isTrue,
      );
      final q = simpleQuestions.firstWhere((q) => q.id == 'long');
      expect(
        q.choices.first.whyNot!(o, base),
        contains('keeps its own long kicks'),
      );
      expect(q.selected(o, base), 1);
      expect(q.choices[1].works(o, base), isTrue);
      expect(arrangementSummary(o), isNot(contains('no long kicks')));
      expect(AutoLong.help(o), contains('Off keeps'));
      final hard = fresh('Uptempo')..longKicks = LongKicks.off;
      expect(q.choices.first.whyNot!(hard, fresh('Uptempo')), isNull);
      expect(arrangementSummary(hard), contains('no long kicks'));
    });

    test('the mood without long kicks adds none', () {
      final base = fresh(kKrachStyle), o = fresh(kKrachStyle);
      final mood = simpleMoods.firstWhere((m) => m.label == 'Next door');
      mood.apply(o, base);
      expect(o.longKicks, LongKicks.auto);
      expect(mood.on(o, base), isTrue);
      final hard = fresh('Terror');
      mood.apply(hard, fresh('Terror'));
      expect(hard.longKicks, LongKicks.off);
    });

    test('struck beside each other they are the same samples', () async {
      final p = _plan('krach_all'), banks = SynthBank.of(_own);
      final striker = BankStriker(
        fresh(kKrachStyle),
        kickBeat: p.kickBeat,
        sr: 22050,
      );
      final jobs = <String, StrikeAhead>{};
      for (final h in [
        ...p.hits.take(40),
        ...p.hits.where((h) => h.hold != null && p.ownHold(h)).take(4),
      ]) {
        final b = banks[h.bank];
        final frames = p.ownHold(h) ? (h.maxLen * 22050).round() : null;
        final id = frames == null
            ? striker.id(b, h, 0, 9)
            : striker.heldId(b, h, 9, frames);
        jobs[id] = (bank: b.name, hit: h, semis: 0, note: 9, frames: frames);
      }
      expect(jobs.length, greaterThan(5));
      expect(jobs.values.any((j) => j.frames != null), isTrue);
      final made = await strikeBeside(striker, jobs, workers: 3);
      expect(made.keys.toSet(), jobs.keys.toSet());
      for (final MapEntry(key: id, value: j) in jobs.entries) {
        final b = SynthBank.named(j.bank)!;
        expect(
          made[id],
          j.frames == null
              ? striker.strike(b, j.hit, 0, 9)
              : striker.held(b, j.hit, 0, 9, j.frames!),
          reason: id,
        );
      }
    });

    test('are as loud before a near kick as before a far one', () {
      final p = _plan('krach_long');
      final long = p.hits.firstWhere((h) => p.ownHold(h));
      final striker = BankStriker(
        fresh(kKrachStyle),
        kickBeat: p.kickBeat,
        sr: 44100,
      );
      for (final (i, b) in SynthBank.of(_own).indexed) {
        // (These play once, or in front of a drop: never held.)
        if ([_own.breakDrop, _own.intoDrop].contains(p.flavors[i])) continue;
        final far = long.withCut(KickCut.double);
        for (final cut in [KickCut.half, KickCut.third]) {
          final near = long.withCut(cut);
          expect(striker.id(b, near, 0, 9), striker.id(b, far, 0, 9));
          expect(striker.strike(b, near, 0, 9), striker.strike(b, far, 0, 9));
        }
      }
    });

    test('the landing is one only where the last kicks are', () {
      final a = _song();
      final t = a.barStart(24);
      const long = KickHold(4, beatSec: 60 / 170);
      KickHit landed(List<KickHit> hits) {
        final all = [...hits];
        expect(
          applyLanding(
            a: a,
            hits: all,
            pauses: [],
            section: Section(a.barStart(8), t),
            endTime: t,
            fadeFrom: null,
            kickBeats: 1,
            sidechain: 1,
            chops: false,
            beatTime: (pos) => pos * a.beatSec,
            beatIndex: (t) => (t / a.beatSec).round(),
            chordAt: (_) => 0,
          ),
          isNotNull,
        );
        return all.last;
      }

      KickHit hit(int bar, int bank, {KickHold? hold, double gate = 0}) =>
          KickHit(a.barStart(bar), 1, 0, 1, bank: bank, hold: hold, gate: gate);
      final short = hit(12, 3, gate: 0.1);
      expect(
        landed([hit(10, 1, hold: long.copyWith(own: true)), short]).bank,
        1,
      );
      expect(landed([hit(10, 1, hold: long), short]).bank, 3);
    });

    test('the edit lands on the kick of its last drop', () {
      for (final plan in _own.plans) {
        final p = _plan(plan.id);
        final last = p.kickSections.last;
        expect(p.land, isNotNull, reason: plan.id);
        final end = p.hits.where((h) => h.t > p.land!.t - 1.4).toList();
        final before = hitsOf(p, last).lastWhere((h) => h.t < p.land!.t - 1.5);
        for (final h in end) {
          expect(
            p.flavorOf(h)!.id,
            p.flavorOf(before)!.id,
            reason: '${plan.id} at ${h.t}',
          );
        }
      }
    });

    test('without a landing the last kick is a long one too', () {
      for (final plan in _own.plans) {
        final p = _plan(
          plan.id,
          set: (o) => o
            ..landing = Landing.off
            ..ending = Ending.lastKick,
        );
        expect(p.land, isNull);
        final last = p.hits.reduce((x, y) => y.t > x.t ? y : x);
        expect(p.ownHold(last), isTrue, reason: plan.id);
        expect(last.hold!.len, greaterThan(1.2), reason: plan.id);
        expect(p.flavorOf(last), isNot(_own.breakDrop), reason: plan.id);
      }
    });

    test('the last kick is one of the last part, whatever rang on after a '
        'stop', () {
      final a = _song();
      final metal = ownKicks[kIndustrialStyle]!.flavors;
      final first = _plan('auto').kickSections.first;
      final from = a.beats.indexWhere((t) => t > first.start - 1e-3) ~/ 16;
      for (final plan in _own.plans) {
        for (var take = 0; take < 12; take++) {
          final p = _plan(
            plan.id,
            take: take,
            set: (o) => o
              ..landing = Landing.off
              ..ending = Ending.lastKick,
            edits: ZaagEdits(
              input: 'song',
              blocks: a.bars ~/ 4,
              parts: {
                for (var b = from; b < from + 6; b++)
                  b: BlockEdit(stopCount: 1 + take % 3),
                for (var b = a.bars ~/ 8; b < a.bars ~/ 4; b++)
                  b: const BlockEdit(style: kIndustrialStyle),
              },
            ),
          );
          final last = p.hits.reduce((x, y) => y.t > x.t ? y : x);
          expect(
            metal,
            contains(p.flavorOf(last)),
            reason: '${plan.id}, take $take',
          );
        }
      }
    });

    test('a call that starts late lets the kick before it ring', () {
      var into = 0;
      for (final plan in _own.plans) {
        for (var take = 0; take < 8; take++) {
          final p = _plan(plan.id, take: take, on: _song(every: 8));
          for (final x in p.pauses) {
            if (x.cutMusic || x.end > p.kickSections.last.end - 0.5) continue;
            final before = p.hits.lastWhere((h) => h.t < x.start - 0.01);
            if (!p.ownHold(before)) continue;
            into++;
            expect(
              before.t + before.hold!.len,
              closeTo(x.start, 0.05),
              reason: '${plan.id}, take $take at ${x.start}',
            );
          }
        }
      }
      expect(into, greaterThan(0));
    });

    test('the stop before the last kick is only half a beat', () {
      for (final plan in _own.plans) {
        final p = _plan(plan.id, on: _song(every: 8));
        final last = p.hits.last;
        final stops = p.pauses.where((x) => (x.end - last.t).abs() < 0.05);
        expect(stops, isNotEmpty, reason: plan.id);
        for (final x in stops) {
          expect(last.t - x.start, closeTo(0.5 * p.kickBeat, 0.02));
        }
      }
    });

    test('the run before a drop is made of short kicks, however it opens', () {
      var runs = 0;
      for (final plan in _own.plans) {
        for (var take = 0; take < 4; take++) {
          final p = _plan(plan.id, take: take);
          for (final s in p.kickSections.skip(1)) {
            for (final h in p.hits) {
              if (h.shift == 0 || h.t > s.start - 0.05) continue;
              if (p.kickSections.any((o) => h.t >= o.start && h.t < o.end)) {
                continue;
              }
              runs++;
              expect(h.hold, isNull, reason: '${plan.id} at ${h.t}');
              expect(
                h.gate,
                closeTo(0.43 * p.kickBeat, 0.01),
                reason: '${plan.id} at ${h.t}',
              );
            }
          }
        }
      }
      expect(runs, greaterThan(0));
    });

    test('in the editor: taken away, kept, or made new around', () {
      final a = _song();
      final edits = ZaagEdits.empty('song', a.bars ~/ 4);
      ZaagPlan plan(KickEdits k) =>
          _plan('krach_long', edits: edits.withKicks(k));
      final was = plan(KickEdits.none);
      final s = was.kickSections[1];
      final kicks = planKicksOf(was, a);
      final long = kicks.firstWhere(
        (k) => k.hit.t > s.start + 1 && _over(was, s, k.hit),
      );
      // (In millionths: one that ends where the next one starts.)
      List<(int, int)> but(ZaagPlan p, double from, double to) => [
        for (final h in p.hits)
          if (h.t + h.maxLen < from + 1e-3 || h.t > to - 1e-3)
            ((h.t * 1e6).round(), (h.maxLen * 1e6).round()),
      ];
      final from = long.hit.t, to = from + long.hit.maxLen;
      // Away: nothing else moves, and nothing takes its place.
      final less = plan(KickEdits.none.put(KickEdit(long.pos, deleted: true)));
      expect(but(less, from, to), but(was, from, to));
      expect(less.hits.length, was.hits.length - 1);
      // Kept: as it was, whatever the bars around it get.
      final keep = KickEdits.none.put(
        KickEdit(
          long.pos,
          snap: KickSnap.of(long.planned),
          mark: KickMark.keep,
        ),
      );
      final kept = plan(keep);
      final same = kept.hits.singleWhere((h) => (h.t - from).abs() < 1e-6);
      expect(same.maxLen, closeTo(long.hit.maxLen, 1e-3));
      expect(kept.ownHold(same), isTrue);
      final bars = {long.bar + 1, long.bar + 2};
      final made = regenerateKicks(
        a: a,
        plan: kept,
        ideas: [
          for (var take = 2; take < 6; take++)
            _plan('krach_long', take: take, edits: edits.withKicks(keep)),
        ],
        edits: keep,
        bars: bars,
        seed: 1,
      );
      final after = plan(made.kicks);
      final held = after.hits.singleWhere((h) => (h.t - from).abs() < 1e-6);
      expect(held.hold, isNotNull);
      for (var i = 1; i < after.hits.length; i++) {
        final h = after.hits[i - 1];
        if (h.t < s.start || h.t > s.end) continue;
        expect(h.t + h.maxLen, lessThan(after.hits[i].t + 1e-3));
      }
    });

    test('they count as kicks of the style in the mix', () {
      final p = _plan('krach_long');
      final rule = flavorMix(p, [for (final f in _own.flavors) f.id])!;
      expect(rule.leadDb, _own.flavors.first.mix.leadDb);
      expect(rule.sungDb, greaterThan(0));
      for (final own in ownKicks.values) {
        if (own.voice == kKrachStyle) continue;
        for (final f in own.flavors) {
          expect(f.mix.sungDb, 0, reason: f.id);
        }
      }
      // A long kick that sings is a guest here too.
      final sings = [
        for (final h in p.hits)
          if (h.hold != null && h.hold!.high != HighTone.none) h,
      ];
      expect(sings, isNotEmpty);
      expect(sings.any(p.ownHold), isFalse);
    });

    test('one hit that stays: its low is steady for as long as it is held', () {
      const sr = 44100;
      final o = fresh(kKrachStyle);
      final p = _plan('krach_long');
      final striker = BankStriker(o, kickBeat: p.kickBeat, sr: sr);
      final banks = SynthBank.of(_own);
      final long = p.hits.firstWhere(
        (h) => p.ownHold(h) && h.maxLen > 5.5 * p.kickBeat,
      );
      final frames = (long.maxLen * sr).round();
      final x = striker.held(banks[long.bank], long, 55, 9, frames)!;
      expect(x.length, 2 * frames);
      // (The metal over it moves with every beat.)
      double level(double from, double to) {
        var re = 0.0, im = 0.0, n = 0;
        for (var i = (from * sr).round(); i < to * sr; i++) {
          final v = x[2 * i] + x[2 * i + 1], at = 2 * math.pi * 55 * i / sr;
          re += v * math.cos(at);
          im += v * math.sin(at);
          n++;
        }
        return 10 * math.log((re * re + im * im) / n / n) / math.ln10;
      }

      const turns = 1 / 55;
      final all = [
        for (var t = 0.42; t + turns < long.maxLen - 0.02; t += turns)
          level(t, t + turns),
      ];
      expect(all.reduce(math.max) - all.reduce(math.min), lessThan(1.5));
    });

    test('the song under them does not dip on the beats', () {
      const sr = 22050;
      final p = _plan('krach_long');
      final song = Float32List(2 * (_song().duration * sr).round());
      for (var i = 0; i < song.length; i++) {
        song[i] = 0.2 * math.sin(2 * math.pi * 700 * (i ~/ 2) / sr);
      }
      final silent = Float32List(2 * sr);
      final o = fresh(kKrachStyle)..kickFlavor = 'krach_long';
      renderZaag(song, sr, p, (_) => silent, o, adaptiveMix: false);
      double level(double t) {
        final from = (t * sr).round(), n = (0.02 * sr).round();
        var sum = 0.0;
        for (var i = from; i < from + n; i++) {
          sum += song[2 * i] * song[2 * i];
        }
        return 10 * math.log(sum / n + 1e-12) / math.ln10;
      }

      var seen = 0;
      for (final h in p.hits) {
        // (Not the first drop, on its way up from the intro, nor the landing.)
        if (h.t < p.kickSections[1].start || h == p.hits.last) continue;
        if (!p.ownHold(h) || h.maxLen < 3.5 * p.kickBeat) continue;
        final all = [
          for (var t = h.t + 0.15; t < h.t + h.maxLen - 0.15; t += 0.02)
            level(t),
        ];
        final why = '${h.t}';
        expect(all.first, greaterThan(-60), reason: why);
        expect(
          all.reduce(math.max) - all.reduce(math.min),
          lessThan(1),
          reason: why,
        );
        seen++;
      }
      expect(seen, greaterThan(10));
    });

    test('held as the kick itself, whatever long kicks are made of', () async {
      final base = fresh(kKrachStyle);
      Future<int> heard(LongSound sound) async {
        final t = await makeTaste(
          fresh(kKrachStyle)
            ..kickFlavor = 'krach_long'
            ..longSound = sound,
          base: base,
        );
        return Object.hashAll(t.pcm);
      }

      expect(await heard(LongSound.screech), await heard(LongSound.kick));
      expect(
        AutoLong.help(fresh(kKrachStyle)),
        contains('is made of long kicks'),
      );
      // Without its high notes too the choice says so.
      final o = fresh(kKrachStyle)..highZaag = HighZaag.off;
      expect(AutoLong.of(o), AutoLong.beat);
      expect(AutoLong.says(o), contains('made of them'));
      final hard = fresh('Terror')..highZaag = HighZaag.off;
      expect(AutoLong.says(hard), AutoLong.of(hard).label);
    });

    test('"Hear it" plays every way through the sounds', () async {
      final base = fresh(kKrachStyle);
      final heard = <int>{};
      for (final p in _own.plans.take(3)) {
        final t = await makeTaste(
          fresh(kKrachStyle)..kickFlavor = p.id,
          base: base,
        );
        expect(t.pcm.every((v) => v.isFinite && v.abs() <= 1), isTrue);
        heard.add(Object.hashAll(t.pcm.take(200000)));
      }
      expect(heard.length, 3);
    });
  });
}
