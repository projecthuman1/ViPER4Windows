// The phrase grid (where a song's 8-bar phrases start) and the hook map.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';

import 'zaag_key_test.dart' show SynthBar, synthSong;

const _sr = 22050;

/// A loop of 4 chords on [roots] (major), twice: one 8-bar phrase.
List<SynthBar> _phrase(List<int> roots) => [
  for (var i = 0; i < 2; i++)
    for (final r in roots) SynthBar(r),
];

const _a = [0, 5, 7, 0]; // C F G C
const _b = [9, 4, 5, 7]; // A E F G

/// Bars of chroma (12 values) with the strongest note on [pcs].
List<Float64List> _chroma(List<int> pcs) => [
  for (final p in pcs)
    Float64List.fromList([
      for (var k = 0; k < 12; k++)
        k == p
            ? 1.0
            : k == (p + 4) % 12 || k == (p + 7) % 12
            ? 0.6
            : 0.05,
    ]),
];

void main() {
  group('the phrase grid', () {
    test('changes every 8 bars from bar 3: the grid starts on bar 3', () {
      // Bars 0-2 end a phrase; then A B A B A, 8 bars each.
      final pcs = [
        ..._b.sublist(1),
        for (var s = 0; s < 5; s++)
          for (var i = 0; i < 2; i++) ...(s.isEven ? _a : _b),
      ];
      final n = pcs.length;
      final g = phraseGridOf(
        _chroma(pcs),
        List.filled(n, -20.0),
        List.filled(n, -18.0),
        List.filled(n, 0.5),
      );
      expect(g.phraseBar, 3);
      expect(g.sure, greaterThanOrEqualTo(0.15));
      // The change shows on the phrase lines, not in between.
      expect(g.novelty[11], greaterThan(g.novelty[7] + 0.05));
    });

    test('a song that never changes: not sure, the grid starts on bar 0', () {
      final pcs = [for (var i = 0; i < 12; i++) ..._a];
      final n = pcs.length;
      final g = phraseGridOf(
        _chroma(pcs),
        [for (var i = 0; i < n; i++) -20.0 + 0.01 * (i % 3)],
        List.filled(n, -18.0),
        List.filled(n, 0.5),
      );
      expect(g.sure, lessThan(0.15));
      expect(g.phraseBar, 0);
    });

    test('a level change counts too (the drums coming in)', () {
      final pcs = [for (var i = 0; i < 12; i++) ..._a];
      final n = pcs.length;
      // Louder from bar 5 on, every 16 bars a drop: bars 5-20, 37-...
      final low = [
        for (var b = 0; b < n; b++)
          ((b - 5) ~/ 16).isEven && b >= 5 ? -8.0 : -24.0,
      ];
      final g = phraseGridOf(
        _chroma(pcs),
        low,
        List.filled(n, -18.0),
        List.filled(n, 0.5),
      );
      expect(g.phraseBar, 5);
    });

    test('a synthesized song through the analyzer', () {
      final bars = [
        ..._phrase(_b).sublist(5),
        for (var s = 0; s < 5; s++) ..._phrase(s.isEven ? _a : _b),
      ];
      final a = analyze(synthSong(bars), _sr);
      expect(a.phraseBar, 3);
      expect(a.phraseSure, greaterThanOrEqualTo(0.15));
      expect(a.isPhraseLine(11), isTrue);
      expect(a.isHalfLine(7), isTrue);
      expect(a.barNovelty, hasLength(a.barDb.length));
      // Saved and read back.
      final back = Analysis.fromJson(
        jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>,
      );
      expect(back.phraseBar, 3);
      expect(back.phraseSure, a.phraseSure);
      expect(back.barHook, a.barHook);
      // Played faster and higher: the same bars.
      final s = a.scaled(1.2, semitones: 2);
      expect(s.phraseBar, 3);
      expect(s.barHook, a.barHook);
    });

    test('an analysis saved before the grid reads as not measured', () {
      final j =
          jsonDecode(
                jsonEncode(
                  const Analysis(
                    bpm: 120,
                    beats: [0, 0.5],
                    downbeat: 0,
                    key: SongKey(0, false, 1),
                    barDb: [-10],
                    duration: 2,
                  ).toJson(),
                ),
              )
              as Map<String, dynamic>;
      expect(j.containsKey('phraseBar'), isFalse);
      final a = Analysis.fromJson(j);
      expect(a.phraseBar, 0);
      expect(a.phraseSure, 0);
      expect(a.barNovelty, isEmpty);
      expect(a.barHook, isEmpty);
    });
  });

  group('the hook', () {
    test('the parts that come back are the hook, a part heard once is not', () {
      // A B A C A: A comes back three times, B and C once.
      const c = [2, 11, 1, 6];
      final pcs = [
        for (final p in [_a, _b, _a, c, _a])
          for (var i = 0; i < 2; i++) ...p,
      ];
      final h = barHookOf(_chroma(pcs));
      expect(h, hasLength(pcs.length));
      for (final b in [0, 3, 16, 19, 32, 35]) {
        expect(h[b], 1, reason: 'bar $b (A)');
      }
      // C (bars 24-31), heard once and unlike anything else.
      for (var b = 26; b < 30; b++) {
        expect(h[b], lessThan(0.5), reason: 'bar $b (C)');
      }
    });

    test('too short a song has no hook', () {
      expect(barHookOf(_chroma(_a)), [0, 0, 0, 0]);
    });
  });
}
