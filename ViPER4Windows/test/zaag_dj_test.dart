// DJ mode: the edit's parts on the song's 8-bar phrases.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_place.dart';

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
    barRoots: [
      for (var b = 0; b < bars; b++) const [9, 5, 0, 7][b % 4],
    ],
    barTopPcs: [
      for (var b = 0; b < bars; b++)
        [
          for (final d in const [0, 4, 7]) (const [9, 5, 0, 7][b % 4] + d) % 12,
        ],
    ],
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
  group('the kick tunes', () {
    test('Low motion moves only on phrase lines, once per 16 bars at most, '
        'and comes home for the last 8 bars', () {
      final a = _song(96);
      for (var seed = 0; seed < 40; seed++) {
        final notes = kickMelodyNotes(
          a,
          KickMelody.low,
          parts: const [(8, 40), (48, 80)],
          seed: seed,
          dj: true,
        );
        for (final (b0, b1) in const [(8, 40), (48, 80)]) {
          final home = notes[b0];
          for (var b = b0 + 1; b < b1; b++) {
            if (notes[b] != notes[b - 1]) {
              expect((b - b0) % 8, 0, reason: 'seed $seed: move at bar $b');
            }
          }
          for (var b = b1 - 8; b < b1; b++) {
            expect(notes[b], home, reason: 'seed $seed: bar $b not home');
          }
          for (var w = b0; w + 16 <= b1; w += 16) {
            final moves = {
              for (var b = w; b < w + 16; b++)
                if (notes[b] != home) b ~/ 8,
            };
            expect(moves.length, lessThanOrEqualTo(1));
          }
          final sister = (a.key.root + 3) % 12;
          for (var b = b0; b < b1; b++) {
            final d = (notes[b] - home + 12) % 12;
            expect(
              d == 0 ||
                  d == 5 ||
                  d == 7 ||
                  notes[b] == sister ||
                  notes[b] == a.key.root,
              isTrue,
              reason: 'seed $seed bar $b: $d',
            );
          }
        }
      }
    });

    test('Follow the song answers only at the end of a phrase\'s halves '
        '(riffs only in its last bar)', () {
      final a = _song(96);
      final o = ZaagOptions()
        ..structure = Structure.built
        ..melody = KickMelody.song
        ..djMode = true;
      final plan = planKicks(a, 1, o);
      expect(plan.hits, isNotEmpty);
      for (final s in plan.kickSections) {
        final first = a.bars;
        var b0 = 0;
        for (var b = 0; b < first; b++) {
          if (a.barStart(b) <= s.start + 1e-3) b0 = b;
        }
        // Per bar of the part, the kicks off the bar's main note.
        for (var b = b0; b < first - 1 && a.barStart(b) < s.end - 1e-3; b++) {
          final t0 = a.barStart(b), t1 = a.barStart(b + 1);
          final inBar = [
            for (final h in plan.hits)
              if (h.t >= t0 - 1e-3 && h.t < t1 - 1e-3 && h.hp == 0) h,
          ];
          if (inBar.isEmpty) continue;
          // A note may change on beat 1 or 3 (the bar's halves); beside
          // that only the answers on the fourth beat of bars 4 and 8.
          double beatOf(KickHit h) => (h.t - t0) / a.beatSec;
          int note(KickHit h) => h.step + h.rise;
          final firstHalf = inBar.first;
          final second = inBar.where((h) => beatOf(h) >= 1.99).firstOrNull;
          final at = (b - b0) % 8;
          for (final h in inBar) {
            final beat = beatOf(h);
            final main = beat < 1.99 || second == null
                ? note(firstHalf)
                : note(second);
            if (note(h) == main) continue;
            expect(
              at == 7 || (at == 3 && beat >= 2.99),
              isTrue,
              reason:
                  'bar $at of the phrase, beat $beat rise ${h.rise} step ${h.step} main $main gain ${h.gain} len ${h.maxLen} n ${inBar.length} ${[for (final x in inBar) '${beatOf(x).toStringAsFixed(2)}:${x.step}+${x.rise}']}',
            );
          }
        }
      }
    });
  });
  group('the mixable intro and outro', () {
    const sr = 8000;
    // A 64-bar song at 150 BPM: a 1 kHz tone, louder on its last beat;
    // half a second of lead-in before its first downbeat.
    (Float32List, Analysis) song() {
      final a = _song(64).shifted(0.0);
      final n = ((a.duration + 1) * sr).round();
      final x = Float32List(2 * n);
      final lastBeat = a.barStart(63) + 3 * a.beatSec;
      for (var i = 0; i < n; i++) {
        final t = i / sr;
        final v =
            (t >= lastBeat ? 0.5 : 0.1) * math.sin(2 * math.pi * 1000 * t);
        x[2 * i] = v;
        x[2 * i + 1] = v;
      }
      return (x, a);
    }

    double rms(Float32List x, double from, double to) {
      var s = 0.0;
      final a = (from * sr).round(),
          b = math.min(x.length ~/ 2, (to * sr).round());
      for (var i = a; i < b; i++) {
        s += x[2 * i] * x[2 * i];
      }
      return math.sqrt(s / math.max(1, b - a));
    }

    test('32 bars at 130 BPM and over, 16 under', () {
      expect(djEdgeBars(150), 32);
      expect(djEdgeBars(130), 32);
      expect(djEdgeBars(128), 16);
    });

    test('the song after the intro, the outro on a phrase line', () {
      final (x, a) = song();
      final f = djExtend(x, sr, a, p: 16);
      final b = f.a;
      final bar = 4 * a.beatSec;
      // The intro: 16 silent bars on the song's tempo, then its first bar.
      expect(f.edges.intro, 16);
      expect(b.barStart(16), closeTo(16 * bar, 1e-9));
      expect(b.barStart(1) - b.barStart(0), closeTo(bar, 1e-9));
      expect(rms(f.music, 0, 16 * bar - 0.01), 0);
      expect(rms(f.music, 16 * bar + 0.05, 17 * bar), greaterThan(0.05));
      // The song's bars where they were, 16 on.
      expect(b.barRoots[16 + 5], a.barRoots[5]);
      expect(b.isPhraseLine(16), isTrue);
      // The outro: from the last phrase line 8+ bars before the end.
      expect(f.edges.outroFrom, 16 + 56);
      expect(f.edges.outroTo, 16 + 72);
      expect(f.edges.songEnd, 16 + 64);
      expect(b.isPhraseLine(f.edges.outroFrom), isTrue);
      expect(b.bars, 16 + 72);
      // The song stops at its end; its last beat echoes, half as loud each
      // time; then silence.
      final end = b.barStart(80);
      final e1 = rms(f.music, end + 0.02, end + a.beatSec - 0.02);
      final e2 = rms(
        f.music,
        end + a.beatSec + 0.02,
        end + 2 * a.beatSec - 0.02,
      );
      expect(e1, greaterThan(0.1));
      expect(e2, closeTo(e1 / 2, e1 * 0.1));
      expect(rms(f.music, end + 5 * a.beatSec, b.duration), lessThan(1e-3));
      // The grid goes on to the outro's end.
      expect(b.downbeatIndex(b.bars) < b.beats.length, isTrue);
    });

    test('the planner plays plain kicks all through both', () {
      final (x, a) = song();
      final f = djExtend(x, sr, a, p: 16);
      final o = ZaagOptions()
        ..structure = Structure.built
        ..djMode = true;
      final plan = planKicks(f.a, 1, o, dj: f.edges);
      final b = f.a;
      bool kickAt(double t) =>
          plan.hits.any((h) => (h.t - t).abs() < 0.02 && h.hp == 0);
      // (The last beat of the intro may be the stop before the song.)
      for (var bar = 0; bar < 16; bar++) {
        for (var q = 0; q < (bar == 15 ? 3 : 4); q++) {
          final t = b.beats[4 * bar + q];
          expect(kickAt(t), isTrue, reason: 'intro bar $bar beat $q');
        }
      }
      for (var bar = f.edges.outroFrom; bar < f.edges.outroTo - 1; bar++) {
        for (var q = 0; q < 4; q++) {
          final t = b.beats[4 * bar + q];
          expect(
            kickAt(t),
            isTrue,
            reason:
                'outro bar $bar beat $q at $t: sections ${[for (final s in plan.kickSections) '${s.start.toStringAsFixed(1)}-${s.end.toStringAsFixed(1)}']} near ${[for (final h in plan.hits)
                  if ((h.t - t).abs() < 1) '${h.t.toStringAsFixed(2)}/${h.hp}']} pauses ${[for (final p in plan.pauses) '${p.start.toStringAsFixed(2)}-${p.end.toStringAsFixed(2)}']}',
          );
        }
      }
      // Off the edges: the edges are kick parts, the rest as DJ mode
      // arranges it.
      final again = planKicks(
        f.a,
        1,
        o,
        dj: DjEdges.fromJson(f.edges.toJson()),
      );
      expect(again.hits.length, plan.hits.length);
    });
  });
  group('the mixable bars and the song between them', () {
    // [song] (its bars' loudness) with the bars to mix over DJ mode adds.
    (Analysis, DjEdges) framed(List<double> song, double bpm) {
      final n = song.length;
      final a = Analysis(
        bpm: bpm,
        beats: [for (var i = 0; i <= 4 * n; i++) i * 60 / bpm],
        downbeat: 0,
        key: const SongKey(9, true, 0.9),
        barDb: song,
        barRoots: [
          for (var b = 0; b < n; b++) const [9, 5, 0, 7][b % 4],
        ],
        duration: n * 240 / bpm,
      );
      const sr = 100;
      final x = Float32List(2 * (a.duration * sr).ceil());
      final f = djExtend(x, sr, a, p: 16);
      return (f.a, f.edges);
    }

    ZaagPlan planOf(
      String style,
      (Analysis, DjEdges) s,
      int take, {
      Structure? structure,
      HighZaag high = HighZaag.lots,
      ZaagEdits? edits,
    }) {
      final preset = ZaagOptions();
      presetNamed(style)!.apply(preset);
      // As the app comes: drop moves, step-up and all.
      final o =
          ZaagOptions.fromJson({
              ...preset.toJson(),
              ...withV36({}).cast<String, dynamic>(),
            })
            ..highZaag = high
            ..djMode = true;
      if (structure != null) o.structure = structure;
      return planKicks(
        s.$1,
        tempoPlanFor(s.$1.bpm, o).kickRatio,
        o,
        take: take,
        mix: o.switchUp ? switchUpStyles(o, take) : const [],
        styleLib: presetLibrary(),
        dj: s.$2,
        edits: edits,
      );
    }

    final loud = List.filled(24, -12.0), quiet = List.filled(8, -30.0);

    test('kicks from the intro through the song into the outro: the song '
        'keeps its high notes', () {
      // (Tempos whose bars don't add up exactly in seconds too.)
      for (final bpm in [92.0, 128.0, 133.7, 150.0]) {
        final s = framed([...loud, ...loud], bpm);
        for (final p in zaagPresets) {
          for (var t = 0; t < 3; t++) {
            final plan = planOf(p.name, s, t, structure: Structure.off);
            final why = '${p.name} at $bpm, take $t';
            expect(plan.kickSections, hasLength(2), reason: why);
            final sung = [
              for (final h in plan.hits)
                if (h.hold != null && h.hold!.high != HighTone.none)
                  (h.t * bpm / 240 + 1e-3).floor(),
            ];
            expect(sung, isNotEmpty, reason: why);
            expect(sung.any(s.$2.edge), isFalse, reason: why);
          }
        }
      }
    });

    test('plain kicks in all of them, however the song goes on', () {
      // (Long zaag is long kicks, Tekk bounce its bounce.)
      const own = {'Long zaag', 'Tekk bounce'};
      for (final mid in [
        [...loud, ...loud],
        [...loud, ...quiet, ...loud],
        [...quiet, ...loud, ...quiet, ...loud, ...quiet],
      ]) {
        final s = framed(mid, 128);
        const barSec = 240 / 128;
        for (final p in zaagPresets) {
          if (own.contains(p.name)) continue;
          for (var t = 0; t < 4; t++) {
            final plan = planOf(
              p.name,
              s,
              t,
              high: t.isOdd ? HighZaag.off : HighZaag.lots,
            );
            for (var bar = 0; bar < s.$2.outroTo - 1; bar++) {
              // (The intro's last bar leads into the song.)
              if (!s.$2.edge(bar) || bar == 15) continue;
              final at = [
                for (final h in plan.hits)
                  if (h.t >= bar * barSec - 2e-3 &&
                      h.t < (bar + 1) * barSec - 2e-3)
                    h,
              ];
              final why = '${p.name}, take $t, bar $bar of $mid';
              final beats = {for (final h in at) (h.t / barSec - bar) * 4};
              for (var q = 0; q < 4; q++) {
                expect(
                  beats.any((b) => (b - q).abs() < 0.01),
                  isTrue,
                  reason: '$why beat $q: $beats',
                );
              }
              for (final h in at) {
                expect(
                  ((h.t / barSec * 8) - (h.t / barSec * 8).round()).abs(),
                  lessThan(0.02),
                  reason: why,
                );
                expect(h.hold, isNull, reason: why);
                expect(h.hp, 0, reason: why);
                expect(h.shift, 0, reason: why);
              }
              expect(
                plan.pauses.any(
                  (x) =>
                      x.start < (bar + 1) * barSec - 0.01 &&
                      x.end > bar * barSec + 0.01,
                ),
                isFalse,
                reason: why,
              );
            }
          }
        }
      }
    });

    test('no silence where the intro ends: the kicks play up to the song', () {
      for (final bpm in [96.0, 128.0, 170.0]) {
        // (It opens on a part without kicks, louder than what is under the
        // intro.)
        final s = framed([
          ...List.filled(8, -20.0),
          ...loud,
          ...quiet,
          ...loud,
        ], bpm);
        final at = s.$1.barStart(s.$2.intro), beat = 60 / bpm;
        for (final p in zaagPresets) {
          for (var t = 0; t < 3; t++) {
            final plan = planOf(p.name, s, t);
            expect(
              plan.pauses.any(
                (x) =>
                    x.cutMusic &&
                    x.start < at - 1e-3 &&
                    x.end > at - 2 * beat &&
                    x.end < at + 1e-3,
              ),
              isFalse,
              reason: '${p.name} at $bpm, take $t',
            );
          }
        }
      }
    });

    test('nothing builds into the outro: the song plays on into it', () {
      var into = 0;
      for (final bpm in [96.0, 150.0, 175.0]) {
        // (Loud up to its end: the last drop runs into the outro, which is
        // a little louder.)
        final up = [for (final x in loud.take(16)) x + 2.0];
        final s = framed([...quiet, ...loud, ...quiet, ...loud, ...up], bpm);
        final out = s.$1.barStart(s.$2.outroFrom), bar = 240 / bpm;
        for (final p in zaagPresets) {
          for (var t = 0; t < 4; t++) {
            final plan = planOf(p.name, s, t);
            final why = '${p.name} at $bpm, take $t';
            if (!plan.kickSections.any((x) => (x.end - out).abs() < 0.01)) {
              continue; // (a break before it)
            }
            into++;
            expect(
              plan.pauses.any(
                (x) =>
                    x.cutMusic && x.start < out + bar && x.end > out - bar / 2,
              ),
              isFalse,
              reason: why,
            );
            expect(
              plan.hits.any(
                (h) => h.t > out - bar - 2e-3 && h.t < out - bar / 2,
              ),
              isTrue,
              reason: why,
            );
          }
        }
      }
      expect(into, greaterThan(100));
    });

    test('a plain intro leaves the take\'s long kicks as they are', () {
      // (The take draws them by its first part: the intro is still Latin.)
      final s = framed([...quiet, ...loud, ...quiet, ...loud, ...quiet], 128);
      for (final style in ['Latin zaag', 'Zaag bounce']) {
        var has = 0;
        for (var t = 1; t <= 60; t++) {
          final p = planOf(style, s, t, high: HighZaag.off);
          if (p.longKicks.isNotEmpty) has++;
        }
        expect(has, greaterThan(22), reason: style);
      }
    });

    test('a pattern the user picks for the intro plays there', () {
      final s = framed([...quiet, ...loud, ...quiet, ...loud, ...quiet], 128);
      final p = planOf(
        'Hardstyle',
        s,
        1,
        edits: ZaagEdits(
          input: 'song',
          blocks: s.$1.bars ~/ 4,
          parts: {
            for (var b = 0; b < 4; b++)
              b: const BlockEdit(pattern: KickPattern.halfTime),
          },
        ),
      );
      final bar = 4 * s.$1.beatSec;
      List<int> beats(int b) => [
        for (final h in p.hits)
          if (h.t > b * bar - 2e-3 && h.t < (b + 1) * bar - 2e-3)
            ((h.t / bar - b) * 4).round(),
      ];
      expect(beats(2), [0, 2]);
      expect(beats(s.$2.outroFrom + 2), [0, 1, 2, 3]);
    });

    test('a rolling pattern picked for the intro keeps its soft 16ths', () {
      final s = framed([...quiet, ...loud, ...quiet, ...loud, ...quiet], 128);
      final p = planOf(
        'Hardstyle',
        s,
        1,
        edits: ZaagEdits(
          input: 'song',
          blocks: s.$1.bars ~/ 4,
          parts: {
            for (var b = 0; b < 4; b++)
              b: const BlockEdit(pattern: KickPattern.roll),
          },
        ),
      );
      final bar = 4 * s.$1.beatSec;
      final at = [
        for (final h in p.hits)
          if (h.t > 2 * bar - 2e-3 && h.t < 3 * bar - 2e-3) h,
      ];
      expect(at, hasLength(greaterThan(8)));
      expect(at.where((h) => h.skip > 0), hasLength(at.length - 4));
    });

    test('what the user picks for the last drop\'s kicks stays out of the '
        'outro it runs on into', () {
      final s = framed([...quiet, ...loud, ...quiet, ...loud, ...loud], 128);
      final base = planOf('Hardstyle', s, 1);
      // (The editor shows both as one part and writes to all of it.)
      final part = partsOf(base.blockOn).lastWhere((p) => p.kicks);
      final out = s.$2.outroFrom;
      expect(4 * part.from, lessThan(out));
      expect(4 * part.to, greaterThan(out));
      final bar = 4 * s.$1.beatSec;
      List<String> hits(ZaagPlan p, int from, int to) => [
        for (final h in p.hits)
          if (h.t > from * bar - 2e-3 && h.t < to * bar - 2e-3)
            '${h.t} ${h.step} ${h.rise} ${h.hold?.beats} ${h.gain}',
      ];
      for (final (e, changes) in [
        (const BlockEdit(pattern: KickPattern.halfTime), true),
        (const BlockEdit(pattern: KickPattern.roll), true),
        (const BlockEdit(longKicks: LongKicks.always), false),
        (const BlockEdit(groove: Groove.syncopated), true),
        (const BlockEdit(stopCount: 4), false),
      ]) {
        final p = planOf(
          'Hardstyle',
          s,
          1,
          edits: ZaagEdits(
            input: 'song',
            blocks: s.$1.bars ~/ 4,
            parts: {for (var b = part.from; b < part.to; b++) b: e},
          ),
        );
        final to = s.$2.outroTo - 1;
        expect(hits(p, out, to), hits(base, out, to), reason: '${e.toJson()}');
        expect(
          p.pauses.any((x) => x.start > out * bar && x.end < to * bar),
          isFalse,
          reason: '${e.toJson()}',
        );
        if (changes) {
          expect(
            hits(p, 4 * part.from, out),
            isNot(hits(base, 4 * part.from, out)),
            reason: '${e.toJson()}',
          );
        }
      }
    });

    test('a last loud part after a break keeps its build, and the drop '
        'before it stays the last', () {
      final s = framed([
        ...quiet,
        ...loud,
        ...quiet,
        ...quiet,
        ...loud,
        ...quiet,
        ...quiet,
        ...List.filled(14, -12.0),
      ], 150);
      final out = s.$1.barStart(s.$2.outroFrom);
      for (final style in ['Hardstyle', 'Uptempo', 'Terror']) {
        final p = planOf(style, s, 0);
        final parts = p.scriptParts;
        expect(p.kickSections.last.start, closeTo(out, 0.01), reason: style);
        expect(p.buildDrops.last, closeTo(out, 0.01), reason: style);
        expect(p.buildKinds.last, isNot(BuildStyle.none), reason: style);
        expect(parts.last.isLastDrop, isFalse, reason: style);
        expect(parts[parts.length - 2].isLastDrop, isTrue, reason: style);
        // (It starts plain.)
        expect(p.openers.any((o) => o.start > out - 0.01), isFalse);
      }
    });

    test('sound effects do not take the outro for a drop', () {
      final s = framed([...quiet, ...loud, ...quiet, ...loud, ...loud], 128);
      final p = planOf('Hardstyle', s, 1);
      final out = s.$1.barStart(s.$2.outroFrom);
      expect(p.kickSections.any((x) => (x.start - out).abs() < 0.01), isTrue);
      expect(sfxDrops(p).any((d) => (d - out).abs() < 0.01), isFalse);
      expect(sfxDrops(p), isNotEmpty);
    });

    test('a part keeps to its own edits, not the next part\'s', () {
      // (A break before the outro: a part of its own.)
      final s = framed([...loud, ...loud, ...loud, ...quiet, ...loud], 128);
      final out = s.$2.outroFrom ~/ 4; // its first block
      ZaagEdits edit(BlockEdit e) => ZaagEdits(
        input: 'song',
        blocks: s.$1.bars ~/ 4,
        parts: {for (var b = out; b < out + 4; b++) b: e},
      );
      final from = s.$1.barStart(4 * out) - 1e-3;
      List<String> before(ZaagPlan p) => [
        for (final h in p.hits)
          if (h.t < from) '${h.t} ${h.step} ${h.rise} ${h.hold?.beats}',
      ];
      final plain = planOf('Uptempo', s, 1, structure: Structure.off);
      final edited = planOf(
        'Uptempo',
        s,
        1,
        structure: Structure.off,
        edits: edit(const BlockEdit(longKicks: LongKicks.off)),
      );
      expect(before(edited), before(plain));
      expect(plain.longKicks, isNotEmpty);
    });
  });

  group('DJ transitions', () {
    const sr = 8000;
    const beat = 0.4, bar = 1.6;
    // 40 s of a stereo tone: [l] on the left, [r] on the right.
    Float32List tone(double hz, {double l = 0.2, double r = 0.2}) {
      final n = 40 * sr;
      final x = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final v = math.sin(2 * math.pi * hz * i / sr);
        x[2 * i] = l * v;
        x[2 * i + 1] = r * v;
      }
      return x;
    }

    double rms(Float32List x, double from, double to, [int c = 0]) {
      var s = 0.0;
      final a = (from * sr).round(), b = (to * sr).round();
      for (var i = a; i < b; i++) {
        s += x[2 * i + c] * x[2 * i + c];
      }
      return math.sqrt(s / (b - a));
    }

    // A drop from 0 to 12.8 s, a break, a drop from 25.6 s.
    final parts = [Section(0, 8 * bar), Section(16 * bar, 40)];

    test('the drop\'s last beat echoes into the break, halving', () {
      final x = tone(1000);
      // Silent from the drop's end on: only the echoes play there.
      for (var i = (8 * bar * sr).round(); i < x.length ~/ 2; i++) {
        x[2 * i] = x[2 * i + 1] = 0;
      }
      djTransitions(x, sr, parts: parts, beat: beat);
      final e1 = rms(x, 8 * bar + 0.02, 8 * bar + beat - 0.02);
      final e2 = rms(x, 8 * bar + beat + 0.02, 8 * bar + 2 * beat - 0.02);
      final e3 = rms(x, 8 * bar + 2 * beat + 0.02, 8 * bar + 3 * beat - 0.02);
      expect(e1, closeTo(0.5 * 0.2 / math.sqrt2, 0.02));
      expect(e2, closeTo(e1 / 2, e1 * 0.1));
      expect(e3, closeTo(e1 / 4, e1 * 0.1));
      expect(
        rms(x, 8 * bar + 3 * beat + 0.02, 8 * bar + 4 * beat),
        lessThan(1e-6),
      );
    });

    test('the low end comes back over the break\'s first two bars', () {
      final x = tone(50);
      final before = rms(x, 4, 5);
      djTransitions(x, sr, parts: parts, beat: beat);
      expect(rms(x, 8 * bar + 0.05, 8 * bar + 0.4), lessThan(before * 0.1));
      expect(rms(x, 8 * bar + 2 * bar + 0.1, 15 * bar), closeTo(before, 1e-6));
      // The drop before it is left alone.
      expect(rms(x, 4, 5), closeTo(before, 1e-9));
    });

    test('the sides narrow into the drop and are back on it', () {
      final x = tone(500, l: 0.2, r: 0);
      djTransitions(x, sr, parts: parts, beat: beat);
      final d = 16 * bar;
      // Side = Mid at first; the side at 60 % at the end: left 0.8 of it.
      expect(
        rms(x, d - 4 * bar, d - 4 * bar + 0.2),
        closeTo(0.2 / math.sqrt2, 0.01),
      );
      expect(rms(x, d - 0.2, d), closeTo(0.8 * 0.2 / math.sqrt2, 0.01));
      expect(rms(x, d - 0.2, d, 1), closeTo(0.2 * 0.2 / math.sqrt2, 0.01));
      expect(rms(x, d + 0.2, d + 1, 1), 0);
    });

    test('a roll build gets the song\'s loop roll', () {
      final x = Float32List(2 * 40 * sr);
      final r = math.Random(1);
      for (var i = 0; i < x.length; i++) {
        x[i] = r.nextDouble() - 0.5;
      }
      final src = Float32List.fromList(x); // (the song before)
      final d = 16 * bar;
      djTransitions(x, sr, parts: parts, beat: beat, rolls: [d]);
      int f(double t) => (t * sr).round();
      final from = f(d - 3 * beat), half = f(d - 2.5 * beat) - from;
      // The halves, then the quarters, of the beat before.
      for (final (at, off) in [
        (f(d - 2 * beat) + 100, 100),
        (f(d - 2 * beat) + half + 100, 100),
        (f(d - beat) + 100, 100),
        (f(d - beat) + half ~/ 2 + 50, 50),
      ]) {
        expect(x[2 * at], closeTo(x[2 * (from + off)], 1e-6));
      }
      // Without a roll build, nothing.
      final y = Float32List.fromList(src);
      djTransitions(y, sr, parts: parts, beat: beat);
      expect(
        y[2 * (f(d - beat) + 100)],
        isNot(closeTo(y[2 * (from + 100)], 1e-6)),
      );
    });

    test('the kit\'s hats and shakers sit a little to the sides', () {
      for (final v in PercVoice.values) {
        final (l, r) = percPan(v);
        expect(l * l + r * r, closeTo(2, 1e-9));
      }
      final (sl, sr2) = percPan(PercVoice.snare);
      expect(sl, closeTo(sr2, 1e-9));
      final (hl, hr) = percPan(PercVoice.closedHat);
      expect(hr, greaterThan(hl));
      final (cl, cr) = percPan(PercVoice.conga);
      expect(cl, greaterThan(cr));
    });
  });
}
