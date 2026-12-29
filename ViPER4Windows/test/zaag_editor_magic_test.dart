// The editor's magic tools, over several styles with real plans: each does
// something every time, is one Undo step, says what it did, leaves the user's
// own kicks alone and keeps to the sound rules.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

import 'zaag_studio_fixture.dart';

const _styles = [
  'Hard', 'Uptempo', 'Terror', 'Frenchcore', 'Hardstyle', 'Long zaag', //
  'KRACH', 'Industrial', 'Zaagahton', 'Mix up',
];

String _json(ZaagEditorController c) => jsonEncode(c.edits.toJson());

List<Part> _drops(ZaagEditorController c) => [
  for (final p in c.parts)
    if (p.kicks) p,
];

List<PlanKick> _in(ZaagEditorController c, Part p) => [
  for (final k in c.kicks)
    if (k.block >= p.from && k.block < p.to) k,
];

String _sound(PlanKick k) =>
    '${k.tick} ${k.rel} ${jsonEncode(KickSnap.of(k.planned).toJson())}';

/// [f] is one Undo step that changes something, says so and lights it up.
void _oneStep(ZaagEditorController c, String why, void Function() f) {
  final was = _json(c), id = c.flashId;
  f();
  expect(_json(c), isNot(was), reason: '$why: ${c.status}');
  expect(c.status, isNotEmpty, reason: why);
  expect(c.flashId, greaterThan(id), reason: why);
  expect(c.flash, isNotEmpty, reason: why);
  final now = _json(c);
  c.undo();
  expect(_json(c), was, reason: '$why: one Undo');
  c.redo();
  expect(_json(c), now, reason: why);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = studioService();

  for (final style in _styles) {
    test('$style: harder and calmer go step by step, and back', () {
      final c = studio(z, style);
      final p = _drops(c).firstWhere((p) => p.to - p.from >= 4);
      final f = p.from;
      List<PlanKick> now() => _in(c, p);
      double db() => runEdit(c.edits, p.from, p.to).kickDb.toDouble();
      final start = now().length;
      final others = [
        for (final k in c.kicks)
          if (k.block < p.from - 2 || k.block > p.to) _sound(k),
      ];
      final n = [start];
      for (var i = 0; i < 3; i++) {
        final was = (now().length, db());
        _oneStep(c, '$style harder $i', () => c.makeHarder(fallback: f));
        expect(now().length, greaterThanOrEqualTo(was.$1), reason: c.status);
        expect(now().length > was.$1 || db() > was.$2, isTrue);
        expect(c.status, contains('harder'));
        expectSoundKicks(c, '$style harder $i');
        n.add(now().length);
      }
      expect(n.last, greaterThan(start), reason: 'not only louder');
      for (var i = 0; i < 3; i++) {
        _oneStep(c, '$style calmer $i', () => c.makeCalmer(fallback: f));
        expectSoundKicks(c, '$style calmer $i');
      }
      expect(now().length, closeTo(start, 0.12 * start), reason: '$n');
      expect(db(), 0);
      // The other way round as well.
      c.makeCalmer(fallback: f);
      c.makeCalmer(fallback: f);
      final low = now().length;
      expect(low, lessThanOrEqualTo(start + 1));
      c.makeHarder(fallback: f);
      c.makeHarder(fallback: f);
      expect(now().length, closeTo(start, 0.12 * start));
      expect(db(), 0);
      // To the end both ways, which says so and changes nothing any more.
      for (final (tool, press) in [
        (MagicTool.calmer, () => c.makeCalmer(fallback: f)),
        (MagicTool.harder, () => c.makeHarder(fallback: f)),
      ]) {
        var i = 0;
        while (c.whyNot(tool, fallback: f) == null) {
          final was = _json(c);
          press();
          expect(_json(c), isNot(was), reason: '$style $tool $i');
          expectSoundKicks(c, '$style $tool $i');
          expect(++i, lessThan(30));
        }
        final json = _json(c);
        press();
        expect(_json(c), json);
        expect(c.status, contains('as it gets'));
        if (tool == MagicTool.calmer) {
          // (Long kicks all the way: they only get softer.)
          expect(
            now().length,
            style == 'Long zaag'
                ? lessThanOrEqualTo(start + 1)
                : lessThan(start),
          );
          // Still a drop: no bar is empty that was not.
          expect(now(), isNotEmpty);
        }
      }
      // The other drops play what they played.
      expect([
        for (final k in c.kicks)
          if (k.block < p.from - 2 || k.block > p.to) _sound(k),
      ], others);
    });

    test('$style: a small change is small, and another one every time', () {
      final c = studio(z, style);
      final p = _drops(c).firstWhere((p) => p.to - p.from >= 4);
      final was = _in(c, p).map(_sound).toSet();
      final got = <String>{};
      for (var i = 0; i < 4; i++) {
        _oneStep(c, style, () => c.smallChange(fallback: p.from));
        final now = _in(c, p).map(_sound).toSet();
        final d = now.difference(was).length;
        expect(d, inInclusiveRange(1, (was.length * 0.35).ceil()));
        expectSoundKicks(c, style);
        got.add((now.toList()..sort()).join());
        c.undo();
      }
      expect(got.length, greaterThan(1));
    });

    test('$style: a gap is filled, on into what comes next', () {
      final c = studio(z, style);
      for (final p in _drops(c)) {
        final why = c.whyNot(MagicTool.fillGap, fallback: p.from);
        if (why != null) {
          final was = _json(c);
          c.fillGap(fallback: p.from);
          expect(_json(c), was);
          expect(c.status, why);
          continue;
        }
        final n = _in(c, p).length;
        _oneStep(c, '$style ${p.label}', () => c.fillGap(fallback: p.from));
        expect(_in(c, p).length, greaterThan(n));
        expectSoundKicks(c, '$style ${p.label}');
        expect(
          c.whyNot(MagicTool.fillGap, fallback: p.from),
          'There is no gap here.',
          reason: '$style ${p.label}',
        );
      }
    });

    test('$style: the same in all drops', () {
      final c = studio(z, style);
      final src = _drops(c).first;
      c.selectPartAt(src.from);
      c.setPartFills(Fills.lots);
      c.makeHarder();
      final sel = c.selection;
      _oneStep(c, style, c.sameInAllDrops);
      expect(c.selection, sel);
      final run = runEdit(c.edits, src.from, src.to);
      for (final p in _drops(c)) {
        final r = runEdit(c.edits, p.from, p.to);
        expect(r.fills, Fills.lots);
        expect(r.kickDb, run.kickDb);
        expect(c.styleOfPart(p), c.styleOfPart(src));
        // The rhythm of its first bars too.
        String rhythm(Part p) => [
          for (final k in _in(c, p))
            if (k.pos < 16.0 * p.from + 12) k.tick - 768 * p.from,
        ].join(' ');
        expect(rhythm(p), rhythm(src), reason: '$style ${p.label}');
      }
      expectSoundKicks(c, style);
    });

    test('$style: finish the rest', () {
      // Nothing changed yet: a start.
      final c = studio(z, style);
      _oneStep(c, style, () => c.finishTheRest());
      expect(c.status, contains('changed nothing yet'));
      expectSoundKicks(c, style);
      c.undo();
      // A changed drop: the others go by it, it stays.
      final src = _drops(c).first;
      c.selectPartAt(src.from);
      c.setPartGroove(Groove.values.last);
      final k = _in(c, src)[5];
      c.selectKick(k.tick);
      c.moveKicks(0, 3);
      final mine = _in(c, src).map(_sound).toList();
      _oneStep(c, style, () => c.finishTheRest());
      expect(_in(c, src).map(_sound).toList(), mine);
      for (final p in _drops(c)) {
        expect(runEdit(c.edits, p.from, p.to).groove, Groove.values.last);
      }
      expect(c.status, contains(src.label));
      expectSoundKicks(c, style);
    });
  }

  test('kept, moved and deleted kicks are the user\'s in every tool', () {
    for (final style in _styles) {
      final c = studio(z, style);
      final p = _drops(c).firstWhere((p) => p.to - p.from >= 4);
      final ks = _in(c, p);
      final keep = ks[6], gone = ks[9];
      c.selectKick(gone.tick);
      c.deleteKicks();
      c.selectKick(keep.tick);
      c.moveKicks(0, 1);
      c.clearSelection();
      final sound = _sound(c.kicks.firstWhere((k) => k.tick == keep.tick));
      for (final f in <void Function()>[
        () => c.makeHarder(fallback: p.from),
        () => c.makeHarder(fallback: p.from),
        () => c.smallChange(fallback: p.from),
        () => c.fillGap(fallback: p.from),
        for (var i = 0; i < 6; i++) () => c.makeCalmer(fallback: p.from),
        () => c.finishTheRest(),
      ]) {
        f();
        expect(c.kicks.where((k) => k.tick == keep.tick).map(_sound), [
          sound,
        ], reason: '$style: ${c.status}');
        expect(
          c.kicks.where((k) => (k.tick - gone.tick).abs() < 3),
          isEmpty,
          reason: '$style: ${c.status}',
        );
      }
    }
  });

  test('a stop of the user\'s own is no gap', () {
    final c = studio(z, 'Hard');
    final p = _drops(c).first;
    c.selectPartAt(p.from);
    c.fillGap();
    c.selectRange(p.to - 1, p.to - 1);
    c.setStop(PartStop.kicks);
    final why = c.whyNot(MagicTool.fillGap, fallback: p.from);
    expect(why, contains('your own'));
  });

  test('why not: nothing picked, one drop, everything in key', () {
    final c = studio(z, 'Hard');
    for (final t in MagicTool.values) {
      if (t == MagicTool.finish || t == MagicTool.fixNotes) continue;
      expect(c.whyNot(t), isNotNull, reason: '$t');
      expect(c.whyNot(t, fallback: 0), isNotNull, reason: '$t in the intro');
    }
    expect(c.whyNot(MagicTool.finish), isNull);
    expect(c.whyNot(MagicTool.fixNotes), contains('in key'));
    c.selectAll();
    expect(c.whyNot(MagicTool.sameInAll), contains('one drop'));
    for (final t in [MagicTool.harder, MagicTool.newIdea]) {
      expect(c.whyNot(t), isNull);
    }
    final json = _json(c);
    c.clearSelection();
    c.makeHarder();
    expect(_json(c), json);
    expect(c.status, contains('Pick a drop'));
  });

  test('a new idea and the notes put right, with nothing picked', () {
    final c = studio(z, 'Uptempo');
    final p = _drops(c)[1];
    final other = _in(c, _drops(c)[0]).map(_sound).toList();
    final was = _json(c);
    c.rerollSelection(fallback: p.from);
    expect(_json(c), isNot(was));
    expect(_in(c, _drops(c)[0]).map(_sound).toList(), other);
    c.undo();
    // (Off the key by hand is on purpose; one of the app's is not.)
    final k = _in(c, p).firstWhere((k) => !k.keeps && k.pos % 4 > 0.5);
    c.edits = z.edits = c.edits.withKicks(
      c.edits.kicks.put(
        KickEdit(
          k.pos,
          snap: KickSnap.of(k.planned).withStep(k.planned.step + 1),
          gen: true,
        ),
      ),
    );
    c.replan();
    expect(c.whyNot(MagicTool.fixNotes, fallback: p.from), isNull);
    c.fixOffKeyKicks(fallback: p.from);
    expect(c.whyNot(MagicTool.fixNotes, fallback: p.from), isNotNull);
    expectSoundKicks(c);
  });

  test('the tools work in a song whose parts were moved', () {
    final c = studio(z, 'Hard');
    c.movePart(_drops(c)[1], 1);
    final p = _drops(c)[0];
    for (final f in <void Function()>[
      () => c.makeHarder(fallback: p.from),
      () => c.smallChange(fallback: p.from),
      () => c.sameInAllDrops(fallback: p.from),
      c.finishTheRest,
    ]) {
      final on = [...c.plan.blockOn];
      f();
      expect(c.plan.blockOn, on);
      expect(c.orderChanged, isTrue);
      expectSoundKicks(c);
    }
  });
}
