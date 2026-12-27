// KRACH on a song: beats on even lines where the song is, the low on one
// note, a way of its own into every drop, another start for every song, and
// the levels the user turns still doing what they say.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_pedal.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_flavor_test.dart' show fresh, hitsOf, planOf;

const _sr = 44100;

double _db(double p) => 10 * math.log(p + 1e-12) / math.ln10;

/// Drops of [drops] bars at 170 BPM in [root] minor.
Analysis _song({
  List<int> drops = const [16, 16],
  int root = 9,
  double loud = -11,
  List<int>? chords,
}) {
  const bpm = 170.0;
  final barDb = [
    ...List.filled(8, -30.0),
    for (final n in drops) ...[
      ...List.filled(n, loud),
      ...List.filled(8, -28.0),
    ],
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: SongKey(root, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++)
        chords == null ? root : chords[b % chords.length],
    ],
    duration: beats.last,
  );
}

void main() {
  group('beats on even lines', () {
    const frame = 0.005;
    // Hits at [t], as the onsets of a song.
    Float64List onsets(List<double> t) {
      final env = Float64List((t.last / frame).ceil() + 20);
      for (final x in t) {
        final at = x / frame;
        for (var i = (at - 4).floor(); i <= at + 4; i++) {
          if (i < 0 || i >= env.length) continue;
          env[i] = math.max(env[i], 1 - (i - at).abs() / 4);
        }
      }
      return env;
    }

    double worst(List<double> t, List<double> to) {
      var m = 0.0;
      for (var i = 0; i < t.length; i++) {
        m = math.max(m, (t[i] - to[i]).abs());
      }
      return m;
    }

    test('a song made on a grid, however its tracking trembles', () {
      final r = math.Random(4);
      final song = [for (var i = 0; i < 200; i++) 0.7 + i * 0.4686];
      final tracked = [for (final x in song) x + 0.02 * (r.nextDouble() - 0.5)];
      expect(worst(tracked, song), greaterThan(0.008));
      final out = evenBeats(tracked, onsets(song), frame, 0);
      expect(worst(out, song), lessThan(0.004));
      final steps = [for (var i = 1; i < 200; i++) out[i] - out[i - 1]];
      expect(steps.reduce(math.max) - steps.reduce(math.min), lessThan(0.0015));
    });

    test('and where the tracking goes with its off-beats for a while', () {
      final song = [for (var i = 0; i < 256; i++) 0.7 + i * 0.4686];
      // Two stretches in which nothing is hit on the beats, only near them.
      double beside(int i) =>
          i > 60 && i < 100 || i > 170 && i < 200 ? 0.06 : 0;
      final tracked = [for (final (i, x) in song.indexed) x + beside(i)];
      final out = evenBeats(tracked, onsets(tracked), frame, 0);
      expect(worst(out, song), lessThan(0.006));
    });

    test('not what somebody plays by hand', () {
      // The tempo sways by some percent, over and over.
      var t = 0.7;
      final song = [
        for (var i = 0; i < 200; i++)
          t += 0.4686 * (1 + 0.04 * math.sin(2 * math.pi * i / 24)),
      ];
      final out = evenBeats(song, onsets(song), frame, 0);
      expect(worst(out, song), lessThan(0.02));
    });

    test('a song cut together: a line for each part, a jump between two', () {
      // Its parts come a little late, and then in time again.
      const late = [0.0, 0.055, 0.0, 0.05, -0.01];
      final song = [
        for (var i = 0; i < 320; i++) 0.4 + i * 0.46875 + late[i ~/ 64],
      ];
      // (The tracking glides from one to the next.)
      final tracked = smoothBeats(smoothBeats(song, w: 24), w: 24);
      expect(worst(tracked, song), greaterThan(0.02));
      final out = evenBeats(tracked, onsets(song), frame, 0);
      expect(out, hasLength(song.length));
      expect(worst(out, song), lessThan(0.006));
      final steps = [for (var i = 1; i < 320; i++) out[i] - out[i - 1]]..sort();
      // Four jumps, and everything else is one length.
      expect(steps[316] - steps[2], lessThan(0.0005));
    });

    test('nor where the tempo jumps, or a song goes slowly faster', () {
      for (final by in <double Function(int i)>[
        (i) => i < 128 ? 0.4 : 0.39,
        (i) => 0.4 * (1 - 0.0001 * i),
      ]) {
        var t = 0.7;
        final song = [for (var i = 0; i < 256; i++) t += by(i)];
        final tracked = smoothBeats(song);
        final out = evenBeats(tracked, onsets(song), frame, 0);
        expect(worst(out, song), lessThan(0.02));
      }
    });

    test('and never a beat before the song', () {
      // Cut in the middle of a beat, the first hits beside the others.
      for (final cut in [0.02, 0.12, 0.2, 0.3]) {
        final song = [for (var i = 0; i < 200; i++) i * 0.4 - cut];
        final tracked = [
          for (final (i, x) in song.indexed)
            x + (i < 12 ? (cut + 0.03) * (12 - i) / 12 : 0),
        ];
        final out = evenBeats(tracked, onsets(tracked), frame, 0);
        expect(out.first, inInclusiveRange(0, 0.4), reason: '$cut');
        expect(worst(out, song.sublist(1)), lessThan(0.006), reason: '$cut');
      }
    });
  });

  group('songs that begin in the middle of a beat', () {
    const sr = 22050;
    // A kick on every beat of [by] seconds, the first one [cut] beats before
    // the song; [late] beats beside the line at first and once more.
    Float32List audio(double by, double cut, double late, int first) {
      final r = math.Random(5);
      final x = Float32List((220 * by * sr).round());
      for (var i = 0; i < x.length; i++) {
        x[i] =
            0.004 * (r.nextDouble() - 0.5) +
            0.02 * math.sin(2 * math.pi * 220 * i / sr);
      }
      void hit(double beat, double loud) {
        final at = ((beat - cut) * by * sr).round();
        for (var i = 0; i < 4000; i++) {
          if (at + i < 0 || at + i >= x.length) continue;
          x[at + i] +=
              loud *
              math.exp(-i / 900) *
              (math.sin(2 * math.pi * 60 * i / sr) +
                  (i < 200 ? 0.5 * (r.nextDouble() - 0.5) : 0));
        }
      }

      for (var k = 0; k < 220; k++) {
        hit(k + (k < first || k > 90 && k < 130 ? late : 0), 0.6);
        hit(k + 0.5, 0.2);
      }
      return x;
    }

    test('an edit in this style reads its songs on even lines', () {
      final x = audio(0.48, 0.106, 0.258, 12);
      final a = analyzeFor(fresh(kKrachStyle), x, sr);
      expect(a.beats, analyze(x, sr, even: true).beats);
      expect(a.beats, isNot(analyze(x, sr).beats));
      expect(analyzeFor(fresh('Terror'), x, sr).beats, analyze(x, sr).beats);
    });

    late final cuts = [
      for (final (by, cut, late, first) in [
        (0.48, 0.106, 0.258, 12),
        (0.36, 0.298, 0.336, 29),
        (0.42, 0.18, 0.226, 32),
      ])
        analyze(audio(by, cut, late, first), sr, even: true),
    ];

    test('are read, with every beat inside of them', () {
      for (final a in cuts) {
        expect(a.steady, isFalse);
        expect(a.beats.first, inInclusiveRange(0, 1.5 * a.beatSec));
        expect(a.beats.last, lessThan(a.duration + a.beatSec));
        for (var i = 1; i < a.beats.length; i++) {
          expect(a.beats[i] - a.beats[i - 1], greaterThan(0.5 * a.beatSec));
        }
        expect(a.barDb.every((d) => d.isFinite), isTrue);
      }
    });

    test('alone, and as the second song of an edit', () {
      for (final b in cuts) {
        final p = planOf(fresh(kKrachStyle), on: b);
        expect(p.hits.every((h) => h.t >= 0), isTrue);
        final a = _song();
        // (Both at one tempo.)
        final second = b.scaled(a.bpm / b.bpm).phraseAligned();
        Float32List quiet(Analysis x) =>
            Float32List(2 * (x.duration * 8000).round());
        final f = backToBack(
          aMusic: quiet(a),
          a: a,
          aCut: (from: 0, to: 24),
          aBlocks: List.filled(a.bars ~/ 4, true),
          bMusic: quiet(second),
          b: second,
          bCut: (from: 0, to: 16),
          bBlocks: List.filled(second.bars ~/ 4, true),
          sr: 8000,
          p: 0,
        );
        expect(f.a.beats.first, greaterThanOrEqualTo(0));
        for (var i = 1; i < f.a.beats.length; i++) {
          expect(f.a.beats[i], greaterThan(f.a.beats[i - 1]));
        }
        expect(planOf(fresh(kKrachStyle), on: f.a).hits, isNotEmpty);
      }
    });
  });

  group('the low note', () {
    test('is deep in every key', () {
      for (var pc = 0; pc < 12; pc++) {
        final n = pedalNote(pc);
        expect(n, inInclusiveRange(kPedalFrom, kPedalTo));
        expect([0, 7], contains((n - pc + 12) % 12), reason: '$pc');
      }
    });

    test('of a song in A is its fifth, and leaves it where that rubs', () {
      // Am, F, C and Dm, four bars each.
      final a = _song(
        chords: [
          for (final r in [9, 5, 0, 2]) ...List.filled(4, r),
        ],
      );
      final steps = pedalSteps(
        a,
        0,
        32,
        (b) => (a.barRoots[b] - a.key.root + 18) % 12 - 6,
      );
      for (final (b, step) in steps.indexed) {
        final pc = (a.key.root + step + 12) % 12;
        expect(pc, inInclusiveRange(kPedalFrom, kPedalTo));
        // Never a half step or a tritone beside the chord.
        expect([1, 6, 11], isNot(contains((pc - a.barRoots[b] + 12) % 12)));
      }
      expect((a.key.root + steps.first + 12) % 12, 4);
    });

    test('is the same for two bars or more', () {
      // Chords that change on every bar, and never fit the home.
      final a = _song(chords: const [10, 3, 5, 0, 8, 7]);
      final steps = pedalSteps(
        a,
        8,
        24,
        (b) => (a.barRoots[b] - a.key.root + 18) % 12 - 6,
      );
      expect(steps, hasLength(16));
      for (var b = 0; b < 16; b += 2) {
        expect(steps[b], steps[b + 1]);
      }
      expect(
        [
          for (var b = 2; b < 16; b += 2)
            if (steps[b] != steps[b - 2]) b,
        ].length,
        lessThan(4),
      );
    });
  });

  test('the editor knows the note the kicks play, a melody the chords', () {
    final a = _song(chords: const [9, 5, 0, 7]);
    final p = planOf(fresh(kKrachStyle), on: a);
    for (final s in p.kickSections) {
      for (final h in hitsOf(p, s)) {
        final bar = (h.t / (4 * a.beatSec) + 1e-4).floor();
        expect(p.barNotes[bar], (9 + h.step + 12) % 12);
      }
    }
    expect(p.barChords.toSet(), hasLength(greaterThan(2)));
    final other = planOf(fresh('Terror'), on: a);
    expect(other.barChords, other.barNotes);
  });

  group('the way into a drop', () {
    test('another one every time', () {
      for (var seed = 0; seed < 300; seed += 7) {
        final ways = [for (var n = 0; n < 4; n++) WayIn.of(seed, n)];
        expect(ways.toSet(), hasLength(4), reason: '$seed');
        expect(WayIn.of(seed, 4), isNot(ways.last));
      }
    });

    test('the kicks never leave it empty', () {
      final a = _song(drops: const [16, 16, 16, 16]);
      final shapes = <String>{};
      for (var take = 1; take <= 4; take++) {
        final p = planOf(fresh(kKrachStyle), take: take, on: a);
        final k = p.kickBeat;
        for (final s in p.kickSections) {
          final from = s.start - 4 * k;
          final before = [
            for (final h in p.hits)
              if (h.t + h.maxLen > from && h.t < s.start - 1e-3) h,
          ];
          var till = from, hole = 0.0;
          for (final h in before) {
            hole = math.max(hole, h.t - till);
            till = math.max(till, h.t + h.maxLen);
          }
          hole = math.max(hole, s.start - till);
          expect(hole / k, lessThan(0.5), reason: '$take at ${s.start}');
          shapes.add(
            [
              for (final h in before)
                if (h.t > s.start - 2.1 * k)
                  ((s.start - h.t) / k).toStringAsFixed(1),
            ].join(' '),
          );
        }
      }
      expect(shapes.length, greaterThan(2));
    });
  });

  test('every song starts in its own way, and no drop like the one before', () {
    String start(ZaagPlan p, Section s) => [
      for (final h in hitsOf(p, s))
        if (h.t < s.start + 32 * p.kickBeat)
          '${h.bank}@${((h.t - s.start) / p.kickBeat).toStringAsFixed(2)}',
    ].join(' ');
    final first = <String>{};
    for (final (root, loud) in [(9, -11.0), (4, -9.0), (0, -13.0), (7, -8.0)]) {
      final p = planOf(
        fresh(kKrachStyle)..kickFlavor = 'krach_wall_first',
        on: _song(root: root, loud: loud, drops: const [16, 16, 16]),
      );
      final all = [for (final s in p.kickSections) start(p, s)];
      for (var i = 1; i < all.length; i++) {
        expect(all[i], isNot(all[i - 1]), reason: '$root');
      }
      first.add(all.first);
    }
    expect(first.length, greaterThan(1));
  });

  group('the levels of the user', () {
    final a = _song();
    final n = (a.duration * _sr).round();
    final r = math.Random(3);
    final music = Float32List.fromList([
      for (var i = 0; i < 2 * n; i++) 0.08 * (2 * r.nextDouble() - 1),
    ]);
    final kick = Float32List(2 * _sr ~/ 2);
    for (var i = 0; i < kick.length ~/ 2; i++) {
      kick[2 * i] = kick[2 * i + 1] =
          0.89 * math.sin(2 * math.pi * 50 * i / _sr);
    }

    /// The level of 50 Hz in each drop, dB, and how hard they were pressed.
    (List<double>, double) low({
      void Function(ZaagOptions o)? set,
      List<int> parts = const [],
    }) {
      final o = fresh(kKrachStyle)..kickFlavor = 'krach_wall_first';
      set?.call(o);
      var edits = ZaagEdits.empty('song', blockStarts(a).length);
      final plain = planOf(o, on: a);
      for (final (i, db) in parts.indexed) {
        final s = plain.kickSections[i];
        final starts = blockStarts(a);
        edits = ZaagEdits(
          input: 'song',
          blocks: starts.length,
          parts: {
            ...edits.parts,
            for (final (b, t) in starts.indexed)
              if (t > s.start - 0.1 && t < s.end - 0.1)
                b: BlockEdit(kickDb: db),
          },
        );
      }
      final p = planOf(o, on: a, edits: edits);
      final x = Float32List.fromList(music);
      final stats = renderZaag(x, _sr, p, (_) => kick, o);
      expect(x.fold(0.0, (m, v) => math.max(m, v.abs())), lessThan(1));
      return (
        [
          for (final s in p.kickSections)
            () {
              var e = 0.0;
              const w = _sr ~/ 25; // two waves of it
              final from = (s.start * _sr).round(), to = (s.end * _sr).round();
              for (var i = from; i + w <= to; i += w) {
                var c = 0.0, q = 0.0;
                for (var j = i; j < i + w; j++) {
                  final at = 2 * math.pi * 50 * j / _sr;
                  c += x[2 * j] * math.cos(at);
                  q += x[2 * j] * math.sin(at);
                }
                e += (c * c + q * q) / w / w;
              }
              return _db(e * w / (to - from));
            }(),
        ],
        stats.pressDb,
      );
    }

    test('one drop up or down, and the other one stays', () {
      final plain = low();
      expect(plain.$2, greaterThan(0));
      final down = low(parts: const [-9]), up = low(parts: const [6]);
      expect(down.$1[0], lessThan(plain.$1[0] - 3));
      expect(up.$1[0], greaterThan(plain.$1[0] + 0.5));
      expect(down.$1[1], closeTo(plain.$1[1], 0.6));
      expect(up.$1[1], closeTo(plain.$1[1], 0.6));
    });

    test('all of the kicks: their level and their power', () {
      final less = low(set: (o) => o.kickDb -= 4), plain = low();
      final more = low(set: (o) => o.kickDb += 4);
      expect(less.$1[0], lessThan(plain.$1[0] - 0.7));
      expect(more.$1[0], greaterThan(plain.$1[0] + 0.3));
      final soft = low(set: (o) => o.power = KickPower.soft);
      final full = low(set: (o) => o.power = KickPower.max);
      expect(full.$1[0], greaterThan(soft.$1[0] + 0.7));
    });
  });

  test('a drop of four bars alone is pressed as well', () {
    final a = _song(drops: const [4]);
    const edits = ZaagEdits(
      input: 'song',
      blocks: 5,
      parts: {2: BlockEdit(kicks: true)},
    );
    final p = planOf(fresh(kKrachStyle), on: a, edits: edits);
    expect(p.kickSections, hasLength(1));
    final x = Float32List.fromList([
      for (var i = 0; i < 2 * (a.duration * _sr).round(); i++)
        0.05 * math.sin(i / 9),
    ]);
    final kick = Float32List.fromList([
      for (var i = 0; i < _sr ~/ 2; i++)
        for (var c = 0; c < 2; c++) 0.8 * math.sin(2 * math.pi * 50 * i / _sr),
    ]);
    final stats = renderZaag(x, _sr, p, (_) => kick, fresh(kKrachStyle));
    expect(stats.pressDb, greaterThan(0));
  });

  test('how hard it was pressed is kept with the result', () {
    final map = zaagResultToMap(
      ZaagResult(
        output: 'out.mp3',
        songBpm: 170,
        kickBpm: 170,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick',
        kickSemitones: 0,
        sections: 1,
        drops: 1,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0, pressDb: 7.5),
      ),
    );
    expect(zaagResultFromMap(map).stats.pressDb, 7.5);
  });

  test('the bridge between two songs is eight bars, one song has none', () {
    const two = DjEdges(32, 100, 132, 108, blocks: [true], songB: 60);
    expect(
      [
        for (var b = 0; b < 140; b++)
          if (two.bridge(b)) b,
      ],
      [for (var b = 56; b < 64; b++) b],
    );
    const one = DjEdges(32, 100, 132, 108);
    const over = DjEdges(32, 100, 132, 108, blocks: [true], songB: 0);
    for (var b = 0; b < 140; b++) {
      expect(one.bridge(b) || over.bridge(b), isFalse);
    }
  });
}
