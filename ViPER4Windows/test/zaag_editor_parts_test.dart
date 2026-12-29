// Moving, doubling, taking out and splitting the parts of the song in the
// editor: the timeline shows the new order at once, every change goes along,
// Undo brings all of it back, and a Remake keeps the order.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_recut.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';
import 'package:viper4windows/services/zaag/zaag_versions.dart';

import 'zaag_plan_checks.dart';
import 'zaag_studio_fixture.dart';
import 'zaag_test.dart' show synthSong;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';

const _styles = [
  'Hard', 'Uptempo', 'Terror', 'Frenchcore', 'Hardstyle', 'KRACH', //
  'Industrial', 'Zaagahton', 'Mix up',
];

String _json(ZaagEditorController c) => jsonEncode(c.edits.toJson());

List<Part> _drops(ZaagEditorController c) => [
  for (final p in c.parts)
    if (p.kicks) p,
];

/// Everything of the user's in block [b], places counted from its start.
String _block(ZaagEditorController c, int b) {
  final e = c.edits, at = 16.0 * b;
  String r(double x) => x.toStringAsFixed(2);
  bool here(double pos) => pos >= at - 0.05 && pos < at + 15.95;
  final kicks = [
    for (final k in e.kicks.hits.values)
      if (k.block == b)
        '${r(k.pos - at)} ${k.mark.name} ${k.deleted} ${k.semi} ${k.gen} '
            '${jsonEncode(k.snap?.toJson())} '
            '${k.from == null ? '' : r(k.from! - at)}',
  ];
  final notes = [
    for (final n in e.melody.added)
      if (here(kickPosOf(c.a, n.t)))
        '${r(kickPosOf(c.a, n.t) - at)} ${n.midi} ${n.kind.name}',
  ]..sort();
  final played = [
    for (final t in e.takes)
      for (final n in t.notes)
        if (here(n.pos)) '${r(n.pos - at)} ${n.midi}',
  ]..sort();
  return [
    jsonEncode(e.parts[b]?.toJson()),
    kicks,
    notes,
    played,
    [
      for (var q = 0; q < 4; q++)
        '${e.kicks.owned.contains(4 * b + q)}'
            '${e.kicks.played.contains(4 * b + q)}'
            '${e.melody.ownBars.contains(4 * b + q)}',
    ],
    e.melody.blocks[b],
  ].join('|');
}

/// What the kicks of block [b] play, from its start.
String _plays(ZaagEditorController c, int b) => [
  for (final k in c.kicks)
    if (k.block == b)
      '${k.tick - 16 * kTicksPerBeat * b}:${k.rel}:'
          '${jsonEncode(KickSnap.of(k.planned).toJson())}',
].join(' ');

/// The note of every bar's first kick in block [b].
List<int> _notes(ZaagEditorController c, int b) => [
  for (final k in c.kicks)
    if (k.block == b && k.pos % 4 < 0.1) k.planned.step,
];

/// Changes of every kind, from the dice of [r].
void _change(ZaagEditorController c, math.Random r) {
  final drops = _drops(c);
  final p = drops[r.nextInt(drops.length)];
  c.selectPartAt(p.from);
  switch (r.nextInt(7)) {
    case 0:
      c.setPartFills(Fills.values[r.nextInt(Fills.values.length)]);
    case 1:
      c.setStop(PartStop.values[r.nextInt(PartStop.values.length)]);
    case 2:
      final k = c.kicks[r.nextInt(c.kicks.length)];
      c.selectKick(k.tick);
      c.deleteKicks();
    case 3:
      final k = c.kicks[r.nextInt(c.kicks.length)];
      c.selectKick(k.tick);
      c.moveKicks(0.25, 2);
    case 4:
      c.addKickAt(c.blockStart(p.from) + 0.3 + r.nextInt(20) * 0.1);
    case 5:
      c.addNote(c.blockStart(r.nextInt(c.blocks - 1)) + 0.5, 72);
    case 6:
      c.regenerate(fallback: p.from);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = studioService();

  test('a break left over at the end: the song ends with its last drop', () {
    for (final style in ['Uptempo', 'Terror', 'Hardstyle']) {
      final o = preset(style, randomize: Randomize.some)
        ..ending = Ending.natural;
      final c = studio(z, style, options: o);
      List<String> labels() => [for (final p in c.parts) p.label];
      final was = _json(c), shown = labels();
      // A real outro stays as it is.
      expect(shown.last, 'Outro', reason: style);
      c.movePart(_drops(c).last, 0);
      expect(c.ending, Ending.natural, reason: style);
      c.undo();
      expect(_json(c), was, reason: style);
      // Without it, moving the last drop leaves the break before it behind.
      c.removePart(c.parts.last);
      expect(c.parts.last.kicks, isTrue, reason: style);
      expect(c.ending, Ending.natural, reason: style);
      c.movePart(_drops(c).last, 0);
      expect(c.ending, Ending.lastKick, reason: style);
      expect(c.status, contains('ends with its last drop'));
      expect(labels().last, 'Cut (ending)', reason: style);
      expect(
        c.plan.endTime,
        closeTo(c.blockStart(c.parts.last.from), 0.1),
        reason: style,
      );
      expect(c.kicks.last.hit.t, closeTo(c.plan.endTime!, 0.1));
      // A break the user puts there plays to its end.
      final rest = c.parts.firstWhere((p) => !p.kicks);
      c.movePart(rest, c.parts.length);
      expect(c.ending, Ending.natural, reason: style);
      expect(labels().last, 'Outro', reason: style);
      expect(labels(), isNot(contains('Cut (ending)')), reason: style);
      c.undo();
      expect(c.ending, Ending.lastKick, reason: style);
      c.undo();
      c.undo();
      expect(_json(c), was, reason: style);
      expect(labels(), shown, reason: style);
    }
  });

  test('the volumes go along with their parts', () {
    final c = studio(z, 'Terror');
    c.setTrackDb(MixTrack.melody, -3);
    c.setTrackCurve(MixTrack.kicks, const [
      (0, 0), (100, -12), (300, 6), (300, -60), (420, 3), //
    ]);
    c.setTrackCurve(MixTrack.song, const [(10, -5)]);
    final was = c.edits.mix, made = c.a;
    double beatOf(Analysis a, double t) => kickPosOf(a, t);
    void check(String why) {
      final now = c.edits.mix;
      expect(now.of(MixTrack.melody).db, -3, reason: why);
      expect(now.of(MixTrack.song), was.of(MixTrack.song), reason: why);
      for (var b = 0; b < c.blocks; b++) {
        for (final at in [0.3, 4.0, 11.7, 15.7]) {
          final pos = 16.0 * b + at;
          final from = beatOf(made, c.fileTimeOf(kickTimeOf(c.a, pos)));
          expect(
            now.of(MixTrack.kicks).curveAt(pos),
            closeTo(was.of(MixTrack.kicks).curveAt(from), 0.2),
            reason: '$why, block $b, beat $at',
          );
        }
      }
    }

    c.movePart(_drops(c).last, 0);
    check('the last drop first');
    c.duplicatePart(c.parts[2]);
    check('one twice');
    c.removePart(c.parts[1]);
    check('one out');
    final json = c.edits.toJson();
    expect(ZaagEdits.fromJson(json).mix, c.edits.mix);
    c.undo();
    c.undo();
    c.undo();
    expect(c.edits.mix, was);
  });

  test('moved parts are heard in their new order at once', () {
    final c = studio(z, 'Terror');
    // Every second of the file sounds like its own number.
    const sr = 1000;
    final file = Float32List(2 * (c.a.duration * sr).floor());
    for (var i = 0; i < file.length; i++) {
      file[i] = (i ~/ 2) / sr;
    }
    expect(c.inShownOrder(file, sr), same(file));
    void check(String why) {
      final heard = c.inShownOrder(file, sr);
      expect(heard.length ~/ 2, closeTo(c.a.duration * sr, 1), reason: why);
      final joins = [for (var b = 0; b < c.blocks; b++) c.blockStart(b)];
      for (var t = 0.0; t < c.a.duration - 1.2; t += 0.37) {
        // (Not in the few milliseconds of a fade.)
        if (joins.any((j) => t > j - 0.01 && t < j + 0.02)) continue;
        expect(
          heard[2 * (t * sr).round()],
          closeTo(c.fileTimeOf(t), 0.02),
          reason: '$why, $t',
        );
      }
      // No gap and no doubled sound at the joins either.
      for (final j in joins.skip(1)) {
        final at = (j * sr).round() + 4;
        final from = c.fileTimeOf(j - 0.05), to = c.fileTimeOf(j + 0.05);
        expect(
          heard[2 * at],
          inInclusiveRange(math.min(from, to) - .2, math.max(from, to) + .2),
          reason: '$why, join at $j',
        );
      }
    }

    final drops = _drops(c);
    c.movePart(drops.last, 0);
    check('the last drop first');
    c.duplicatePart(c.parts[1]);
    check('one of them twice');
    c.removePart(c.parts.last);
    check('the end taken out');
    c.undo();
    c.undo();
    c.undo();
    expect(c.inShownOrder(file, sr), same(file));
  });

  test('move a drop: shown at once, one Undo; the file says what it lacks', () {
    final c = studio(z, 'Hard');
    expect(c.canMoveParts, isTrue);
    expect(c.orderChanged, isFalse);
    expect(c.envelope, same(z.result!.envelope));
    final before = _json(c), starts = [...c.starts], end = c.a.duration;
    final p = _drops(c)[1], at = c.parts.indexOf(p);
    final dbs = c.a.barDb;
    c.movePart(p, 1);
    expect(at, greaterThan(1));
    expect(c.orderChanged, isTrue);
    expect(c.needRemake.first, 'smooth joins between the parts you moved');
    expect(c.unheard, greaterThan(0));
    // It is picked where it is now, and lights up.
    final now = c.parts[1];
    expect(now.kicks, isTrue);
    expect(now.to - now.from, p.to - p.from);
    expect(c.selection, (now.from, now.to));
    expect(c.flash, {for (var b = now.from; b < now.to; b++) b});
    expect(c.status, contains('Save song makes the joins smooth'));
    // Its own bars, as loud as they were; nothing got lost.
    expect(c.a.barDb.sublist(4 * now.from, 4 * now.to), [
      for (var b = 4 * p.from; b < 4 * p.to; b++) dbs[b],
    ]);
    expect([...c.a.barDb]..sort(), [...dbs]..sort());
    expect(c.a.duration, closeTo(end, 0.05));
    expect(c.blocks, starts.length);
    // The waveform and the playhead go with it.
    final t = c.blockStart(now.from) + 1;
    expect(c.fileTimeOf(t), closeTo(starts[p.from] + 1, 0.02));
    expect(c.shownTimeOf(starts[p.from] + 1), closeTo(t, 0.02));
    expect(
      c.envelope[(t / ZaagResult.envelopeStep).floor()],
      closeTo(-(starts[p.from] + 1) / 10, 0.1),
    );
    c.undo();
    expect(_json(c), before);
    expect(c.starts, starts);
    expect(c.orderChanged, isFalse);
    c.redo();
    expect(c.orderChanged, isTrue);
    // Moved back it is the song again.
    c.movePart(c.parts[1], at);
    expect(c.orderChanged, isFalse);
    expect(c.edits.cut, '');
    expect(c.edits.order, isNull);
  });

  test('the order shown is the one the cut plays, to the beat', () {
    final c = studio(z, 'Hard');
    final sr = 1000, src = studioSong();
    final music = Float32List((src.duration * sr).round() * 2);
    final r = math.Random(5);
    for (var i = 0; i < 6; i++) {
      final p = c.parts[r.nextInt(c.parts.length)];
      i.isEven ? c.movePart(p, r.nextInt(c.parts.length)) : c.duplicatePart(p);
      if (!c.orderChanged) continue;
      final made = recutSong(music, sr, src, SongCut.of(c.edits.cut)!).a;
      expect(c.a.bars, made.bars);
      expect(c.a.downbeat, made.downbeat);
      expect(c.a.duration, closeTo(made.duration, 0.01));
      expect(c.a.beats.length, closeTo(made.beats.length, 1));
      for (var b = 0; b < 4 * made.bars; b++) {
        expect(c.a.beats[b], closeTo(made.beats[b], 1e-3), reason: 'beat $b');
      }
      expect(c.a.barDb, made.barDb);
      expect(c.a.barRoots, made.barRoots);
    }
  });

  for (final style in _styles) {
    test('$style: a moved drop plays what it played', () {
      final c = studio(z, style);
      final p = _drops(c).lastWhere((p) => p.to - p.from >= 4);
      final was = [for (var b = p.from; b < p.to; b++) _plays(c, b)];
      final notes = [for (var b = p.from; b < p.to; b++) _notes(c, b)];
      c.movePart(p, c.parts.length ~/ 2 < c.parts.indexOf(p) ? 1 : 99);
      final q = c.partAt(c.selection!.$1)!;
      final now = [for (var b = q.from; b < q.to; b++) _plays(c, b)];
      expect(now.length, was.length);
      // (Its last block leads into something else now, its first may be built
      // into another way.)
      var same = 0;
      for (var i = 1; i < was.length - 1; i++) {
        if (was[i] == now[i]) same++;
      }
      // (In this one the rhythm goes by where in the song a drop is, the last
      // one fuller than the first. Its notes stay.)
      if (style == 'Hard') {
        expect([for (var b = q.from; b < q.to; b++) _notes(c, b)], notes);
      } else {
        expect(same, was.length - 2);
      }
      expectSoundKicks(c, style);
    });
  }

  test('two drops side by side stay two, each with its own sound', () {
    final c = studio(z, 'Hard');
    final d = _drops(c);
    c.selectPartAt(d[0].from);
    c.setPartFills(Fills.lots);
    c.selectPartAt(d[1].from);
    c.setPartFills(Fills.off);
    final at = c.parts.indexWhere((p) => p.from == d[0].from);
    c.movePart(c.parts.firstWhere((p) => p.from == d[1].from), at + 1);
    final now = _drops(c);
    expect(now[0].to, now[1].from);
    expect(c.edits.seams, contains(now[1].from));
    expect(runEdit(c.edits, now[0].from, now[0].to).fills, Fills.lots);
    expect(runEdit(c.edits, now[1].from, now[1].to).fills, Fills.off);
    // The line between them is no edge to drag, and nothing builds into it.
    expect(c.boundaryNear(c.blockStart(now[1].from), 0.1), isNull);
    expect(c.canMoveEdge(now[1].from, now[1].from + 2), isFalse);
    expect(c.plan.kickSections.length, now.length);
    expectSoundKicks(c);
  });

  test('double a part: a copy of every change; take it out: gone with it', () {
    final c = studio(z, 'Uptempo');
    var p = _drops(c)[0];
    c.selectPartAt(p.from);
    c.setPartGroove(Groove.values.last);
    c.selectKick(c.kicks.firstWhere((k) => k.block == p.from + 1).tick);
    c.deleteKicks();
    c.addNote(c.blockStart(p.from + 1) + 0.5, 72);
    p = _drops(c)[0];
    final n = p.to - p.from, blocks = c.blocks;
    final had = [for (var b = 0; b < blocks; b++) _block(c, b)];
    final json = _json(c);
    c.duplicatePart(p);
    expect(c.blocks, blocks + n);
    expect(
      [for (var b = 0; b < c.blocks; b++) _block(c, b)],
      [...had.take(p.to), ...had.sublist(p.from, p.to), ...had.skip(p.to)],
    );
    // (Each note of its own.)
    final ids = [for (final x in c.edits.melody.added) x.id];
    expect(ids.toSet().length, ids.length);
    expect(c.selection, (p.to, p.to + n));
    c.undo();
    expect(_json(c), json);
    c.removePart(_drops(c)[0]);
    expect(c.blocks, blocks - n);
    expect(
      [for (var b = 0; b < c.blocks; b++) _block(c, b)],
      [...had.take(p.from), ...had.skip(p.to)],
    );
    expect(c.edits.melody.added, isEmpty);
    c.undo();
    expect(_json(c), json);
  });

  test('what was played goes along, a take cut in two becomes two', () {
    final c = studio(z, 'Hard');
    final p = _drops(c)[0];
    // Across the line into the next part.
    final from = 16.0 * p.to - 8;
    c.edits = z.edits = c.edits.withTakes([
      Take(
        id: 3,
        kind: TakeKind.melody,
        notes: [for (var i = 0; i < 16; i++) TakeNote(from + i, 0.5, 60 + i)],
      ),
    ]);
    c.replan();
    c.movePart(p, c.parts.length - 1);
    final t = c.edits.takes;
    expect(t.length, 2);
    expect({for (final x in t) x.id}.length, 2);
    expect(t.expand((x) => x.notes).length, 16);
    final mine = t.firstWhere((x) => x.notes.any((n) => n.midi == 60));
    final q = c.selection!;
    expect(mine.notes.length, 8);
    expect(mine.notes.first.pos, closeTo(16.0 * q.$2 - 8, 1e-6));
  });

  test('changed notes of the melody stay what they were', () {
    final c = studio(z, 'Hard');
    final p = _drops(c)[0];
    final n = c.melody.firstWhere(
      (x) => x.planned != null && x.planned!.bar ~/ 4 == p.from,
    );
    c.edits = z.edits = c.edits.withMelody(
      c.edits.melody.withNote(n.key, (e) => e.copyWith(shift: 3)),
    );
    c.replan();
    double posOf(int from) => kickPosOf(
      c.a,
      c.melody
          .firstWhere(
            (x) =>
                x.hit.midi == 72 &&
                kickPosOf(c.a, x.hit.t) > 16 * from - 0.1 &&
                kickPosOf(c.a, x.hit.t) < 16 * from + 16,
          )
          .hit
          .t,
    );
    final was = posOf(p.from) - 16 * p.from;
    c.movePart(p, c.parts.length - 1);
    final q = c.selection!.$1;
    expect(posOf(q) - 16 * q, closeTo(was, 0.05));
    expect(c.edits.melody.ownBars, isNotEmpty);
  });

  test('split a part: same kicks, two parts to move', () {
    final c = studio(z, 'Hard');
    final p = _drops(c).firstWhere((p) => p.to - p.from >= 4);
    final n = c.parts.length;
    expect(c.canSplitPart(p, p.from + 1), isFalse);
    c.splitPart(p, p.from + 1);
    expect(c.edits.isEmpty, isTrue);
    c.splitPart(p, p.from + 2);
    expect(c.parts.length, n + 1);
    expect(c.orderChanged, isFalse);
    expect(c.unheard, greaterThan(0));
    expect(c.selection, (p.from + 2, p.to));
    expectSoundKicks(c);
    c.undo();
    expect(c.parts.length, n);
    expect(c.edits.isEmpty, isTrue);
  });

  test('why not: two songs, DJ mode, the last part, no result', () {
    final two = studio(z, 'Hard', melodyBase: {'two': true});
    expect(two.canMoveParts, isFalse);
    expect(two.whyNoMove, contains('two songs'));
    two.movePart(_drops(two)[1], 0);
    expect(two.edits.isEmpty, isTrue);
    expect(two.status, two.whyNoMove);
    final dj = studio(z, 'Hard');
    z.options.djMode = true;
    expect(dj.whyNoMove, contains('DJ mode'));
    z.options.djMode = false;
    while (dj.parts.length > 1) {
      final n = dj.parts.length;
      dj.removePart(dj.parts.last);
      if (dj.parts.length == n) break;
    }
    dj.removePart(dj.parts.first);
    expect(dj.blocks, greaterThanOrEqualTo(2));
  });

  test('any series of moves, doubles and removes: all of it goes along, and '
      'Undo brings back what was', () {
    for (final (s, style) in _styles.indexed) {
      final r = math.Random(100 + s);
      final c = studio(z, style);
      for (var i = 0; i < 8; i++) {
        _change(c, r);
      }
      final states = <String>[];
      for (var i = 0; i < 8; i++) {
        final parts = [
          for (final p in c.parts)
            if (p.label != 'Cut (ending)') p,
        ];
        final cutOff = c.parts.length > parts.length ? c.parts.last : null;
        final json = _json(c);
        final had = [for (var b = 0; b < c.blocks; b++) _block(c, b)];
        final on = [...c.plan.blockOn];
        final list = [...parts];
        final x = r.nextInt(parts.length), to = r.nextInt(parts.length);
        switch (r.nextInt(4)) {
          case 0 || 1:
            list.insert(to, list.removeAt(x));
            c.movePart(parts[x], to);
          case 2:
            list.insert(x, parts[x]);
            c.duplicatePart(parts[x]);
          case 3:
            if (parts.length < 4) continue;
            list.removeAt(x);
            c.removePart(parts[x]);
        }
        if (_json(c) == json) continue;
        states.add(json);
        final from = [
          for (final p in [...list, ?cutOff])
            for (var b = p.from; b < p.to; b++) b,
        ];
        final why = '$style, step $i';
        expect(c.blocks, from.length, reason: why);
        expect(c.plan.blockOn, [for (final b in from) on[b]], reason: why);
        for (var b = 0; b < from.length; b++) {
          expect(_block(c, b), had[from[b]], reason: '$why, block $b');
        }
        expectSoundKicks(c, why);
        // It is saved and read as it is.
        expect(
          jsonEncode(ZaagEdits.fromJson(jsonDecode(_json(c))).toJson()),
          _json(c),
        );
      }
      final last = _json(c);
      for (final json in states.reversed) {
        c.undo();
        expect(_json(c), json, reason: style);
      }
      for (final _ in states) {
        c.redo();
      }
      expect(_json(c), last, reason: style);
    }
  });

  test('moved while it is made: the order stays, to be made next', () {
    final c = studio(z, 'Hard');
    c.movePart(_drops(c)[1], 1);
    final e = z.edits!, json = jsonEncode(e.toJson());
    final again = ZaagEditorController(z);
    expect(again.orderChanged, isTrue);
    expect(_json(again), json);
    again.dispose();
    // Everything back to the start is the song's own order.
    c.resetAll();
    expect(c.edits.isEmpty, isTrue);
    expect(c.orderChanged, isFalse);
  });

  test('a version from before the move can be gone back to, and the other '
      'way round', () {
    final c = studio(z, 'Hard');
    c.selectPartAt(_drops(c)[0].from);
    c.setPartFills(Fills.lots);
    final before = c.edits;
    z.versions.add(before, DateTime(2026), kicks: KeptKicks.none);
    c.movePart(_drops(c)[1], 1);
    final moved = c.edits;
    expect(z.versions.of(moved).length, 1);
    expect(c.whyNot(TakeKind.kicks), contains('Save song'));
    c.goTo(before, 'Version 1');
    expect(c.orderChanged, isFalse);
    expect(_json(c), jsonEncode(before.toJson()));
    c.goTo(ZaagEdits.fromJson(jsonDecode(jsonEncode(moved.toJson()))), 'V 2');
    expect(c.orderChanged, isTrue);
    expect(_json(c), jsonEncode(moved.toJson()));
  });

  test('edits without a new order are saved as they were', () {
    final c = studio(z, 'Hard');
    _change(c, math.Random(1));
    final j = c.edits.toJson();
    expect(j.containsKey('order') || j.containsKey('seams'), isFalse);
    expect(sameBars('i0-8 d10-26', 'i0-8 d10-26'), isTrue);
    expect(sameBars('i0-8 d10-26', 'i0-8 d12-28'), isFalse);
    expect(sameBars('', 'i0-8'), isFalse);
  });

  test(
    'Remake plays the user\'s order and keeps it; the next one too',
    () async {
      final dir = zaagTempDir('zaag_parts_');
      const sr = 44100;
      final song = synthSong(
        bpm: 150,
        offset: 0.2,
        sr: sr,
        seconds: 78,
        chords: const [(9, true), (2, true), (4, true), (9, true)],
        barGain: (b) => b < 8 || b >= 24 && b < 32 ? 0.2 : 1,
      );
      final input = '${dir.path}\\song.wav';
      await encodeFile(
        _ffmpeg,
        Float32List.fromList([
          for (final v in song) ...[v, v],
        ]),
        sr,
        input,
      );
      final o = preset('Uptempo');
      Future<ZaagResult> make(String name, [ZaagEdits? edits]) => runZaagify(
        ffmpeg: _ffmpeg,
        input: input,
        output: '${dir.path}\\$name.mp3',
        bed: '${dir.path}\\$name.bed.mp3',
        kicks: const [],
        o: o,
        edits: edits,
      );
      z.options = o;
      z.result = await make('first');
      final c = ZaagEditorController(z);
      addTearDown(c.dispose);
      expect(c.canMoveParts, isTrue, reason: c.whyNoMove);
      final p = c.parts.lastWhere((p) => p.kicks);
      c.selectKick(c.kicks.firstWhere((k) => k.block == p.from).tick);
      c.moveKicks(0.25, 0);
      c.movePart(c.partAt(p.from)!, 0);
      final want = c.edits, shown = c.a;
      expect(want.order!.join, isTrue);
      final on = [...c.plan.blockOn];
      final r = z.result = await make('second', want);
      expect(sameBars(Analysis.fromJson(r.analysis!).cut, want.cut), isTrue);
      final d = ZaagEditorController(z);
      addTearDown(d.dispose);
      expect(d.orderChanged, isFalse);
      expect(d.plan.blockOn, on);
      expect(d.edits.order!.join, isFalse);
      expect(d.unheard, 0);
      expect(d.needRemake, isEmpty);
      expect(d.edits.kicks.hits.length, want.kicks.hits.length);
      expect(d.a.barDb.length, shown.barDb.length);
      expect(d.a.home, want.order!.home);
      for (var b = 0; b < d.blocks; b++) {
        expect(d.blockStart(b), closeTo(c.blockStart(b), 0.01));
      }
      // The next one with a change of the sound only.
      d.selectPartAt(d.parts.firstWhere((p) => p.kicks).from);
      d.setPartFills(Fills.off);
      final next = await make('third', d.edits);
      expect(Analysis.fromJson(next.analysis!).cut, d.edits.cut);
    },
    skip: File(_ffmpeg).existsSync() ? null : 'needs the installed ffmpeg',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
