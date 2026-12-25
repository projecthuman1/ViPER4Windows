// The Remix kick tune (KickMelody.remix): the song's bass line, moving as
// often as the style does.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

const _scale = [11, 1, 2, 4, 6, 7, 9]; // B minor

/// 150 BPM, B minor, a chord per bar: Bm G D A. [halves]: bars (of every
/// four) that change chord halfway, to the next bar's. [borrowed]: bar 2
/// of every eight plays C (outside the key), its root that sure.
Analysis _song({
  List<int> halves = const [],
  double? borrowed,
  double keySure = 0.9,
}) {
  const beat = 60 / 150;
  final bars = [
    ...List.filled(8, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -26.0),
    ...List.filled(32, -12.0),
  ];
  const roots = [11, 7, 2, 9];
  final n = bars.length;
  final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
  int root(int b) => borrowed != null && b % 8 == 2 ? 0 : roots[b % 4];
  return Analysis(
    bpm: 150,
    beats: beats,
    downbeat: 0,
    key: SongKey(11, true, keySure),
    keySure: keySure,
    barDb: bars,
    duration: beats.last,
    barRoots: [for (var b = 0; b < n; b++) root(b)],
    barRootConf: [
      for (var b = 0; b < n; b++)
        borrowed != null && b % 8 == 2 ? borrowed : 0.9,
    ],
    barTopPcs: [
      for (var b = 0; b < n; b++)
        [root(b), (root(b) + 7) % 12, (root(b) + 3) % 12],
    ],
    halfNotes: [
      for (var b = 0; b < n; b++)
        if (halves.contains(b % 4)) ...[
          roots[b % 4],
          roots[(b + 1) % 4],
        ] else ...[
          -1,
          -1,
        ],
    ],
    bassClarity: 0.8,
    barBassClarity: List.filled(n, 0.8),
  );
}

ZaagOptions _opts(String style, [KickMelody m = KickMelody.remix]) {
  final o = ZaagOptions();
  presetNamed(style)!.apply(o);
  return o..melody = m;
}

ZaagPlan _plan(Analysis a, ZaagOptions o, [int take = 0]) =>
    planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: take);

int _pc(Analysis a, KickHit h) => ((a.key.root + h.step) % 12 + 12) % 12;

void main() {
  setUpAll(() {
    final d = zaagTempDir('zaag_remix_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  group('remix kick tune', () {
    test('saves and loads by name', () {
      final o = _opts('Uptempo');
      expect(ZaagOptions.fromJson(o.toJson()).melody, KickMelody.remix);
      expect(KickMelody.remix.label, 'Remix');
    });

    test('every style plans, in the parts Follow the song has', () {
      final a = _song(halves: const [1]);
      for (final p in zaagPresets) {
        for (final take in [0, 3]) {
          final remix = _plan(a, _opts(p.name), take);
          final song = _plan(a, _opts(p.name, KickMelody.song), take);
          expect(
            [for (final s in remix.kickSections) (s.start, s.end)],
            [for (final s in song.kickSections) (s.start, s.end)],
            reason: '${p.name} $take',
          );
          // (A fill may depend on the notes around it: about as many.)
          expect(
            remix.hits.length,
            closeTo(song.hits.length, 0.15 * song.hits.length),
            reason: '${p.name} $take',
          );
        }
      }
    });

    test('the notes stay in the key', () {
      final a = _song(halves: const [1, 3], borrowed: 0.5);
      for (final p in zaagPresets) {
        final plan = _plan(a, _opts(p.name));
        for (final h in plan.hits) {
          if (h.rise != 0) continue;
          expect(_scale, contains(_pc(a, h)), reason: '${p.name} ${h.t}');
        }
      }
    });

    test('a chord from outside the key is played only when it is sure', () {
      List<int> line(double conf) => remixLine(
        _song(borrowed: conf),
        parts: const [(8, 40)],
        style: 'Uptempo',
        barNote: (b) => 11,
      );
      expect(line(0.9)[2 * 10], 0);
      expect(_scale, contains(line(0.6)[2 * 10]));
    });

    test('an unsure key keeps to the safe note', () {
      final line = remixLine(
        _song(keySure: 0.3),
        parts: const [(8, 40)],
        style: 'Hardstyle',
        barNote: (b) => 11,
      );
      expect(line.toSet(), {11});
    });

    test('two chords in a bar: the kick on beat 3 plays the second', () {
      final a = _song(halves: const [1]);
      const beat = 60 / 150;
      for (final style in ['Hardstyle', 'Happy hardcore', 'Downtempo']) {
        final plan = _plan(a, before44(_opts(style)));
        var seen = 0;
        for (final h in plan.hits) {
          final k = (h.t / beat + 1e-6).floor();
          final bar = k ~/ 4, b = k % 4;
          if (bar % 4 != 1 || h.rise != 0 || h.hp != 0 || h.hold != null) {
            continue;
          }
          if (h.skip != 0 || h.lift || h.gate != 0) continue;
          if (!plan.kickSections.any(
            (s) => h.t > s.start + 4 * beat && h.t < s.end - 8 * beat,
          )) {
            continue;
          }
          if (_pc(a, h) != 7 && _pc(a, h) != 2) continue;
          expect(_pc(a, h), b < 2 ? 7 : 2, reason: '$style ${h.t} beat $b');
          if (b >= 2) seen++;
        }
        expect(seen, greaterThan(4), reason: style);
      }
      // A style that moves once a bar holds the bar's chord.
      final up = remixLine(
        a,
        parts: const [(8, 40)],
        style: 'Uptempo',
        barNote: (b) => 11,
      );
      expect(up[2 * 9], up[2 * 9 + 1]);
    });

    test('the raw styles move every two bars, Rawstyle turns on bar 8', () {
      final a = _song();
      List<int> line(String style) => remixLine(
        a,
        parts: const [(8, 40)],
        style: style,
        barNote: (b) => 11,
      );
      final hard = line('Hard'), raw = line('Rawstyle');
      for (var b = 8; b < 40; b += 2) {
        expect(hard[2 * b + 2], hard[2 * b], reason: 'Hard $b');
        expect(hard[2 * b + 3], hard[2 * b]);
        if ((b - 8) % 8 != 6) expect(raw[2 * b + 2], raw[2 * b]);
      }
      expect(raw[2 * 15], 9); // bar 8 of the phrase: its own chord (A)
      expect(raw[2 * 14], 2);
    });

    test('Oldschool hardcore stays home but for a held fourth or fifth', () {
      const beat = 60 / 150;
      final n = 48;
      final roots = [
        for (var b = 0; b < n; b++)
          b % 8 == 2 || b % 8 == 3
              ? 6
              : b % 8 == 5
              ? 4
              : 11,
      ];
      final a = Analysis(
        bpm: 150,
        beats: [for (var i = 0; i < n * 4 + 1; i++) i * beat],
        downbeat: 0,
        key: const SongKey(11, true, 0.9),
        keySure: 0.9,
        barDb: List.filled(n, -12.0),
        duration: n * 4 * beat,
        barRoots: roots,
        barRootConf: List.filled(n, 0.9),
      );
      final line = remixLine(
        a,
        parts: [(0, n)],
        style: 'Oldschool hardcore',
        barNote: (b) => 11,
      );
      expect(line.sublist(0, 16), [
        11, 11, 11, 11, 6, 6, 6, 6, 11, 11, 11, 11, 11, 11, 11, 11, //
      ]);
    });

    test('the answer on beat 4 is a fifth or an octave, never under D1', () {
      final a = _song();
      final plan = _plan(a, before44(_opts('Uptempo')));
      final up = plan.hits.where((h) => h.rise == 7 || h.rise == 12).toList();
      expect(up, isNotEmpty);
      for (final h in plan.hits) {
        if (h.rise == 0) continue;
        final pc = _pc(a, h);
        final tail = pc < 2 ? pc + 12 : pc;
        if (h.rise == 7 || h.rise == 12) {
          expect(tail + h.rise, lessThanOrEqualTo(16), reason: '${h.t}');
        }
      }
    });

    test('the other tunes plan as before', () {
      final a = _song(halves: const [1]);
      final b = _song();
      for (final m in [KickMelody.song, KickMelody.own, KickMelody.low]) {
        for (final style in ['Uptempo', 'Hardstyle', 'Rawstyle']) {
          final x = _plan(a, _opts(style, m)), y = _plan(b, _opts(style, m));
          expect(
            [for (final h in x.hits) (h.t, h.step, h.rise)],
            [for (final h in y.hits) (h.t, h.step, h.rise)],
            reason: '$style $m',
          );
        }
      }
    });
  });

  group('remix flavours', () {
    // Seconds of the drops that long kicks hold.
    double held(ZaagPlan p) {
      var sum = 0.0;
      for (final h in p.hits) {
        if (h.hold != null) sum += h.maxLen;
      }
      return sum;
    }

    double drops(ZaagPlan p) =>
        p.kickSections.fold(0.0, (x, s) => x + s.end - s.start);

    test('saved only when picked, and read back', () {
      final o = _opts('Uptempo');
      expect(o.remixFlavor, RemixFlavor.style);
      expect(o.toJson().containsKey('remixFlavor'), isFalse);
      o.remixFlavor = RemixFlavor.balanced;
      expect(
        ZaagOptions.fromJson(o.toJson()).remixFlavor,
        RemixFlavor.balanced,
      );
    });

    test('long kicks take most, half, or a little of the drops', () {
      final a = _song();
      for (final style in ['Uptempo', 'Rawstyle', 'Hardstyle', 'Zaagahton']) {
        for (final take in [0, 2]) {
          double share(RemixFlavor f) {
            final p = _plan(a, _opts(style)..remixFlavor = f, take);
            return held(p) / drops(p);
          }

          final long = share(RemixFlavor.long);
          final balanced = share(RemixFlavor.balanced);
          final short = share(RemixFlavor.short);
          final reason = '$style $take: $long $balanced $short';
          expect(long, greaterThan(0.5), reason: reason);
          expect(balanced, inInclusiveRange(0.25, 0.6), reason: reason);
          expect(short, inInclusiveRange(0.05, 0.3), reason: reason);
          expect(long, greaterThan(balanced + 0.05), reason: reason);
          expect(balanced, greaterThan(short + 0.05), reason: reason);
        }
      }
    });

    test('Long kicks: Off does not switch a flavour off', () {
      final a = _song();
      final o = _opts('Uptempo')
        ..remixFlavor = RemixFlavor.long
        ..longKicks = LongKicks.off;
      expect(held(_plan(a, o)), greaterThan(0));
    });

    test('the long kicks hold the notes of the remix line', () {
      final a = _song();
      final p = _plan(a, _opts('Uptempo')..remixFlavor = RemixFlavor.long);
      const beat = 60 / 150;
      var n = 0;
      for (final h in p.hits) {
        if (h.hold == null) continue;
        final bar = (h.t / (4 * beat) + 1e-3).floor();
        expect(_pc(a, h), p.barNotes[bar], reason: '${h.t}');
        n++;
      }
      expect(n, greaterThan(8));
    });

    test('the other tunes ignore the flavour', () {
      final a = _song();
      for (final m in [KickMelody.song, KickMelody.own, KickMelody.low]) {
        final x = _plan(a, _opts('Uptempo', m), 1);
        final y = _plan(
          a,
          _opts('Uptempo', m)..remixFlavor = RemixFlavor.long,
          1,
        );
        expect(
          [for (final h in y.hits) (h.t, h.step, h.hold == null)],
          [for (final h in x.hits) (h.t, h.step, h.hold == null)],
          reason: '$m',
        );
      }
    });
  });

  group('half-bar chords', () {
    Float64List chord(List<int> pcs, int bass) {
      final c = Float64List(36);
      for (final p in pcs) {
        c[p] = 1;
        c[24 + p] = 1;
      }
      c[12 + bass] = 2;
      c[bass] += 0.5;
      return c;
    }

    const key = SongKey(11, true, 0.9);
    test('a bar with two chords reads as two notes', () {
      final g = chord(const [7, 11, 2], 7), d = chord(const [2, 6, 9], 2);
      final a = chord(const [9, 1, 4], 9);
      expect(halfNotesOf(g, a, key), [7, 9]);
      expect(halfNotesOf(g, a, key, bass0: 7, bass1: 9), [7, 9]);
      expect(halfNotesOf(g, g, key), [-1, -1]);
      // The bass holds one note under both halves: one chord.
      expect(halfNotesOf(g, a, key, bass0: 7, bass1: 7), [-1, -1]);
      expect(halfNotesOf(d, Float64List(36), key), [-1, -1]);
    });
  });
}
