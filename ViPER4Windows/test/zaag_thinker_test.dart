import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_recut.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_song_fx.dart';
import 'package:viper4windows/services/zaag/zaag_song_map.dart';
import 'package:viper4windows/services/zaag/zaag_thinker.dart';

const _sr = 22050;
const _beat = 0.5;

/// A song whose parts do not start on every fourth bar: a quiet intro of 10
/// bars, a drop of 16, a break of 8, a build of 8, a drop of 16 and an ending
/// of 8.
const _parts = [
  (0, 10, 'intro'),
  (10, 26, 'drop'),
  (26, 34, 'break'),
  (34, 42, 'build'),
  (42, 58, 'drop'),
  (58, 66, 'outro'),
];

Float32List _song() {
  final n = (66 * 4 * _beat * _sr).round();
  final x = Float32List(n);
  final rnd = math.Random(1);
  for (final (from, to, kind) in _parts) {
    for (var b = from; b < to; b++) {
      final root = [55.0, 65.4, 49.0, 58.3][b % 4];
      for (var q = 0; q < 16; q++) {
        final at = ((b * 4 + q / 4) * _beat * _sr).round();
        for (var i = 0; i < _beat / 4 * _sr && at + i < n; i++) {
          final t = i / _sr, u = (at + i) / _sr;
          double tone(double hz) => math.sin(2 * math.pi * hz * u);
          x[at + i] += switch (kind) {
            'drop' =>
              0.25 * tone(root) +
                  0.12 * (tone(root * 4) + tone(root * 6) + tone(root * 8)) +
                  0.10 * tone(root * 32) +
                  (q % 4 == 0 ? 0.5 * math.exp(-t * 20) * tone(60) : 0) +
                  0.12 * math.exp(-t * 60) * (rnd.nextDouble() - 0.5),
            'build' =>
              (0.03 + 0.05 * (b - from) / 8) *
                  (tone(root * 4) + tone(root * 8) + (rnd.nextDouble() - 0.5)),
            _ => 0.03 * (tone(root * 4) + tone(root * 6)),
          };
        }
      }
    }
  }
  return x;
}

Analysis _analysis([int bars = 66]) => Analysis(
  bpm: 120,
  beats: [for (var i = 0; i < 4 * bars; i++) i * _beat],
  downbeat: 0,
  key: SongKey(9, true, 1),
  barDb: [
    for (var b = 0; b < bars; b++)
      _parts.any((p) => p.$3 == 'drop' && b >= p.$1 && b < p.$2) ? -9 : -24,
  ],
  duration: bars * 4 * _beat,
);

void main() {
  final mono = _song();
  final a = _analysis();
  final map = SongMap.of(mono, _sr, a);
  final straight = StraightSong.of(map);
  const size = (intro: 4, drop: 8, minDrop: 2, breakLen: 2);

  test('the map finds the parts where the song has them', () {
    final starts = [for (final p in map.parts) p.from];
    for (final b in [10, 26, 42, 58]) {
      expect(starts, contains(b), reason: 'a part starts at bar $b: $starts');
    }
    expect(map.level[12], greaterThan(map.level[28] + 6));
  });

  test('every part of the straightened song is whole blocks of 4 bars', () {
    for (final p in straight.map.parts.take(straight.map.parts.length - 1)) {
      expect(p.from % 4, 0);
    }
    expect(straight.bars.every((b) => b >= 0 && b < a.bars), isTrue);
  });

  test(
    'the thinker drops where the song does, and rests where it is quiet',
    () {
      final plans = thinkPlans(
        straight.map,
        size: size,
        barSec: 4 * _beat,
        remix: false,
      );
      expect(plans, isNotEmpty);
      final cut = SongCut.from(plans.first, straight, map);
      final drops = cut.pieces.where((p) => p.role == PieceRole.drop);
      expect([for (final d in drops) d.ranges.first.from], [10, 42]);
      for (final p in cut.pieces) {
        for (final r in p.ranges) {
          for (var b = r.from; b < r.to; b++) {
            expect(
              p.role == PieceRole.drop,
              map.level[b] > -6,
              reason: 'bar $b',
            );
          }
        }
      }
    },
  );

  test('a remix plan is sound for every take, and they are not all one', () {
    final codes = <String>{};
    for (var seed = 0; seed < 12; seed++) {
      final p = thinkPlans(
        straight.map,
        size: size,
        barSec: 4 * _beat,
        remix: true,
        seed: seed,
        loose: 0.6,
      ).first;
      expect(p.pieces.first.role, PieceRole.intro);
      expect(p.pieces.last.role, PieceRole.outro);
      expect(p.pieces.where((x) => x.kicks).length, greaterThanOrEqualTo(2));
      // It goes back in the song somewhere, or it would be no remix.
      expect([
        for (var i = 1; i < p.pieces.length; i++)
          p.pieces[i].from < p.pieces[i - 1].to,
      ], contains(true));
      for (final x in p.pieces.where((x) => x.kicks)) {
        expect(x.bars % 4, 0);
        expect(straight.map.meanLevel(x.from, x.to), greaterThan(-6));
      }
      codes.add('${p.pieces}');
    }
    expect(codes.length, greaterThan(1));
  });

  // The same song with someone singing where [line] says, by the bar.
  SongMap sung(double Function(double bar) line, [List<SongPart>? parts]) =>
      SongMap(
        bars: map.bars,
        beatBands: map.beatBands,
        level: map.level,
        low: map.low,
        step: map.step,
        lift: map.lift,
        voice: [for (var b = 0; b < map.bars; b++) line(b + 0.5)],
        sung: [for (var q = 0; q < 16 * map.bars; q++) line((q + 0.5) / 16)],
        parts: parts ?? map.parts,
        sure: 1,
      );

  test('a quiet part never comes in halfway through a sung line', () {
    // A line from 3 beats before bar 30 on: the cut goes to its start.
    var m = sung((b) => b > 29.25 && b < 33 ? 1 : 0);
    var c = cutBefore(m, 26, 30, calm: true);
    expect(c.early, 12);
    expect(c.soft, 0);
    expect(c.sung, lessThan(0.3));
    // One that has been going on for bars: the voice fades in.
    m = sung((b) => b > 27 && b < 33 ? 1 : 0);
    c = cutBefore(m, 26, 30, calm: true);
    expect(c.soft, greaterThan(0));
    expect(c.sung, greaterThan(0.5));
    // Under kicks it is not worth more than a beat and a half.
    expect(cutBefore(m, 26, 30).soft, 0);
    expect(cutBefore(m, 26, 30).early, lessThanOrEqualTo(6));
  });

  test('a long drop stops for a short break where that is asked for', () {
    // Two loud parts of 40 bars, each between quiet ones.
    const parts = [
      SongPart(0, 8, level: -14, role: PartRole.intro),
      SongPart(8, 48, lift: 12, hook: 0.8, kind: 1, role: PartRole.drop),
      SongPart(48, 56, level: -12, lift: -12, role: PartRole.quiet),
      SongPart(56, 96, lift: 12, hook: 0.9, kind: 1, role: PartRole.drop),
      SongPart(96, 104, level: -14, lift: -12, role: PartRole.outro),
    ];
    SongPart at(int b) => parts.lastWhere((p) => p.from <= b);
    List<double> bars(double Function(int b) of) => [
      for (var b = 0; b < 104; b++) of(b),
    ];
    final song = SongMap(
      bars: 104,
      beatBands: const [],
      level: bars((b) => at(b).level),
      low: bars((b) => at(b).level),
      step: bars((b) => at(b).from == b ? 12 : 0),
      lift: bars((b) => at(b).from == b ? at(b).lift : 0),
      voice: bars((_) => 0),
      sung: List.filled(16 * 104, 0),
      parts: parts,
      sure: 1,
    );
    SongPlan plan(bool breathers) => thinkPlans(
      song,
      size: (intro: 2, drop: 10, minDrop: 2, breakLen: 2),
      barSec: 1.2,
      remix: false,
      breathers: breathers,
    ).first;
    final before = plan(false), after = plan(true);
    printOnFailure('$before\n$after');
    expect(before.pieces.any((p) => p.kicks && p.bars >= 24), isTrue);
    expect(after.pieces.any((p) => p.kicks && p.bars > 28), isFalse);
    // The same bars of the song, in the same order: only the kicks stop.
    expect(after.stretches, before.stretches);
    var breaks = 0;
    for (final p in after.pieces) {
      if (p.role != PieceRole.breakdown) continue;
      for (final d in before.pieces) {
        if (!d.kicks || p.from < d.from || p.to > d.to) continue;
        breaks++;
        expect(p.bars, 4);
        expect(p.from - d.from, greaterThanOrEqualTo(12));
        expect(d.to - p.to, greaterThanOrEqualTo(8));
      }
    }
    expect(breaks, greaterThan(0));
  });

  test('the ending only ends, and a build belongs to its break', () {
    for (var seed = 0; seed < 12; seed++) {
      for (final remix in [false, true]) {
        final p = thinkPlans(
          straight.map,
          size: size,
          barSec: 4 * _beat,
          remix: remix,
          seed: seed,
          loose: 0.6,
        ).first.pieces;
        for (var i = 0; i < p.length; i++) {
          if (p[i].kicks || p[i].role == PieceRole.outro) continue;
          expect(p[i].to, lessThanOrEqualTo(endingOf(straight.map)));
          if (p[i].role == PieceRole.build) expect(p[i].from, p[i - 1].to);
        }
      }
    }
  });

  test('odd quiet bars go where nobody sings', () {
    const quiet = PartRole.quiet;
    final parts = [
      const SongPart(0, 10, level: -15, role: quiet),
      const SongPart(10, 26, role: PartRole.drop),
      const SongPart(26, 42, level: -15, role: quiet),
      const SongPart(42, 58, role: PartRole.drop),
      const SongPart(58, 60, level: -15, role: quiet),
      const SongPart(60, 66, level: -20, role: PartRole.outro),
    ];
    // Nobody sings in bars 4 and 5 only: those go.
    final s = StraightSong.of(sung((b) => b < 4 || b > 6 ? 1 : 0, parts));
    expect(s.bars.take(8), [0, 1, 2, 3, 6, 7, 8, 9]);
    expect(s.map.twice, isEmpty);
    // (The two bars before the ending are part of it.)
    expect(s.map.parts.last.bars, 8);
    expect(s.bars.sublist(s.bars.length - 8), [
      for (var b = 58; b < 66; b++) b,
    ]);
  });

  test('a soft way in is saved with the cut, and heard', () {
    const code = 'i0-8 d10-26 b3^8~28-34 d42-58';
    final cut = SongCut.of(code)!;
    expect(cut.code, code);
    expect(cut.stretches[2].soft, 8);
    const sr = 48000;
    final n = (66 * 4 * _beat * sr).round();
    final st = Float32List(2 * n);
    // (Silent before bar 27, a tone from there on.)
    for (var i = (27 * 4 * _beat * sr).round(); i < n; i++) {
      st[2 * i] = st[2 * i + 1] = 0.3 * math.sin(2 * math.pi * 220 * i / sr);
    }
    final r = recutSong(st, sr, a, cut);
    final at = r.a.barStart(24) - 3 * _beat / 4;
    double top(double from, double to) {
      var x = 0.0;
      for (var i = (from * sr).round(); i < (to * sr).round(); i++) {
        x = math.max(x, r.music[2 * i].abs());
      }
      return x;
    }

    expect(top(at, at + 0.1), lessThan(0.03));
    expect(top(at + 1.1, at + 1.5), greaterThan(0.28));
  });

  test('a cut reads back from its code, and nonsense does not', () {
    const code = 'i2-18 u18-26 d26-42 b2~42-54 o84-90+88-93';
    final c = SongCut.of(code)!;
    expect(c.code, code);
    expect(c.bars, 16 + 8 + 16 + 12 + 6 + 5);
    expect(c.fits(93), isTrue);
    expect(c.fits(92), isFalse);
    expect(c.roles.length, c.bars);
    expect(c.shape!.length, c.bars ~/ 4);
    expect(c.mixed, isFalse);
    expect(c.note, 'Song parts: 1 drop where the song has them');
    expect(SongCut.of('i0-8 d40-56 b8-16 d24-40')!.mixed, isTrue);
    for (final bad in ['', 'z2-9', 'i9-2', 'i2', 'i2-8  d8-16', 'd-4-8', 7]) {
      expect(SongCut.of(bad), isNull, reason: '$bad');
    }
  });

  test('the recut song keeps its beat, and has no holes or clicks', () {
    const sr = 48000;
    final n = (66 * 4 * _beat * sr).round();
    final st = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      st[2 * i] = st[2 * i + 1] = 0.3 * math.sin(2 * math.pi * 220 * i / sr);
    }
    final cut = SongCut.of('i0-8 d10-26 b28-32 d42-58 o58-66')!;
    final r = recutSong(st, sr, a, cut);
    expect(r.a.bars, cut.bars);
    expect(r.a.cut, cut.code);
    for (var i = 1; i < r.a.beats.length; i++) {
      expect(r.a.beats[i] - r.a.beats[i - 1], closeTo(_beat, 1e-6));
    }
    expect(r.music.length / 2 / sr, closeTo(r.a.duration, 0.001));
    var step = 0.0;
    for (var i = 1; i < r.music.length ~/ 2; i++) {
      step = math.max(step, (r.music[2 * i] - r.music[2 * i - 2]).abs());
    }
    // (The sine itself steps by 0.0086; with its echo a little more.)
    expect(step, lessThan(0.02));
    for (var s = 0.0; s < r.a.duration - 0.2; s += 0.1) {
      var top = 0.0;
      for (var i = (s * sr).round(); i < ((s + 0.1) * sr).round(); i++) {
        top = math.max(top, r.music[2 * i].abs());
      }
      expect(top, greaterThan(0.15), reason: 'at $s s');
    }
  });

  test('the kicks go by the cut: drops full, breaks free of them', () {
    final cut = SongCut.of('i0-8 d10-26 b26-34 u34-42 d42-58 o58-66')!;
    final st = Float32List(2 * (66 * 4 * _beat * 48000).round());
    final r = recutSong(st, 48000, a, cut);
    for (final s in zaagPresets) {
      final style = s.name;
      final o = ZaagOptions();
      s.apply(o);
      o.shape = SongShape.song;
      final tp = tempoPlanFor(r.a.bpm, o);
      final b = r.a.scaled(tp.speed);
      final p = planKicks(b, tp.kickRatio, o, take: 1);
      final roles = cut.roles;
      var kicks = 0;
      for (var bar = 0; bar < b.bars; bar++) {
        final t0 = b.barStart(bar) - 0.02;
        final n = p.hits
            .where((h) => h.t >= t0 && h.t < t0 + 4 * b.beatSec)
            .length;
        if (roles[bar] == PieceRole.breakdown) {
          // (A drop may end on one last kick on the line.)
          final after = roles[bar - 1] == PieceRole.drop;
          expect(
            n,
            lessThanOrEqualTo(after ? 1 : 0),
            reason: '$style bar $bar',
          );
        }
        if (roles[bar] == PieceRole.drop) {
          kicks += n;
        }
      }
      expect(kicks, greaterThan(32), reason: style);
      expect(p.kickSections.length, 2, reason: style);
    }
  });

  test('silence, noise and a one-part song still give an edit', () {
    final n = mono.length, rnd = math.Random(3);
    final o = ZaagOptions()..shape = SongShape.remix;
    for (final x in [
      Float32List(n),
      Float32List.fromList([for (var i = 0; i < n; i++) rnd.nextDouble() - .5]),
      Float32List.sublistView(mono, 0, n ~/ 3),
    ]) {
      final st = Float32List(2 * x.length);
      for (var i = 0; i < x.length; i++) {
        st[2 * i] = st[2 * i + 1] = x[i];
      }
      final cut = cutFor(o, x, _sr, a, st, 1);
      expect(cut == null || cut.fits(a.bars), isTrue);
      if (cut == null) continue;
      final r = recutSong(st, _sr, a, cut);
      expect(r.music.every((v) => v.isFinite), isTrue);
    }
  });

  test('settings and edits remember the song parts', () {
    final o = ZaagOptions()..shape = SongShape.remix;
    expect(ZaagOptions.fromJson(o.toJson()).shape, SongShape.remix);
    // One from before: as it was.
    final old = o.toJson()..remove('shape');
    expect(ZaagOptions.fromJson(old).shape, SongShape.classic);

    final e = ZaagEdits.empty('x', 12, 'i0-8 d8-24');
    expect(e.fits('x', 12, 'i0-8 d8-24'), isTrue);
    expect(e.fits('x', 12), isFalse);
  });

  test('a far away break comes up, and nothing gets over the top', () {
    const sr = 48000;
    final x = Float32List(2 * 30 * sr);
    for (var i = 0; i < 30 * sr; i++) {
      final g = i < 10 * sr || i >= 20 * sr ? 0.8 : 0.12;
      x[2 * i] = x[2 * i + 1] = g * math.sin(2 * math.pi * 200 * i / sr);
    }
    final bed = Float32List.fromList(x);
    final ups = liftBreaks(
      x,
      sr,
      30 * sr,
      const [Section(0, 10), Section(20, 30)],
      also: [bed],
    );
    expect(ups.single, inInclusiveRange(6, 8));
    final db = loudnessDb(x, sr, 30 * sr, step: 1);
    expect(db[14], greaterThan(-19));
    expect(db[5], closeTo(20 * math.log(0.8 / math.sqrt2) / math.ln10, 0.1));
    expect(x.reduce(math.max), lessThan(0.9));
    expect(bed, x);
  });

  test('a swell ends on its drop and leaves the rest alone', () {
    const sr = 48000;
    final x = Float32List(2 * 12 * sr);
    for (var i = 6 * sr; i < 12 * sr; i++) {
      x[2 * i] = x[2 * i + 1] = 0.3 * math.sin(2 * math.pi * 880 * i / sr);
    }
    final was = Float32List.fromList(x);
    addSwells(x, sr, [(drop: 6.0, sec: 4.0)], beat: 0.4);
    expect(x.sublist(0, 4 * sr), was.sublist(0, 4 * sr));
    expect(x.sublist(12 * sr), was.sublist(12 * sr));
    double rms(double from, double to) {
      var p = 0.0;
      final i0 = (from * sr).round(), i1 = (to * sr).round();
      for (var i = i0; i < i1; i++) {
        p += x[2 * i] * x[2 * i];
      }
      return math.sqrt(p / (i1 - i0));
    }

    expect(rms(5.4, 5.9), greaterThan(4 * rms(3, 3.5)));
    expect(rms(5.4, 5.9), lessThan(0.3 / math.sqrt2));
  });

  test('a drummer is a little late, never early, and always the same', () {
    var late = 0.0, sum = 0.0;
    for (var i = 0; i < 400; i++) {
      final h = PercHit(i * 0.125, 1, PercVoice.closedHat);
      final (t, db) = percHand(h);
      expect(percHand(h), (t, db));
      expect(t, inInclusiveRange(0, 0.007));
      expect(db.abs(), lessThanOrEqualTo(1.8));
      late = math.max(late, t);
      sum += db;
    }
    expect(late, greaterThan(0.003));
    expect((sum / 400).abs(), lessThan(0.15));
  });
}
