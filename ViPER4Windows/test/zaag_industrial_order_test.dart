// Industrial, what keeps an edit in order: rhythms on the beat, metal at one
// pitch with nothing else ringing beside it, drops that play up to their
// break, breaks in which the machine goes on.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart' show analyzeFor;
import 'package:viper4windows/services/zaag/zaag_tune.dart';

import 'zaag_flavor_test.dart' show fresh, hitsOf, planOf;
import 'zaag_plan_checks.dart';

/// Drops of 24, 16 and 32 bars, breaks of 12 and 8.
Analysis _song(double bpm) => steadySong(bpm, [
  ...List.filled(8, -30.0),
  ...List.filled(24, -11.0),
  ...List.filled(12, -28.0),
  ...List.filled(16, -11.0),
  ...List.filled(8, -28.0),
  ...List.filled(32, -11.0),
  ...List.filled(8, -28.0),
]);

OwnKick get _own => ownKicks[kIndustrialStyle]!;

ZaagPlan _plan(String id, int take, {void Function(ZaagOptions o)? set}) {
  final o = fresh(kIndustrialStyle);
  set?.call(o);
  return planOf(
    o,
    take: take,
    on: _song(o.targetBpm),
    picks: {kIndustrialStyle: FlavorPick(id, groove: take)},
  );
}

Iterable<List<KickStep>> _barsOf(KickGroove g) => [
  ...g.bars,
  ...g.smallFills,
  ...g.bigFills,
  ?g.opens,
];

void main() {
  test('only Industrial asks for any of it', () {
    for (final own in ownKicks.values) {
      final mine = own.voice == kIndustrialStyle;
      expect(own.breakFree, mine ? 2 : 4, reason: own.voice);
      expect(own.breakBeats.isNotEmpty, mine, reason: own.voice);
      expect((own.playsOut, own.evenGrid), (mine, mine), reason: own.voice);
      for (final f in own.flavors) {
        if (mine) continue;
        expect((f.rings, f.roomFrom), (false, 0), reason: f.id);
      }
    }
    expect(
      [
        for (final f in _own.flavors)
          if (!f.rings) f.id,
      ],
      ['industrial_slam', 'industrial_grind'],
    );
  });

  test('its rhythms are straight: eighths, and sixteenths only in a chop', () {
    for (final f in _own.flavors.where((f) => f.rings)) {
      for (final g in f.grooves) {
        for (final bar in _barsOf(g)) {
          final at = [for (final s in bar) s.tick];
          for (final (i, s) in bar.indexed) {
            final why = '${g.id} at ${s.tick / 6}';
            expect(s.tick % 6, 0, reason: why);
            if (s.tick % 12 != 0) {
              expect(
                at.contains(s.tick - 6) || at.contains(s.tick + 6),
                isTrue,
                reason: why,
              );
            }
            // A long one lasts two beats, no more.
            if (s.held) expect(s.beats, lessThanOrEqualTo(2), reason: why);
            // Between short ones there is air, but no hole.
            if (s.beats == null || i + 1 == bar.length) continue;
            final way = (at[i + 1] - s.tick) / kTicksPerBeat;
            expect(way - s.beats!, lessThan(0.2), reason: why);
          }
        }
      }
    }
  });

  test('every bar of a drop starts with its beat', () {
    var bars = 0;
    for (final f in _own.flavors.where((f) => f.rings)) {
      for (var take = 1; take <= 4; take++) {
        final p = _plan(f.id, take);
        final bar = 4 * p.kickBeat;
        for (final s in p.kickSections) {
          final hits = hitsOf(p, s).toList();
          // (For a good half of the beat from [t] on.)
          bool sounds(double t) {
            var sum = 0.0;
            for (final h in hits) {
              final from = math.max(h.t, t);
              sum += math.max(
                0,
                math.min(h.t + h.maxLen, t + p.kickBeat) - from,
              );
            }
            return sum > 0.55 * p.kickBeat;
          }

          // (All but the bar an edit ends in.)
          for (var t = s.start; t < s.end - 1.5 * bar; t += bar) {
            bars++;
            expect(sounds(t), isTrue, reason: '${f.id}, take $take: $t');
            expect(
              sounds(t + p.kickBeat),
              isTrue,
              reason: '${f.id}, take $take: $t',
            );
          }
        }
      }
    }
    expect(bars, greaterThan(500));
  });

  group('metal that rings', () {
    test('has no other metal beside it in its drops', () {
      for (final (id, others) in const [
        ('industrial_anvil', false),
        ('industrial_chain', false),
        ('industrial_grind', true),
      ]) {
        final p = _plan(id, 1, set: (o) => o.kickFlavor = id);
        final s = p.kickSections.first;
        bool drop(PercHit h) => h.t > s.start - 1e-3 && h.t < s.end;
        expect(p.perc.any((h) => drop(h) && h.voice.struck), others);
        // Its hat goes on, on every off-beat.
        expect(
          p.perc.where((h) => drop(h) && h.voice == PercVoice.hiss).length,
          greaterThan(20),
        );
        // (The build into it has its clinks.)
        expect(
          p.perc.any((h) => h.t < s.start && h.voice == PercVoice.clink),
          isTrue,
        );
      }
    });

    test('is never sung over in a long kick, unless that is asked for', () {
      int high(HighZaag z) => [
        for (var take = 1; take <= 4; take++)
          for (final h in _plan(
            'industrial_anvil',
            take,
            set: (o) => o
              ..kickFlavor = 'industrial_anvil'
              ..highZaag = z,
          ).hits)
            if (h.hold != null && h.hold!.high != HighTone.none) h,
      ].length;
      expect(high(HighZaag.auto), 0);
      expect(high(HighZaag.off), 0);
      expect(high(HighZaag.lots), greaterThan(4));
    });

    test('has noise at the end of every fourth bar, and on the next one', () {
      for (final id in const ['industrial_anvil', 'industrial_chain']) {
        final p = _plan(id, 1, set: (o) => o.kickFlavor = id);
        final s = p.kickSections.first, bar = 4 * p.kickBeat;
        final hits = hitsOf(p, s).toList();
        final perc = [
          for (final h in p.perc)
            if (h.t > s.start - 1e-3 && h.t < s.end - 1e-3) h,
        ];
        int within(double a, double b, PercVoice v) => perc
            .where((h) => h.voice == v && h.t > a - 0.02 && h.t < b - 0.02)
            .length;
        final n = ((s.end - s.start) / bar).round();
        var marks = 0;
        for (var b = 4; b < n; b += 4) {
          final t = s.start + b * bar;
          if (!hits.any((h) => (h.t - t).abs() < 0.02)) continue;
          marks++;
          expect(within(t, t + 0.05, PercVoice.steam), 1, reason: '$id $b');
          // One of them at a time: none in the bars between.
          expect(within(t + bar, t + 3 * bar, PercVoice.steam), 0);
        }
        expect(marks, greaterThan(2), reason: id);
        expect(perc.every((h) => !h.voice.struck), isTrue);
      }
    });

    test('has no metal lead over it, unless the user picked one', () {
      final r = math.Random(4);
      late ZaagPlan p;
      List<RemixHit> leads(String id, {bool asked = false}) {
        final o = fresh(kIndustrialStyle)
          ..kickFlavor = id
          ..remixParts = true;
        final a = _song(o.targetBpm);
        p = planOf(o, on: a);
        final music = Float32List.fromList([
          for (var i = 0; i < 2 * a.duration * 8000; i++)
            0.05 * (r.nextDouble() - 0.5),
        ]);
        final parts = planRemixParts(
          music,
          8000,
          a,
          p,
          kIndustrialStyle,
          seed: 7,
          writing: MelodyWriting.written,
          asked: asked,
        )!;
        return [
          for (final h in parts.hits)
            if (h.kind == RemixKind.lead) h,
        ];
      }

      for (final id in const ['industrial_anvil', 'industrial_chain']) {
        // What it has is no metal, far back, in the second half of a drop, and
        // clear of the tone.
        for (final h in leads(id)) {
          final s = p.kickSections.lastWhere((s) => s.start < h.t + 0.05);
          if (h.t > s.end - 0.05) continue;
          expect(h.sound, kFarLeadSound, reason: id);
          expect(h.gain, lessThanOrEqualTo(kLeadFarBack));
          expect(h.t, greaterThan((s.start + s.end) / 2 - 0.1));
          expect(rubsWith(h.midi, 0, kRingsAt[id]!), isFalse);
        }
      }
      expect(leads('industrial_anvil', asked: true), isNotEmpty);
      expect(leads('industrial_grind'), isNotEmpty);
    });
  });

  group('a drop and its break', () {
    final plans = [
      for (final f in _own.flavors.where((f) => f.rings))
        for (var take = 1; take <= 3; take++) _plan(f.id, take),
    ];

    test('it plays right up to the hit that opens the break', () {
      for (final p in plans) {
        for (final (i, s) in p.kickSections.indexed) {
          if (i == p.kickSections.length - 1) continue;
          if (!p.flavorOf(hitsOf(p, s).last)!.rings) continue;
          final last = hitsOf(p, s).toList();
          for (final beat in [2, 1]) {
            final t = s.end - beat * p.kickBeat;
            expect(
              last.any(
                (h) =>
                    (h.t - t).abs() < 0.03 ||
                    h.t < t && h.t + h.maxLen > t + 0.4 * p.kickBeat,
              ),
              isTrue,
              reason: '$t before ${s.end}',
            );
          }
          expect(
            p.pauses.where(
              (x) => x.cutKicks && x.start < s.end - 0.1 && x.end > s.end - 0.1,
            ),
            isEmpty,
          );
        }
      }
    });

    test('two bars of the song, then the machine at half its speed', () {
      for (final p in plans) {
        final bar = 4 * p.kickBeat;
        for (var i = 0; i + 1 < p.kickSections.length; i++) {
          final from = p.kickSections[i].end, to = p.kickSections[i + 1].start;
          final hits = [
            for (final h in p.hits)
              if (h.t > from - 1e-3 && h.t < to - 1e-3) h,
          ];
          expect(p.flavorOf(hits.first)!.id, _own.breakDrop!.id);
          expect(hits[1].t, closeTo(from + 2 * bar, 0.02));
          if (to - from < 11 * bar) continue;
          // At its half the first ones, quieter than any of the drop.
          expect(hits[2].t - hits[1].t, closeTo(p.kickBeat, 0.02));
          expect(hits[3].t - hits[1].t, greaterThan(3.4 * p.kickBeat));
          for (final h in hits.skip(1).take(3)) {
            expect(h.gain, lessThan(0.6));
            expect(p.flavorOf(h)!.id, isNot(_own.breakDrop!.id));
          }
          // What answers them is noise, not metal with a pitch.
          expect(
            p.perc.any(
              (h) =>
                  h.voice == PercVoice.steam &&
                  (h.t - from - 2.5 * bar).abs() < 0.02,
            ),
            isTrue,
          );
        }
      }
    });
  });

  test('a quarter of a long break is the song\'s alone', () {
    final o = fresh(kIndustrialStyle);
    for (final long in const [16, 24, 40]) {
      final p = planOf(
        o,
        take: 1,
        on: steadySong(o.targetBpm, [
          ...List.filled(8, -30.0),
          ...List.filled(24, -11.0),
          ...List.filled(long, -28.0),
          ...List.filled(24, -11.0),
          ...List.filled(8, -28.0),
        ]),
        picks: {kIndustrialStyle: const FlavorPick('industrial_anvil')},
      );
      final bar = 4 * p.kickBeat;
      final from = p.kickSections.first.end, to = p.kickSections[1].start;
      final free = (to - from) / bar / 4;
      expect(free, greaterThan(3.9));
      expect(
        p.hits.where((h) => h.t > from + 0.1 && h.t < from + free * bar - 0.1),
        isEmpty,
        reason: '$long bars',
      );
      // And from there on it goes on without a gap.
      final after = [
        for (final h in p.hits)
          if (h.t > from + 0.1 && h.t < to + 0.1) h.t,
      ];
      for (var i = 1; i < after.length; i++) {
        expect(after[i] - after[i - 1], lessThan(1.01 * bar));
      }
      expect(after.length, greaterThan(12));
    }
  });

  group('the kit picked by name', () {
    test('has its anvil and its clinks with every kick', () {
      for (final id in const ['industrial_anvil', 'industrial_chain']) {
        final p = _plan(
          id,
          1,
          set: (o) => o
            ..kickFlavor = id
            ..perc = Percussion.industrial,
        );
        for (final v in const [PercVoice.anvil, PercVoice.clink]) {
          expect(
            p.perc.where(
              (h) =>
                  h.voice == v &&
                  p.kickSections.any((s) => h.t > s.start && h.t < s.end),
            ),
            isNotEmpty,
            reason: '$id: ${v.name}',
          );
        }
        // At the pitch they always have here.
        for (final h in p.perc.where((h) => h.voice.struck)) {
          expect((h.steady, h.pitchHz), (true, 0));
        }
      }
    });

    test('goes with the key in the other styles, as it always did', () {
      final o = fresh('Hard')..perc = Percussion.industrial;
      final p = planOf(o, on: _song(o.targetBpm));
      final struck = p.perc.where((h) => h.voice.struck).toList();
      expect(struck, isNotEmpty);
      for (final h in struck) {
        expect(h.steady, isFalse);
        expect(h.pitchHz > 0, h.voice == PercVoice.anvil);
      }
      final kit = percKit();
      const a = PercHit(0, 1, PercVoice.anvil, pitchHz: 196);
      expect(kit(a), anvil(0, pitchHz: 196));
      expect(kit(a), isNot(anvil(0)));
      const c = PercHit(0, 1, PercVoice.clink, variant: 1);
      expect(kit(c), clink(1, steady: false));
      expect(kit(c), isNot(clink(1)));
    });

    test('another one puts no cymbal into the bars of a break', () {
      for (final kit in Percussion.values) {
        if (percKits[kit] == null) continue;
        final p = _plan('industrial_anvil', 1, set: (o) => o.perc = kit);
        final answers = [
          for (var i = 0; i + 1 < p.kickSections.length; i++)
            for (final h in p.perc)
              if (h.t > p.kickSections[i].end + 0.1 &&
                  h.t < p.kickSections[i + 1].start - 0.1 &&
                  (h.voice == PercVoice.crash || h.voice == PercVoice.steam))
                h,
        ];
        expect(
          answers.isNotEmpty,
          kit == Percussion.industrial,
          reason: kit.name,
        );
      }
    });
  });

  test('with builds and drop moves off a break has only its hit', () {
    final p = _plan(
      'industrial_anvil',
      1,
      set: (o) => o
        ..builds = false
        ..dropMoves = DropMoves.off
        ..stepUp = StepUp.off,
    );
    for (var i = 0; i + 1 < p.kickSections.length; i++) {
      final from = p.kickSections[i].end, to = p.kickSections[i + 1].start;
      // (And a pickup into the drop, on its last beat.)
      final till = to - 1.5 * p.kickBeat;
      expect(p.hits.where((h) => h.t > from - 1e-3 && h.t < till).length, 1);
    }
  });

  group('the beat of a song', () {
    const sr = 22050;
    // Clicks at [at] (s), and a low thump that comes later and later behind
    // them for a while ([late]).
    Float32List song(
      double seconds,
      double Function(int n) at,
      double late, {
      double click = 0.5,
    }) {
      final x = Float32List((seconds * sr).round());
      final r = math.Random(3);
      for (var n = 0; at(n) < seconds - 0.3; n++) {
        final i0 = (at(n) * sr).round();
        for (var i = 0; i < 400; i++) {
          x[i0 + i] += click * (r.nextDouble() - 0.5) * math.exp(-i / 90);
        }
        final phase = (at(n) / seconds * 6) % 2;
        final behind = late * (phase < 1 ? phase : 2 - phase);
        final j0 = ((at(n) + behind) * sr).round();
        for (var i = 0; i < 3000 && j0 + i < x.length; i++) {
          x[j0 + i] +=
              0.8 * math.sin(2 * math.pi * 55 * i / sr) * math.exp(-i / 1200);
        }
      }
      return x;
    }

    double off(Analysis a, double Function(int n) at) {
      final d = [
        for (final b in a.beats)
          if (b > 5 && b < a.duration - 5)
            [for (var n = 0; n < 400; n++) (at(n) - b).abs()].reduce(math.min),
      ]..sort();
      return d[d.length * 9 ~/ 10];
    }

    test('one that keeps its tempo has an even one, late lows or not', () {
      double at(int n) => 0.2 + n * 0.4;
      final a = analyze(song(90, at, 0.05), sr, evenGrid: true);
      expect(a.steady, isTrue);
      expect(off(a, at), lessThan(0.02));
      // (Where the lows are most of what there is, beats followed by ear go with
      // them.)
      final x = song(90, at, 0.1, click: 0.05);
      expect(analyze(x, sr).steady, isFalse);
      expect(analyze(x, sr, evenGrid: true).steady, isTrue);
      // An edit in this style asks for it.
      final made = analyzeFor(fresh(kIndustrialStyle), x, sr);
      expect((made.steady, made.beats.length), (true, 225));
      // (Any other follows its beats by ear, and is put right by the second
      // look at them, where that is on.)
      final other = fresh('Terror');
      expect(analyzeFor(other..beatCare = false, x, sr).steady, isFalse);
      final again = analyzeFor(other..beatCare = true, x, sr);
      expect(again.steady, isTrue);
      expect(off(again, at), lessThan(0.02));
    });

    test('one that drifts is followed all the same', () {
      double at(int n) => 0.2 + n * 0.4 + 0.00012 * n * n;
      final x = song(90, at, 0);
      final plain = analyze(x, sr), even = analyze(x, sr, evenGrid: true);
      expect(plain.steady, isFalse);
      expect(even.steady, isFalse);
      expect(even.beats, plain.beats);
    });
  });
}
