// What makes added notes, build entries and drop ends sound right: melodies
// give way to the notes the song really plays, kicks come back quietly on the
// song's own note, a drop's last kick is on a beat; and how the drops of
// Hardstyle and Industrial change as they go.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_heard.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';

import 'zaag_flavor_test.dart' show fresh, planOf;
import 'zaag_plan_checks.dart';

const _sr = 44100, _beat = 0.4, _bars = 24;

/// A song that plays [notes] (pitch classes) in each beat, as [at] says.
Float32List _sound(List<int> Function(int bar, int beat) at) {
  final frames = (_bars * 4 * _beat * _sr).round();
  final out = Float32List(2 * frames);
  for (var i = 0; i < frames; i++) {
    final t = i / _sr, q = (t / _beat).floor();
    var v = 0.0;
    for (final (n, pc) in at(q ~/ 4, q % 4).indexed) {
      final hz = 440 * math.pow(2, (60 + pc - 69) / 12);
      v += (n == 0 ? 0.3 : 0.2) * math.sin(2 * math.pi * hz * t);
    }
    out[2 * i] = out[2 * i + 1] = v;
  }
  return out;
}

double _time(int bar, double beat) => (4 * bar + beat) * _beat;

/// In A minor by its analysis, on the chord A C E all through.
final _a = Analysis(
  bpm: 60 / _beat,
  beats: [for (var i = 0; i <= 4 * _bars; i++) i * _beat],
  downbeat: 0,
  key: const SongKey(9, true, 0.9),
  barDb: List.filled(_bars, -10),
  barLowDb: List.filled(_bars, -12),
  barRoots: List.filled(_bars, 9),
  barTopPcs: List.filled(_bars, const [9, 0, 4]),
  duration: 4 * _bars * _beat,
);

List<TuneNote> _tune(int seed, HeardNotes? heard, {String style = 'Uptempo'}) =>
    writeTune(
      a: _a,
      parts: const [(0, 16)],
      style: tuneStyle(style),
      low: 65,
      seed: seed,
      chord: (b, beat) => tuneChord(_a, b, 9),
      heard: heard,
    );

void main() {
  group('the notes a song plays', () {
    test('are read beat by beat', () {
      final heard = HeardNotes(
        _sound((bar, beat) => beat < 2 ? [9, 4] : [10, 5]),
        _sr,
        _time,
      );
      final first = heard.over(3, 0, 1)!, later = heard.over(3, 2, 2)!;
      expect(first[9], greaterThan(0.9));
      expect(first[4], greaterThan(0.4));
      expect(first[10], lessThan(0.1));
      expect(later[10], greaterThan(0.9));
      // An A holds in the first half of the bar and rubs in the second.
      expect(heard.rub(9, 3, 0, 2), lessThan(0.1));
      expect(heard.rub(9, 3, 2, 2), greaterThan(0.8));
      // Past the song's end, and where nothing plays, nothing rubs.
      expect(heard.rub(9, 90, 0, 2), 0);
      final still = HeardNotes(Float32List(_sr * 4), _sr, _time);
      expect(still.over(0, 0, 1), isNull);
    });

    test('go by the tuning of the song', () {
      final music = _sound((_, _) => [9]);
      // (The same sound read as a song 50 cents higher: between two notes, so
      // nothing of it is sure.)
      final off = HeardNotes(music, _sr, _time, cents: 50).over(1, 0, 1);
      expect(off == null || off.every((v) => v == 0) || off[9] <= 1, isTrue);
      expect(HeardNotes(music, _sr, _time).over(1, 0, 1)![9], 1);
    });
  });

  test('a melody gives way to them', () {
    // The third and the fourth beat play C# and G#, whatever the chord of the
    // bar is.
    final heard = HeardNotes(
      _sound((bar, beat) => beat < 2 ? [9, 0, 4] : [1, 8]),
      _sr,
      _time,
    );
    int rubs(List<TuneNote> t) => t
        .where((n) => heard.rub(n.midi, n.bar, n.beat, n.beats) >= kHeardRub)
        .length;
    var before = 0;
    for (final style in const ['Uptempo', 'Hardstyle', 'Terror']) {
      for (var seed = 1; seed <= 8; seed++) {
        before += rubs(_tune(seed, null, style: style));
        final t = _tune(seed, heard, style: style);
        expect(rubs(t), 0, reason: '$style $seed');
        expect(t.length, greaterThan(16), reason: '$style $seed');
      }
    }
    expect(before, greaterThan(100));
  });

  test('a melody that already fits stays a tune', () {
    final heard = HeardNotes(_sound((_, _) => [9, 0, 4]), _sr, _time);
    for (var seed = 1; seed <= 8; seed++) {
      final t = _tune(seed, heard);
      expect(t.map((n) => n.midi).toSet().length, greaterThan(2));
      expect(t.last.midi % 12, 9);
    }
  });

  group('the kicks\' notes in a remix', () {
    Analysis song(
      List<int> roots,
      List<double> conf,
      List<List<int>> tops, {
      int Function(int bar)? bass,
    }) => Analysis(
      barBassHz: [
        if (bass != null)
          for (var b = 0; b < roots.length; b++)
            440 * math.pow(2, (36 + bass(b) - 69) / 12).toDouble(),
      ],
      barBassStable: [if (bass != null) ...List.filled(roots.length, 0.9)],
      bpm: 150,
      beats: [for (var i = 0; i <= 4 * roots.length; i++) i * 0.4],
      downbeat: 0,
      key: const SongKey(5, false, 0.9),
      barDb: List.filled(roots.length, -10),
      barLowDb: List.filled(roots.length, -12),
      barRoots: roots,
      barRootConf: conf,
      barTopPcs: tops,
      duration: 1.6 * roots.length,
    );

    test('a guess that leaves the song for a bar is no note', () {
      final a = song(
        [5, 5, 0, 5, 5, 5, 5, 5],
        [1, 1, 0.1, 1, 1, 1, 1, 1],
        List.filled(8, const [5, 6, 0, 9]),
      );
      final line = remixLine(
        a,
        parts: const [(0, 8)],
        style: 'Uptempo',
        barNote: (b) => a.barRoots[b],
      );
      expect(line, List.filled(16, 5));
      // So is a bass passing through another note of the chord.
      final passing = song(
        a.barRoots,
        a.barRootConf,
        a.barTopPcs,
        bass: (b) => b == 2 ? 0 : 5,
      );
      expect(
        remixLine(
          passing,
          parts: const [(0, 8)],
          style: 'Uptempo',
          barNote: (b) => a.barRoots[b],
        ),
        List.filled(16, 5),
      );
      // One the bar is sure of is played.
      final sure = song(
        [5, 5, 0, 5, 5, 5, 5, 5],
        List.filled(8, 0.9),
        [
          for (var b = 0; b < 8; b++)
            b == 2 ? const [0, 4, 7] : const [5, 9, 0],
        ],
      );
      expect(
        remixLine(
          sure,
          parts: const [(0, 8)],
          style: 'Uptempo',
          barNote: (b) => sure.barRoots[b],
        )[4],
        0,
      );
    });

    test('a note is not held over a bar it rubs in', () {
      final a = song(
        [0, 1, 5, 5],
        List.filled(4, 1),
        const [
          [0, 4, 7],
          [1, 5, 8],
          [5, 9, 0],
          [5, 9, 0],
        ],
      );
      final line = remixLine(
        a,
        parts: const [(0, 4)],
        style: 'Industrial',
        barNote: (b) => a.barRoots[b],
      );
      expect(line.sublist(0, 2), [0, 0]);
      expect(line[2], isNot(0));
      expect(kickFit(a, 1, line[2]), greaterThan(kickFit(a, 1, 0) + 0.25));
      expect(line.sublist(4), [5, 5, 5, 5]);
    });
  });

  group('kicks that come back in a break', () {
    List<double> eased(List<(double, double)> at, {double from = 0}) {
      final hits = [for (final (t, g) in at) KickHit(t, g, 0, 0)];
      easeEntry(hits, from: from, drop: 16, beat: 0.4);
      return [for (final h in hits) h.gain];
    }

    void rises(List<double> g) {
      expect(g.first, closeTo(kEntryGain, 1e-9));
      for (var i = 1; i < g.length; i++) {
        expect(g[i], greaterThanOrEqualTo(g[i - 1] - 1e-9), reason: '$i $g');
      }
    }

    test('come in quietly and rise into the build', () {
      // A run at half the drop's level, then a build that starts lower.
      final jolt = [
        for (var i = 0; i < 4; i++) (12.8 + 0.4 * i, 0.5),
        for (var i = 0; i < 4; i++) (14.4 + 0.4 * i, 0.35 + 0.09 * i),
      ];
      rises(eased(jolt));
      // The same in front of one that starts all but unheard.
      rises(
        eased([
          for (var i = 0; i < 16; i++) (6.4 + 0.4 * i, 0.5),
          for (var i = 0; i < 8; i++) (12.8 + 0.4 * i, 0.15 + 0.09 * i),
        ]),
      );
      // The end of the build stays what it was.
      expect(eased(jolt).last, closeTo(0.62, 1e-9));
    });

    test('are dark at first and open up', () {
      final hits = [
        for (var i = 0; i < 16; i++) KickHit(9.6 + 0.4 * i, 0.5, 0, 0),
      ];
      easeEntry(hits, from: 0, drop: 16, beat: 0.4);
      expect(hits.first.lp, closeTo(kEntryDark, 1));
      final dark = hits.takeWhile((h) => h.lp > 0).toList();
      expect(dark.length, inInclusiveRange(8, 11));
      for (var i = 1; i < dark.length; i++) {
        expect(dark[i].lp, greaterThan(dark[i - 1].lp));
      }
      // The end of the way has all its top.
      expect(hits.skip(dark.length).every((h) => h.lp == 0), isTrue);
    });

    test('a kick made for the way in gets harder in stages', () {
      final own = ownKicks[kKrachStyle]!;
      final tones = {for (var t = 0; t < 3; t++) own.bankOf(own.intoDrop!, t)};
      var staged = 0;
      for (var take = 1; take <= 6; take++) {
        final o = fresh(kKrachStyle)..landing = Landing.home;
        final p = planOf(o, take: take, on: steadySong(o.targetBpm, _db));
        for (final b in p.builds) {
          final into = [
            for (final h in p.hits)
              if (h.t >= b.start - 1e-3 && h.t < b.end) h.bank,
          ];
          if (into.toSet().containsAll(tones)) staged++;
        }
      }
      expect(staged, greaterThan(6));
    });

    test('ones that never stopped, or only throw into the drop, stay', () {
      final steady = [for (var i = 1; i < 40; i++) (0.4 * i, 0.5)];
      expect(eased(steady), everyElement(0.5));
      final throws = [
        for (var i = 1; i < 30; i++) (0.4 * i, 0.5),
        (15.8, 0.9),
        (15.9, 0.9),
      ];
      expect(eased(throws).last, 0.9);
    });

    test('a build opens on the note of the song', () {
      var builds = 0;
      for (final style in ['Uptempo', 'Hardstyle', 'Terror']) {
        for (var take = 1; take <= 6; take++) {
          final o = fresh(style)..landing = Landing.home;
          final a = steadySong(o.targetBpm, _db);
          final p = planOf(o, take: take, on: a);
          for (final (i, b) in p.builds.indexed) {
            if (p.buildKinds[i] == BuildStyle.climb) continue;
            if (p.buildKinds[i] == BuildStyle.dive) continue;
            final first = p.hits.firstWhere((h) => h.t >= b.start - 1e-3);
            if (first.t > b.end) continue;
            builds++;
            expect(first.rise, 0, reason: '$style $take ${b.start}');
          }
        }
      }
      expect(builds, greaterThan(20));
    });
  });

  group('the end of a drop', () {
    test('a last kick beside the beat moves onto it', () {
      List<int> ends(List<num> at) => [
        for (final s in endedOnBeat(bar16(at))) s.tick ~/ 6,
      ];
      expect(ends([0, 4, 8, 13.33]), [0, 4, 8, 12]);
      expect(ends([0, 6]), [0, 4]);
      // What ends on a beat or runs to the bar line stays.
      for (final at in [
        [0, 4, 8, 12],
        [0, 4, 8, 12, 14],
        [0, 4, 8, 12, 14, 15],
        [0],
      ]) {
        final steps = bar16(at);
        expect(endedOnBeat(steps), same(steps));
      }
      expect(endedOnBeat(const []), isEmpty);
    });

    test('no drop of a style with kicks of its own stumbles out', () {
      var drops = 0;
      for (final own in ownKicks.values) {
        for (final f in own.flavors) {
          for (var take = 1; take <= 6; take++) {
            final laid = layFlavors(
              own,
              FlavorPick(own.plans.isEmpty ? f.id : own.plans.first.id),
              const [FlavorPart(16), FlavorPart(24), FlavorPart(16)],
              take: take,
            );
            for (final d in laid) {
              final steps = d.bar(d.length - 1).steps;
              if (steps.isEmpty) continue;
              drops++;
              expect(endedOnBeat(steps), same(steps), reason: '${f.id} $take');
            }
          }
        }
      }
      expect(drops, greaterThan(300));
    });
  });

  group('how the drops of an edit are laid', () {
    SongFacts facts(double x) =>
        SongFacts(kickBpm: 155, homeHz: 50, energy: x, vocals: 1 - x);
    FlavorPick pick(OwnKick own, int take, double x) => pickFlavor(
      own,
      facts(x),
      take: take,
      laid: true,
      recent: [if (take > 1) pickFlavor(own, facts(x), take: take - 1)],
    );
    const parts = [
      FlavorPart(16),
      FlavorPart(8),
      FlavorPart(32),
      FlavorPart(16),
    ];

    test('is saved; an edit from before it plays as it did', () {
      final own = ownKicks['Hardstyle']!;
      final now = pick(own, 3, 0.5);
      expect(now.laid, isTrue);
      expect(FlavorPick.fromJson(now.toJson()), now);
      final was = pickFlavor(own, facts(0.5), take: 3);
      expect(was.laid, isFalse);
      expect(was.toJson().keys, ['id', 'groove', 'variation', 'others']);
      // One kick a drop, and none of the later rhythms.
      for (final d in layFlavors(own, was, parts, take: 3)) {
        for (final b in d.blocks) {
          expect(b.flavor.grooves, contains(b.groove));
        }
      }
      // A kick picked by name plays all through, in every style.
      for (final own in ownKicks.values) {
        final id = own.flavors.first.id;
        expect(
          pickFlavor(own, facts(0.5), take: 2, laid: true, chosen: id).laid,
          isFalse,
        );
      }
      for (final style in const ['Terror', 'Uptempo', kKrachStyle]) {
        expect(pick(ownKicks[style]!, 2, 0.5).laid, isFalse);
      }
    });

    test('Hardstyle: its hard note carries every drop, the rest is spice', () {
      final own = ownKicks['Hardstyle']!;
      final others = <String>{};
      for (var take = 1; take <= 20; take++) {
        for (final x in const [0.2, 0.5, 0.8]) {
          final laid = layFlavors(own, pick(own, take, x), parts, take: take);
          for (final (i, d) in laid.indexed) {
            final why = 'take $take, drop $i';
            final bars = [
              for (final b in d.blocks)
                for (var k = 0; k < b.bars; k++) b.flavor.id,
            ];
            final home = bars.where((f) => f == own.home).length;
            expect(home, greaterThanOrEqualTo(bars.length / 2), reason: why);
            expect(bars.length - home, lessThanOrEqualTo(8), reason: why);
            expect(bars.last, own.home, reason: why);
            others.addAll(bars);
          }
          expect(laid.first.blocks.first.flavor.id, own.home);
        }
      }
      // (The variations are all still there.)
      expect(others.length, greaterThan(4));
    });

    test('Industrial: another kick or rhythm every eight bars', () {
      final own = ownKicks[kIndustrialStyle]!;
      for (var take = 1; take <= 20; take++) {
        final laid = layFlavors(own, pick(own, take, 0.5), parts, take: take);
        for (final (i, d) in laid.indexed) {
          final why = 'take $take, drop $i';
          for (var b = 1; b < d.blocks.length; b++) {
            final x = d.blocks[b - 1], y = d.blocks[b];
            expect(
              (x.flavor.id, x.groove?.id),
              isNot((y.flavor.id, y.groove?.id)),
              reason: why,
            );
          }
          // Never the same bar all through, and never three alike in a row
          // but for its plain ones.
          final shapes = [
            for (var b = 0; b < d.length; b++)
              [for (final s in d.bar(b).steps) (s.tick, s.held)].join(),
          ];
          expect(
            shapes.toSet().length,
            greaterThanOrEqualTo(math.min(4, d.length ~/ 4 + 1)),
            reason: why,
          );
          // No bar without its first beat, no note in its metal.
          for (var b = 0; b < d.length; b++) {
            for (final s in d.bar(b).steps) {
              expect(s.rise, 0, reason: why);
            }
          }
        }
        // Every drop of sixteen bars or more hears another kick.
        for (final d in laid.where((d) => d.length >= 16)) {
          final kicks = {for (var b = 0; b < d.length; b++) d.bar(b).flavor.id};
          if (d.blocks.first.flavor.guest) continue;
          expect(kicks.length, greaterThan(1), reason: 'take $take');
        }
      }
    });
  });

  test('Hardstyle has a melody in its later drops', () {
    final o = fresh('Hardstyle');
    final a = steadySong(o.targetBpm, _db);
    final own = ownKicks['Hardstyle']!;
    final frames = (a.duration * _sr).round();
    final music = Float32List(2 * frames);
    for (var i = 0; i < frames; i++) {
      music[2 * i] = 0.1 * math.sin(2 * math.pi * 220 * i / _sr);
      music[2 * i + 1] = music[2 * i];
    }
    Set<RemixKind> kinds({required bool laid}) {
      final pick = pickFlavor(
        own,
        SongFacts(kickBpm: o.targetBpm, homeHz: 50),
        take: 1,
        laid: laid,
      );
      final plan = planOf(o, take: 1, on: a, picks: {'Hardstyle': pick});
      return {
        for (final h in planRemixParts(
          music,
          _sr,
          a,
          plan,
          'Hardstyle',
          seed: 3,
          writing: MelodyWriting.written,
        )!.hits)
          h.kind,
      };
    }

    expect(kinds(laid: true), containsAll([RemixKind.lead, RemixKind.bass]));
    expect(kinds(laid: false), isNot(contains(RemixKind.lead)));
  });
}

/// Drops of 24, 16 and 32 bars, breaks of 12 and 8.
final _db = [
  ...List.filled(8, -30.0),
  ...List.filled(24, -11.0),
  ...List.filled(12, -28.0),
  ...List.filled(16, -11.0),
  ...List.filled(8, -28.0),
  ...List.filled(32, -11.0),
  ...List.filled(8, -28.0),
];
