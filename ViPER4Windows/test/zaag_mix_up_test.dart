// Mix up: the kick changes its sound every 8 kick bars, always on a 1, with
// a stop, stabs or a dive in the last bar before it. (What it shares with the
// other styles that have flavors is in zaag_flavor_test.dart.)
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_flavor_test.dart' show flavorsIn, fresh, hitsOf, planOf;
import 'zaag_golden_test.dart' show goldenPlan, goldenSongs;
import 'zaag_plan_checks.dart';

/// Drops of 24, 32 and 40 bars with breaks of 8 at [bpm].
Analysis _song(double bpm) => steadySong(bpm, [
  ...List.filled(8, -30.0),
  for (final n in [24, 32, 40]) ...[
    ...List.filled(n, -11.0),
    ...List.filled(8, -28.0),
  ],
]);

OwnKick get _own => ownKicks[kMixUpStyle]!;

/// Every plan of the style, by name.
ZaagPlan _named(KickPlan plan, {int take = 1, Analysis? on, FlavorPicks? p}) =>
    planOf(
      fresh(kMixUpStyle)..kickFlavor = plan.id,
      take: take,
      on: on ?? _song(fresh(kMixUpStyle).targetBpm),
      picks: p,
    );

void main() {
  test('the style: after Switch-up, about 160 BPM, a picture and a help', () {
    final names = [for (final p in zaagPresets) p.name];
    expect(names.indexOf(kMixUpStyle), names.indexOf('Switch-up') + 1);
    final p = presetNamed(kMixUpStyle)!;
    expect(p.help, contains('every 8 bars'));
    final o = fresh(kMixUpStyle);
    expect(o.targetBpm, closeTo(160, 5));
    expect(o.switchUp, isFalse);
    expect(o.highNotes, HighZaag.ends);
    final page = File('lib/pages/zaag_page.dart').readAsStringSync();
    final icon = RegExp("'Mix up': '([a-z_0-9]+)'").firstMatch(page)![1];
    expect(File('assets/icons3d/$icon.png').existsSync(), isTrue);
  });

  test('its list is its plans, and what they name is there', () {
    expect(_own.plans, isNotEmpty);
    expect(flavorChoicesFor(kMixUpStyle).map((c) => c.label), [
      'Auto',
      for (final p in _own.plans) p.label,
    ]);
    // (One part may also play one sound, or a plan.)
    expect(
      _own.partChoices.map((c) => c.id),
      containsAll([
        for (final p in _own.plans) p.id,
        for (final f in _own.flavors)
          if (!_own.between.contains(f)) f.id,
      ]),
    );
    for (final p in _own.plans) {
      expect(flavorLabel(kMixUpStyle, p.id), p.label);
      expect(p.drops, isNotEmpty);
      for (final drop in p.drops) {
        expect(drop, isNotEmpty);
        for (final (i, b) in drop.indexed) {
          expect(_own.flavor(b.flavor), isNotNull, reason: b.flavor);
          if (i > 0) expect(b.flavor, isNot(drop[i - 1].flavor));
        }
      }
      for (final bar in [...p.stabs, ...p.dives]) {
        for (final s in bar) {
          expect(s.tick, inInclusiveRange(0, 4 * kFlavorTicks - 1));
        }
      }
    }
  });

  test('a new sound every 8 kick bars, always on a 1, never in between', () {
    for (final plan in _own.plans) {
      for (var take = 1; take <= 4; take++) {
        final p = _named(plan, take: take);
        final pick = p.picks[kMixUpStyle]!;
        expect(pick.id, plan.id);
        expect(p.kickSections.length, greaterThanOrEqualTo(3));
        for (final (si, s) in p.kickSections.indexed) {
          final want = plan.drops[(si + pick.groove) % plan.drops.length];
          final bar = 4 * p.kickBeat;
          var changes = 0;
          String? was;
          for (final h in hitsOf(p, s)) {
            final why = '${plan.id}, take $take, drop $si at ${h.t}';
            final at = ((h.t - s.start) / bar + 1e-4).floor();
            final block = at ~/ kBlockBars, last = at % kBlockBars == 7;
            final id = p.flavorOf(h)!.id;
            final now = want[block % want.length];
            final next = want[(block + 1) % want.length];
            if (now.end == BlockEnd.stabs && last) {
              expect(
                {now.flavor, next.flavor, for (final f in _own.between) f.id},
                contains(id),
                reason: why,
              );
            } else {
              expect(id, now.flavor, reason: why);
            }
            if (last) continue;
            if (was != null && id != was) {
              changes++;
              expect(
                (h.t - s.start) / bar % kBlockBars,
                closeTo(0, 1e-3),
                reason: why,
              );
            }
            was = id;
          }
          final blocks = ((s.end - s.start) / bar / kBlockBars).ceil();
          if (want.length > 1) expect(changes, blocks - 1);
        }
      }
    }
  });

  test('a block ends in its stop, its stabs or its dive', () {
    final seen = <BlockEnd, int>{};
    for (final plan in _own.plans) {
      final p = _named(plan);
      final pick = p.picks[kMixUpStyle]!;
      for (final (si, s) in p.kickSections.indexed) {
        final want = plan.drops[(si + pick.groove) % plan.drops.length];
        final bar = 4 * p.kickBeat;
        final bars = ((s.end - s.start) / bar).round();
        // (Not the drop's last bar, whose end is the break's.)
        for (var b = 0; 8 * b + 8 < bars; b++) {
          final from = s.start + (8 * b + 7) * bar, to = from + bar;
          final end = want[b % want.length].end;
          final why = '${plan.id} drop $si block $b: ${end.name}';
          final hits = [
            for (final h in hitsOf(p, s))
              if (h.t > from - 1e-3 && h.t < to - 1e-3) h,
          ];
          final stops = [
            for (final x in p.pauses)
              if (x.start > from - 1e-3 && x.end < to + 1e-3) x,
          ];
          List<int> ticks(List<KickStep> steps) => [
            for (final x in steps) x.tick,
          ];
          final played = [
            for (final h in hits)
              ((h.t - from) / p.kickBeat * kFlavorTicks).round(),
          ];
          switch (end) {
            case BlockEnd.stop:
              // The kicks out, the song playing on, till the next 1.
              expect(stops, isNotEmpty, reason: why);
              expect(stops.last.cutMusic, isFalse, reason: why);
              expect(stops.last.end, closeTo(to, 2e-3), reason: why);
            case BlockEnd.stabs:
              expect(
                plan.stabs.map(ticks),
                contains(equals(played)),
                reason: why,
              );
            case BlockEnd.dive:
              expect(
                plan.dives.map(ticks),
                contains(equals(played)),
                reason: why,
              );
              expect(
                hits.any((h) => h.bend != KickBend.none),
                isTrue,
                reason: why,
              );
            case BlockEnd.none:
              expect(hits, isNotEmpty, reason: why);
          }
          seen[end] = (seen[end] ?? 0) + 1;
        }
      }
    }
    for (final plan in _own.plans) {
      for (final b in plan.drops.expand((d) => d)) {
        expect(seen, contains(b.end));
      }
    }
  });

  test('drops of any length: no sound for less than half a block', () {
    for (final plan in _own.plans) {
      for (final size in [8, 6]) {
        for (var bars = 1; bars <= 45; bars++) {
          final laid = layFlavors(_own, FlavorPick(plan.id), [
            FlavorPart(bars, blockBars: size),
            FlavorPart(bars, blockBars: size),
          ], take: bars);
          for (final p in laid) {
            final why = '${plan.id}, $bars bars in blocks of $size';
            expect(p.length, bars, reason: why);
            var at = 0;
            for (final b in p.blocks) {
              expect(b.from, at, reason: why);
              expect(at % size, 0, reason: why);
              at += b.bars;
              if (bars >= size) {
                expect(2 * b.bars, greaterThanOrEqualTo(size), reason: why);
              }
              expect(2 * b.bars, lessThan(3 * size), reason: why);
              // The sound is there from the first hit of its first bar on.
              final first = p.bar(b.from);
              if (b.bars > 1) {
                expect(first.flavor.id, b.flavor.id, reason: why);
                expect(first.steps.first.tick, 0, reason: why);
              }
            }
            expect(at, bars, reason: why);
          }
        }
      }
    }
  });

  test('stabs come from the sounds made for them', () {
    for (final plan in _own.plans) {
      for (var take = 1; take <= 6; take++) {
        final laid = layFlavors(_own, FlavorPick(plan.id), [
          for (var i = 0; i < 3; i++) const FlavorPart(32),
        ], take: take);
        for (final b in [for (final p in laid) ...p.blocks]) {
          if (b.end != BlockEnd.stabs || b.lastFlavor == null) continue;
          expect([
            for (final f in _own.between) f.id,
          ], contains(b.lastFlavor!.id));
        }
      }
    }
  });

  test('at three kicks to two beats: 6 kick bars, 4 of the song', () {
    final own = fresh(kMixUpStyle)..ratio = TempoRatio.triplet;
    final a = steadySong(own.targetBpm / 1.5, [
      ...List.filled(8, -30.0),
      ...List.filled(24, -11.0),
      ...List.filled(8, -28.0),
      ...List.filled(24, -11.0),
    ]);
    for (final style in ownKicks.keys) {
      final o = fresh(style)..ratio = TempoRatio.triplet;
      for (var take = 1; take <= 3; take++) {
        final p = planKicks(a, 1.5, o, take: take);
        expect(p.kickBeat, closeTo(a.beatSec / 1.5, 1e-9));
        for (final s in p.kickSections) {
          expect(hitsOf(p, s).first.t, closeTo(s.start, 1e-3));
          if (style != kMixUpStyle) continue;
          String? was;
          for (final h in hitsOf(p, s)) {
            final song = (h.t - s.start) / (4 * a.beatSec);
            final id = p.flavorOf(h)!.id;
            if (song % 4 > 3.3) continue; // the last kick bar
            if (was != null && id != was) {
              expect(song % 4, closeTo(0, 1e-3), reason: 'at ${h.t}');
            }
            was = id;
          }
        }
      }
    }
  });

  test('a plan or one sound for one part; the others go on', () {
    final o = fresh(kMixUpStyle)..randomize = Randomize.off;
    final a = _song(o.targetBpm);
    final was = planOf(o, on: a);
    final s = was.kickSections[1];
    final from = (s.start / (16 * a.beatSec)).round();
    final to = (s.end / (16 * a.beatSec)).round();
    for (final id in [
      for (final f in _own.flavors) f.id,
      for (final p in _own.plans) p.id,
    ]) {
      final p = planOf(
        o,
        on: a,
        edits: ZaagEdits(
          input: 'song',
          blocks: a.bars ~/ 4,
          parts: {for (var b = from; b < to; b++) b: BlockEdit(flavor: id)},
        ),
      );
      if (_own.flavor(id) != null) {
        expect(flavorsIn(p, p.kickSections[1]), [id]);
      }
      for (final i in [0, 2]) {
        String kicks(ZaagPlan x) => [
          for (final h in hitsOf(x, x.kickSections[i]))
            '${h.t.toStringAsFixed(4)} ${h.bank} ${h.step} ${h.rise}',
        ].join('\n');
        expect(kicks(p), kicks(was), reason: '$id, then drop $i');
      }
    }
  });

  test('without fills or stops the sound still changes', () {
    for (final plan in _own.plans) {
      final o = fresh(kMixUpStyle)
        ..kickFlavor = plan.id
        ..fills = Fills.off
        ..pauses = Pauses.off;
      final p = planOf(o, on: _song(o.targetBpm));
      final drop = plan.drops[p.picks[kMixUpStyle]!.groove % plan.drops.length];
      expect(flavorsIn(p, p.kickSections.first), [
        for (var b = 0; b < 3; b++) drop[b % drop.length].flavor,
      ]);
    }
  });

  test('the low note that opens a break: once, on its first beat', () {
    final own = _own, was = ownKicks[kMixUpStyle]!;
    addTearDown(() => ownKicks[kMixUpStyle] = was);
    final f = own.flavors.first;
    final note = KickFlavor(
      id: 'test_note',
      label: 'Test note',
      help: 'A note.',
      bpm: (100, 320),
      fit: (_) => 0,
      strike: f.strike,
      grooves: f.grooves,
      len: const KickLen(most: 16, rest: 16),
    );
    ownKicks[kMixUpStyle] = OwnKick(
      kMixUpStyle,
      own.flavors,
      plans: own.plans,
      breakDrop: note,
    );
    final o = fresh(kMixUpStyle), a = _song(o.targetBpm);
    final p = planOf(o, on: a);
    final low = [
      for (final h in p.hits)
        if (p.flavorOf(h)?.id == 'test_note') h,
    ];
    expect(low.length, p.kickSections.length - 1);
    for (final (i, h) in low.indexed) {
      expect(h.t, closeTo(p.kickSections[i].end, 1e-3));
      expect(h.maxLen, inInclusiveRange(1.5, kBreakDropSec));
      expect(
        p.pauses.any((x) => x.cutKicks && x.start <= h.t && x.end > h.t + 0.01),
        isFalse,
      );
    }
    // No flavor to pick, and only after one of its own drops.
    expect(
      ownKicks[kMixUpStyle]!.choices.map((c) => c.id),
      isNot(contains('test_note')),
    );
    final mixed = planOf(o, on: a, mix: [fresh('Frenchcore')]);
    expect(
      mixed.hits.where((h) => mixed.flavorOf(h)?.id == 'test_note').length,
      [
        for (final s in mixed.kickSections.take(mixed.kickSections.length - 1))
          if (!flavorsIn(mixed, s).contains('-')) s,
      ].length,
    );
  });

  test('with P4.3 it plays the kick of Uptempo', () {
    final o = before44(fresh(kMixUpStyle));
    expect(o.ownPools, isFalse);
    Float32List kick(String voice) =>
        strikeV3(voice, hz: 49, beat: 0.375, rev: KickEngine.p43.rev, take: 2);
    expect(kick(kMixUpStyle), kick('Uptempo'));
    final p = goldenPlan(
      goldenSongs['G']!,
      presetNamed(kMixUpStyle)!,
      1,
      engine: KickEngine.p43,
    );
    expect(p.flavors, isEmpty);
    expect(p.hits, isNotEmpty);
  });
}
