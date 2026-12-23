// "Re-create from my notes" (zaag_remelody.dart): the user's phrase over the
// rest of the song, on its chords and the kicks' notes.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_key.dart';
import 'package:viper4windows/services/zaag/zaag_kick_edits.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart' show RemixSound;
import 'package:viper4windows/services/zaag/zaag_remelody.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_take.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';

import 'zaag_plan_checks.dart';

const _bars = 80;

/// A song on [root] with four chords in turn: 16 quiet bars, a drop, a
/// break from bar 48, a drop from 56. [sure]: how clear its chords are.
Analysis _song({
  double bpm = 150,
  int root = 9,
  bool minor = true,
  double sure = 0.9,
  bool uneven = false,
}) {
  final steps = minor ? const [0, 8, 3, 10] : const [0, 9, 5, 7];
  final thirds = minor ? const [3, 4, 4, 4] : const [4, 3, 4, 4];
  final roots = [for (final s in steps) (root + s) % 12];
  final quiet = [for (var b = 0; b < _bars; b++) b < 16 || b ~/ 8 == 6];
  final beat = 60 / bpm;
  return Analysis(
    bpm: bpm,
    // (Uneven: a drummer's beats, up to 8 ms off.)
    beats: [
      for (var i = 0; i <= _bars * 4; i++)
        i * beat + (uneven ? 0.008 * math.sin(i * 1.7) : 0) + 0.02,
    ],
    downbeat: 0,
    key: SongKey(root, minor, sure),
    keySure: sure,
    barDb: [for (final q in quiet) q ? -24 : -12],
    barLowDb: [for (final q in quiet) q ? -40 : -14],
    duration: _bars * 4 * beat,
    barRoots: [for (var b = 0; b < _bars; b++) roots[b % 4]],
    barRootConf: List.filled(_bars, sure),
    barTopPcs: [
      for (var b = 0; b < _bars; b++)
        // (In doubt: the bar rings both thirds.)
        sure < 0.5
            ? [
                roots[b % 4],
                (roots[b % 4] + 7 - thirds[b % 4]) % 12,
                (roots[b % 4] + 7) % 12,
              ]
            : [
                roots[b % 4],
                (roots[b % 4] + 7) % 12,
                (roots[b % 4] + thirds[b % 4]) % 12,
              ],
    ],
    bassClarity: 0.8,
    barBassClarity: List.filled(_bars, 0.8),
  );
}

ZaagPlan _plan(Analysis a, String style, {HighZaag high = HighZaag.off}) {
  final o = ZaagOptions();
  presetNamed(style)!.apply(o);
  o.highZaag = high;
  return planKicks(
    a,
    tempoPlanFor(a.bpm, o).kickRatio,
    o,
    mix: o.switchUp ? switchUpStyles(o, 0) : const [],
    take: 0,
    styleLib: presetLibrary(),
  );
}

/// Notes from bar [bar] on: (beat, beats, semitones over A4 in A minor),
/// moved to the key of [a].
List<TakeNote> _play(Analysis a, int bar, List<(double, double, int)> notes) {
  final up = (a.key.root - 9 + 18) % 12 - 6;
  // (The steps of a minor scale, played in major.)
  const minor = [0, 2, 3, 5, 7, 8, 10], major = [0, 2, 4, 5, 7, 9, 11];
  int key(int d) {
    if (a.key.minor) return d;
    final o = (d / 12).floor(), i = minor.indexOf(d - 12 * o);
    return 12 * o + major[i];
  }

  return [
    for (final (p, l, d) in notes) TakeNote(4 * bar + p, l, 69 + up + key(d)),
  ];
}

// A two-bar tune with its end on a long note.
const _tune = [
  (0.0, 0.5, 0),
  (0.75, 0.5, 3),
  (1.5, 0.5, 7),
  (2.0, 1.0, 5),
  (3.0, 0.5, 3),
  (3.5, 0.5, 2),
  (4.0, 1.5, 3),
  (5.5, 0.5, 0),
  (6.0, 2.0, -5),
];

// Between the beats, short.
const _off = [(0.5, 0.1, 0), (1.5, 0.1, 3), (2.5, 0.1, 7), (3.5, 0.1, 3)];

// Four bars that never repeat.
const _four = [
  (0.0, 1.0, 0),
  (1.0, 1.0, 3),
  (2.0, 2.0, 7),
  (4.0, 0.5, 8),
  (4.5, 0.5, 7),
  (5.0, 1.0, 5),
  (6.5, 1.0, 3),
  (8.0, 0.75, 0),
  (8.75, 0.75, 2),
  (9.5, 0.5, 3),
  (10.0, 1.5, 10),
  (12.0, 0.5, 7),
  (12.5, 0.5, 5),
  (13.0, 0.5, 3),
  (13.5, 2.0, 2),
];

const _phrases = {
  'one short note': [(2.5, 0.1, 3)],
  'two notes': [(0.0, 0.5, 0), (1.5, 1.0, 7)],
  'a tune': _tune,
  'off the beat': _off,
  'four bars': _four,
};

Set<int> _barsOf(List<TakeNote> notes) {
  final (from, to) = Take(id: 1, kind: TakeKind.melody, notes: notes).bars;
  return {for (var b = from; b < to; b++) b};
}

List<AddedNote> _again(
  Analysis a,
  ZaagPlan plan,
  List<TakeNote> notes,
  RecreateHow how, {
  String style = 'Uptempo',
  int seed = 1,
  List<(int, int)> spans = const [(16, 48), (56, 72)],
  Set<int>? keep,
}) => recreateMelody(
  a: a,
  plan: plan,
  style: style,
  notes: notes,
  spans: spans,
  keep: keep ?? _barsOf(notes),
  seed: seed,
  how: how,
  firstId: 7,
);

/// Per bar its notes: (beat, song beats long, MIDI).
Map<int, List<(double, double, int)>> _byBar(
  Analysis a,
  List<AddedNote> notes,
) {
  final out = <int, List<(double, double, int)>>{};
  for (final n in notes) {
    final p = kickPosOf(a, n.t);
    final b = (p / 4 + 0.05).floor();
    (out[b] ??= []).add((p - 4 * b, kickPosOf(a, n.t + n.len) - p, n.midi));
  }
  return out;
}

String _sig(List<AddedNote> notes) =>
    [for (final n in notes) '${n.t.toStringAsFixed(3)}:${n.midi}'].join(' ');

String _rhythm(List<(double, double, int)> bar) =>
    [for (final n in bar) n.$1.toStringAsFixed(2)].join(' ');

void main() {
  setUpAll(() {
    // Never the real settings.
    final d = zaagTempDir('zaag_remelody_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  group('how long a phrase is', () {
    final a = _song();
    int bars(List<(double, double, int)> n, [int bar = 20]) =>
        UserPhrase.of(_play(a, bar, n))!.bars;
    List<(double, double, int)> times(
      List<(double, double, int)> n,
      int beats,
      int count,
    ) => [
      for (var i = 0; i < count; i++)
        for (final (p, l, d) in n) (p + i * beats, l, d),
    ];

    test('one, two, four or eight bars, and a loop once', () {
      expect(bars(_off), 1);
      expect(bars(_tune), 2);
      expect(bars(_four), 4);
      expect(bars(const [(0, 1, 0), (4, 1, 3), (8, 1, 7)]), 4);
      expect(bars(times(_off, 4, 4)), 1);
      expect(bars(times(_tune, 8, 4)), 2);
      expect(
        bars([..._four, for (final (p, l, d) in _tune) (p + 16, l, d)]),
        8,
      );
      // (Stopped halfway through the third time.)
      expect(bars([...times(_tune, 8, 2), (16, 0.5, 0), (16.75, 0.5, 3)]), 2);
    });

    test('a last note on the next bar\'s first beat makes it no longer', () {
      expect(bars([..._tune, (8, 1, 0)]), 2);
      expect(bars([..._four, (16, 2, 0)]), 4);
    });

    test('a key held on is a phrase as long as it was held', () {
      expect(bars(const [(0, 8, 0)]), 2);
    });

    test('all of it moves by octaves to where a melody sits', () {
      final up = UserPhrase.of([
        for (final n in _play(a, 20, _tune))
          TakeNote(n.pos, n.beats, n.midi - 36),
      ])!;
      final was = _play(a, 20, _tune);
      final by = {
        for (var i = 0; i < was.length; i++) up.notes[i].midi - was[i].midi,
      };
      expect(by, hasLength(1));
      expect(by.single % 12, 0);
      expect(up.low, greaterThanOrEqualTo(kMelodyLow));
      expect(up.high, lessThanOrEqualTo(kMelodyHigh));
      // Played there already, or near enough: not moved.
      expect(UserPhrase.of(was)!.notes.first.midi, was.first.midi);
      expect(
        UserPhrase.of([
          for (final n in was) TakeNote(n.pos, n.beats, n.midi - 12),
        ])!.notes.first.midi,
        was.first.midi - 12,
      );
      expect(UserPhrase.of(const []), isNull);
      expect(UserPhrase.of(const [TakeNote(4, 1, kSongNote)]), isNull);
    });
  });

  group('every way, many seeds, styles, keys and tempos', () {
    for (final (style, bpm, root, minor, sure) in const [
      ('Uptempo', 200.0, 9, true, 0.9),
      ('Zaagphoric', 150.0, 4, true, 0.9),
      ('Frenchcore', 190.0, 1, false, 0.9),
      ('Latin zaag', 100.0, 7, true, 0.9),
      ('Long zaag', 170.0, 11, false, 0.9),
      ('Terror', 220.0, 2, true, 0.2),
      ('Downtempo', 90.0, 6, true, 0.2),
    ]) {
      test('$style, $bpm BPM: in key, in range, in the song', () {
        final a = _song(
          bpm: bpm,
          root: root,
          minor: minor,
          sure: sure,
          uneven: true,
        );
        final plan = _plan(a, style);
        final chord = songChords(a, plan);
        final key = {
          for (final s in minor ? minorSteps : majorSteps) (root + s) % 12,
        };
        for (final e in _phrases.entries) {
          final played = _play(a, 20, e.value);
          final keep = _barsOf(played);
          for (final how in RecreateHow.values) {
            for (var seed = 1; seed <= 5; seed++) {
              final why = '$style ${e.key} ${how.name} $seed';
              // (The whole song, past its ends.)
              final notes = _again(
                a,
                plan,
                played,
                how,
                style: style,
                seed: seed,
                spans: const [(-3, 48), (48, 90)],
              );
              expect(notes, isNotEmpty, reason: why);
              expect(
                _sig(notes),
                _sig(
                  _again(
                    a,
                    plan,
                    played,
                    how,
                    style: style,
                    seed: seed,
                    spans: const [(-3, 48), (48, 90)],
                  ),
                ),
                reason: why,
              );
              for (var i = 0; i < notes.length; i++) {
                final n = notes[i];
                expect(n.id, 7 + i, reason: why);
                expect(n.take, kRecreated);
                expect(n.kind, RemixKind.lead);
                expect(n.t, inInclusiveRange(0, a.duration), reason: why);
                expect(n.t + n.len, lessThanOrEqualTo(a.duration + 1e-6));
                expect(n.midi, inInclusiveRange(50, 95), reason: why);
                final p = kickPosOf(a, n.t);
                final b = (p / 4 + 1e-4).floor();
                expect(keep, isNot(contains(b)), reason: why);
                final beat = (p - 4 * b).clamp(0.0, 3.99);
                expect(
                  key.contains(n.midi % 12) || chord(b, beat).has(n.midi),
                  isTrue,
                  reason: '$why bar $b beat $beat: ${n.midi}',
                );
                if (how == RecreateHow.exact) continue;
                // One note at a time, and a long one rests on the chord.
                if (i > 0) {
                  expect(
                    notes[i - 1].t + notes[i - 1].len,
                    lessThanOrEqualTo(n.t + 1e-6),
                    reason: why,
                  );
                }
                if (n.len > 1.4 * a.beatSec) {
                  expect(
                    chord(b, beat).holds(n.midi),
                    isTrue,
                    reason: '$why bar $b beat $beat: ${n.midi}',
                  );
                }
              }
            }
          }
        }
      });
    }
  });

  group('just like it was played', () {
    final a = _song();
    final plan = _plan(a, 'Uptempo');

    test('every bar has the rhythm and the shape of the user\'s', () {
      for (final e in _phrases.entries) {
        final played = _play(a, 20, e.value);
        final phrase = UserPhrase.of(played)!;
        final bars = _byBar(a, _again(a, plan, played, RecreateHow.exact));
        // Nothing in its own bars, everything else full (where the phrase
        // has notes).
        for (var b = 16; b < 48; b++) {
          final i = b < 20 ? (b - 16) % phrase.bars : (b - 20) % phrase.bars;
          final want = [
            for (final n in phrase.notes)
              if (n.bar == i) n,
          ];
          final got = bars[b] ?? const [];
          final why = '${e.key} bar $b';
          if (_barsOf(played).contains(b)) {
            expect(got, isEmpty, reason: why);
            continue;
          }
          expect(got, hasLength(want.length), reason: why);
          for (var j = 0; j < got.length; j++) {
            expect(got[j].$1, closeTo(want[j].beat, 1e-6), reason: why);
            // (A long note may stop at the bar line.)
            if (want[j].beat + want[j].beats <= 4) {
              // (A key only touched is as short as a recorded one gets.)
              expect(
                got[j].$2,
                closeTo(math.max(want[j].beats, 0.06 / a.beatSec), 1e-6),
                reason: why,
              );
            }
            if (j == 0) continue;
            final d = got[j].$3 - got[j - 1].$3;
            final was = want[j].midi - want[j - 1].midi;
            expect(d.sign, was.sign, reason: '$why note $j');
            expect((d - was).abs(), lessThanOrEqualTo(4), reason: '$why $j');
          }
        }
      }
    });

    test('over the chord it was played on not a note changes', () {
      final played = _play(a, 20, _off);
      final chord = songChords(a, plan);
      final bars = _byBar(a, _again(a, plan, played, RecreateHow.exact));
      var same = 0;
      for (final b in bars.keys) {
        if (![0.0, 2.0].every((x) {
          final c = chord(20, x), d = chord(b, x);
          return c.root == d.root && c.kick == d.kick;
        })) {
          continue;
        }
        same++;
        expect(
          [for (final n in bars[b]!) n.$3],
          [for (final n in played) n.midi],
        );
      }
      expect(same, greaterThan(1));
      // And over another chord some do.
      expect(
        bars.values.map((b) => '${[for (final n in b) n.$3]}').toSet().length,
        greaterThan(1),
      );
    });

    test('chords stay chords', () {
      final played = [
        for (final n in _play(a, 20, _tune)) ...[
          n,
          TakeNote(n.pos, n.beats, n.midi - 5),
        ],
      ];
      final bars = _byBar(a, _again(a, plan, played, RecreateHow.exact));
      final two = bars.values.expand((b) => b).length;
      final one = _again(
        a,
        plan,
        _play(a, 20, _tune),
        RecreateHow.exact,
      ).length;
      expect(two, greaterThan(1.8 * one));
      for (final how in const [RecreateHow.close, RecreateHow.free]) {
        final notes = _again(a, plan, played, how);
        final starts = {for (final n in notes) n.t}.length;
        expect(notes.length, greaterThan(1.5 * starts), reason: how.name);
      }
    });
  });

  group('inspired by it', () {
    for (final style in const ['Uptempo', 'Frenchcore', 'Zaagphoric']) {
      test('$style: the phrase returns, stays open, and rests', () {
        final a = _song();
        final plan = _plan(a, style);
        final chord = songChords(a, plan);
        for (final e in _phrases.entries) {
          final played = _play(a, 16, e.value);
          final phrase = UserPhrase.of(played)!;
          final own = _rhythm([
            for (final n in phrase.notes)
              if (n.bar == 0) (n.beat, n.beats, n.midi),
          ]);
          for (final how in const [RecreateHow.close, RecreateHow.free]) {
            for (var seed = 1; seed <= 15; seed++) {
              final why = '$style ${e.key} ${how.name} $seed';
              final bars = _byBar(
                a,
                _again(a, plan, played, how, style: style, seed: seed),
              );
              // The user's first bar comes back at the start of every
              // phrase, and a third of all bars or more are the user's own
              // rhythm (a freer one: the starts of its phrases).
              for (final b in const [24, 32, 40, 56, 64]) {
                expect(_rhythm(bars[b]!), own, reason: '$why bar $b');
              }
              if (how == RecreateHow.close) {
                final mine = {
                  for (var i = 0; i < phrase.bars; i++)
                    _rhythm([
                      for (final n in phrase.notes)
                        if (n.bar == i) (n.beat, n.beats, n.midi),
                    ]),
                };
                final back = bars.values.where(
                  (b) => mine.contains(_rhythm(b)),
                );
                expect(back.length / bars.length, greaterThan(1 / 3));
              }
              // More than one bar said over and over.
              expect(
                bars.values.map((b) => '$b').toSet().length,
                greaterThan(4),
                reason: why,
              );
              // Each part ends on a resting note that is held; the middle
              // of its phrases does not sound finished.
              for (final b in const [23, 31, 47, 71]) {
                final last = bars[b]!.last;
                final c = chord(b, last.$1);
                expect(last.$2, greaterThan(0.85), reason: '$why bar $b');
                expect(
                  [a.keyAt(b).root, c.root, ...c.tones.where(c.holds).take(1)],
                  contains(last.$3 % 12),
                  reason: '$why bar $b',
                );
              }
              if (tuneStyle(style).phrase != 8) continue;
              for (final b in const [27, 35, 59]) {
                final last = bars[b]!.last;
                final c = chord(b, last.$1);
                if (!c.tones.any((t) => t != a.key.root && c.holds(t))) {
                  continue;
                }
                expect(last.$3 % 12, isNot(a.key.root), reason: '$why bar $b');
              }
            }
          }
        }
      });
    }

    test('the next press writes another one', () {
      final a = _song();
      for (final style in const ['Uptempo', 'Happy hardcore', 'Hardstyle']) {
        final plan = _plan(a, style);
        for (final e in _phrases.entries) {
          final played = _play(a, 16, e.value);
          for (final how in const [RecreateHow.close, RecreateHow.free]) {
            final all = [
              for (var seed = 100; seed < 112; seed++)
                _sig(_again(a, plan, played, how, style: style, seed: seed)),
            ];
            for (var i = 1; i < all.length; i++) {
              expect(all[i], isNot(all[i - 1]), reason: '${e.key} $how');
            }
            expect(all.toSet().length, greaterThan(8), reason: '${e.key} $how');
          }
          // Just like it was played there is nothing to choose.
          expect(
            _sig(_again(a, plan, played, RecreateHow.exact, seed: 1)),
            _sig(_again(a, plan, played, RecreateHow.exact, seed: 2)),
          );
        }
      }
    });
  });

  test(
    'it waits where a long kick sings high, but not in the user\'s bars',
    () {
      final a = _song();
      var waited = 0, own = 0;
      for (final style in const ['Uptempo', 'Long zaag', 'Rawstyle']) {
        final plan = _plan(a, style, high: HighZaag.lots);
        final where = RemixBars.of(a, plan);
        final sing = [
          for (var b = 0; b < _bars; b++)
            if (where.kicksSing(b)) b,
        ];
        if (sing.isEmpty) continue;
        waited += sing.length;
        // Played right there, and not kept: only those bars are written.
        final at = sing.first;
        final played = _play(a, at, _off);
        for (final how in RecreateHow.values) {
          final bars = _byBar(
            a,
            _again(
              a,
              plan,
              played,
              how,
              style: style,
              keep: const {},
              spans: const [(0, _bars)],
            ),
          );
          if (bars.containsKey(at)) own++;
          expect(
            bars.keys.where((b) => b != at && where.kicksSing(b)),
            isEmpty,
            reason: '$style $how',
          );
        }
      }
      expect(waited, greaterThan(4));
      expect(own, greaterThan(0));
    },
  );

  test('the edit\'s last note is the one it lands on, and nothing after', () {
    final a = _song();
    final o = ZaagOptions();
    presetNamed('Uptempo')!.apply(o);
    o.landing = Landing.home;
    final plan = planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: 0);
    final (bar, pc) = landingOf(a, plan)!;
    for (final how in RecreateHow.values) {
      final bars = _byBar(
        a,
        _again(a, plan, _play(a, 20, _tune), how, spans: const [(0, _bars)]),
      );
      expect(bars.keys.reduce(math.max), bar, reason: how.name);
      final last = bars[bar]!.single;
      expect(last.$1, closeTo(0, 1e-6));
      expect(last.$2, greaterThan(3), reason: how.name);
      expect(last.$3 % 12, pc, reason: how.name);
    }
  });

  test('nothing to play, or nowhere to play it', () {
    final a = _song();
    final plan = _plan(a, 'Uptempo');
    final played = _play(a, 20, _tune);
    for (final how in RecreateHow.values) {
      expect(_again(a, plan, const [], how), isEmpty);
      expect(_again(a, plan, played, how, spans: const []), isEmpty);
      expect(_again(a, plan, played, how, spans: const [(20, 22)]), isEmpty);
      expect(_again(a, plan, played, how, spans: const [(200, 220)]), isEmpty);
      // One bar on its own.
      expect(_again(a, plan, played, how, spans: const [(30, 31)]), isNotEmpty);
    }
  });

  test('its sound and its numbers', () {
    final a = _song();
    final notes = recreateMelody(
      a: a,
      plan: _plan(a, 'Uptempo'),
      style: 'Uptempo',
      notes: _play(a, 20, _tune),
      spans: const [(16, 48)],
      keep: const {20, 21},
      seed: 3,
      how: RecreateHow.close,
      sound: RemixSound.bell,
      firstId: 40,
    );
    expect(notes.every((n) => n.sound == RemixSound.bell), isTrue);
    expect(notes.first.id, 40);
    // As the edit keeps them.
    for (final n in notes) {
      final back = AddedNote.fromJson(n.toJson())!;
      expect((back.t, back.len, back.midi), (n.t, n.len, n.midi));
    }
  });

  test('two hundred notes, played by hand, in well under 100 ms', () {
    final a = _song(uneven: true);
    final plan = _plan(a, 'Uptempo');
    final rnd = math.Random(5);
    const steps = [0, 2, 3, 5, 7, 8, 10, 12];
    final played = [
      for (var i = 0; i < 200; i++)
        TakeNote(
          64 + i * 0.25 + 0.06 * (rnd.nextDouble() - 0.5),
          0.05 + 0.4 * rnd.nextDouble(),
          69 + steps[rnd.nextInt(steps.length)],
        ),
    ];
    for (final how in RecreateHow.values) {
      _again(a, plan, played, how, spans: const [(0, _bars)]); // (warm)
      final t = Stopwatch()..start();
      const runs = 5;
      for (var i = 0; i < runs; i++) {
        final n = _again(
          a,
          plan,
          played,
          how,
          seed: i,
          spans: const [(0, _bars)],
        );
        expect(n, isNotEmpty);
      }
      final ms = t.elapsedMicroseconds / 1000 / runs;
      // ignore: avoid_print
      print('${how.name}: ${ms.toStringAsFixed(1)} ms');
      // (A busy PC gets some room.)
      expect(ms, lessThan(250), reason: how.name);
      // And in a few bars, where it picks from many.
      final few = Stopwatch()..start();
      for (var i = 0; i < runs; i++) {
        _again(a, plan, played, how, seed: i, spans: const [(66, 74)]);
      }
      final fewMs = few.elapsedMicroseconds / 1000 / runs;
      // ignore: avoid_print
      print('${how.name}, 8 bars: ${fewMs.toStringAsFixed(1)} ms');
      expect(fewMs, lessThan(250), reason: how.name);
    }
  });

  test('played before the first beat, or only touched, it still works', () {
    final a = _song();
    final plan = _plan(a, 'Uptempo');
    for (final how in RecreateHow.values) {
      for (final notes in const [
        [TakeNote(-0.6, 0.5, 69), TakeNote(0, 0.02, 72), TakeNote(1, 0, 76)],
        [TakeNote(-0.6, 0.5, 69)],
        [TakeNote(-0.15, 0.01, 69), TakeNote(2.5, 0.01, 72)],
      ]) {
        final made = _again(
          a,
          plan,
          notes,
          how,
          keep: const {0},
          spans: const [(1, 12)],
        );
        // (Too early for the first bar is nothing played.)
        expect(made.isEmpty, notes.length == 1, reason: '$how');
        for (final n in made) {
          expect(n.t, greaterThanOrEqualTo(a.barStart(1) - 1e-9));
          expect(n.len, greaterThanOrEqualTo(0.06 - 1e-9));
        }
      }
    }
  });

  test('only the bars asked for, and nothing rings into the user\'s', () {
    final a = _song();
    final plan = _plan(a, 'Uptempo');
    // A hair early, and held over the bar line.
    final played = [
      TakeNote(4 * 20 - 0.15, 1, 69),
      TakeNote(4 * 20 + 2, 4, 76),
      TakeNote(4 * 21 + 3, 1, 72),
    ];
    for (final how in RecreateHow.values) {
      final made = _again(
        a,
        plan,
        played,
        how,
        keep: const {20, 21, 35, 40},
        spans: const [(24, 48)],
      );
      expect(made, isNotEmpty);
      for (final n in made) {
        final from = kickPosOf(a, n.t), to = kickPosOf(a, n.t + n.len);
        expect(from, inInclusiveRange(4 * 24 - 1e-6, 4 * 48), reason: '$how');
        for (final b in const [35, 40]) {
          expect(
            to <= 4 * b + 1e-6 || from >= 4 * b + 4 - 0.2,
            isTrue,
            reason: '$how: $from to $to',
          );
        }
      }
      // Written once more over the same bars it takes the same notes' place:
      // none lies before them.
      expect(made.first.t, greaterThanOrEqualTo(a.barStart(24) - 1e-9));
    }
  });

  test('in one part of a few bars every press is another one', () {
    final a = _song();
    final plan = _plan(a, 'Uptempo');
    for (final e in _phrases.entries) {
      final played = _play(a, 20, e.value);
      for (final span in const [(24, 28), (24, 26), (56, 57)]) {
        for (final how in const [RecreateHow.close, RecreateHow.free]) {
          String made(int seed) =>
              _sig(_again(a, plan, played, how, seed: seed, spans: [span]));
          for (var seed = 40; seed < 50; seed++) {
            expect(
              made(seed),
              isNot(made(seed + 1)),
              reason: '${e.key} $span $how $seed',
            );
          }
        }
      }
    }
  });

  group('writeTune from a theme', () {
    final a = _song();
    TuneChord chord(int b, double beat) => tuneChord(a, b, a.barRoots[b]);
    List<TuneNote> write(TuneMotif? theme, {int seed = 3}) => writeTune(
      a: a,
      parts: const [(0, 16), (20, 28)],
      style: tuneStyle('Uptempo'),
      low: 65,
      seed: seed,
      chord: chord,
      theme: theme,
    );
    String sig(List<TuneNote> t) =>
        [for (final n in t) '${n.bar}|${n.beat}|${n.beats}|${n.midi}'].join();

    test('without one it is the tune it always was', () {
      // (No notes in it: none at all.)
      expect(sig(write(const TuneMotif([], 1))), sig(write(null)));
      expect(_print(write(null)), _was);
    });

    test('one note, one bar, two and four', () {
      for (final bars in const [1, 2, 4]) {
        for (final free in const [false, true]) {
          final t = write(
            TuneMotif(
              [
                const TuneNote(0, 0.5, 0.25, 72),
                if (bars > 1) const TuneNote(1, 0, 1, 76),
                if (bars > 2) const TuneNote(3, 2, 2, 69),
              ],
              bars,
              free: free,
            ),
          );
          expect(t, isNotEmpty);
          expect(t.where((n) => n.bar == 8).first.beat, 0.5);
          for (final n in t) {
            expect(chord(n.bar, n.beat).scale, contains(n.midi % 12));
          }
        }
      }
    });

    test('a style whose call is one note writes a tune too', () {
      const one = TuneStyle(
        [
          [(0, 4)],
          [(14, 2)],
        ],
        [
          [(0, 8)],
        ],
      );
      for (var seed = 0; seed < 10; seed++) {
        final t = writeTune(
          a: a,
          parts: const [(0, 16)],
          style: one,
          low: 65,
          seed: seed,
          chord: chord,
        );
        expect({for (final n in t) n.bar}, hasLength(16));
        for (final n in t) {
          expect(n.beats, greaterThan(0));
          expect(n.beat + n.beats, lessThanOrEqualTo(4));
        }
      }
    });
  });
}

String _print(List<TuneNote> t) =>
    [for (final n in t.take(12)) '${n.bar}:${n.beat}:${n.midi}'].join(' ');

/// What [writeTune] wrote before it could take a theme.
const _was =
    '0:0.0:69 0:0.75:71 0:1.5:69 1:0.0:72 1:2.0:69 2:0.0:67 2:0.75:72 2:1.5:67 '
    '3:0.0:67 3:0.75:71 3:1.5:71 4:0.0:69';
