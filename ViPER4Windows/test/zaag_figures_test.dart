// Kick figures: a phrase stays inside its beats, a chop is short and leaves
// a gap, the two shapes chops come in are the only ones, and the same
// phrase never comes twice in a row.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';

const _cut = {FigureKick.pick, FigureKick.chop, FigureKick.roll};

void main() {
  test('a phrase fills its beats: in order, nothing over the next kick', () {
    for (final f in Figure.values) {
      for (var beats = 2; beats <= 16; beats++) {
        for (final chops in [true, false]) {
          for (final tone in [true, false]) {
            for (final lead in [true, false]) {
              final s = figureSteps(
                f,
                beats,
                chops: chops,
                tone: tone,
                lead: lead,
              );
              final why = '${f.name} $beats $chops $tone $lead';
              expect(s, isNotEmpty, reason: why);
              for (var i = 0; i < s.length; i++) {
                expect(s[i].len, greaterThan(0), reason: why);
                expect(s[i].at, greaterThanOrEqualTo(0), reason: why);
                final next = i + 1 < s.length ? s[i + 1].at : beats.toDouble();
                expect(
                  s[i].at + s[i].len,
                  lessThanOrEqualTo(next + 1e-9),
                  reason: '$why at ${s[i].at}',
                );
                // On the grid of 16ths.
                expect((s[i].at * 4) % 1, 0, reason: why);
              }
              if (!chops) {
                expect(s.any((x) => _cut.contains(x.kick)), isFalse);
                expect(s.any((x) => x.kick == FigureKick.stutter), isFalse);
              }
            }
          }
        }
      }
    }
  });

  test('two bars of four: a kick, a long one, then chops or a rest', () {
    // The long one starts on the second beat (or the third, after chops)
    // and lasts three beats or more.
    for (final f in Figure.values) {
      final s = figureSteps(f, 8);
      final long = s.where((x) => x.kick == FigureKick.held).toList();
      expect(long, hasLength(1), reason: f.name);
      expect(long.single.at, f == Figure.late ? 2 : 1, reason: f.name);
      expect(long.single.len, greaterThanOrEqualTo(3), reason: f.name);
      expect(s.first.kick, FigureKick.plain, reason: f.name);
    }
    // The last beat rests, but where chops lead into the next phrase.
    for (final f in [Figure.ride, Figure.long, Figure.short]) {
      final s = figureSteps(f, 8);
      expect(s.last.at + s.last.len, lessThanOrEqualTo(7), reason: f.name);
    }
    // The synth alone over that rest.
    final sung = figureSteps(Figure.ride, 8, tone: true);
    expect(sung.last.kick, FigureKick.tone);
    expect(sung.last.at, 7);
    // The bar of chops: a kick and two cuts, a stutter, the octave, four.
    expect(
      [
        for (final x in figureSteps(Figure.fill, 8))
          if (x.at >= 4) (x.kick.name, x.at),
      ],
      [
        ('pick', 4),
        ('chop', 4.5),
        ('chop', 4.75),
        ('stutter', 5),
        ('octave', 6),
        ('roll', 7),
        ('roll', 7.25),
        ('roll', 7.5),
        ('roll', 7.75),
      ],
    );
  });

  test('chops come in two shapes', () {
    void shapes(List<FigureStep> s, String why) {
      for (var i = 0; i < s.length; i++) {
        if (s[i].kick == FigureKick.pick) {
          // On a beat, then a 16th of rest and two cuts.
          expect(s[i].at % 1, 0, reason: why);
          expect(s[i + 1].kick, FigureKick.chop, reason: why);
          expect(s[i + 1].at - s[i].at, 0.5, reason: why);
          expect(s[i + 2].kick, FigureKick.chop, reason: why);
          expect(s[i + 2].at - s[i].at, 0.75, reason: why);
        }
      }
      final roll = s.where((x) => x.kick == FigureKick.roll).toList();
      if (roll.isEmpty) return;
      // Four in the last beat.
      expect(roll, hasLength(4), reason: why);
      expect(roll.first.at % 1, 0, reason: why);
      expect(identical(roll.last, s.last), isTrue, reason: why);
    }

    for (final f in Figure.values) {
      for (var beats = 4; beats <= 16; beats++) {
        shapes(figureSteps(f, beats), '${f.name} $beats');
      }
    }
    final seen = <String>{};
    for (var beats = 1; beats <= 8; beats++) {
      for (var k = 0; k < 100; k++) {
        final s = chopEnd(beats, k / 100);
        if (beats < 2) {
          expect(s, isEmpty);
          continue;
        }
        expect(s, isNotEmpty);
        expect(s.first.at, greaterThanOrEqualTo(0));
        expect(s.last.at + s.last.len, lessThanOrEqualTo(beats));
        shapes(s, 'end $beats $k');
        seen.add([for (final x in s) x.kick.name].join(' '));
      }
    }
    expect(seen, hasLength(3));
  });

  test('a chop is short, but long enough for its punch', () {
    // 16ths of 100 to 240 kicks a minute.
    for (var bpm = 100; bpm <= 240; bpm += 10) {
      final s16 = 15 / bpm;
      for (final k in _cut) {
        final len = chopLen(k, s16);
        final room = k == FigureKick.pick ? 2 * s16 : s16;
        expect(len, greaterThanOrEqualTo(0.045 - 1e-9), reason: '$bpm $k');
        expect(len, lessThanOrEqualTo(0.16), reason: '$bpm $k');
        // A gap before the next one.
        expect(len, lessThanOrEqualTo(0.8 * room + 1e-9), reason: '$bpm $k');
      }
      // At 160: 48 to 73 ms, as measured.
      if (bpm == 160) {
        expect(chopLen(FigureKick.chop, s16), closeTo(0.06, 0.012));
        expect(chopLen(FigureKick.roll, s16), closeTo(0.053, 0.008));
      }
    }
  });

  test('never the same phrase twice in a row, and every one comes up', () {
    for (final answer in [true, false]) {
      final seen = <Figure>{};
      for (var place = 0; place < 4; place++) {
        for (var k = 0; k < 200; k++) {
          for (final before in [null, ...Figure.values]) {
            final f = pickFigure(
              place,
              k / 200,
              before: before,
              answer: answer,
            );
            expect(f, isNot(before));
            seen.add(f);
          }
        }
      }
      expect(seen, Figure.values.toSet(), reason: 'answer $answer');
    }
    // A bar of chops ends a phrase, it never starts one.
    for (var k = 0; k < 200; k++) {
      expect(pickFigure(0, k / 200), isNot(Figure.fill));
      expect(pickFigure(2, k / 200), isNot(Figure.fill));
    }
  });
}
