// The high zaag: a held kick with a synth fused into it. Its sub stands
// still on the kick's note and is the same in both sides, the synth sings
// the overtone it is asked for and nothing moves; the plain kick of the
// same engine hits from its first cycle on.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const _sr = zaagSampleRate;

/// D1 to C#2: the notes the kicks play.
final _notes = [
  for (var s = 2; s <= 13; s++) 32.7032 * math.pow(2, s / 12).toDouble(),
];

/// The strength and phase of [x]'s mid (or side) at [hz], over [sec]
/// seconds from [at].
({double db, double phase}) _tone(
  Float32List x,
  double hz,
  double at,
  double sec, {
  bool side = false,
}) {
  final a = (at * _sr).round(), n = (sec * _sr).round();
  var re = 0.0, im = 0.0;
  for (var i = 0; i < n; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * (i + 0.5) / n);
    final v = side
        ? (x[2 * (a + i)] - x[2 * (a + i) + 1]) / 2
        : (x[2 * (a + i)] + x[2 * (a + i) + 1]) / 2;
    final p = 2 * math.pi * hz * (a + i) / _sr;
    re += w * v * math.cos(p);
    im -= w * v * math.sin(p);
  }
  return (
    db: 20 * math.log(4 * math.sqrt(re * re + im * im) / n + 1e-9) / math.ln10,
    phase: math.atan2(im, re),
  );
}

double _both(Float32List x, double hz, double at, double sec) {
  double p(bool side) =>
      math.pow(10, _tone(x, hz, at, sec, side: side).db / 10).toDouble();
  return 10 * math.log(p(false) + p(true)) / math.ln10;
}

void main() {
  test('the same note is the same sound, inside its peak, without a gap', () {
    for (final tone in HighTone.values) {
      Float32List make() => strikeHigh(tone, hz: 46.25, beat: 0.375, sec: 0.9);
      final x = make();
      expect(make(), x, reason: tone.name);
      expect(x.length, 2 * (0.9 * _sr).round());
      var peak = 0.0;
      for (final v in x) {
        expect(v.isFinite, isTrue);
        peak = math.max(peak, v.abs());
      }
      expect(peak, closeTo(kHighPeak, 0.01), reason: tone.name);
      // Flat on top: loud for its peak.
      var s = 0.0;
      for (final v in x) {
        s += v * v;
      }
      expect(math.sqrt(s / x.length), greaterThan(0.55 * peak));
      // Ends at nothing: no click where it is cut.
      expect(x[x.length - 1].abs(), lessThan(0.01));
      // Never silent for a cycle while it holds.
      for (var i = 0; i + 2000 < x.length ~/ 2 - 400; i += 500) {
        var top = 0.0;
        for (var j = i; j < i + 2000; j++) {
          top = math.max(top, x[2 * j].abs());
        }
        expect(top, greaterThan(0.25 * peak), reason: '${tone.name} at $i');
      }
    }
  });

  test('every note holds level: its sub, and the same in both sides', () {
    for (final tone in HighTone.values) {
      for (final hz in _notes) {
        final x = strikeHigh(tone, hz: hz, beat: 0.375, sec: 1.7);
        final why = '${tone.name} ${hz.toStringAsFixed(1)} Hz';
        final cycle = 4 / hz;
        final first = _tone(x, hz, 0.45, cycle).db;
        for (var t = 0.45; t < 1.55; t += 0.05) {
          expect(_tone(x, hz, t, cycle).db, closeTo(first, 0.7), reason: why);
        }
        final side = _tone(x, hz, 0.5, 1, side: true).db;
        expect(side, lessThan(first - 24), reason: why);
      }
    }
  });

  test('the synth sings what it is asked for, on every kick note', () {
    for (final tone in HighTone.values.skip(1)) {
      for (final hz in _notes) {
        final own = highNotes(tone, hz);
        expect(own, isNotEmpty, reason: '${tone.name} $hz');
        for (final m in own) {
          expect(m * hz, inInclusiveRange(kHighLow, kHighTop));
          // The root, the fifth, the third or the ninth of the kick.
          expect(overtoneStep(m), isIn([0, 7, 4, 2]));
          final x = strikeHigh(
            tone,
            hz: hz,
            beat: 0.375,
            sec: 1.3,
            at: m.toDouble(),
          );
          // Louder than every overtone around it.
          double at(int k) => _both(x, k * hz, 0.4, 0.75);
          final why = '${tone.name} x$m on ${hz.toStringAsFixed(1)} Hz';
          for (var k = m - 4; k <= m + 4; k++) {
            if (k == m) continue;
            expect(at(m), greaterThan(at(k) + 1), reason: '$why against x$k');
          }
          // And clear over the sub it is part of.
          expect(at(m), greaterThan(_both(x, hz, 0.4, 0.75) - 24), reason: why);
        }
      }
    }
  });

  test('nothing slides: every overtone stays where it is', () {
    for (final tone in HighTone.values) {
      const hz = 43.6535;
      final x = strikeHigh(tone, hz: hz, beat: 0.4, sec: 1.9);
      for (final m in [1, 2, 8, 16, 24]) {
        final a = _tone(x, m * hz, 0.4, 0.4);
        if (a.db < -50) continue;
        for (var t = 0.6; t < 1.4; t += 0.2) {
          final b = _tone(x, m * hz, t, 0.4);
          // Its phase against its own frequency stands still (a slide of
          // one cent would turn it by a quarter over the hold).
          var turn = (b.phase - a.phase) / (2 * math.pi);
          turn -= turn.roundToDouble();
          expect(turn.abs(), lessThan(0.04), reason: '${tone.name} x$m at $t');
          expect(b.db, closeTo(a.db, 2.5), reason: '${tone.name} x$m at $t');
        }
      }
    }
  });

  test('it breathes: the top is not the same in every cycle', () {
    // A note with whole cycles in it: 44100 / 42 is 1050 samples.
    const hz = 42.0, cycle = 1050, cycles = 24;
    for (final tone in HighTone.values) {
      final x = strikeHigh(tone, hz: hz, beat: 100, sec: 1.4);
      // Over 6 kHz (two one-pole high-passes), from 0.6 s on.
      for (var c = 0; c < 2; c++) {
        final k = math.exp(-2 * math.pi * 6000 / _sr);
        var x1 = 0.0, y1 = 0.0, y2 = 0.0;
        final top = List.filled(cycle * cycles, 0.0);
        final from = (0.6 * _sr).round();
        for (var i = 0; i < from + top.length; i++) {
          final once = k * (y1 + x[2 * i + c] - x1);
          y2 = k * (y2 + once - y1);
          x1 = x[2 * i + c];
          y1 = once;
          if (i >= from) top[i - from] = y2;
        }
        var all = 0.0, same = 0.0;
        for (var p = 0; p < cycle; p++) {
          var sum = 0.0;
          for (var q = 0; q < cycles; q++) {
            final v = top[q * cycle + p];
            sum += v / cycles;
            all += v * v / cycles;
          }
          same += sum * sum;
        }
        final other = (all - same) / all;
        expect(other, inInclusiveRange(0.2, 0.95), reason: '${tone.name} $c');
      }
    }
  });

  test('the synth comes first, the sub swells in under it', () {
    for (final tone in HighTone.values.skip(1)) {
      final x = strikeHigh(tone, hz: 49, beat: 0.375, sec: 1.2);
      final sub = _tone(x, 49, 0.6, 0.4).db;
      expect(_tone(x, 49, 0, 0.03).db, lessThan(sub - 9), reason: tone.name);
      expect(_tone(x, 49, 0.3, 0.1).db, closeTo(sub, 1.5), reason: tone.name);
      double top(double a, double b) {
        var s = 0.0;
        final i0 = (a * _sr).round(), i1 = (b * _sr).round();
        for (var i = i0 + 1; i < i1; i++) {
          s += math.pow(x[2 * i] - x[2 * i - 2], 2);
        }
        return 10 * math.log(s / (i1 - i0)) / math.ln10;
      }

      expect(top(0.004, 0.05), greaterThan(top(0.6, 1) - 3), reason: tone.name);
    }
  });

  test('the plain kick punches from its first cycle', () {
    final x = strikeHigh(HighTone.none, hz: 43.6535, beat: 0.375, sec: 0.4);
    // Under 200 Hz: two one-pole low-passes are enough here.
    final k = 1 - math.exp(-2 * math.pi * 200 / _sr);
    var a = 0.0, b = 0.0, down = 0.0, up = 0.0;
    for (var i = 0; i < 0.03 * _sr; i++) {
      a += k * ((x[2 * i] + x[2 * i + 1]) / 2 - a);
      b += k * (a - b);
      down = math.min(down, b);
      up = math.max(up, b);
    }
    expect(down, lessThan(-0.2 * kHighPeak));
    expect(up, greaterThan(0.4 * kHighPeak));
  });

  test('no note, no tempo: refused', () {
    void bad(double hz, double beat, [double at = 0]) => expect(
      () => strikeHigh(HighTone.ring, hz: hz, beat: beat, sec: 1, at: at),
      throwsArgumentError,
    );
    bad(0, 0.4);
    bad(double.nan, 0.4);
    bad(50, 0);
    bad(50, 0.4, double.infinity);
    // The shortest there is still is a kick.
    expect(
      strikeHigh(HighTone.ring, hz: 50, beat: 0.4, sec: 0).length,
      greaterThan(0),
    );
  });

  test('the note a kick is held on: under D2, one that stutters under F#2', () {
    final kick = strikeHigh(HighTone.none, hz: 49, beat: 0.375, sec: 0.3);
    for (final (end, told, plays) in [
      (HoldEnd.cut, 73.42, 73.42),
      (HoldEnd.cut, 77.78, 38.89),
      (HoldEnd.stutter, 77.78, 77.78),
      (HoldEnd.stutter, 87.31, 87.31),
      (HoldEnd.stutter, 92.5, 46.25),
    ]) {
      final hold = KickHold(4, beatSec: 0.375, end: end);
      final h = KickHit(0, 1, hold.len, 0.5).withHold(hold);
      double? on;
      HoldCache().of(
        kick,
        _sr,
        h,
        told,
        sound: LongSound.kick,
        held: (hz, frames, beat) {
          on = hz;
          return Float32List(2 * frames)..fillRange(0, 2 * frames, 0.5);
        },
      );
      expect(on, closeTo(plays, 0.01), reason: '${end.name} $told');
    }
  });

  test('a long kick made high is as loud as the kick it takes over', () {
    final kick = strikeHigh(HighTone.none, hz: 49, beat: 0.375, sec: 0.5);
    for (var i = 0; i < kick.length; i++) {
      kick[i] *= 0.6;
    }
    double rms(Float32List x, double a, double b) {
      var s = 0.0;
      for (var i = (a * _sr).round() * 2; i < (b * _sr).round() * 2; i++) {
        s += x[i] * x[i];
      }
      return math.sqrt(s / (b - a) / _sr / 2);
    }

    for (final tone in HighTone.values.skip(1)) {
      final hold = KickHold(4, beatSec: 0.375, high: tone);
      final h = KickHit(
        0,
        1,
        hold.len,
        0.5,
        gateFade: kHoldFade,
      ).withHold(hold);
      final x = HoldCache().of(kick, _sr, h, 49);
      expect(x.length, 2 * (hold.len * _sr).round());
      expect(rms(x, 0.4, 1.2), greaterThan(0.6 * rms(kick, 0.1, 0.4)));
      expect(rms(x, 0.4, 1.2), lessThan(1.6 * rms(kick, 0.1, 0.4)));
      // On the note it is told, up to C#2 in a song tuned a quarter tone
      // sharp, and never up where a long kick has no sub.
      for (final (told, plays) in [
        (36.71, 36.71),
        (71.3, 71.3),
        (82.4, 41.2),
      ]) {
        final y = HoldCache().of(kick, _sr, h, told);
        expect(
          _tone(y, plays, 0.6, 0.5).db,
          greaterThan(_tone(y, plays == told ? told / 2 : told, 0.6, 0.5).db),
          reason: '${tone.name} $told',
        );
      }
    }
  });
}
