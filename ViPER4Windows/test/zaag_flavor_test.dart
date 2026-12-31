// The styles that have several kicks of their own (Terror, Uptempo,
// Hardstyle; Mix up has a test of its own): which one an edit plays, that
// another Zaagify plays another one and a Remake the same, how the drops
// share them, and that everything else stays as it was.
//
// Nothing here goes by what the flavors sound like or are called.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_live_mix.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart';

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';

/// The styles that stay on one flavor for a drop.
const _styles = ['Terror', 'Uptempo', 'Hardstyle', kIndustrialStyle];

/// Four drops of 16, 16, 32 and 16 bars in A minor, at a kick tempo of
/// [bpm], on chords of a bar and of two.
Analysis song(double bpm) {
  final barDb = [
    ...List.filled(8, -30.0),
    ...List.filled(16, -12.0),
    ...List.filled(8, -28.0),
    ...List.filled(16, -12.0),
    ...List.filled(8, -28.0),
    ...List.filled(32, -11.0),
    ...List.filled(8, -28.0),
    ...List.filled(16, -12.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++)
        const [9, 9, 5, 0, 7, 7, 9, 4][b % 8],
    ],
    duration: beats.last,
  );
}

/// [style] as the app comes with it.
ZaagOptions fresh(String style) => ZaagOptions.fromJson(
  withV36({
    for (final e in preset(style, randomize: Randomize.some).toJson().entries)
      if (!kAppWideOptions.contains(e.key)) e.key: e.value,
  }).cast<String, dynamic>(),
);

/// [style]'s plan on [song] at its own kick tempo.
ZaagPlan planOf(
  ZaagOptions o, {
  int take = 1,
  FlavorPicks? picks,
  ZaagEdits? edits,
  Analysis? on,
  List<ZaagOptions> mix = const [],
  TakeScript? script,
}) => planKicks(
  on ?? song(o.targetBpm),
  1,
  o,
  take: take,
  // (Kicks for the parts of a style without flavors.)
  otherBanks: {
    for (final k in KickKind.values)
      if (k != KickKind.auto) k: 3,
  },
  picks: picks,
  edits: edits,
  mix: mix,
  script: script,
  styleLib: presetLibrary(),
);

List<KickHit> hitsOf(ZaagPlan p, Section s) => [
  for (final h in p.hits)
    if (h.t > s.start - 1e-3 && h.t < s.end - 1e-3) h,
];

/// The flavors [s] plays, in their order.
List<String> flavorsIn(ZaagPlan p, Section s) {
  final out = <String>[];
  for (final h in hitsOf(p, s)) {
    final id = p.flavorOf(h)?.id ?? '-';
    if (out.isEmpty || out.last != id) out.add(id);
  }
  return out;
}

SongFacts facts(OwnKick own, {double? bpm, double x = 0.5}) => SongFacts(
  kickBpm: bpm ?? own.flavors.first.bpm.$1 + 5,
  homeHz: 55,
  energy: x,
  vocals: 1 - x,
  bassClarity: x,
  brightness: x,
);

String hashOf(Iterable<Float32List> all) {
  var h = 0xcbf29ce484222325;
  for (final x in all) {
    for (final v in x) {
      h ^= (v * 1e6).round() & 0xffffffff;
      h *= 0x100000001b3;
      h ^= h >>> 29;
    }
  }
  return h.toRadixString(16);
}

void main() {
  test('a kick a user kept stays the one it was: the tones that came later '
      'have the later places', () {
    final own = ownKicks[kKrachStyle]!;
    String name(int i) => '${own.banks[i].flavor.id} ${own.banks[i].variation}';
    expect(
      [for (var i = 0; i < 17; i++) name(i)],
      [
        for (final (id, n) in const [
          ('krach_wall', 3),
          ('krach_dark', 3),
          ('krach_tone', 2),
          ('krach_twin', 2),
          ('krach_bark', 2),
          ('krach_triplet', 2),
          ('krach_high', 2),
          ('krach_sub', 1),
        ])
          for (var v = 0; v < n; v++) '$id $v',
      ],
    );
    for (final k in ownKicks.values) {
      for (final (i, b) in k.banks.indexed) {
        expect(k.bankOf(b.flavor, b.variation), i, reason: '${k.voice} $i');
      }
      expect(k.banks.toSet(), hasLength(k.banks.length));
    }
  });

  group('the kicks', () {
    test('every one has a name of its own, saved and shown', () {
      expect(ownKicks.keys, [
        'Terror',
        'Uptempo',
        'Hardstyle',
        kMixUpStyle,
        kIndustrialStyle,
        kKrachStyle,
        kFrenchStyle,
      ]);
      final ids = <String>{}, names = <String>{};
      var banks = 0;
      for (final own in ownKicks.values) {
        expect(own.flavors.length, greaterThanOrEqualTo(2), reason: own.voice);
        for (final f in own.flavors) {
          expect(ids.add(f.id), isTrue, reason: f.id);
          expect(f.id, isNot(kAutoFlavor));
          expect(f.label, isNot(contains(' · ')));
          expect(f.label, isNotEmpty);
          expect(f.help, isNotEmpty);
          expect(f.variations, inInclusiveRange(1, 4));
          expect(own.flavor(f.id), f);
          expect(flavorLabel(own.voice, f.id), f.label);
        }
        for (final (i, b) in SynthBank.of(own).indexed) {
          banks++;
          expect(names.add(b.name), isTrue, reason: b.name);
          final back = SynthBank.named(b.name)!;
          expect(back.name, b.name);
          expect(back.flavor, own.banks[i].flavor);
          expect(back.local, own.banks[i].variation);
          expect(own.bankOf(back.flavor!, back.local), i);
        }
        expect(own.choices.first.id, kAutoFlavor);
        expect(
          own.choices.skip(1).map((c) => c.id),
          own.plans.isEmpty
              ? own.flavors.map((f) => f.id)
              : own.plans.map((p) => p.id),
        );
      }
      expect(banks, names.length);
      expect(flavorChoicesFor('Rawstyle'), isEmpty);
    });

    test('Recommended is P4.4 for them, and P4.3 for every other style', () {
      for (final p in zaagPresets) {
        final own = ownKicks.containsKey(p.name);
        expect(
          KickEngine.auto.forStyle(p.name),
          own ? KickEngine.p44 : KickEngine.p43,
          reason: p.name,
        );
        final o = fresh(p.name);
        expect(o.ownKickOf(o)?.voice, own ? p.name : null);
        for (final e in [KickEngine.p43, KickEngine.p42, KickEngine.v35]) {
          expect((o..kickEngine = e).ownKickOf(o), isNull);
          expect(o.ownPools, isFalse);
        }
        o.kickEngine = KickEngine.p44;
        expect(o.ownKickOf(o)?.voice, own ? p.name : null);
      }
      // Another kind of kick is that kind's.
      final o = fresh('Uptempo');
      expect((o..kickSound = KickSound3.gated).ownKickOf(o), isNull);
      o
        ..kickSound = KickSound3.style
        ..kickSource = KickSource.recorded;
      expect(o.ownKickOf(o), isNull);
    });

    test('the choice is saved, and a style starts on Auto', () {
      final o = fresh('Terror');
      expect(o.toJson().keys, isNot(contains('kickFlavor')));
      expect(o.toJson().keys, isNot(contains('flavorRhythm')));
      o
        ..kickFlavor = ownKicks['Terror']!.flavors.last.id
        ..flavorRhythm = false;
      final back = ZaagOptions.fromJson(
        (jsonDecode(jsonEncode(o.toJson())) as Map).cast<String, dynamic>(),
      );
      expect(back.kickFlavor, o.kickFlavor);
      expect(back.flavorRhythm, isFalse);
      expect(presetMatches(presetNamed('Terror')!, back), isFalse);
      presetNamed('Terror')!.apply(back);
      expect(back.kickFlavor, kAutoFlavor);
      expect(back.flavorRhythm, isTrue);
      // A part's own.
      final e = BlockEdit(flavor: o.kickFlavor);
      expect(e.isEmpty, isFalse);
      expect(BlockEdit.fromJson(e.toJson()).flavor, o.kickFlavor);
      expect(e.copyWith(kickDb: 2).flavor, o.kickFlavor);
      expect(e.copyWith(flavor: null).isEmpty, isTrue);
      expect(const BlockEdit().toJson(), isEmpty);
    });
  });

  group('the choice', () {
    test('the first Zaagify of a song: the one that suits it best', () {
      for (final own in ownKicks.values) {
        for (final x in [0.0, 0.3, 0.7, 1.0]) {
          final f = facts(own, x: x);
          final p = pickFlavor(own, f, take: 7);
          expect(p.groove, 0);
          // (A tone of the song's own where a style asks for it.)
          expect(p.variation, own.turns ? inInclusiveRange(0, 5) : 0);
          // (Whatever the take is.)
          expect(pickFlavor(own, f, take: 99), p);
          if (own.plans.isNotEmpty) continue;
          final best = own.flavors.map((k) => flavorFit(k, f)).reduce(math.max);
          expect(flavorFit(own.flavor(p.id)!, f), closeTo(best, 1e-9));
        }
      }
    });

    test('twelve presses: never the last again, and all that fit come up', () {
      for (final own in ownKicks.values) {
        for (final x in [0.1, 0.5, 0.9]) {
          final f = facts(own, x: x);
          final fits = [
            if (own.plans.isEmpty)
              for (final k in own.flavors)
                if (flavorFit(k, f) >= kFlavorFits) k.id,
          ];
          final seen = <FlavorPick>[];
          for (var press = 1; press <= 12; press++) {
            final p = pickFlavor(own, f, take: press * 7919, recent: seen);
            final why = '${own.voice} $x press $press: $p after $seen';
            if (seen.isNotEmpty) {
              expect(p, isNot(seen.last), reason: why);
              if (math.max(own.flavors.length, own.plans.length) > 1 &&
                  own.plans.length != 1) {
                expect(p.id, isNot(seen.last.id), reason: why);
              }
              if (fits.length >= 4 && seen.length > 1) {
                expect(p.id, isNot(seen[seen.length - 2].id), reason: why);
              }
              // The same one again: never in the same rhythm, if it has
              // another.
              final again = seen.where((s) => s.id == p.id).lastOrNull;
              final k = own.flavor(p.id);
              if (again != null && k != null && k.grooves.length > 1) {
                expect(p.groove, isNot(again.groove), reason: why);
              }
            }
            if (fits.length > 1) expect(fits, contains(p.id), reason: why);
            seen.add(p);
          }
          if (own.plans.isEmpty) {
            expect(
              seen.map((p) => p.id).toSet().length,
              greaterThanOrEqualTo(math.min(3, fits.length)),
              reason: '${own.voice} $x: $seen',
            );
          }
        }
      }
    });

    test('one press after another: other kicks in every drop', () {
      for (final own in ownKicks.values) {
        for (final x in [0.2, 0.5, 0.8]) {
          final f = facts(own, x: x);
          final seen = <FlavorPick>[];
          var fresh = 0, presses = 0, opens = 0;
          for (var press = 1; press <= 40; press++) {
            final p = pickFlavor(own, f, take: press * 104729, recent: seen);
            if (seen.isNotEmpty) {
              final was = seen.last;
              presses++;
              if (own.plans.isEmpty) {
                // The lead of the drops between: rarely one just heard.
                if (!{was.id, ...was.others}.contains(p.others.firstOrNull)) {
                  fresh++;
                }
                for (final (i, id) in p.others.indexed) {
                  expect(was.others.elementAtOrNull(i), isNot(id));
                }
              } else {
                String first(FlavorPick p) {
                  final d = own.plan(p.id)!.drops;
                  return d[p.groove % d.length].first.flavor;
                }

                expect(first(p), isNot(first(was)));
                opens++;
              }
            }
            seen.add(p);
          }
          final why = '${own.voice} $x';
          // What was not heard for long is as likely as its fit says: all of
          // them come up, none of them most of the time.
          final n = <String, int>{};
          for (final p in seen) {
            n[p.id] = (n[p.id] ?? 0) + 1;
          }
          expect(n.values.reduce(math.max), lessThanOrEqualTo(20), reason: why);
          if (own.plans.isEmpty) {
            final good = own.flavors.where((k) => flavorFit(k, f) >= 0.5);
            if (good.length >= 5) {
              expect(fresh, greaterThan(0.5 * presses), reason: why);
            }
          } else {
            expect(opens, presses, reason: why);
          }
        }
      }
    });

    test('a kick made for another tempo is no choice', () {
      for (final style in _styles) {
        for (final f in ownKicks[style]!.flavors) {
          final (lo, hi) = f.bpm;
          double at(double bpm) =>
              flavorFit(f, SongFacts(kickBpm: bpm, homeHz: 55));
          expect(at((lo + hi) / 2), greaterThanOrEqualTo(at(hi * 1.3)));
          expect(at(hi * 1.1), lessThan(kFlavorFits));
          expect(at(lo * 0.9), lessThan(kFlavorFits));
        }
      }
    });

    test('a named one always leads, each time in another way', () {
      for (final style in _styles) {
        final own = ownKicks[style]!;
        for (final f in own.flavors) {
          final seen = <FlavorPick>[];
          for (var press = 1; press <= 6; press++) {
            final p = pickFlavor(
              own,
              facts(own),
              take: press * 31,
              recent: seen,
              chosen: f.id,
            );
            expect(p.id, f.id);
            expect(p.others, isEmpty);
            if (seen.isNotEmpty && f.grooves.length > 1) {
              expect(p, isNot(seen.last));
            }
            seen.add(p);
          }
          final o = fresh(style)..kickFlavor = f.id;
          final plan = planOf(o, take: 5);
          expect(plan.picks[style]!.id, f.id);
          for (final s in plan.kickSections) {
            expect(flavorsIn(plan, s), [f.id], reason: '$style ${f.id}');
          }
        }
      }
    });
  });

  group('a plan', () {
    test('one kick a drop; it changes only at a line of 16 in a long one', () {
      for (final style in _styles) {
        final own = ownKicks[style]!;
        var different = 0;
        for (var take = 1; take <= 8; take++) {
          final f = facts(own, bpm: fresh(style).targetBpm);
          final pick = pickFlavor(
            own,
            f,
            take: take,
            recent: [if (take > 1) pickFlavor(own, f, take: 0)],
          );
          final p = planOf(fresh(style), take: take, picks: {style: pick});
          expect(p.picks[style], pick);
          final leads = <String>[];
          for (final (i, s) in p.kickSections.indexed) {
            final why = '$style, take $take, drop $i';
            final ids = flavorsIn(p, s);
            expect(ids, isNot(contains('-')), reason: why);
            expect({pick.id, ...pick.others}, containsAll(ids), reason: why);
            final bars = (s.end - s.start) / p.kickBeat / 4;
            if (bars < 31.9) expect(ids.length, 1, reason: why);
            expect(ids.length, lessThanOrEqualTo(2), reason: why);
            if (ids.length == 2) {
              final at = hitsOf(
                p,
                s,
              ).firstWhere((h) => p.flavorOf(h)!.id == ids[1]).t;
              final bar = (at - s.start) / p.kickBeat / 4;
              expect(bar % 16, closeTo(0, 1e-3), reason: why);
            }
            leads.add(ids.first);
          }
          if (p.kickSections.length > 1) {
            expect(leads.first, pick.id);
            if (leads.toSet().length > 1) different++;
            // The last one: the lead again, or a harder one.
            final end = own.flavor(flavorsIn(p, p.kickSections.last).last)!;
            expect(
              end.hardness,
              greaterThanOrEqualTo(own.flavor(pick.id)!.hardness - 1e-9),
            );
          }
        }
        expect(different, greaterThan(0), reason: style);
      }
    });

    test('on the notes of the song, a drop on its 1, no hole in it', () {
      for (final style in _styles) {
        for (var take = 1; take <= 6; take++) {
          final o = fresh(style), a = song(o.targetBpm);
          final p = planOf(o, take: take, on: a);
          expectInKey(p, a, style);
          for (final s in p.kickSections) {
            final hits = hitsOf(p, s);
            expect(hits.first.t, closeTo(s.start, 1e-3));
            for (final (i, h) in hits.indexed) {
              final why = '$style, take $take at ${h.t}';
              // The bar's own note, and what the flavor's rhythm adds.
              final bar = ((h.t + 1e-6) / (4 * a.beatSec)).floor();
              expect((h.step - (a.barRoots[bar] - 9)) % 12, 0, reason: why);
              expect(h.maxLen, greaterThan(0.02), reason: why);
              if (i + 1 >= hits.length || h.gate > 0) continue;
              final next = hits[i + 1].t;
              if (p.pauses.any((x) => x.start < next && x.end > h.t + 0.01)) {
                continue;
              }
              // Up to the next one; before a rest, its own length.
              final len = p.flavorOf(h)!.len;
              if (next - h.t <= len.most * p.kickBeat + 0.01) {
                expect(next - h.t - h.maxLen, lessThan(0.02), reason: why);
              } else {
                expect(
                  h.maxLen,
                  greaterThan(len.rest * p.kickBeat - 0.02),
                  reason: why,
                );
              }
            }
          }
        }
      }
    });

    test('a fill at the end of a drop plays to its last hit', () {
      var filled = 0;
      for (final style in ownKicks.keys) {
        for (var take = 1; take <= 8; take++) {
          final p = planOf(fresh(style), take: take);
          for (final s in p.kickSections.take(p.kickSections.length - 1)) {
            final hits = hitsOf(p, s);
            // (A stop cuts no kick that still plays, and where kicks go on
            // up to the end there is none.)
            final end = p.pauses.where(
              (x) => x.cutKicks && (x.end - s.end).abs() < 0.01,
            );
            final late = hits.where((h) => h.t > s.end - 1.1 * p.kickBeat);
            if (late.isEmpty) continue;
            filled++;
            for (final x in end) {
              expect(
                hits.last.t,
                lessThan(x.start + 1e-3),
                reason: '$style, take $take',
              );
            }
          }
        }
      }
      expect(filled, greaterThan(10));
    });

    test('in a major song the thirds of a rhythm are major', () {
      for (final style in ownKicks.keys) {
        for (var take = 1; take <= 6; take++) {
          final o = fresh(style);
          final a = steadySong(
            o.targetBpm,
            [
              for (var d = 0; d < 3; d++) ...[
                ...List.filled(8, -30.0),
                ...List.filled(32, -10.0),
              ],
            ],
            key: const SongKey(0, false, 0.9),
            // C, F, G and C again.
            barRoots: [
              for (var b = 0; b < 120; b++) const [0, 5, 7, 0][b % 4],
            ],
          );
          final p = planOf(o, take: take, on: a);
          expectInKey(p, a, '$style, take $take');
          for (final h in p.hits) {
            if (h.hold != null) continue;
            expect(h.rise % 12, isNot(3), reason: '$style, take $take');
          }
        }
      }
    });

    test('its own rhythms, unless the user picks a pattern', () {
      for (final style in _styles) {
        Set<int> ticks(ZaagPlan p) => {
          for (final s in p.kickSections)
            for (final h in hitsOf(p, s))
              if (h.hold == null)
                ((h.t - s.start) / p.kickBeat * kFlavorTicks).round() %
                    (4 * kFlavorTicks),
        };
        final off = planOf(fresh(style)..flavorRhythm = false);
        final picked = planOf(fresh(style)..pattern = KickPattern.gallop);
        final own = planOf(fresh(style));
        expect(own.scriptParts.every((s) => s.o.ownGroove), isTrue);
        expect(off.scriptParts.any((s) => s.o.ownGroove), isFalse);
        expect(picked.scriptParts.any((s) => s.o.ownGroove), isFalse);
        expect(
          ticks(picked),
          containsAll([for (final s in KickPattern.gallop.sixteenths) 6 * s]),
          reason: style,
        );
        // (The sound is the flavor's either way.)
        for (final p in [off, picked]) {
          for (final s in p.kickSections) {
            expect(flavorsIn(p, s), isNot(contains('-')), reason: style);
          }
        }
      }
    });

    test('a Remake plays the same kicks, another take others', () {
      for (final style in _styles) {
        final o = fresh(style);
        final was = planOf(o, take: 3);
        final again = planOf(
          o,
          take: 3,
          picks: picksFromJson(jsonDecode(jsonEncode(picksToJson(was.picks)))),
        );
        expect(planKey(again), planKey(was));
        expect(again.picks, was.picks);
        final own = ownKicks[style]!;
        final next = pickFlavor(
          own,
          facts(own, bpm: o.targetBpm),
          take: 4,
          recent: [was.picks[style]!],
        );
        final other = planOf(o, take: 4, picks: {style: next});
        expect(planKey(other), isNot(planKey(was)));
        expect(
          flavorsIn(other, other.kickSections.first),
          isNot(flavorsIn(was, was.kickSections.first)),
        );
      }
    });

    test('a high zaag only at phrase ends, a choice of the user wins', () {
      int high(ZaagPlan p) => p.hits
          .where((h) => h.hold != null && h.hold!.high != HighTone.none)
          .length;
      for (final style in _styles) {
        final o = fresh(style);
        expect(o.highNotes, HighZaag.ends);
        expect(AutoLong.of(o), AutoLong.accents);
        final auto = high(planOf(o));
        // (None over metal that rings at one pitch of its own.)
        final rings = ownKicks[style]!.flavors.first.rings;
        expect(auto, rings ? 0 : inInclusiveRange(1, 7), reason: style);
        expect(high(planOf(fresh(style)..highZaag = HighZaag.off)), 0);
        expect(
          high(planOf(fresh(style)..highZaag = HighZaag.lots)),
          greaterThan(auto),
        );
        // Every long kick through one drop: held, and one flavor's still.
        final p = planOf(fresh(style)..longKicks = LongKicks.always);
        expect(p.hits.where((h) => h.hold != null).length, greaterThan(4));
        for (final h in p.hits) {
          if (h.hold != null) expect(p.flavorOf(h), isNotNull);
        }
      }
    });

    test('what is picked for one part changes no other', () {
      for (final style in _styles) {
        final own = ownKicks[style]!;
        for (var take = 1; take <= 3; take++) {
          final o = fresh(style)..randomize = Randomize.off;
          final a = song(o.targetBpm), was = planOf(o, take: take, on: a);
          final parts = was.kickSections;
          for (final (i, part) in parts.indexed) {
            for (final e in [
              for (final f in own.flavors) BlockEdit(flavor: f.id),
              const BlockEdit(reroll: 3),
              const BlockEdit(style: 'Rawstyle'),
              const BlockEdit(pattern: KickPattern.gallop),
              const BlockEdit(fills: Fills.off),
            ]) {
              final from = (part.start / (16 * a.beatSec)).round();
              final to = (part.end / (16 * a.beatSec)).round();
              final now = planOf(
                o,
                take: take,
                on: a,
                edits: ZaagEdits(
                  input: 'song',
                  blocks: a.bars ~/ 4,
                  parts: {for (var b = from; b < to; b++) b: e},
                ),
              );
              final why = '$style, take $take, ${e.toJson()} on part $i';
              expect(now.kickSections.length, parts.length, reason: why);
              for (final (k, other) in parts.indexed) {
                String kicks(ZaagPlan p) => [
                  for (final h in hitsOf(p, other))
                    '${h.t.toStringAsFixed(4)} ${h.bank} ${h.step} ${h.rise}',
                ].join('\n');
                if (k == i) {
                  if (e.flavor != null) {
                    expect(flavorsIn(now, other), [e.flavor], reason: why);
                  }
                  if (e.style != null) {
                    expect(flavorsIn(now, other), ['-'], reason: why);
                  }
                } else {
                  expect(kicks(now), kicks(was), reason: '$why, then $k');
                }
              }
            }
          }
        }
      }
    });

    test('by turns with another style: each its own kicks', () {
      final o = fresh('Terror'), up = fresh('Uptempo'), fr = fresh('Rawstyle');
      final p = planOf(o, mix: [up, fr]);
      final voices = [
        for (final s in p.kickSections)
          ownKicks.values
              .where((k) => k.flavor(flavorsIn(p, s).first) != null)
              .firstOrNull
              ?.voice,
      ];
      expect(voices.take(3), ['Terror', 'Uptempo', null]);
      expect(p.picks.keys, containsAll(['Terror', 'Uptempo']));
      expect(flavorsIn(p, p.kickSections[0]).first, p.picks['Terror']!.id);
      expect(flavorsIn(p, p.kickSections[1]).first, p.picks['Uptempo']!.id);
    });
  });

  test('the mix goes by what its flavors ask for, each by its hits', () {
    for (final style in ownKicks.keys) {
      final p = planOf(fresh(style)), own = ownKicks[style]!;
      final ids = [for (final f in own.flavors) f.id];
      final rule = flavorMix(p, ids)!;
      final rules = [
        for (final h in p.hits)
          // (Not the low note that opens a break.)
          if ((h.hold == null || p.ownHold(h)) &&
              ids.contains(p.flavorOf(h)?.id))
            p.flavorOf(h)!.mix,
      ];
      double mean(double Function(KickMixRule m) of) =>
          rules.map(of).reduce((a, b) => a + b) / rules.length;
      expect(rule.corrMaxDb, closeTo(mean((m) => m.corrMaxDb), 1e-9));
      expect(rule.duckStay, closeTo(mean((m) => m.duckStay), 1e-9));
      if (rules.every((m) => m.gapUnder != null)) {
        expect(rule.gapUnder, closeTo(mean((m) => m.gapUnder!), 1e-9));
      } else if (rules.every((m) => m.gapUnder == null)) {
        expect(rule.gapUnder, isNull);
      }
      // The hits between the beats duck the song as much as each asks for.
      for (final h in [for (final s in p.kickSections) ...hitsOf(p, s)]) {
        final f = p.flavorOf(h);
        if (f == null || h.hold != null || h.duck <= 0) continue;
        final side = fresh(style).sidechain;
        expect(
          [side, side * f.mix.offDuck].any((d) => (h.duck - d).abs() < 1e-6),
          isTrue,
          reason: '$style ${f.id} ${h.duck}',
        );
      }
      if (rule.leadDb != null) {
        expect(rule.leadDb, closeTo(mean((m) => m.leadDb ?? 0), 1e-9));
      }
      // One flavor only: exactly its own.
      final one = planOf(fresh(style)..kickFlavor = own.flavors.first.id);
      if (own.plans.isEmpty) {
        final r = flavorMix(one, ids)!, m = own.flavors.first.mix;
        expect(r.corrMaxDb, closeTo(m.corrMaxDb, 1e-9));
        expect(r.leadDb == null, m.leadDb == null);
      }
      expect(flavorMix(planOf(before44(fresh(style))), ids), isNull);
    }
  });

  group('the sound', () {
    KickHit hit(int bank, {int rise = 0, KickHold? hold, double len = 0.3}) =>
        KickHit(8, 1, len, 0.5, bank: bank, rise: rise, hold: hold);

    test('two hits that play the same share one id, others do not', () {
      final o = fresh('Terror');
      final s = BankStriker(o, kickBeat: 0.35, sr: 44100);
      final banks = SynthBank.of(ownKicks['Terror']!);
      final h = hit(0);
      final same = s.id(banks.first, h, 0, 45);
      expect(s.id(banks.first, hit(0, len: 0.25), 0, 45), same);
      expect(s.id(banks.first, h, 0, 57), same, reason: 'any octave');
      for (final other in [
        s.id(banks[1], h, 0, 45),
        s.id(banks.first, h, 0, 46),
        s.id(banks.first, hit(0, rise: 12), 0, 45),
        s.id(banks.first, h.withCut(KickCut.quarter), 0, 45),
        s.id(banks.first, h.steppedUp(1), 0, 45),
        s.id(banks.first, h.onGrid(0.4), 0, 45),
        s.id(banks.first, h.copyAt(8.35), 0, 45),
      ]) {
        expect(other, isNot(same));
      }
      expect(s.strike(banks.first, h, 0, 45), s.strike(banks.first, h, 0, 45));
    });

    test('struck and held: finite, within bounds, as long as asked', () {
      for (final own in ownKicks.values) {
        final s = BankStriker(fresh(own.voice), kickBeat: 0.4, sr: 44100);
        for (final (i, b) in SynthBank.of(own).indexed) {
          final k = s.strike(b, hit(i), 0, 45);
          expect(k.length ~/ 2, greaterThan(0.3 * 44100), reason: b.name);
          final f = s.held(
            b,
            hit(i, hold: const KickHold(4, beatSec: 0.4), len: 1.6),
            55,
            45,
            (1.6 * 44100).round(),
          )!;
          expect(f.length ~/ 2, greaterThanOrEqualTo((1.6 * 44100).floor()));
          for (final x in [k, f]) {
            expect(x.every((v) => v.isFinite && v.abs() < 1.6), isTrue);
          }
        }
      }
    });

    test('"Hear it" plays the one that is picked', () {
      final own = ownKicks['Hardstyle']!, base = fresh('Hardstyle');
      final keys = {
        for (final f in own.flavors)
          tasteKey(fresh('Hardstyle')..kickFlavor = f.id, base),
      };
      expect(keys.length, own.flavors.length);
      expect(
        tasteKey(fresh('Hardstyle')..flavorRhythm = false, base),
        isNot(tasteKey(fresh('Hardstyle'), base)),
      );
    });
  });

  group('the way back', () {
    // Taken from the app as it was before the flavors: the kicks of every
    // style with the engine it recommended.
    test('every kick as it was: the others now, these with P4.3', () {
      final moved = <String>[];
      for (final MapEntry(key: name, value: was) in _before.entries) {
        final e = ownKicks.containsKey(name)
            ? KickEngine.p43
            : KickEngine.auto.forStyle(name);
        final now = hashOf([
          for (final (i, hz) in const [43.65, 55.0].indexed)
            strikeV3(
              name,
              hz: hz,
              beat: 0.375,
              sr: 44100,
              bank: i,
              rev: e.rev,
              finish: KickFinish.studio,
              take: i + 1,
              stepUp: i,
            ),
          holdV3(
            name,
            hz: 43.65,
            beat: 0.375,
            frames: 33075,
            sr: 44100,
            rev: e.rev,
            sound: KickSound3.style,
            bank: 0,
          )!,
        ]);
        if (now != was) moved.add(name);
      }
      expect(moved, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 4)));

    // (Their plans with P4.3: _golden in zaag_golden_test.dart.)
    test('with P4.3 there is no flavor in a plan', () {
      for (final style in ownKicks.keys) {
        for (final a in goldenSongs.values) {
          final p = planOf(before44(fresh(style)), on: a);
          expect(p.flavors, isEmpty);
          expect(p.picks, isEmpty);
          expect(p.hits.every((h) => h.cut == KickCut.whole), isTrue);
        }
      }
    });
  });

  test(
    'an edit: the render, a Remake and the editor play the same kicks',
    () async {
      final dir = zaagTempDir('zaag_flavor_');
      final z = ZaagService.instance
        ..settingsPath = '${dir.path}/zaag.json'
        ..libraryDir = '${dir.path}/library'
        ..builtInDir = '${dir.path}/builtin'
        ..ffmpegPath = _ffmpeg
        ..liveDir = dir.path
        ..edits = null
        ..styleMix = []
        ..options = (fresh('Uptempo')..remixParts = false);
      // Quiet and loud parts of a chord with a kick drum under it.
      const sr = 44100, bpm = 200.0, bars = 40;
      final x = Float32List((bars * 4 * 60 / bpm * sr).round() * 2);
      for (var i = 0; i < x.length ~/ 2; i++) {
        final t = i / sr, bar = t * bpm / 240;
        final ph = t % (60 / bpm);
        final loud = bar >= 8 && bar < 20 || bar >= 24;
        final chord = [
          for (final hz in const [110.0, 220, 261.6, 329.6])
            math.sin(2 * math.pi * hz * t),
        ].reduce((a, b) => a + b);
        final drum = math.exp(-ph * 30) * math.sin(2 * math.pi * 60 * ph);
        x[2 * i] = x[2 * i + 1] = loud
            ? 0.12 * chord + 0.5 * drum
            : 0.025 * chord + 0.05 * drum;
      }
      final file = '${dir.path}${Platform.pathSeparator}song.wav';
      await encodeFile(_ffmpeg, x, sr, file);

      Future<ZaagResult> make({String? output}) async {
        await z.zaagify(file, output: output);
        expect(z.error, isNull);
        return z.result!;
      }

      final first = await make();
      expect(first.picks.keys, ownKicks.keys);
      // The pools: Uptempo's flavors, then those of the other styles.
      expect(first.bankNames, [
        for (final voice in [
          'Uptempo',
          'Terror',
          'Hardstyle',
          kMixUpStyle,
          kIndustrialStyle,
          kKrachStyle,
          kFrenchStyle,
        ])
          for (final b in SynthBank.of(ownKicks[voice]!)) b.name,
      ]);
      final c = ZaagEditorController(z);
      addTearDown(c.dispose);
      List<int> ms(Iterable<double> t) => [
        for (final x in t) (x * 1e3).round(),
      ];
      expect(ms(c.plan.hits.map((h) => h.t)), ms(first.kickTimes));
      final played = {for (final h in c.plan.hits) first.bankNames[h.bank]};
      expect(played.map((n) => SynthBank.named(n)!.flavor!.id).toSet(), {
        for (final h in c.plan.hits) c.plan.flavorOf(h)!.id,
      });
      // A click on a kick plays the render's kick.
      final on = c.plan.hits.firstWhere(
        (h) => h.t > c.plan.kickSections[0].start,
      );
      final layer = await ZaagHitPreview(
        z,
      ).layer(first, c.a, [on], on.t, on.t + on.maxLen, subSpans: const []);
      expect(layer!.any((v) => v.abs() > 0.05), isTrue);
      expect(hitKey(on), contains(on.cut == KickCut.whole ? '' : on.cut.name));

      // The editor: another flavor for one part, at once.
      final own = ownKicks['Uptempo']!;
      c.selectPartAt(c.parts.firstWhere((p) => p.kicks).from);
      expect(c.partFlavorChoices.map((x) => x.id), [
        kAutoFlavor,
        for (final f in own.flavors) f.id,
      ]);
      expect(c.partFlavor, kAutoFlavor);
      final other = own.flavors.firstWhere(
        (f) => f.id != first.picks['Uptempo']!.id,
      );
      c.setPartFlavor(other.id);
      expect(c.partFlavor, other.id);
      expect(c.needRemake, isEmpty);
      expect(flavorsIn(c.plan, c.plan.kickSections.first), [other.id]);
      expect(c.flavorsOfPart(c.parts.firstWhere((p) => p.kicks)), [
        other.label,
      ]);
      // Another style for the song: its flavors are there already.
      z.options.style = 'Uptempo';
      c.setPartStyle('Terror');
      expect(
        ownKicks['Terror']!.flavor(
          flavorsIn(c.plan, c.plan.kickSections.first).first,
        ),
        isNotNull,
      );
      for (final h in c.plan.hits) {
        expect(
          SynthBank.named(first.bankNames[h.bank])!.flavor?.id,
          c.plan.flavorOf(h)?.id,
        );
      }
      c.setPartStyle(null);
      c.setPartFlavor(null);

      // Remake: the same kicks to the sample.
      final before = File(first.output).readAsBytesSync();
      final remade = await make(output: first.output);
      expect(remade.picks, first.picks);
      expect(remade.take, first.take);
      expect(File(remade.output).readAsBytesSync(), before);

      // Zaagify again: another one (nothing else is needed for it).
      final next = await make();
      expect(next.picks['Uptempo']!.id, isNot(first.picks['Uptempo']!.id));
      expect(z.pickHistory[file]!['Uptempo'], [
        first.picks['Uptempo'],
        next.picks['Uptempo'],
      ]);
      z
        ..result = null
        ..edits = null;
    },
    skip: !File(_ffmpeg).existsSync(),
    timeout: const Timeout(Duration(minutes: 6)),
  );
}

const _before = <String, String>{
  'Uptempo': '1010f4e0cbf7459a',
  'Zaagphoric': '1c90c0988cf39780',
  'Hard': '-59e4f0983a1dc7d4',
  'Raw uptempo': '3ffc581675696b2c',
  'Long zaag': '-4a3546841eb4914c',
  'High zaag': '38c20c330ddf898b',
  'Frenchcore': '273323b08971b649',
  'Hardstyle': '6f9962c4cf08679f',
  'Rawstyle': '284deee61166ed0e',
  'Euphoric hardstyle': '-3eb498090f17f737',
  'Hardtekk': '-2c6f1c641324e798',
  'Tekk bounce': '4ea6bbce2a5bf600',
  'Oldschool hardcore': '-17c715c4d0c8646d',
  'Terror': '36b1b40d6a3edcf9',
  'Switch-up': '-6ac41f189ed39964',
  'Slowtempo': '-2bdd392ed051839b',
  'Zaagahton': '227088f1884ba870',
  'Zaag bounce': '-429a0d1bb8f2a0d0',
  'Latin zaag': '-44f556f6ab81bcf2',
  'Downtempo': '-a8d09bd225980e1',
  'Sped up': '652bee3faa8e7fbb',
  'Happy hardcore': '50719a30318d412',
  'Drops only': '2ab31b131820ebee',
};
