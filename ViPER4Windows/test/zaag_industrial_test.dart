// Industrial: kicks made of struck metal, and a kit of machine sounds that
// keeps out of their way. (What the style shares with the others that have
// flavors is in zaag_flavor_test.dart, the kit's voices and steps in
// zaag_perc_kits_test.dart.)
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_industrial.dart'
    show kMetalHz;
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';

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

OwnKick get _own => ownKicks[kIndustrialStyle]!;

/// Whether a kick of [p] hits at [t].
bool _kickAt(ZaagPlan p, double t) => p.hits.any((h) => (h.t - t).abs() < 0.03);

void main() {
  group('the style', () {
    test('after Terror, about 160 BPM, a picture and a help', () {
      final names = [for (final p in zaagPresets) p.name];
      expect(names.indexOf(kIndustrialStyle), names.indexOf('Terror') + 1);
      expect(presetNamed(kIndustrialStyle)!.help, contains('metal'));
      final o = fresh(kIndustrialStyle);
      expect((o.targetBpm, o.minBpm, o.maxBpm), (160.0, 145.0, 175.0));
      expect(o.kickKind, KickKind.zaag);
      expect(o.pattern, KickPattern.straight);
      expect(styleGroupOf(o, o), StyleGroup.hard);
      expect(o.percKit, Percussion.industrial);
      expect(o.highNotes, HighZaag.ends);
      final icon = styleIcon(kIndustrialStyle);
      expect(icon, isNot('heart'));
      expect(File('assets/icons3d/$icon.png').existsSync(), isTrue);
      for (final p in zaagPresets) {
        if (p.name != kIndustrialStyle) expect(styleIcon(p.name), isNot(icon));
      }
    });

    test('a slower song is sped up to it and never gets higher', () {
      final o = fresh(kIndustrialStyle);
      for (var bpm = 62.0; bpm <= 200; bpm++) {
        final p = tempoPlanFor(bpm, o);
        expect(p.semitones, 0, reason: '$bpm BPM');
        expect(p.speed, inInclusiveRange(0.85, 1.6), reason: '$bpm BPM');
        // (One that is in the range as it is stays as it is.)
        if (bpm >= 145 && bpm <= 175 || bpm >= 73 && bpm <= 87) {
          expect(p.speed, 1, reason: '$bpm BPM');
        }
      }
    });

    test('at every speed the user can ask for all its kicks fit', () {
      final base = fresh(kIndustrialStyle);
      var asked = 0;
      for (final c in simpleQuestion('speed').choices) {
        final o = fresh(kIndustrialStyle);
        if (!c.works(o, base)) continue;
        c.apply(o, base);
        asked++;
        for (var bpm = 70.0; bpm <= 200; bpm += 2) {
          final p = tempoPlanFor(bpm, o);
          final f = songFacts(
            steadySong(bpm * p.speed, List.filled(16, -10.0)),
            p.kickRatio,
          );
          expect(
            [
              for (final x in _own.flavors)
                if (flavorFit(x, f) < kFlavorFits) x.id,
            ],
            // (The pipe is left to those who pick it, but for a few songs.)
            anyOf(isEmpty, ['industrial_pipe']),
            reason: '${c.label}: $bpm BPM, kicks at ${f.kickBpm}',
          );
        }
      }
      expect(asked, greaterThan(2));
    });

    test('its flavors: seven names of its own, saved by their ids', () {
      expect(
        [for (final f in _own.flavors) f.id],
        [
          'industrial_anvil',
          'industrial_press',
          'industrial_pipe',
          'industrial_chain',
          'industrial_rust',
          'industrial_slam',
          'industrial_grind',
        ],
      );
      expect(_own.plans, isEmpty);
      for (final f in _own.flavors) {
        // (The pages find a style's button by its name alone.)
        expect(f.label, isNot(kIndustrialStyle));
        expect(f.lowest, inInclusiveRange(30, 40));
      }
      // (Behind the ones that were there before it.)
      expect(ownKicks.keys.toList().indexOf(kIndustrialStyle), 4);
    });

    test('metal is its main sound: a guest is one drop of an edit', () {
      final r = math.Random(5);
      for (var i = 0; i < 60; i++) {
        final facts = SongFacts(
          kickBpm: 150 + 25 * r.nextDouble(),
          homeHz: 33 + 33 * r.nextDouble(),
          energy: r.nextDouble(),
          vocals: r.nextDouble(),
          bassClarity: r.nextDouble(),
          brightness: r.nextDouble(),
          minor: r.nextBool(),
        );
        final seen = <FlavorPick>[];
        var metal = 0;
        for (var press = 1; press <= 40; press++) {
          final take = press * 104729 + i;
          final p = pickFlavor(_own, facts, take: take, recent: seen);
          seen.add(p);
          final led = _own.flavor(p.id)!;
          if (press == 1) expect(led.id, 'industrial_anvil');
          if (!led.guest) metal++;
          final laid = layFlavors(_own, p, [
            for (final bars in const [
              [16, 16],
              [24, 32, 24],
              [16, 24, 40, 32],
            ][i % 3])
              FlavorPart(bars),
          ], take: take);
          final played = [
            for (final d in laid) [for (final b in d.blocks) b.flavor],
          ];
          expect(
            {
              for (final f in played.expand((d) => d))
                if (f.guest) f.id,
            }.length,
            lessThan(2),
          );
          expect(played.last.last.guest, isFalse);
          expect(played.where((d) => d.every((f) => !f.guest)), isNotEmpty);
          // The one it is known for is in all of them.
          expect(played.any((d) => d.any((f) => f.main)), isTrue);
        }
        // Clearly more than half of the edits are led by metal.
        expect(metal, greaterThan(24));
      }
    });

    test('a guest is not all there is', () {
      final slam = _own.flavor('industrial_slam')!;
      const pick = FlavorPick(
        'industrial_slam',
        others: ['industrial_press', 'industrial_chain'],
      );
      List<List<bool>> guests(FlavorPick pick, List<FlavorPart> parts) => [
        for (final p in layFlavors(_own, pick, parts, take: 3))
          [for (final b in p.blocks) b.flavor.guest],
      ];
      // One drop, long or short; every drop on one kick; the bars before and
      // after the song that are there to mix over.
      for (final bars in [16, 24, 40]) {
        expect(guests(pick, [FlavorPart(bars)]).first.first, isFalse);
      }
      const same = FlavorRules(one: true);
      expect(
        guests(pick, const [
          FlavorPart(16, rules: same),
          FlavorPart(16, rules: same),
        ]).expand((x) => x),
        everyElement(isFalse),
      );
      final dj = guests(pick, const [
        FlavorPart(16, plain: true),
        FlavorPart(24),
        FlavorPart(16),
        FlavorPart(16, plain: true),
      ]);
      expect(
        [for (final p in dj) p.contains(true)],
        [false, true, false, false],
      );
      // And a song with one drop has another kick on every take.
      final recent = <FlavorPick>[];
      KickFlavor? before;
      for (var take = 1; take <= 200; take++) {
        final p = pickFlavor(
          _own,
          const SongFacts(kickBpm: 160, homeHz: 49),
          take: take,
          recent: recent,
        );
        recent.add(p);
        final now = layFlavors(_own, p, const [
          FlavorPart(16),
        ], take: take).first.blocks.first.flavor;
        expect(now.guest, isFalse);
        expect(now.id, isNot(before?.id), reason: 'take $take');
        before = now;
      }
      // One the user picked by name plays wherever it is asked for.
      final own = pickFlavor(
        _own,
        const SongFacts(kickBpm: 160, homeHz: 49),
        take: 3,
        chosen: slam.id,
      );
      expect(own.others, isEmpty);
      expect(
        guests(own, const [
          FlavorPart(16, plain: true),
          FlavorPart(16),
        ]).expand((x) => x),
        everyElement(isTrue),
      );
    });

    test('where its kicks stop the metal rings on', () {
      final anvil = _own.flavors.first.len;
      expect(ringsOut(anvil, 3 * 0.375, 0.375), isTrue);
      expect(ringsOut(anvil, 2 * 0.375, 0.375), isFalse);
      expect(ringsOut(const KickLen(), 9, 0.375), isFalse);
      // The other styles stop as they did.
      for (final own in ownKicks.values) {
        if (own.voice == kIndustrialStyle) continue;
        for (final f in own.flavors) {
          expect(f.len.ringsOut, isFalse, reason: f.id);
          expect(f.guest, isFalse, reason: f.id);
        }
      }
      final o = fresh(kIndustrialStyle), a = _song(o.targetBpm);
      var stops = 0, held = 0;
      for (var take = 1; take <= 8; take++) {
        for (final id in ['anvil', 'press', 'chain', 'rust']) {
          final p = planOf(
            o,
            take: take,
            on: a,
            picks: {
              kIndustrialStyle: FlavorPick('industrial_$id', groove: take),
            },
          );
          for (final s in p.kickSections) {
            final hits = hitsOf(p, s).toList();
            for (var i = 0; i + 1 < hits.length; i++) {
              final h = hits[i];
              if (h.hold != null) continue;
              final way = (hits[i + 1].t - h.t) / p.kickBeat;
              final rings = h.maxLen / p.kickBeat;
              final why = '$id, take $take: ${h.t}';
              // A held one is one note, as long as it is written.
              if (h.sustain) {
                held++;
                expect(
                  rings,
                  closeTo(math.min(way, h.gate / p.kickBeat), 0.02),
                  reason: why,
                );
                continue;
              }
              if (way < 2.1) continue;
              stops++;
              expect(rings, greaterThan(1.99), reason: why);
              // And no stop begins while it rings.
              for (final x in p.pauses) {
                if (x.start < h.t + 1e-3 || x.start > hits[i + 1].t) continue;
                expect(x.start, greaterThan(h.t + h.maxLen - 1e-3));
              }
            }
          }
        }
      }
      expect(held, greaterThan(10));
      expect(stops, greaterThan(20));
    });

    test('no drop of it starts muffled, whatever the take draws', () {
      Set<DropOpen> starts(String style) {
        final o = fresh(style)..kickChops = KickChops.lots;
        final a = _song(o.targetBpm);
        return {
          for (var take = 1; take <= 60; take++)
            for (final x in planOf(o, take: take, on: a).openers) x.kind,
        };
      }

      expect(starts(kIndustrialStyle), isNot(contains(DropOpen.filtered)));
      expect(starts(kIndustrialStyle), isNotEmpty);
      // (Which others do.)
      expect(starts('Terror'), contains(DropOpen.filtered));
    });

    test('the stop before the grind stays empty', () {
      final o = fresh(kIndustrialStyle), a = _song(o.targetBpm);
      int pickups(String id, PartScript script) {
        final p = planOf(
          o,
          on: a,
          picks: {kIndustrialStyle: FlavorPick(id)},
          edits: ZaagEdits(
            input: 'song',
            blocks: blockStarts(a).length,
            parts: {
              for (var b = 0; b < blockStarts(a).length; b++)
                b: BlockEdit(flavor: id),
            },
          ),
          script: TakeScript(parts: [PartScript.none, script]),
        );
        final s = p.kickSections[1];
        expect(flavorsIn(p, s), [id]);
        return [
          for (final h in p.hits)
            if (h.t > s.start - 0.6 * p.kickBeat && h.t < s.start - 1e-3) h,
        ].length;
      }

      const asked = PartScript(pickup: true);
      expect(pickups('industrial_anvil', asked), 2);
      expect(pickups('industrial_grind', asked), 0);
      expect(pickups('industrial_anvil', PartScript.none), 2);
      expect(pickups('industrial_grind', PartScript.none), 0);
    });

    test('a song of which only the low end is left is over', () {
      const bar = 4 * 60 / 90.0;
      Analysis song(double last) {
        final a = steadySong(90, [...List.filled(20, -10.0), -40]);
        final j = a.toJson()
          ..['barMidDb'] = [...List.filled(19, -15.0), last, -45.0];
        return Analysis.fromJson(j);
      }

      double? end(double last, {bool thin = true}) =>
          runOutAt(song(last), const Section(4 * bar, 21 * bar), thin: thin);
      expect(end(-15), closeTo(20 * bar, 1e-6));
      expect(end(-19), closeTo(20 * bar, 1e-6));
      expect(end(-28), closeTo(19 * bar, 1e-6));
      expect(end(-28, thin: false), closeTo(20 * bar, 1e-6));
      // Its edits, which end on a kick, do too.
      final o = fresh(kIndustrialStyle);
      Analysis whole(double last) {
        final a = steadySong(o.targetBpm / 2, [
          ...List.filled(8, -30.0),
          ...List.filled(32, -10.0),
          -40,
        ]);
        return Analysis.fromJson(
          a.toJson()
            ..['barMidDb'] = [
              ...List.filled(8, -35.0),
              ...List.filled(31, -15.0),
              last,
              -45.0,
            ],
        );
      }

      double over(double last) =>
          planKicks(whole(last), 2, o, take: 1).endTime! *
          o.targetBpm /
          2 /
          240;
      expect(over(-15), closeTo(40, 1e-6));
      expect(over(-28), closeTo(39, 1e-6));
      // Only this style asks for it.
      expect(
        [
          for (final own in ownKicks.values)
            if (own.endsWithSong) own.voice,
        ],
        [kIndustrialStyle],
      );
    });

    test('its rhythms play: the preset has the pattern they stand for', () {
      final o = fresh(kIndustrialStyle);
      expect(o.pattern, ownPattern(kIndustrialStyle));
      expect(o.groove, Groove.onBeat);
      final p = planOf(o, on: _song(o.targetBpm));
      expect(p.kickSections.length, greaterThanOrEqualTo(3));
      for (final s in p.kickSections) {
        expect(flavorsIn(p, s), isNot(contains('-')));
        expect(hitsOf(p, s).first.t, closeTo(s.start, 1e-3));
      }
    });

    test('older kicks: a hard one of its own', () {
      final o = before44(fresh(kIndustrialStyle));
      expect(o.ownPools, isFalse);
      Float32List kick(String voice) => strikeV3(
        voice,
        hz: 49,
        beat: 0.375,
        rev: KickEngine.p43.rev,
        take: 2,
      );
      expect(kick(kIndustrialStyle), isNot(kick('Uptempo')));
      expect(kick(kIndustrialStyle), isNot(kick('Terror')));
      final p = goldenPlan(
        goldenSongs['G']!,
        presetNamed(kIndustrialStyle)!,
        1,
        engine: KickEngine.p43,
      );
      expect(p.flavors, isEmpty);
      expect(p.hits, isNotEmpty);
    });

    test('its melody: few notes on a metal lead', () {
      final r = remixRecipe(kIndustrialStyle);
      expect(r.synths, {RemixKind.lead});
      expect(r.roll, isTrue);
    });
  });

  group('the picks', () {
    const facts = SongFacts(kickBpm: 160, homeHz: 49);

    test('the first is the one that suits best, then others take turns', () {
      final first = pickFlavor(_own, facts, take: 1);
      final fits = {for (final f in _own.flavors) f.id: flavorFit(f, facts)};
      expect(fits[first.id], fits.values.reduce((a, b) => a > b ? a : b));
      final recent = [first];
      for (var take = 2; take < 30; take++) {
        final p = pickFlavor(_own, facts, take: take, recent: recent);
        expect(p.id, isNot(recent.last.id));
        recent.add(p);
      }
      expect({for (final p in recent) p.id}.length, greaterThanOrEqualTo(4));
    });

    test('the hit that opens a break: deep, once, and no flavor to pick', () {
      final drop = _own.breakDrop!;
      expect(
        [..._own.choices, ..._own.partChoices].map((c) => c.id),
        isNot(contains(drop.id)),
      );
      final o = fresh(kIndustrialStyle);
      final p = planOf(o, on: _song(o.targetBpm));
      final low = [
        for (final h in p.hits)
          if (p.flavorOf(h)?.id == drop.id) h,
      ];
      expect(low.length, p.kickSections.length - 1);
      for (final (i, h) in low.indexed) {
        expect(h.t, closeTo(p.kickSections[i].end, 1e-3));
        // (A deep one, gone after two beats.)
        expect(h.maxLen / p.kickBeat, closeTo(2, 0.01));
      }
    });

    test('the last kick is one of the drop, not the hit of a break', () {
      final a = _song(160);
      final x = djExtend(
        Float32List(2 * (a.duration * 100).ceil()),
        100,
        a,
        p: 16,
      );
      final o = fresh(kIndustrialStyle)..djMode = true;
      for (var take = 0; take < 4; take++) {
        final p = planKicks(x.a, 1, o, take: take, dj: x.edges);
        final last = p.kickSections.last;
        expect(
          p.hits.any((h) => p.flavorOf(h)?.id == _own.breakDrop!.id),
          true,
        );
        expect(
          flavorsIn(p, last),
          contains(p.flavorOf(p.hits.last)!.id),
          reason: 'take $take',
        );
      }
    });

    test('its banks keep their names', () {
      for (final b in SynthBank.of(_own)) {
        expect(b.name, contains(kIndustrialStyle));
        expect(SynthBank.named(b.name)?.flavor?.id, b.flavor!.id);
      }
    });
  });

  group('the kit', () {
    final kit = percKits[Percussion.industrial]!;

    test('no anvil and no clink where a kick hits; steam on a drop\'s 1', () {
      final o = fresh(kIndustrialStyle);
      final a = _song(o.targetBpm);
      var anvils = 0, clinks = 0;
      for (var take = 0; take < 6; take++) {
        // (Every second one with kicks that leave room for them.)
        final p = planOf(
          o,
          take: take,
          on: a,
          picks: take.isOdd
              ? null
              : {kIndustrialStyle: const FlavorPick('industrial_grind')},
        );
        bool inDrop(double t) =>
            p.kickSections.any((s) => t > s.start - 1e-3 && t < s.end);
        for (final h in p.perc) {
          expect(
            {kit.back, kit.hat, kit.ghost, kit.crash},
            contains(h.voice),
            reason: h.voice.name,
          );
          if (h.voice != PercVoice.anvil && h.voice != PercVoice.clink) {
            continue;
          }
          h.voice == PercVoice.anvil ? anvils++ : clinks++;
          if (inDrop(h.t)) {
            expect(_kickAt(p, h.t), isFalse, reason: 'take $take at ${h.t}');
          }
        }
        for (final s in p.kickSections) {
          expect(
            p.perc.any(
              (h) => h.voice == PercVoice.steam && (h.t - s.start).abs() < 0.01,
            ),
            isTrue,
            reason: 'take $take, drop at ${s.start}',
          );
        }
      }
      expect(anvils, greaterThan(100));
      expect(clinks, greaterThan(30));
    });

    // The loudest hit of each voice (in the builds only).
    Map<PercVoice, double> loudest(ZaagPlan p, {bool builds = false}) {
      final out = <PercVoice, double>{};
      for (final h in p.perc) {
        if (builds &&
            p.kickSections.any((s) => h.t > s.start - 1e-3 && h.t < s.end)) {
          continue;
        }
        out[h.voice] = math.max(out[h.voice] ?? 0, h.gain);
      }
      return out;
    }

    test('sparse, its anvil under the claps and its roll under a snare\'s', () {
      final usual = percKits[Percussion.uptempo]!;
      final own = fresh(kIndustrialStyle), terror = fresh('Terror');
      final a = _song(own.targetBpm);
      final mine = planOf(own..kickFlavor = 'industrial_grind', on: a),
          usualOne = planOf(terror, on: a);
      expect(
        loudest(mine)[PercVoice.anvil],
        lessThan(0.8 * loudest(usualOne)[PercVoice.clap]!),
      );
      expect(
        loudest(mine, builds: true)[PercVoice.clink],
        lessThan(0.6 * loudest(usualOne, builds: true)[PercVoice.snare909]!),
      );
      double hits(PercKitSpec k) =>
          k.backSteps.length +
          k.hatSteps.length +
          k.ghostSteps.length / k.ghostBars;
      expect(hits(kit), lessThanOrEqualTo(hits(usual) + 1));
    });

    test('the other kits have what they always had', () {
      for (final e in percKits.entries) {
        if (e.key == Percussion.industrial) continue;
        final k = e.value;
        expect(k.backSteps, kBackBeat);
        expect(k.backGain, kBackGain);
        expect(
          (k.ghost, k.ghostGain, k.ghostBars),
          (PercVoice.closedHat, kKitGhostGain, 1),
        );
        expect((k.offKicks, k.fill, k.rollGain), (false, null, 1.0));
        expect(k.levelDb, 0);
        expect((k.crash, k.roll), (PercVoice.crash, PercVoice.snare909));
      }
    });

    test('its level is its own: another kit is as loud as in Terror', () {
      final a = _song(160);
      Map<PercVoice, double> of(String style, Percussion kit) => loudest(
        planOf(
          fresh(style)
            ..perc = kit
            ..kickFlavor = style == kIndustrialStyle
                ? 'industrial_grind'
                : kAutoFlavor,
          on: a,
        ),
      );
      for (final other in [
        Percussion.uptempo,
        Percussion.hardstyle,
        Percussion.studio,
      ]) {
        final mine = of(kIndustrialStyle, other), terror = of('Terror', other);
        for (final v in const [PercVoice.clap, PercVoice.crash]) {
          expect(mine[v], terror[v], reason: '${other.name}: ${v.name}');
        }
      }
      expect(
        of('Terror', Percussion.industrial)[PercVoice.anvil],
        closeTo(of(kIndustrialStyle, Percussion.style)[PercVoice.anvil]!, 1e-9),
      );
    });

    test('the anvil and the clinks have one pitch, whatever the song is', () {
      double level(Float32List x, double hz, double from, double to) {
        final w = 2 * math.pi * hz / 44100;
        var re = 0.0, im = 0.0;
        for (var i = (from * 44100).round(); i < to * 44100; i++) {
          final c = 0.5 * (x[2 * i] + x[2 * i + 1]);
          re += c * math.cos(w * i);
          im += c * math.cos(w * i - math.pi / 2);
        }
        return re * re + im * im;
      }

      for (var v = 0; v < 2; v++) {
        for (final (x, f, times) in [
          (anvil(v), kMetalHz, const [(0.02, 0.12), (0.12, 0.3)]),
          (clink(v), 2930.0, const [(0.002, 0.05)]),
        ]) {
          for (final (a, b) in times) {
            final on = level(x, f, a, b);
            expect(on, greaterThan(4 * level(x, f * 1.06, a, b)), reason: '$v');
            expect(on, greaterThan(4 * level(x, f / 1.06, a, b)), reason: '$v');
          }
        }
      }
      // In every key, and in every take.
      for (var root = 0; root < 12; root++) {
        final p = planOf(
          fresh(kIndustrialStyle),
          take: root,
          on: goldenSongs.values.elementAt(root % goldenSongs.length),
        );
        for (final h in p.perc) {
          expect(h.pitchHz, 0, reason: h.voice.name);
        }
      }
    });

    test('"Hear it" plays it too', () async {
      final o = fresh(kIndustrialStyle);
      final with_ = await makeTaste(o, base: fresh(kIndustrialStyle));
      final without = await makeTaste(
        fresh(kIndustrialStyle)..perc = Percussion.off,
        base: fresh(kIndustrialStyle),
      );
      expect(with_.pcm, isNot(without.pcm));
      expect(with_.pcm.every((v) => v.isFinite && v.abs() <= 1), isTrue);
    });
  });
}
