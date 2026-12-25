import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

ZaagOptions _style(String name) {
  final o = ZaagOptions();
  presetNamed(name)!.apply(o);
  return o;
}

void main() {
  group('one kick tempo for two songs', () {
    test(
      'both plans in the stretch limits, the tempo in the style\'s range',
      () {
        for (final style in ['Uptempo', 'Euphoric hardstyle', 'Rawstyle']) {
          final o = _style(style);
          for (final (x, y) in [
            (150.0, 150.0),
            (95.0, 100.0),
            (140.0, 128.0),
          ]) {
            final j = twoSongTempo(x, y, o);
            if (j == null) continue;
            expect(j.bpm, inInclusiveRange(o.minBpm - 1e-9, o.maxBpm + 1e-9));
            for (final (p, bpm) in [(j.a, x), (j.b, y)]) {
              final most = o.feel == TempoFeel.faster ? kFastReach : maxAtempo;
              expect(p.atempo, inInclusiveRange(minAtempo, most));
              expect(p.kickBpm(bpm), closeTo(j.bpm, 0.02));
            }
            expect(j.a.perBar, j.b.perBar);
          }
        }
      },
    );

    test('two songs at the same tempo meet without a stretch', () {
      final o = _style('Euphoric hardstyle');
      final j = twoSongTempo(o.targetBpm, o.targetBpm, o)!;
      expect(j.a.speed, 1);
      expect(j.b.speed, 1);
    });

    test('an impossible pair is refused', () {
      // Every plan would stretch one of them past the limits.
      final o = _style('Euphoric hardstyle');
      expect(twoSongTempo(o.targetBpm, o.targetBpm * 1.45, o), isNull);
    });
  });

  group('one key for two songs', () {
    const am = SongKey(9, true, 1), c = SongKey(0, false, 1);
    test('same key, then relative, with the smallest shift', () {
      expect(twoSongShift(am, am), (0, KeyMatch.same));
      expect(twoSongShift(am, c), (0, KeyMatch.relative));
      expect(twoSongShift(am, const SongKey(10, true, 1)), (-1, KeyMatch.same));
      expect(twoSongShift(c, const SongKey(7, true, 1)), (
        2,
        KeyMatch.relative,
      ));
    });

    test('a Camelot neighbour only when not strict', () {
      // E minor is A minor's fifth.
      const em = SongKey(4, true, 1);
      expect(twoSongShift(am, em), (0, KeyMatch.neighbour));
      expect(twoSongShift(am, em, strict: true).$2, isNot(KeyMatch.neighbour));
    });

    test('the shift stays in -2..+2 with the song\'s own shift', () {
      for (var r = 0; r < 12; r++) {
        for (final minor in [false, true]) {
          for (final own in [0.0, 1.0, 2.0]) {
            final (s, m) = twoSongShift(
              am,
              SongKey(r, minor, 1),
              followSemis: own,
            );
            expect((s + own).abs(), lessThanOrEqualTo(2));
            if (m == KeyMatch.none) expect(s, 0);
          }
        }
      }
    });
  });
  group('back to back', () {
    const sr = 8000, beat = 0.4;
    // A song of [bars] bars at 150 BPM in [key], its first downbeat at
    // 0.5 s: a [hz] sine (its bass) all through.
    (Float32List, Analysis) song(int bars, double hz, SongKey key) {
      final a = Analysis(
        bpm: 150,
        beats: [for (var i = 0; i < 4 * bars + 4; i++) 0.5 + i * beat],
        downbeat: 0,
        key: key,
        barDb: [for (var b = 0; b < bars; b++) -12.0],
        barRoots: [for (var b = 0; b < bars; b++) key.root],
        duration: 0.5 + (4 * bars + 4) * beat,
        phraseBar: 0,
        phraseSure: 0.5,
        barHook: [for (var b = 0; b < bars; b++) 0.0],
      );
      final n = (a.duration * sr).round();
      final x = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        x[2 * i] = x[2 * i + 1] = 0.3 * math.sin(2 * math.pi * hz * i / sr);
      }
      return (x, a);
    }

    double rms(Float32List x, double from, double to) {
      var s = 0.0;
      final a = (from * sr).round(), b = (to * sr).round();
      for (var i = a; i < b; i++) {
        s += x[2 * i] * x[2 * i];
      }
      return math.sqrt(s / (b - a));
    }

    List<bool> blocks(int n, Set<int> on) => [
      for (var k = 0; k < n; k++) on.contains(k),
    ];

    test('each song is cut on its phrase lines', () {
      final (_, a) = song(64, 60, const SongKey(9, true, 1));
      // Kick parts: blocks 4-7 (bars 16-32) and 10-13.
      final on = blocks(16, {4, 5, 6, 7, 10, 11, 12, 13});
      final lead = twoSongCut(a, on, lead: true);
      expect(lead, (from: 0, to: 32));
      final full = twoSongCut(a, on, lead: true, drops: 2);
      expect(full, (from: 0, to: 56));
      final b = twoSongCut(a, blocks(16, {6, 7, 8, 9, 13}), lead: false);
      expect(b.from % 8, 0);
      expect(b.from, 8); // 16 bars before its drop, on a phrase line
      expect(b.to, 40);
      // A song that ends between two 4-bar blocks: the first song's cut
      // stays on them, so the second song's kicks land on its own bars.
      for (final bars in [45, 46, 47]) {
        final (_, a) = song(bars, 60, const SongKey(9, true, 1));
        final cut = twoSongCut(a, blocks(11, {4, 5, 6, 7, 9, 10}), lead: true);
        expect(cut.to, 32);
        final two = twoSongCut(
          a,
          blocks(11, {4, 5, 6, 7, 9, 10}),
          lead: true,
          drops: 2,
        );
        expect(two, (from: 0, to: 44));
      }
    });

    test('the bridge has one low end, and B comes in on its own bar', () {
      final (am, a) = song(64, 60, const SongKey(9, true, 1));
      final (bm, b) = song(64, 80, const SongKey(9, true, 1));
      const p = 16;
      final f = backToBack(
        aMusic: am,
        a: a,
        aCut: (from: 0, to: 32),
        aBlocks: blocks(16, {4, 5, 6, 7}),
        bMusic: bm,
        b: b,
        bCut: (from: 16, to: 48),
        bBlocks: blocks(16, {6, 7, 8, 9}),
        sr: sr,
        p: p,
      );
      final j = f.a;
      const bar = 4 * beat;
      // The intro is silent, then A's first bar.
      expect(rms(f.music, 0, p * bar - 0.02), 0);
      expect(
        rms(f.music, p * bar + 0.05, (p + 1) * bar),
        closeTo(0.3 / math.sqrt2, 0.01),
      );
      // The bridge's first 4 bars: A's echo only (no low end).
      final bridge = (p + 32) * bar;
      expect(
        rms(f.music, bridge + 0.05, bridge + 4 * bar),
        lessThan(0.3 * 0.03),
      );
      // Its last 4 bars: B under a high-pass, quieter than B alone.
      expect(
        rms(f.music, bridge + 4 * bar + 0.05, bridge + 5 * bar),
        lessThan(0.3 * 0.1),
      );
      // B's part: B as it is, from its cut bar.
      final bAt = bridge + 8 * bar;
      expect(f.edges.songB, p + 32 + 4);
      expect(j.barStart(p + 32 + 8), closeTo(bAt, 1e-6));
      expect(
        rms(f.music, bAt + 0.1, bAt + 2 * bar),
        closeTo(0.3 / math.sqrt2, 0.01),
      );
      // The kick parts: the intro, each song's own, the bridge.
      final on = f.edges.blocks!;
      expect(on.take(4), everyElement(isTrue));
      expect(on.sublist(4, 12), [
        false,
        false,
        false,
        false,
        true,
        true,
        true,
        true,
      ]);
      expect(on.sublist(12, 14), [true, true]);
      expect(on.sublist(14, 18), [false, false, true, true]);
      // The joined grid: one beat length all through.
      for (var i = 1; i < j.beats.length; i++) {
        expect(j.beats[i] - j.beats[i - 1], closeTo(beat, 1e-6));
      }
      // The outro: P bars from a phrase line 8+ bars before B's end.
      expect(f.edges.outroFrom % 8, 0);
      expect(f.edges.outroTo - f.edges.outroFrom, p);
      expect(f.edges.songEnd - f.edges.outroFrom, greaterThanOrEqualTo(8));
      expect(DjEdges.fromJson(f.edges.toJson())!.blocks, on);
    });

    test('the planner keeps the joined kick parts', () {
      final (am, a) = song(64, 60, const SongKey(9, true, 1));
      final (bm, b) = song(64, 80, const SongKey(9, true, 1));
      final f = backToBack(
        aMusic: am,
        a: a,
        aCut: (from: 0, to: 32),
        aBlocks: blocks(16, {4, 5, 6, 7}),
        bMusic: bm,
        b: b,
        bCut: (from: 16, to: 48),
        bBlocks: blocks(16, {6, 7, 8, 9}),
        sr: sr,
      );
      final plan = planKicks(f.a, 1, ZaagOptions(), dj: f.edges);
      expect(plan.blockOn.take(f.edges.blocks!.length), f.edges.blocks);
    });
  });
  group('double drop and mashup', () {
    const sr = 8000, beat = 0.4, bar = 4 * beat;
    (Float32List, Analysis) song(int bars, double hz, {double side = 0}) {
      final a = Analysis(
        bpm: 150,
        beats: [for (var i = 0; i < 4 * bars + 4; i++) 0.5 + i * beat],
        downbeat: 0,
        key: const SongKey(9, true, 1),
        barDb: [for (var b = 0; b < bars; b++) -12.0],
        barRoots: [
          for (var b = 0; b < bars; b++) const [9, 5, 0, 7][b % 4],
        ],
        barTopPcs: [
          for (var b = 0; b < bars; b++)
            [
              for (final d in const [0, 3, 7])
                (const [9, 5, 0, 7][b % 4] + d) % 12,
            ],
        ],
        duration: 0.5 + (4 * bars + 4) * beat,
        phraseBar: 0,
        phraseSure: 0.5,
        barHook: [for (var b = 0; b < bars; b++) b >= 16 && b < 24 ? 1.0 : 0.0],
      );
      final n = (a.duration * sr).round();
      final x = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final v = 0.3 * math.sin(2 * math.pi * hz * i / sr);
        x[2 * i] = v * (1 + side);
        x[2 * i + 1] = v * (1 - side);
      }
      return (x, a);
    }

    double rms(Float32List x, double from, double to) {
      var s = 0.0;
      final a = (from * sr).round(), b = (to * sr).round();
      for (var i = a; i < b; i++) {
        s += x[2 * i] * x[2 * i];
      }
      return math.sqrt(s / (b - a));
    }

    List<bool> blocks(int n, Set<int> on) => [
      for (var k = 0; k < n; k++) on.contains(k),
    ];

    test('hooks with the same notes fit; others don\'t', () {
      final (_, a) = song(64, 60);
      expect(hooksFit(a, 16, a, 16, 8), isTrue);
      expect(hooksFit(a, 16, a, 17, 8), isFalse); // a bar off: other chords
      expect(hookDrop(a, blocks(16, {2, 4, 5})), (from: 16, to: 24));
    });

    test('the finale lays A\'s hook on B\'s last drop, one bass', () {
      final (am, a) = song(64, 60);
      final (bm, b) = song(64, 400);
      final plain = backToBack(
        aMusic: am,
        a: a,
        aCut: (from: 0, to: 32),
        aBlocks: blocks(16, {4, 5}),
        bMusic: bm,
        b: b,
        bCut: (from: 16, to: 48),
        bBlocks: blocks(16, {6, 7, 8, 9}),
        sr: sr,
      );
      final f = backToBack(
        aMusic: am,
        a: a,
        aCut: (from: 0, to: 32),
        aBlocks: blocks(16, {4, 5}),
        bMusic: bm,
        b: b,
        bCut: (from: 16, to: 48),
        bBlocks: blocks(16, {6, 7, 8, 9}),
        sr: sr,
        finale: (from: 16, to: 24),
      );
      // B's drop (its bars 24-40) starts 8 bars into its part.
      final bAt = (32 + 8) * bar + 8 * bar;
      // Before the drop: the same.
      expect(
        rms(f.music, bAt - bar, bAt - 0.05),
        closeTo(rms(plain.music, bAt - bar, bAt - 0.05), 1e-6),
      );
      // In it: B 3 dB down, A's 60 Hz bass high-passed away.
      final both = rms(f.music, bAt + bar, bAt + 4 * bar);
      final bAlone = rms(plain.music, bAt + bar, bAt + 4 * bar);
      expect(both, lessThan(bAlone * 0.75));
      expect(both, greaterThan(bAlone * 0.69));
    });

    test('a mashup lays A\'s voice on B\'s phrases without a voice', () {
      final (am, a) = song(64, 300);
      final (bm, b) = song(64, 120, side: 0.8);
      // B sings in bars 8-16 and 32-48.
      final bVoice = [
        for (var k = 0; k < 64; k++)
          (k >= 8 && k < 16) || (k >= 32 && k < 48) ? 0.8 : 0.1,
      ];
      final aVoice = [for (var k = 0; k < 64; k++) k >= 8 ? 0.7 : 0.0];
      final f = mashup(
        aMusic: am,
        a: a,
        aVoice: aVoice,
        bMusic: bm,
        b: b,
        bVoice: bVoice,
        bBlocks: blocks(16, {4, 5, 12, 13}),
        sr: sr,
        p: 16,
      );
      // The bed: B's phrases 0, 16, 24, 48, 56 (40 bars).
      expect(f.edges.songEnd, 16 + 40);
      // (Each phrase keeps B's own kick part: bars 16 and 48 are drops.)
      expect(f.edges.blocks!.sublist(4, 14), [
        false,
        false,
        true,
        true,
        false,
        false,
        true,
        true,
        false,
        false,
      ]);
      expect(f.a.key.root, b.key.root);
      expect(f.a.barRoots[16 + 8], b.barRoots[16]);
      for (var i = 1; i < f.a.beats.length; i++) {
        expect(f.a.beats[i] - f.a.beats[i - 1], closeTo(beat, 1e-6));
      }
    });

    test('a song B that sings all the time is refused', () {
      final (am, a) = song(64, 300);
      final (bm, b) = song(64, 120);
      expect(
        () => mashup(
          aMusic: am,
          a: a,
          aVoice: [for (var k = 0; k < 64; k++) 0.7],
          bMusic: bm,
          b: b,
          bVoice: [for (var k = 0; k < 64; k++) k < 8 ? 0.1 : 0.9],
          bBlocks: blocks(16, {4}),
          sr: sr,
        ),
        throwsStateError,
      );
    });
  });
}
