import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

const _sr = 44100;

double _hz(int pc) => 440 * math.pow(2, (pc + 24 - 69) / 12).toDouble();

/// A C# minor song on [roots], each bar as sure as [conf] says; [bass]: the
/// bars whose bass holds their root.
Analysis _song(List<int> roots, List<double> conf, {Set<int> bass = const {}}) {
  final n = roots.length;
  return Analysis(
    bpm: 120,
    beats: [for (var i = 0; i <= 4 * n; i++) i * 0.5],
    downbeat: 0,
    key: const SongKey(1, true, 0.9),
    barDb: List.filled(n, -10),
    barRoots: roots,
    barRootConf: conf,
    barKeyConf: List.filled(n, 1.0),
    barTopPcs: [
      for (final r in roots) [r, (r + 7) % 12],
    ],
    barBassHz: [for (final r in roots) _hz(r)],
    barBassStable: [for (var b = 0; b < n; b++) bass.contains(b) ? 1.0 : 0.0],
    duration: 2.0 * n,
  );
}

/// A kick held on 50 Hz with partials at [parts] (harmonic: level).
Float32List _kick(Map<int, double> parts) => Float32List.fromList([
  for (var i = 0; i < _sr; i++)
    () {
      final t = (i ~/ 2) / _sr;
      var v = 0.6 * math.sin(2 * math.pi * 50 * t);
      for (final e in parts.entries) {
        v += e.value * math.sin(2 * math.pi * 50 * e.key * t);
      }
      return v;
    }(),
]);

double _level(Float32List x, double hz) {
  var re = 0.0, im = 0.0;
  const from = 4410, n = 13230;
  for (var i = 0; i < n; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    final p = 2 * math.pi * hz * i / _sr;
    re += w * x[2 * (from + i)] * math.cos(p);
    im += w * x[2 * (from + i)] * math.sin(p);
  }
  return 10 * math.log(re * re + im * im) / math.ln10;
}

void main() {
  group('the chord loop', () {
    const loop = [1, 11, 9, 8]; // C# B A G#
    final roots = [for (var i = 0; i < 16; i++) loop[i % 4]];

    test('names the chord of an unclear bar', () {
      final read = [...roots]..[6] = 1; // the A bar, misread
      final a = _song(read, [for (var b = 0; b < 16; b++) b == 6 ? 0.0 : 1.0]);
      expect(safeRoot(a, 6), 9);
      expect(safeNote(a, 6).backed, isFalse);
      for (var b = 0; b < 16; b++) {
        expect(safeRoot(a, b), roots[b], reason: 'bar $b');
      }
    });

    test('is left out where it is not playing', () {
      // Two loops with eight bars of drums between them.
      final a = _song(
        [...roots.take(8), ...List.filled(8, 1), ...roots.take(8)],
        [for (var b = 0; b < 24; b++) b >= 8 && b < 16 ? 0.0 : 1.0],
      );
      expect(safeRoot(a, 12), 1);
      expect(safeRoot(a, 13), 1);
    });

    test('needs a loop: changing chords name nothing', () {
      final walk = [1, 4, 8, 6, 11, 9, 1, 3, 6, 8, 4, 1];
      final a = _song(walk, [for (var b = 0; b < 12; b++) b == 6 ? 0.0 : 1.0]);
      expect(loopRoot(a, 6, (b) => b != 6), isNull);
    });
  });

  test('a note outside the key is played only when the bass holds it '
      'somewhere', () {
    final roots = [1, 10, 1, 1, 10, 1]; // A# in C# minor
    final conf = List.filled(6, 1.0);
    expect(safeRoot(_song(roots, conf), 1), 1);
    expect(safeRoot(_song(roots, conf, bass: {4}), 1), 10);
  });

  test('every kick plays its note in one octave (D1 to C#2)', () {
    for (var k = 0; k < 12; k++) {
      for (var n = 0; n < 12; n++) {
        expect(k + kickTuning(k, n), inInclusiveRange(2, 13));
      }
    }
  });

  group('the ring of a kick', () {
    const cSharpMinor = SongKey(1, true, 0.9);
    test('what fits a note', () {
      for (final i in [0, 7]) {
        expect(partialFits(cSharpMinor, 1, i), isTrue);
      }
      for (final i in [1, 2, 6, 11]) {
        expect(partialFits(cSharpMinor, 1, i), isFalse);
      }
      expect(partialFits(cSharpMinor, 1, 3), isTrue); // E
      expect(partialFits(cSharpMinor, 1, 4), isFalse); // E#
      expect(partialFits(cSharpMinor, 9, 4), isTrue); // C# over A
    });

    test('a loud tritone or wrong third comes down, the rest stays', () {
      // 3: a fifth. 10: a major third. 11: a tritone.
      final kick = _kick({3: 0.2, 10: 0.2, 11: 0.3});
      final out = tidyKick(kick, _sr, (i) => partialFits(cSharpMinor, 1, i));
      expect(_level(out, 550) - _level(kick, 550), lessThan(-6));
      expect(_level(out, 500) - _level(kick, 500), lessThan(-4));
      expect(_level(out, 150) - _level(kick, 150), closeTo(0, 0.5));
      expect(_level(out, 50) - _level(kick, 50), closeTo(0, 0.3));
      // The attack is the kick's own.
      for (var i = 0; i < 2 * 600; i++) {
        expect(out[i], kick[i]);
      }
    });

    test('a kick that fits comes back as it is', () {
      final kick = _kick({3: 0.3, 8: 0.2, 11: 0.02});
      expect(
        identical(
          tidyKick(kick, _sr, (i) => partialFits(cSharpMinor, 1, i)),
          kick,
        ),
        isTrue,
      );
    });
  });
}
