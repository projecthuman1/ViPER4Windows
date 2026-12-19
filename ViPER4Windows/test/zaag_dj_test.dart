// DJ mode: the edit's parts on the song's 8-bar phrases.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

/// A song of [bars] bars at 150 BPM, its phrases starting on [phraseBar],
/// the hook on [hook] bars.
Analysis _song(int bars, {int phraseBar = 0, Set<int> hook = const {}}) {
  const beat = 0.4;
  return Analysis(
    bpm: 150,
    beats: [for (var i = 0; i < 4 * bars + 8; i++) 0.5 + i * beat],
    downbeat: 0,
    key: const SongKey(9, true, 0.9),
    barDb: [for (var b = 0; b < bars; b++) -12.0 - (b % 7)],
    barRoots: [for (var b = 0; b < bars; b++) b % 12],
    halfNotes: [for (var b = 0; b < 2 * bars; b++) -1],
    duration: 0.5 + (4 * bars + 8) * beat,
    phraseBar: phraseBar,
    phraseSure: 0.5,
    barHook: [for (var b = 0; b < bars; b++) hook.contains(b) ? 1.0 : 0.0],
  );
}

/// The kick runs of [on]: (first block, block after the last).
List<(int, int)> _runs(List<bool> on) {
  final out = <(int, int)>[];
  for (var i = 0; i < on.length;) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < on.length && on[j]) {
      j++;
    }
    out.add((i, j));
    i = j;
  }
  return out;
}

void main() {
  group('the setting', () {
    test('off by default, saved only when on', () {
      final o = ZaagOptions();
      expect(o.djMode, isFalse);
      expect(o.djIntro, isTrue);
      expect(o.toJson().containsKey('djMode'), isFalse);
      expect(o.toJson().containsKey('djIntro'), isFalse);
      o
        ..djMode = true
        ..djIntro = false;
      final back = ZaagOptions.fromJson(
        jsonDecode(jsonEncode(o.toJson())) as Map<String, dynamic>,
      );
      expect(back.djMode, isTrue);
      expect(back.djIntro, isFalse);
    });

    test('an arrangement saved without DJ mode is not taken for one with', () {
      final a = _song(64);
      final o = ZaagOptions();
      final off = arrangementBasis(o, a);
      o.djMode = true;
      expect(arrangementBasis(o, a), isNot(off));
      o.djMode = false;
      expect(arrangementBasis(o, a), off);
    });
  });

  group('bars from the phrases', () {
    test('the first bars go before bar 0 so blocks start on the phrases', () {
      final a = _song(64, phraseBar: 3, hook: {10});
      final b = a.phraseAligned();
      expect(b.downbeat, 12);
      expect(b.bars, 61);
      expect(b.phraseBar, 0);
      expect(b.barStart(0), a.barStart(3));
      expect(b.barRoots.first, a.barRoots[3]);
      expect(b.halfNotes, hasLength(2 * 61));
      expect(b.barHook[7], 1.0);
      // On a half line already: the bars stay.
      final c = _song(64, phraseBar: 6).phraseAligned();
      expect(c.downbeat, 8);
      expect(c.phraseBar, 4);
      expect(_song(64, phraseBar: 4).phraseAligned().bars, 64);
    });
  });

  group('the arrangement', () {
    void check(List<bool> on, Analysis a, {required String why}) {
      final runs = _runs(on);
      for (var k = 0; k < runs.length; k++) {
        final (s, e) = runs[k];
        expect(a.isPhraseLine(4 * s), isTrue, reason: '$why: drop at $s');
        final last = e == on.length;
        if (!last) {
          expect([4, 8], contains(e - s), reason: '$why: drop $s-$e');
        } else {
          expect(e - s, greaterThanOrEqualTo(2), reason: '$why: last');
        }
        if (k > 0) {
          final gap = s - runs[k - 1].$2;
          expect(gap, greaterThanOrEqualTo(2), reason: '$why: break $s');
          expect(gap.isEven, isTrue, reason: '$why: break $s');
          expect(gap, isNot(6), reason: '$why: break $s');
        }
      }
    }

    test('drops start on phrase lines and last 16 or 32 bars', () {
      final rnd = math.Random(7);
      for (final p in [0, 4]) {
        final a = _song(96, phraseBar: p);
        for (var t = 0; t < 200; t++) {
          final on = [for (var b = 0; b < 24; b++) rnd.nextDouble() < 0.55];
          for (final len in DropLength.values) {
            check(djArrange(on, a, len), a, why: 'phrase $p take $t $len');
          }
        }
      }
    });

    test('a drop on a half line goes to where the hook starts', () {
      // Phrase lines on even blocks; the hook from bar 20 (block 5).
      final hook = {for (var b = 20; b < 36; b++) b};
      final a = _song(96, hook: hook);
      final on = [for (var b = 0; b < 24; b++) b >= 5 && b < 13];
      // (Block 5 is a half line: the later phrase line is 6, but the hook
      // starts on block 5... a half line, so neither neighbour has it.)
      final out = djArrange(on, a, DropLength.auto);
      expect(_runs(out).first.$1, 6);
      // With the hook starting on block 4 (bar 16), the drop goes early.
      final a2 = _song(96, hook: {for (var b = 16; b < 32; b++) b});
      expect(_runs(djArrange(on, a2, DropLength.auto)).first.$1, 4);
    });

    test('the drop length setting', () {
      final a = _song(96);
      final on = [for (var b = 0; b < 24; b++) b >= 2 && b < 7];
      expect(_runs(djArrange(on, a, DropLength.short)).first, (2, 6));
      expect(_runs(djArrange(on, a, DropLength.long)).first, (2, 10));
      expect(_runs(djArrange(on, a, DropLength.auto)).first, (2, 6));
    });

    test('the editor\'s pinned blocks win', () {
      final a = _song(96);
      final on = [for (var b = 0; b < 24; b++) b >= 2 && b < 6];
      final locks = <bool?>[for (var b = 0; b < 24; b++) b == 3 ? false : null];
      final out = djArrange(on, a, DropLength.auto, locks: locks);
      expect(out[3], isFalse);
      expect(out[2], isTrue);
    });

    test('planKicks puts the drops on the phrases with DJ mode on', () {
      final a = _song(96);
      final o = ZaagOptions()
        ..structure = Structure.built
        ..djMode = true;
      final plan = planKicks(a, 1, o);
      final starts = blockStarts(a);
      for (final s in plan.kickSections) {
        final b = blockAt(starts, s.start + 1e-3);
        expect(a.isPhraseLine(4 * b), isTrue, reason: 'drop at ${s.start}');
      }
      expect(plan.kickSections, isNotEmpty);
    });
  });
}
