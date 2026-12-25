// The written tune (zaag_tune.dart): notes that belong to the chord and the
// kick, a motif that comes back, and phrases that close.

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';

const _bars = 32;
const _styles = [
  'Uptempo',
  'Zaagphoric',
  'Frenchcore',
  'Latin zaag',
  'Long zaag',
  'Terror',
];

/// A song in A minor on Am F C G (or its [tops] and [roots]).
Analysis _song({List<int>? roots, List<List<int>>? tops}) => Analysis(
  bpm: 150,
  beats: [for (var i = 0; i <= 4 * _bars; i++) i * 0.4],
  downbeat: 0,
  key: const SongKey(9, true, 0.9),
  barDb: List.filled(_bars, -10),
  barLowDb: List.filled(_bars, -12),
  barRoots: [
    for (var b = 0; b < _bars; b++) (roots ?? [9, 5, 0, 7])[b % 4],
  ],
  barTopPcs: [
    for (var b = 0; b < _bars; b++)
      (tops ??
          const [
            [9, 0, 4],
            [5, 9, 0],
            [0, 4, 7],
            [7, 11, 2],
          ])[b % 4],
  ],
  duration: 4 * _bars * 0.4,
);

List<TuneNote> _tune(
  Analysis a,
  String style,
  int seed, {
  List<(int, int)> parts = const [(0, 16), (20, 28)],
}) => writeTune(
  a: a,
  parts: parts,
  style: tuneStyle(style),
  low: 65,
  seed: seed,
  chord: (b, beat) => tuneChord(a, b, a.barRoots[b]),
);

void main() {
  final a = _song();

  test('the chord is the one the bar plays', () {
    expect(tuneChord(a, 0, 9).tones, [9, 0, 4]);
    expect(tuneChord(a, 1, 5).tones, [5, 9, 0]);
    expect(tuneChord(a, 1, 5).minor, isFalse);
    expect(tuneChord(a, 3, 7).tones, [7, 11, 2]);
  });

  test('a chord of one note outside the range still gets a tune', () {
    final own = tuneStyle('Uptempo');
    for (var kick = 0; kick < 12; kick++) {
      for (final scale in [
        <int>{8, 3, 10, 0},
        <int>{kick},
      ]) {
        for (var seed = 1; seed <= 6; seed++) {
          final t = writeTune(
            a: a,
            parts: const [(0, 8)],
            style: TuneStyle(own.call, own.reply, range: 9),
            low: 46,
            seed: seed,
            chord: (b, beat) => TuneChord(kick, false, [kick], scale, kick),
          );
          expect(t, isNotEmpty);
        }
      }
    }
  });

  test('a third the bar speaks against is left out', () {
    // E in A minor whose bars ring G#: neither third may be played.
    final s = _song(
      roots: [4, 4, 4, 4],
      tops: List.filled(4, const [4, 11, 8]),
    );
    final c = tuneChord(s, 0, 4);
    expect(c.root, 4);
    expect(c.tones, [4, 11]);
    expect(c.scale, isNot(contains(7)));
    expect(c.scale, isNot(contains(8)));
  });

  test('nothing rubs on a kick that steps up', () {
    // Am, the kick up on F: E (its major 7th) goes, A and C stay.
    final c = tuneChord(a, 0, 9, kick: 5);
    expect(c.root, 9);
    expect(c.tones, [9, 0]);
    for (final pc in c.scale) {
      expect([1, 6, 11], isNot(contains((pc - 5 + 12) % 12)));
    }
  });

  test('a long note never rests on the minor third over the kick', () {
    final c = tuneChord(a, 0, 9);
    expect(c.has(0), isTrue);
    expect(c.holds(0), isFalse);
    expect(c.holds(4), isTrue);
  });

  for (final style in _styles) {
    test('$style: in key, singable, a motif that returns, phrases close', () {
      for (var seed = 1; seed <= 12; seed++) {
        final why = '$style seed $seed';
        final t = _tune(a, style, seed);
        expect(
          [for (final n in _tune(a, style, seed)) (n.bar, n.beat, n.midi)],
          [for (final n in t) (n.bar, n.beat, n.midi)],
        );
        final rhythm = <int, String>{}, line = <int, String>{};
        var steps = 0, moves = 0;
        for (var i = 0; i < t.length; i++) {
          final n = t[i];
          final c = tuneChord(a, n.bar, a.barRoots[n.bar]);
          expect(const [9, 11, 0, 2, 4, 5, 7], contains(n.midi % 12));
          // On sixteenths, inside its bar, one note at a time.
          expect(n.beat * 4 % 1, 0, reason: why);
          expect(n.beat + n.beats, lessThanOrEqualTo(4), reason: why);
          if (n.beats >= 1.5) {
            expect(c.holds(n.midi), isTrue, reason: '$why bar ${n.bar}');
          }
          rhythm[n.bar] = '${rhythm[n.bar] ?? ''} ${n.beat}';
          line[n.bar] = '${line[n.bar] ?? ''} ${n.beat}:${n.midi}';
          if (i == 0 || t[i - 1].bar < n.bar - 1) continue;
          if (t[i - 1].bar == n.bar) {
            expect(
              t[i - 1].beat + t[i - 1].beats,
              lessThanOrEqualTo(n.beat + 1e-9),
              reason: why,
            );
          }
          final d = (n.midi - t[i - 1].midi).abs();
          expect(d, lessThanOrEqualTo(12), reason: why);
          moves++;
          if (d <= 5) steps++;
        }
        expect(steps / moves, greaterThan(0.75), reason: why);
        expect({for (final n in t) n.midi}.length, greaterThan(3), reason: why);
        // The motif: few rhythms, and whole bars that come back.
        expect(rhythm.values.toSet().length, lessThanOrEqualTo(4), reason: why);
        final again = line.length - line.values.toSet().length;
        expect(again / line.length, greaterThan(0.3), reason: why);
        // Every part ends on a held note that rests: home or the root.
        for (final end in [15, 27]) {
          final last = t.lastWhere((n) => n.bar == end);
          final c = tuneChord(a, end, a.barRoots[end]);
          expect(last.beats, greaterThanOrEqualTo(2), reason: why);
          expect([9, c.root], contains(last.midi % 12), reason: why);
        }
      }
    });
  }

  test('another take, another tune', () {
    final all = {
      for (var s = 1; s <= 8; s++)
        [for (final n in _tune(a, 'Uptempo', s)) '${n.beat}:${n.midi}'].join(),
    };
    expect(all.length, greaterThan(4));
  });

  test('no parts, no tune; one bar closes', () {
    expect(_tune(a, 'Uptempo', 1, parts: const []), isEmpty);
    expect(_tune(a, 'Uptempo', 1, parts: const [(3, 4)]), isNotEmpty);
  });

  test('the kicks\' own tune ends at home where the song allows it', () {
    final still = _song(
      roots: [9, 9, 9, 9],
      tops: List.filled(4, const [9, 4, 0]),
    );
    List<int> line(Analysis s, int seed, {required bool land}) =>
        kickMelodyNotes(
          s,
          KickMelody.own,
          parts: const [(0, 16)],
          seed: seed,
          landHome: land,
        );
    var changed = 0;
    for (var seed = 1; seed <= 20; seed++) {
      final was = line(still, seed, land: false);
      final now = line(still, seed, land: true);
      expect(now[15], 9);
      expect(now.sublist(0, 14), was.sublist(0, 14));
      if (was[15] != 9) changed++;
      // The last bar is on G: A does not fit there, so it stays as it was.
      expect(line(a, seed, land: true)[15], line(a, seed, land: false)[15]);
    }
    expect(changed, greaterThan(0));
  });

  test('saved by name; missing means as it was', () {
    expect(MelodyWriting.named('written'), MelodyWriting.written);
    expect(MelodyWriting.named(null), MelodyWriting.dice);
  });
}
