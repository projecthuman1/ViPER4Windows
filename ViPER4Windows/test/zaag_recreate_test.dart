// "Re-create" as the editor does it: kicks and a melody made from takes,
// for a part or the whole song, and takes that stay on the beat when the song
// is made again at another tempo.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart' show HighTone;
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_plan_checks.dart';
import 'zaag_test.dart' show synthSong;

const _roots = [9, 5, 0, 7]; // A F C G
const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';

// 16 quiet, 32 loud, 16 quiet, [last] loud and [end] quiet bars, A minor.
Analysis _song({double bpm = 150, int root = 9, int last = 32, int end = 8}) {
  final barDb = [
    ...List.filled(16, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(last, -12.0),
    ...List.filled(end, -28.0),
  ];
  final beat = 60 / bpm;
  final up = root - 9;
  return Analysis(
    bpm: bpm,
    beats: [for (var i = 0; i < barDb.length * 4 + 1; i++) (i + 0.5) * beat],
    downbeat: 0,
    key: SongKey(root, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++) (_roots[b % 4] + up) % 12,
    ],
    duration: (barDb.length * 4 + 0.5) * beat,
  );
}

int _mod(int x) => (x % 12 + 12) % 12;

void main() {
  late Directory tmp;
  late ZaagService z;
  late ZaagEditorController c;

  ZaagResult result(
    Analysis a, {
    ZaagOptions? o,
    List<Object>? edges,
    Map<String, dynamic>? edits,
    List<RemixHit>? notes,
    int take = 0,
  }) => ZaagResult(
    output: '${tmp.path}/Song (Zaag Edit).mp3',
    songBpm: 150,
    kickBpm: a.bpm,
    speed: a.bpm / 150,
    kicksPerBeat: 1,
    key: 'Am',
    kickName: 'Kick 01',
    kickSemitones: 0,
    sections: 2,
    drops: 2,
    seconds: 1,
    stats: const RenderStats(0, 0, 0, 0, 0),
    input: '${tmp.path}/Song.mp3',
    analysis: {...a.toJson(), 'djEdges': ?edges},
    options: (o ?? ZaagOptions()).toJson(),
    editsJson: edits,
    envelope: List.filled(400, -20.0),
    take: take,
    remix: notes == null
        ? null
        : {
            'notes': [for (final h in notes) h.toJson()],
            'rms': 0.1,
            'cents': 0.0,
          },
    melodyBase: {'rms': 0.1, 'cents': 0.0, 'gain': 1.0, 'beat': a.beatSec},
  );

  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_recreate');
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z.options = ZaagOptions();
    z.styleMix = [];
    z.edits = null;
    z.editsNote = null;
    z.error = null;
    z.result = result(_song());
    c = ZaagEditorController(z);
  });
  tearDown(() {
    c.dispose();
    z.result = null;
    z.edits = null;
    tmp.deleteSync(recursive: true);
  });

  void open(ZaagResult r, [ZaagOptions? o]) {
    if (o != null) z.options = ZaagOptions.fromJson(o.toJson());
    z.result = r;
    c.load(r);
  }

  /// The same with nothing changed yet.
  void openNew(ZaagResult r, [ZaagOptions? o]) {
    z.edits = null;
    open(r, o);
  }

  void kicks(
    int bar,
    List<(double, double)> notes, {
    int midi = kSongNote,
    bool alone = true,
    HighTone high = HighTone.none,
  }) => c.addTake(
    TakeKind.kicks,
    [for (final (at, l) in notes) TakeNote(4.0 * bar + at, l, midi)],
    alone: alone,
    high: high,
  );
  void tune(int bar, List<int> midis, {bool alone = true}) =>
      c.addTake(TakeKind.melody, [
        for (var i = 0; i < midis.length; i++)
          TakeNote(4.0 * bar + i, 0.5, midis[i]),
      ], alone: alone);
  const four = [(0.0, 0.2), (1.0, 0.2), (2.0, 0.2), (3.0, 0.2)];
  List<(double, double)> bars(int n) => [
    for (var b = 0; b < n; b++)
      for (final (at, l) in four) (4.0 * b + at, l),
  ];

  /// The kicks of bar [b] as text: where and how long.
  String bar(int b) => [
    for (final k in planKicksOf(c.plan, c.a))
      if (k.pos > 4 * b - 0.05 && k.pos < 4 * b + 3.95)
        '${(k.pos - 4 * b).toStringAsFixed(2)}'
            '${k.planned.hold == null ? 's' : 'L'}',
  ].join(' ');

  /// Whether a kick plays or rings in bar [b].
  bool sounds(int b) => planKicksOf(c.plan, c.a).any((k) {
    final h = k.planned.hold;
    return k.pos < 4 * b + 3.95 &&
        (k.pos > 4 * b - 0.05 || h != null && k.pos + h.beats > 4 * b + 0.5);
  });
  int drop(int i) => 4 * c.parts.where((p) => p.kicks).elementAt(i).from;
  int dropEnd(int i) => 4 * c.parts.where((p) => p.kicks).elementAt(i).to;

  Recreated? press(int bar, RecreateHow how) =>
      c.recreate(fallback: bar ~/ 4, how: how);
  Recreated? pressSong(RecreateHow how) =>
      c.recreate(song: true, fallback: 0, how: how);

  /// The bars the edit's last kick (or the end of the music) is in.
  Set<int> lastBars() => {
    for (final t in [c.plan.endTime, c.plan.land?.t])
      if (t != null) (kickPosOf(c.a, t) / 4 + 0.05).floor(),
  };

  /// The melody notes of bar [b]: beat and key.
  List<String> notes(int b) => [
    for (final n in c.melody)
      if (!n.off)
        if (kickPosOf(c.a, n.hit.t) - 4 * b case final at
            when at > -0.05 && at < 3.95)
          '${at.toStringAsFixed(2)}:${n.hit.midi}',
  ];

  group('the kicks', () {
    for (final how in RecreateHow.values) {
      test('${how.name}: a take of any length leaves no silent bar', () {
        for (final n in [1, 2, 3, 5, 6, 7]) {
          openNew(result(_song()));
          kicks(drop(0) + 4, bars(n));
          pressSong(how);
          for (final i in [0, 1]) {
            for (var b = drop(i); b < dropEnd(i); b++) {
              if (lastBars().contains(b)) continue;
              expect(sounds(b), isTrue, reason: '$n bars, bar $b');
              if (how == RecreateHow.exact) {
                expect(bar(b), isNotEmpty, reason: '$n bars, bar $b');
              }
            }
          }
        }
      });

      test('${how.name}: a long kick over two bars from an odd one', () {
        kicks(drop(0) + 5, [(0, 7.9)]);
        pressSong(how);
        for (final i in [0, 1]) {
          expect(bar(drop(i)), startsWith('0.00'));
          for (var b = drop(i); b < dropEnd(i); b++) {
            if (!lastBars().contains(b)) {
              expect(sounds(b), isTrue, reason: 'bar $b');
            }
          }
        }
      });
    }

    test('a closing tap on the next bar ends the phrase', () {
      for (final n in [1, 3, 4]) {
        openNew(result(_song()));
        final at = drop(0) + 4;
        kicks(at, [...bars(n), (4.0 * n, 0.2)]);
        press(at, RecreateHow.exact);
        for (var b = at + n + 1; b < dropEnd(0); b++) {
          if (lastBars().contains(b)) continue;
          expect(bar(b).split(' '), hasLength(greaterThan(1)), reason: '$b');
        }
      }
    });

    test('a bar left out between the kicks stays left out', () {
      final at = drop(0);
      kicks(at, [...four, for (final (x, l) in bars(2)) (8 + x, l)]);
      press(at, RecreateHow.exact);
      expect(sounds(at + 5), isFalse);
      expect(sounds(at + 6), isTrue);
      expect(sounds(at + 7), isTrue);
    });

    test('a rest the phrase ends with stays', () {
      const two = [(4.0, 0.2), (5.0, 0.2)];
      for (final (n, notes) in [
        (2, [...four, ...two]),
        (4, [...bars(3), for (final (x, l) in two) (8 + x, l)]),
      ]) {
        openNew(result(_song()));
        final at = drop(0);
        kicks(at, notes);
        press(at, RecreateHow.exact);
        for (var b = at + n; b < at + 12; b++) {
          expect(
            bar(b),
            b % n == n - 1 ? '0.00s 1.00s' : '0.00s 1.00s 2.00s 3.00s',
            reason: '$n bars, bar $b',
          );
        }
      }
      // (A loop that stops half way is still that loop.)
      openNew(result(_song()));
      kicks(drop(0), [...bars(2), for (final (x, l) in two) (4 + x, l)]);
      press(drop(0), RecreateHow.exact);
      for (var b = drop(0) + 4; b < drop(0) + 12; b++) {
        expect(bar(b), '0.00s 1.00s 2.00s 3.00s');
      }
    });

    test('the bar after a take is not silent where a long kick rang', () {
      final o = ZaagOptions();
      presetNamed('High zaag')!.apply(o);
      openNew(result(_song(), o: o), o);
      kicks(drop(0), bars(3));
      press(drop(0), RecreateHow.exact);
      for (var b = drop(0); b < drop(0) + 8; b++) {
        expect(sounds(b), isTrue, reason: 'bar $b');
      }
    });

    test('they sound as played, whatever the part is pitched to', () {
      List<int> heard(int from, int n) => [
        for (final k in planKicksOf(c.plan, c.a))
          if (k.bar >= from && k.bar < from + n && k.pos - 4 * k.bar < 0.1)
            _mod(c.a.key.root + k.hit.step + k.hit.rise + k.hit.shift),
      ];
      const want = [9, 5, 0, 7];
      for (final song in [false, true]) {
        openNew(result(_song()));
        final d = drop(0) ~/ 4, e = dropEnd(0) ~/ 4;
        z.edits = song
            ? ZaagEdits.empty(z.result!.input, c.blocks).withPitch(3)
            : ZaagEdits.empty(z.result!.input, c.blocks).updateBlocks([
                for (var i = d; i < e; i++) i,
              ], (b) => b.copyWith(pitch: 3));
        c.load(z.result!);
        kicks(4 * d, four, midi: 33);
        expect(heard(4 * d, 1), [9]);
        pressSong(RecreateHow.exact);
        expect(heard(4 * d, 4), want, reason: 'song $song');
        expect(heard(4 * d + 8, 4), want, reason: 'song $song');
        expect(heard(drop(1), 4), want, reason: 'song $song');
      }
    });

    test('the kick the edit ends on stays', () {
      for (final ending in [Ending.natural, Ending.lastKick]) {
        for (final a in [_song(end: 0), _song()]) {
          final o = ZaagOptions();
          presetNamed('Uptempo')!.apply(o);
          o
            ..ending = ending
            ..landing = Landing.home;
          openNew(result(a, o: o), o);
          expect(lastBars(), isNotEmpty, reason: '$ending');
          final was = planKicksOf(c.plan, a).last;
          kicks(drop(0) + 4, [(0.5, 0.2), (1.5, 0.2), (2.5, 0.2), (3.5, 0.2)]);
          pressSong(RecreateHow.exact);
          final now = planKicksOf(c.plan, a).last;
          expect(now.pos, closeTo(was.pos, 1e-6), reason: '$ending');
          expect(now.planned.hold?.beats, was.planned.hold?.beats);
          expect(now.hit.maxLen, closeTo(was.hit.maxLen, 1e-6));
          expect(bar(drop(1)), '0.50s 1.50s 2.50s 3.50s');
        }
      }
    });

    test('a part plays what was played in it', () {
      kicks(drop(0), four);
      kicks(drop(1), [(0, 1.8), (2, 1.8)]);
      press(drop(1), RecreateHow.exact);
      for (var b = drop(1) + 1; b < dropEnd(1); b++) {
        if (!lastBars().contains(b)) {
          expect(bar(b), '0.00L 2.00L', reason: '$b');
        }
      }
      press(drop(0), RecreateHow.exact);
      for (var b = drop(0) + 1; b < dropEnd(0); b++) {
        // (The style's own rests stay.)
        expect('0.00s 1.00s 2.00s 3.00s', startsWith(bar(b)), reason: '$b');
      }
    });

    test('another press is another one, and it says so only then', () {
      for (final (n, notes) in <List<(double, double)>>[
        [(0, 0.2)],
        [(0, 3.8)],
        [...four, (4.0, 0.2)],
        [(0.5, 0.2), (1.5, 0.2), (2.5, 0.2), (3.5, 0.2)],
      ].indexed) {
        for (final block in [0, 2, 3]) {
          openNew(result(_song()));
          kicks(drop(0) + 4, notes);
          final b = drop(0) ~/ 4 + block;
          c.selectRange(b, b);
          final seen = <String>{};
          var was = '';
          for (var i = 0; i < 20; i++) {
            c.recreate(fallback: 0, how: RecreateHow.close);
            final now = jsonEncode(c.edits.kicks.toJson());
            expect(now, isNot(was), reason: 'take $n, block $block');
            expect(c.status, contains('Press again'));
            seen.add(was = now);
          }
          expect(seen.length, greaterThan(3), reason: 'take $n, block $block');
          c.recreate(fallback: 0, how: RecreateHow.exact);
          expect(c.status, isNot(contains('Press again')));
        }
      }
    });

    test('kicks played in a quiet part are as loud as in a drop', () {
      for (final b in [2, drop(0) - 1, drop(1) - 6, drop(1) - 1]) {
        openNew(result(_song()));
        kicks(b, four);
        final gains = [
          for (final k in planKicksOf(c.plan, c.a))
            if (k.bar == b) k.hit.gain,
        ];
        expect(gains, hasLength(4));
        for (final g in gains) {
          expect(g, greaterThan(0.89), reason: 'bar $b');
        }
      }
    });

    test('played over the kicks that are there, those stay everywhere', () {
      final was = {for (var b = drop(0); b < dropEnd(0); b++) b: bar(b)};
      for (final how in RecreateHow.values) {
        openNew(result(_song()));
        kicks(drop(0) + 2, [(0.25, 0.1), (1.5, 0.1)], alone: false);
        press(drop(0), how);
        var more = 0;
        for (final MapEntry(key: b, value: w) in was.entries) {
          final now = bar(b).split(' ');
          expect(
            now.map((x) => x.split(RegExp('[sL]')).first),
            containsAll(
              w
                  .split(' ')
                  .where((x) => x.isNotEmpty)
                  .map((x) => x.split(RegExp('[sL]')).first),
            ),
            reason: '${how.name}, bar $b',
          );
          if (now.length > w.split(' ').length) more++;
        }
        expect(more, greaterThan(16));
      }
    });
    test('played over new kicks, those stay in the bars played over', () {
      final at = drop(0);
      c.selectRange(at ~/ 4, dropEnd(0) ~/ 4 - 1);
      final style = bar(at + 7);
      // (New kicks that are not the style's own in that bar.)
      for (var i = 0; i < 30; i++) {
        c.regenerate(fallback: at ~/ 4);
        if (bar(at + 7) != style) break;
      }
      expect(bar(at + 7), isNot(style));
      c.selection = null;
      kicks(at + 7, [(0.25, 0.1)], alone: false);
      final was = bar(at + 7);
      for (final how in RecreateHow.values) {
        press(at, how);
        expect(bar(at + 7), was, reason: how.name);
      }
    });

    test('bars given back get new kicks, the others stay as played', () {
      kicks(20, bars(8));
      c.selectRange(5, 5);
      c.clearKickEdits();
      c.clearSelection();
      expect(c.takes.single.out, {20, 21, 22, 23});
      c.recreate(song: true, fallback: 0, how: RecreateHow.close);
      final made = {
        for (final x in c.edits.kicks.hits.values)
          if (x.gen) x.bar,
      };
      expect(made, containsAll([20, 21, 22, 23]));
      expect(made.intersection({24, 25, 26, 27}), isEmpty);
    });

    test('a tap over re-created kicks goes over them, not in their place', () {
      final at = drop(0);
      kicks(at, [(0, 1.8), (2, 1.8)]);
      press(at, RecreateHow.exact);
      kicks(at + 10, [(1.0, 0.1)], alone: false);
      for (final song in [false, true]) {
        song ? pressSong(RecreateHow.exact) : press(at, RecreateHow.exact);
        expect(bar(at), '0.00L 2.00L');
        for (final d in [0, if (song) 1]) {
          for (var b = drop(d) + 1; b < dropEnd(d); b++) {
            if (lastBars().contains(b)) continue;
            expect(bar(b), '0.00L 1.00s 2.00L', reason: 'bar $b');
          }
        }
      }
    });
  });

  group('the melody', () {
    test('a part plays the melody played in it', () {
      tune(drop(0), [69, 72, 77, 72]);
      tune(drop(1), [81, 76, 81, 76]);
      final first = notes(drop(0)), second = notes(drop(1));
      press(drop(1), RecreateHow.exact);
      var full = 0;
      for (var b = drop(1) + 1; b < dropEnd(1); b++) {
        if (notes(b).isNotEmpty) full++;
        if (b % 4 == drop(1) % 4 && notes(b).length == 4) {
          expect(notes(b), second);
        }
      }
      expect(full, greaterThan((dropEnd(1) - drop(1)) ~/ 2));
      expect(notes(drop(0)), first);
      pressSong(RecreateHow.exact);
      expect(notes(drop(0) + 4), first);
    });

    test('two in one part both come back', () {
      tune(drop(0), [69, 72, 77, 72]);
      tune(drop(0) + 16, [81, 76, 84, 76]);
      final (x, y) = (notes(drop(0)), notes(drop(0) + 16));
      press(drop(0), RecreateHow.exact);
      expect(notes(drop(0) + 4), x);
      expect(notes(drop(0) + 12), y);
    });

    test('it goes with the kicks made by the same press', () {
      for (final high in [HighTone.none, HighTone.open]) {
        for (final style in ['Uptempo', 'Long zaag']) {
          final o = ZaagOptions();
          presetNamed(style)!.apply(o);
          openNew(result(_song(), o: o), o);
          kicks(
            drop(0) + 4,
            high == HighTone.none ? four : [(0, 1.8), (2, 1.8)],
            high: high,
          );
          tune(drop(0) + 6, [69, 72, 76, 72]);
          pressSong(RecreateHow.exact);
          String now() =>
              jsonEncode(c.edits.kicks.toJson()) +
              [for (var b = 0; b < c.a.bars; b++) notes(b)].join('|');
          final once = now();
          final where = RemixBars.of(c.a, c.plan);
          for (final n in c.edits.melody.added) {
            if (n.take != kRecreated) continue;
            final b = (kickPosOf(c.a, n.t) / 4 + 1e-3).floor();
            expect(where.kicksSing(b), isFalse, reason: '$style $high $b');
          }
          if (high == HighTone.none) {
            for (var b = drop(0); b < dropEnd(0); b++) {
              if (where.kicksSing(b) || lastBars().contains(b)) continue;
              expect(notes(b), isNotEmpty, reason: '$style, bar $b');
            }
          }
          // (Nothing to choose: the second press changes nothing.)
          pressSong(RecreateHow.exact);
          expect(now(), once, reason: style);
        }
      }
    });

    test('where the new kicks sing the melody made before goes', () {
      tune(drop(0) + 6, [69, 72, 76, 72]);
      press(drop(0), RecreateHow.exact);
      final n = c.edits.melody.added.length;
      expect(n, greaterThan(40));
      kicks(drop(0) + 4, [(0, 1.8), (2, 1.8)], high: HighTone.open);
      press(drop(0), RecreateHow.exact);
      expect(
        c.edits.melody.added.where((x) => x.take == kRecreated).length,
        lessThan(n ~/ 4),
      );
    });

    test('played together with what is there it sounds once', () {
      final at = drop(0) + 2;
      tune(at, [69, 72, 76, 72], alone: false);
      final was = notes(at);
      for (final how in RecreateHow.values) {
        press(at, how);
        expect(notes(at), was);
      }
      expect(notes(at + 4), isNotEmpty);
    });
    test('played together with a re-created one, both stay there', () {
      final at = drop(0);
      tune(at, [69, 72, 77, 72]);
      press(at, RecreateHow.exact);
      tune(at + 8, [93, 93, 93, 93], alone: false);
      final was = notes(at + 8)..sort();
      expect(was, hasLength(8));
      press(at, RecreateHow.exact);
      expect(notes(at + 8)..sort(), was);
    });
  });

  group('what it says', () {
    test('a part without kicks', () {
      kicks(drop(0), four);
      expect(press(0, RecreateHow.close), isNull);
      expect(
        c.status,
        'This part has no kicks. Click a purple part (a drop) in the top row, '
        'then press this again.',
      );
    });

    test('the plain bars DJs mix with', () {
      final a = _song();
      final o = ZaagOptions()..djMode = true;
      openNew(result(a, o: o, edges: DjEdges(16, 88, 104, 104).toJson()), o);
      kicks(24, four);
      c.selectRange(0, 1);
      expect(c.recreate(fallback: 0, how: RecreateHow.close), isNull);
      expect(
        c.status,
        'This is the plain start or end that DJs mix with, so it stays as it '
        'is. Pick a drop instead.',
      );
    });
  });

  group('at another tempo', () {
    // Where every melody note is, in beats, and its key over the root.
    List<String> beats() => [
      for (final n in c.edits.melody.added)
        '${kickPosOf(c.a, n.t).toStringAsFixed(4)} '
            '${(n.len / c.a.beatSec).toStringAsFixed(4)} '
            '${n.midi - c.a.key.root}',
    ];
    final fast = ZaagOptions()..targetBpm = 165;

    void record() {
      kicks(drop(0), four);
      tune(drop(0), [69, 72, 77, 72]);
      press(drop(0), RecreateHow.exact);
    }

    test('nothing moves while it stays the same', () {
      record();
      final e = jsonEncode(c.edits.toJson());
      open(result(_song(), edits: z.edits!.toJson()));
      expect(jsonEncode(c.edits.toJson()), e);
      expect(c.melodyUnheard, isFalse);
      expect(identical(c.edits.at(c.a), c.edits), isTrue);
    });

    test('the melody stays on its beats, and follows the key', () {
      record();
      final was = beats();
      final kicksWere = c.edits.kicks.toJson();
      final old = jsonDecode(jsonEncode(z.edits!.toJson())) as Map;
      for (final (bpm, root) in [(165.0, 9), (172.5, 10), (120.0, 8)]) {
        z.edits = ZaagEdits.fromJson(old);
        final a = _song(bpm: bpm, root: root);
        // The render moves them once ...
        final made = z.edits!.at(a);
        open(result(a, o: fast, edits: made.toJson()));
        // ... the editor in the same way.
        expect(beats(), was, reason: '$bpm');
        expect(c.edits.kicks.toJson(), kicksWere);
        expect(c.melodyUnheard, isFalse);
        expect(z.edits, same(c.edits));
        // (The takes too: landing again changes nothing.)
        c.changeTake(2, (t) => t.copyWith(tidy: TakeTidy.gentle));
        expect(beats(), unorderedEquals(was));
        c.undo();
        expect(beats(), was);
      }
    });

    test('a kick keeps its note where the keys end', () {
      kicks(drop(0), four, midi: 26);
      List<int> steps() => [
        for (final k in planKicksOf(c.plan, c.a))
          if (k.bar == drop(0)) _mod(k.hit.step + k.hit.rise + k.hit.shift),
      ];
      final was = steps();
      open(result(_song(bpm: 125, root: 5)));
      expect(steps(), was);
      c.changeTake(1, (t) => t.copyWith(tidy: TakeTidy.gentle));
      expect(steps(), was);
    });

    test('an edit from before is taken as it is, and known from then on', () {
      record();
      final was = beats();
      final old = jsonDecode(jsonEncode(z.edits!.toJson())) as Map
        ..remove('grid');
      z.edits = ZaagEdits.fromJson(old);
      open(result(_song()));
      expect(beats(), was);
      open(result(_song(bpm: 165), o: fast));
      expect(beats(), was);
    });

    test('a version kept at another tempo, and the render before', () {
      record();
      final was = beats();
      final kept = jsonDecode(jsonEncode(c.edits.toJson())) as Map;
      final before = result(
        _song(),
        edits: Map<String, dynamic>.from(kept)..remove('grid'),
      );
      z.edits = null;
      open(result(_song(bpm: 165), o: fast));
      c.goTo(ZaagEdits.fromJson(kept), 'Version 1');
      expect(beats(), was);
      c.undo();
      expect(c.edits.isEmpty, isTrue);
      c.restoreEditsOf(before);
      expect(beats(), was);
      c.undo();
      c.redo();
      expect(beats(), was);
    });

    test('a changed note of the remix parts keeps its change', () {
      List<RemixHit> planned(double bpm) => [
        for (var i = 0; i < 40; i++)
          RemixHit(
            (64.5 + 0.75 * i) * 60 / bpm,
            0.2,
            RemixKind.lead,
            midi: 69 + i % 5,
            bar: 16 + (0.75 * i) ~/ 4,
          ),
      ];
      open(result(_song(), notes: planned(150)));
      for (final n in [...c.melody]) {
        c.selectNote(n.key, add: true);
      }
      c.nudgeNotes(2);
      c.moveNotes(0.1);
      open(result(_song(bpm: 163), o: fast, notes: planned(163)));
      expect(c.melody, hasLength(40));
      for (final n in c.melody) {
        expect(n.hit.midi, n.planned!.midi + 2);
        expect(n.hit.t - n.planned!.t, closeTo(0.1 * 150 / 163, 1e-6));
      }
      final m = c.edits.melody;
      expect(
        m.notes.keys,
        everyElement(isIn([for (final n in c.melody) n.key])),
      );
    });

    test(
      'the file has the melody on its beats too',
      () async {
        final dir = zaagTempDir('zaag_tempo_notes_');
        final input = '${dir.path}\\song.wav';
        await encodeFile(
          _ffmpeg,
          Float32List.fromList([
            for (final v in synthSong(
              bpm: 150,
              offset: 0.2,
              sr: 44100,
              seconds: 52,
              chords: const [(9, true), (2, true), (4, true), (9, true)],
              barGain: (b) => b < 8 ? 0.3 : 1,
            )) ...[v, v],
          ]),
          44100,
          input,
        );
        final o = ZaagOptions();
        presetNamed('Uptempo')!.apply(o);
        o
          ..kickSource = KickSource.synth
          ..targetBpm = 165;
        final a = analyze(
          await decodeFile(_ffmpeg, input, sr: 22050, channels: 1),
          22050,
        );
        final edits = ZaagEdits.empty(input, a.bars ~/ 4)
            .withMelody(
              MelodyEdits(
                added: [
                  for (var b = 0; b + 1 < a.bars; b += 4)
                    AddedNote(b + 1, a.barStart(b), 2 * a.beatSec, 81, take: 1),
                ],
              ),
            )
            .at(a);
        final made = await runZaagify(
          ffmpeg: _ffmpeg,
          input: input,
          output: '${dir.path}\\fast.mp3',
          kicks: const [],
          o: o,
          edits: edits,
        );
        expect(made.editsIgnored, isFalse);
        final b = Analysis.fromJson(made.analysis!);
        expect(b.bpm, greaterThan(a.bpm * 1.03));
        final now = ZaagEdits.fromJson(made.editsJson!).melody.added;
        expect(now, isNotEmpty);
        for (final n in now) {
          expect(n.t, closeTo(b.barStart(n.id - 1), 1e-3));
          expect(n.len, closeTo(2 * b.beatSec, 1e-6));
          expect(_mod(n.midi - b.key.root), _mod(81 - a.key.root));
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: !File(_ffmpeg).existsSync(),
    );
  });
}
