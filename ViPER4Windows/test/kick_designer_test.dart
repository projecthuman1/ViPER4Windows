// The big picture of the kick and the gallop lane: what is pulled, clicked,
// drawn and pressed changes the kick as written beside it. (No pictures are
// compared here.)
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/kick_designer_lane.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';

const _size = Size(800, 420);

/// The two together, as the page has them.
class _Desk extends StatefulWidget {
  final KickDesign kick;
  final bool wand;
  final double scale;
  const _Desk(this.kick, {this.wand = false, this.scale = 1});

  @override
  State<_Desk> createState() => _DeskState();
}

class _DeskState extends State<_Desk> {
  late KickDesign kick = widget.kick;
  final view = KickView();
  final shape = GlobalKey<KickShapeState>();
  final steps = <KickDesign>[], way = <KickDesign>[], wands = <Object>[];
  int? chosen;
  int plays = 0;

  void _on(KickDesign k) => setState(() => way.add(kick = k));
  void _step(KickDesign k) => setState(() => steps.add(kick = k));

  @override
  Widget build(BuildContext context) => Transform.scale(
    scale: widget.scale,
    alignment: Alignment.topLeft,
    child: Align(
      alignment: Alignment.topLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.fromSize(
            size: _size,
            child: KickShape(
              key: shape,
              kick: kick,
              view: view,
              onChanging: _on,
              onChanged: _step,
              onPlay: () => plays++,
              wand: widget.wand,
              onWand: wands.add,
            ),
          ),
          SizedBox(
            width: _size.width,
            child: KickLane(
              kick: kick,
              view: view,
              onChanging: _on,
              onChanged: _step,
              chosen: chosen,
              onChosen: (i) => setState(() => chosen = i),
              wand: widget.wand,
              onWand: wands.add,
            ),
          ),
        ],
      ),
    ),
  );
}

KickDesign _plain([double beats = 4]) => KickDesign(
  id: 'k_1',
  base: const KickBase('KRACH', 'krach_dark'),
  beats: beats,
);

Future<_DeskState> _desk(
  WidgetTester t,
  KickDesign kick, {
  bool wand = false,
  double scale = 1,
}) async {
  t.view
    ..physicalSize = const Size(1000, 700)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    FluentApp(
      home: _Desk(kick, wand: wand, scale: scale),
    ),
  );
  return t.state(find.byType(_Desk));
}

Offset _ball(_DeskState d, KickPart p) =>
    ballAt(p, d.kick, _size, d.view.of(d.kick));

/// Where step [step] of beat [beat] is in the lane, [height] of it standing.
Offset _inLane(_DeskState d, int beat, double step, double height) {
  final room = d.view.of(d.kick);
  final x = KickView.x(beat.toDouble(), _size.width, room);
  final w = KickView.x(beat + 1.0, _size.width, room) - x - 4;
  return Offset(
    x + w * (step + .5) / kMoveSteps,
    _size.height + 8 + (KickLane.height - 10) * (1 - height),
  );
}

void main() {
  group('the balls', () {
    test('each one stays under the mouse and moves only its own numbers', () {
      final kicks = [_plain(), readyKicks[1]];
      const pulls = {
        KickPart.hit: Offset(20, -30),
        KickPart.fall: Offset(20, -25),
        KickPart.low: Offset(0, 14),
        KickPart.metal: Offset(25, -20),
        KickPart.dirt: Offset(0, -40),
      };
      for (final k in kicks) {
        for (final MapEntry(key: p, value: by) in pulls.entries) {
          final to = pullBall(p, k, by, _size, 5);
          final was = ballAt(p, k, _size, 5), is_ = ballAt(p, to, _size, 5);
          // (Up to the 8 pixels that a ball with two ways holds on.)
          expect((is_ - was - by).distance, lessThan(12), reason: '$p');
          // Everything else is as it was.
          expect(putBack(p, to).sound, putBack(p, k).sound, reason: '$p');
        }
      }
    });

    test('hardly pulled aside, a ball changes in one way only', () {
      final up = pullBall(
        KickPart.hit,
        _plain(),
        const Offset(5, -30),
        _size,
        5,
      );
      expect(up.hitDb, greaterThan(0));
      expect(up.hitMs, isNull);
      final right = pullBall(
        KickPart.metal,
        _plain(),
        const Offset(30, 6),
        _size,
        5,
      );
      expect(right.metalDb, 0);
      expect(right.bright, greaterThan(0));
    });

    test('up and down mean what the text says', () {
      KickDesign pull(KickPart p, double dy) =>
          pullBall(p, _plain(), Offset(0, dy), _size, 5);
      expect(pull(KickPart.hit, -30).hitDb, greaterThan(1));
      expect(pull(KickPart.fall, -30).fall, greaterThan(1));
      expect(pull(KickPart.low, 15).lowDb, greaterThan(1));
      expect(pull(KickPart.low, -15).lowDb, lessThan(0));
      expect(pull(KickPart.metal, -30).metalDb, greaterThan(1));
      expect(pull(KickPart.dirt, -30).dirt, greaterThan(.1));
    });

    test('pulled far out it stops at the end of its way', () {
      final range = {
        KickPart.hit: (KickDesign k) => (k.hitDb, KickRange.hitDb),
        KickPart.fall: (KickDesign k) => (k.fall, KickRange.fall),
        KickPart.low: (KickDesign k) => (k.lowDb, KickRange.lowDb),
        KickPart.metal: (KickDesign k) => (k.metalDb, KickRange.metalDb),
        KickPart.dirt: (KickDesign k) => (k.dirt, KickRange.dirt),
      };
      for (final MapEntry(key: p, value: f) in range.entries) {
        final ends = {
          for (final dy in [-900.0, 900.0])
            f(pullBall(p, _plain(), Offset(0, dy), _size, 5)).$1,
        };
        final r = f(_plain()).$2;
        expect(ends, {r.$1, r.$2}, reason: '$p');
      }
    });

    testWidgets('pulling says so on the way and once at the end', (t) async {
      final d = await _desk(t, _plain());
      final g = await t.startGesture(_ball(d, KickPart.metal));
      await g.moveBy(const Offset(0, -20));
      await g.moveBy(const Offset(0, -20));
      await t.pump();
      expect(d.way, hasLength(2));
      expect(d.steps, isEmpty);
      expect(_ball(d, KickPart.metal).dy, lessThan(200));
      await g.up();
      await t.pump();
      expect(d.steps, hasLength(1));
      expect(d.steps.single.metalDb, greaterThan(0));
      expect(d.plays, 0);
    });

    testWidgets('a click changes nothing, two put it back', (t) async {
      final d = await _desk(t, readyKicks[1]);
      await t.tapAt(_ball(d, KickPart.hit));
      await t.pump();
      expect(d.steps, isEmpty);
      expect(find.textContaining('Hit. Up: harder.'), findsOneWidget);
      await t.tapAt(_ball(d, KickPart.hit));
      await t.pump();
      expect(d.steps.single.hitDb, 0);
      expect(d.steps.single.hitMs, isNull);
      // (No third one to put back again.)
      await t.tapAt(_ball(d, KickPart.hit));
      expect(d.steps, hasLength(1));
    });

    testWidgets('the length snaps, and gets room when it is pulled out', (
      t,
    ) async {
      final d = await _desk(t, _plain());
      final g = await t.startGesture(_ball(d, KickPart.length));
      await g.moveBy(const Offset(-140, 0));
      await t.pump();
      expect(d.kick.beats, 3);
      expect(d.view.of(d.kick), 5, reason: 'the beats stay where they are');
      await g.moveTo(const Offset(780, 270));
      await t.pump();
      expect(d.view.of(d.kick), 9);
      expect(d.kick.beats, 8);
      await g.moveTo(Offset(KickView.x(6, _size.width, 9), 270));
      await g.up();
      await t.pump();
      expect(d.steps.single.beats, 6);
      expect(find.textContaining('Now 6 beats.'), findsOneWidget);
    });

    testWidgets('it stays under the mouse in a page drawn smaller', (t) async {
      final d = await _desk(t, _plain(), scale: .5);
      final from = _ball(d, KickPart.dirt);
      final g = await t.startGesture(from * .5);
      await g.moveBy(const Offset(0, -25));
      await g.up();
      await t.pump();
      expect((_ball(d, KickPart.dirt) - from).dy, closeTo(-50, 3));
    });

    testWidgets('Tab goes over all six, the arrows move them', (t) async {
      final d = await _desk(t, _plain());
      final seen = <KickPart>{};
      for (var i = 0; i < 6; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        seen.add(d.shape.currentState!.part);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pump();
      }
      expect(seen, KickPart.values.toSet());
      expect(d.steps, hasLength(6));
      final k = d.kick;
      expect(k.hitDb, .5);
      expect(k.fall, greaterThan(0));
      expect(k.lowDb, lessThan(0));
      expect(k.metalDb, greaterThan(0));
      expect(k.dirt, greaterThan(0));
      expect(k.beats, 6);
    });
  });

  group('the picture', () {
    testWidgets('a click plays, with sparks that go out again', (t) async {
      final d = await _desk(t, _plain());
      await t.tapAt(const Offset(500, 100));
      expect(d.plays, 1);
      expect(t.binding.hasScheduledFrame, isTrue);
      // Then it rests: nothing is drawn while nothing happens.
      expect(await t.pumpAndSettle(), greaterThan(5));
      expect(t.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('the wand is told what it touches, and nothing moves', (
      t,
    ) async {
      final d = await _desk(t, _plain(), wand: true);
      await t.tapAt(_ball(d, KickPart.dirt));
      await t.tapAt(const Offset(500, 90));
      await t.tapAt(Offset(300, _size.height * .72));
      await t.tapAt(_inLane(d, 2, 5, .5));
      expect(d.wands, [KickPart.dirt, KickPart.metal, KickPart.low, 2]);
      await t.dragFrom(_ball(d, KickPart.hit), const Offset(0, -40));
      expect([...d.steps, ...d.way], isEmpty);
      expect(d.plays, 0);
    });

    test('a drawn gap is seen, but never in the hit', () {
      final gap = _plain().copyWith(
        move: [BeatMove.drawn(List.filled(kMoveSteps, kMoveGone))],
      );
      final bars = kickBars(gap, 96), full = kickBars(_plain(), 96);
      expect(bars.first, full.first);
      expect(bars[50], lessThan(full[50] / 4));
      // At half the depth less of it goes.
      expect(kickBars(gap.copyWith(depth: .5), 96)[50], greaterThan(bars[50]));
    });

    testWidgets('every kick there is can be drawn at every length', (t) async {
      for (final b in baseKicks) {
        for (final beats in kKickBeats) {
          await _desk(t, readyKicks[1].copyWith(base: b.base, beats: beats));
          await t.pumpWidget(const SizedBox());
        }
      }
      expect(t.takeException(), isNull);
    });

    test('a measured sound: the low stands, the metal has its gap', () {
      const sr = 44100, beat = .35;
      final n = (4 * beat * sr).round();
      final x = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final s = i / sr, open = (s / beat) % 1 < .5 ? .3 : 0.0;
        final v =
            .5 * math.sin(2 * math.pi * 46 * s) +
            open * math.sin(2 * math.pi * 3000 * s);
        x[2 * i] = x[2 * i + 1] = v;
      }
      final o = KickOutline.measure(_plain(), x, beat);
      expect(o.metal, hasLength(96));
      expect(o.metal[5], greaterThan(.8));
      expect(o.metal[18], lessThan(.15));
      expect(o.low.skip(4).reduce(math.min), greaterThan(.4));
      // The picture takes it: high where it is, gone where it is not.
      final bars = kickBars(_plain(), 96, outline: o);
      expect(bars[5], greaterThan(4 * bars[18]));
      // Silence is no error.
      expect(KickOutline.measure(_plain(), Float32List(0), beat).low.toSet(), {
        0.0,
      });
    });
  });

  group('the lane', () {
    testWidgets('one field per beat, right under it', (t) async {
      for (final (beats, many) in [(1.0, 1), (2.0, 2), (4.0, 4), (8.0, 8)]) {
        final d = await _desk(t, _plain(beats));
        final fields = find.descendant(
          of: find.byType(KickLane),
          matching: find.byType(DragTarget<Gallop>),
        );
        expect(fields, findsNWidgets(many));
        for (var i = 0; i < many; i++) {
          expect(
            t.getTopLeft(fields.at(i)).dx,
            closeTo(KickView.x(i * 1.0, _size.width, d.view.of(d.kick)), .01),
          );
        }
        await t.pumpWidget(const SizedBox());
      }
      await _desk(t, _plain(.5));
      expect(find.textContaining("Short kicks don't gallop"), findsOneWidget);
    });

    testWidgets('pulling through a beat draws in that one only', (t) async {
      final d = await _desk(t, readyKicks[1]);
      final g = await t.startGesture(_inLane(d, 1, 4, 1));
      await g.moveTo(_inLane(d, 1, 4, 0));
      await g.moveTo(_inLane(d, 1, 12, 0));
      await t.pump();
      expect(d.steps, isEmpty);
      expect(d.way, isNotEmpty);
      expect(find.text('Drawn'), findsOneWidget);
      await g.up();
      await t.pump();
      final k = d.steps.single;
      expect(k.move, hasLength(4));
      expect(
        [k.move[0], k.move[2], k.move[3]],
        [readyKicks[1].move[0], readyKicks[1].move[2], readyKicks[1].move[3]],
      );
      // (The quick pull went over steps: they are down too.)
      expect(k.move[1].steps!.sublist(5, 13), everyElement(kMoveGone));
      expect(
        k.move[1].steps!.sublist(16),
        gallopSteps(readyKicks[1].move[1]).sublist(16),
      );
      expect(d.chosen, isNull);
    });

    testWidgets('it is drawn where the mouse is', (t) async {
      final d = await _desk(t, _plain());
      final g = await t.startGesture(_inLane(d, 0, 0, .5));
      await g.moveTo(_inLane(d, 0, 23, .5));
      await g.up();
      // Half as high is 19 dB times log 2.
      expect(d.steps.single.move[0].steps, everyElement(6));
    });

    testWidgets('a click chooses, two give it its own back', (t) async {
      final d = await _desk(t, readyKicks[1]);
      await t.tapAt(_inLane(d, 3, 9, .5));
      await t.pump();
      expect(d.chosen, 3);
      expect(d.steps, isEmpty);
      await t.tapAt(_inLane(d, 3, 9, .5));
      await t.pump();
      expect(d.chosen, isNull);
      expect(d.steps.single.move[3].isOwn, isTrue);
      expect(d.steps.single.move[2], readyKicks[1].move[2]);
    });

    testWidgets('the keys choose and clear', (t) async {
      final d = await _desk(t, readyKicks[1]);
      for (var i = 0; i < 7; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(d.chosen, 0);
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(d.steps.single.move[0].isOwn, isTrue);
    });

    testWidgets('a gallop that is dropped on a beat goes there', (t) async {
      t.view
        ..physicalSize = const Size(1000, 700)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(
          home: Stack(
            children: [
              _Desk(readyKicks[1]),
              const Positioned(
                left: 900,
                top: 0,
                child: Draggable<Gallop>(
                  data: Gallop.climb,
                  feedback: SizedBox.square(dimension: 20),
                  child: ColoredBox(
                    color: Color(0xFFFFFFFF),
                    child: SizedBox.square(dimension: 40),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      final _DeskState d = t.state(find.byType(_Desk));
      final g = await t.startGesture(const Offset(920, 20));
      await g.moveTo(const Offset(600, 300));
      await g.moveTo(_inLane(d, 2, 10, .5));
      await t.pump();
      await g.up();
      await t.pump();
      expect(d.steps.single.move[2], BeatMove(Gallop.climb));
      expect(find.text('Slow climb'), findsOneWidget);
    });

    test('one beat is changed and none of the others', () {
      final two = _plain(
        8,
      ).copyWith(move: [BeatMove(Gallop.breath), BeatMove(Gallop.breath)]);
      final k = withBeat(two, 5, BeatMove(Gallop.light));
      expect(k.move, hasLength(8));
      for (var i = 0; i < 8; i++) {
        if (i == 5) continue;
        expect(k.moveAt(i), two.moveAt(i), reason: 'beat $i');
      }
      // The beats a shorter kick doesn't play are not lost.
      final short = withBeat(k.copyWith(beats: 2), 0, BeatMove.own);
      expect(short.move, hasLength(8));
      expect(short.move[5], BeatMove(Gallop.light));
    });

    test('what is drawn can be played', () {
      int gaps(List<int> a) {
        var n = 0;
        for (var i = 0; i < a.length; i++) {
          if (a[i] >= kDrawnGap && (i == 0 || a[i - 1] < kDrawnGap)) n++;
        }
        return n;
      }

      final r = math.Random(3);
      for (var i = 0; i < 2000; i++) {
        final a = [
          for (var s = 0; s < kMoveSteps; s++)
            r.nextInt(3) == 0 ? kMoveGone : r.nextInt(kMoveGone + 1),
        ];
        final b = tameSteps(a);
        expect(gaps(b), lessThanOrEqualTo(kDrawnGaps));
        expect(b.every((v) => v >= 0 && v <= kMoveGone), isTrue);
        for (var s = 1; s < kMoveSteps - 1; s++) {
          final x = b[s] >= kDrawnGap;
          expect(
            x != b[s - 1] >= kDrawnGap && x != b[s + 1] >= kDrawnGap,
            isFalse,
            reason: '$a -> $b at $s',
          );
        }
        expect(tameSteps(b), b, reason: 'tame already');
      }
      final fine = [for (var s = 0; s < kMoveSteps; s++) s < 8 ? 0 : 24];
      expect(tameSteps(fine), fine);
    });
  });
}
