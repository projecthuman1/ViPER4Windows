// The favourite of the ready-made kicks sounds as it did when it was picked by
// ear: its levels in eight bands, in each of its four beats, against those that
// were read from the recording it was heard in (170 BPM, on F sharp).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_check.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';

const _sr = 44100;
const _beat = 60 / 170;

/// Where one band ends and the next one starts, Hz.
const _edges = [80.0, 200.0, 500.0, 1100.0, 2200.0, 4500.0, 9000.0];

/// dB under the whole kick: beat by beat, from the lowest band up.
const _heard = <List<double>>[
  [-3.19, -18.74, -19.36, -12.21, -7.70, -13.77, -16.78],
  [-0.19, -13.09, -23.16, -19.90, -17.46, -21.25, -24.05],
  [-0.10, -13.06, -23.37, -20.23, -17.65, -21.62, -24.38],
  [-0.25, -13.24, -23.24, -19.26, -16.71, -20.57, -23.34],
];

double _db(double p) => 10 * math.log(p + 1e-14) / math.ln10;

/// [x] over ([high]) or under [hz], two equal filters in a row.
void _filter(Float64List x, double hz, {bool high = false}) {
  final w = 2 * math.pi * hz / _sr;
  for (final q in const [0.541, 1.307]) {
    final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al;
    final b1 = (high ? -1 - c : 1 - c) / a0;
    final b0 = (high ? 1 + c : 1 - c) / 2 / a0;
    final a1 = -2 * c / a0, a2 = (1 - al) / a0;
    var z1 = 0.0, z2 = 0.0;
    for (var i = 0; i < x.length; i++) {
      final v = x[i], y = b0 * v + z1;
      z1 = b1 * v - a1 * y + z2;
      z2 = b0 * v - a2 * y;
      x[i] = y;
    }
  }
}

/// The first four beats of [x] (stereo) as in [_heard].
List<List<double>> levels(Float32List x) {
  final one = (_beat * _sr).round(), n = 4 * one;
  final rest = Float64List(n);
  var all = 0.0;
  for (var i = 0; i < n; i++) {
    rest[i] = (x[2 * i] + x[2 * i + 1]) / 2;
    all += rest[i] * rest[i];
  }
  final out = [for (var b = 0; b < 4; b++) <double>[]];
  for (final hz in [..._edges, null]) {
    final band = Float64List.fromList(rest);
    if (hz != null) {
      _filter(band, hz);
      _filter(rest, hz, high: true);
    }
    for (var b = 0; b < 4; b++) {
      var e = 0.0;
      for (var i = b * one; i < (b + 1) * one; i++) {
        e += band[i] * band[i];
      }
      out[b].add(_db(4 * e / all));
    }
  }
  return out;
}

void main() {
  final k = readyKicks.first;

  test('it sounds as it was heard', () {
    final x = strikeDesign(
      k,
      const BeatStrike(
        homeHz: 46.25,
        beat: _beat,
        sec: 4.05 * _beat,
        sr: _sr,
        held: true,
      ),
    );
    final now = levels(x);
    for (var b = 0; b < 4; b++) {
      for (var i = 0; i < _heard[b].length; i++) {
        expect(now[b][i], closeTo(_heard[b][i], .35), reason: 'beat $b, $i');
      }
    }
  });

  test('a kick that was saved before keeps its sound, a new one is calm', () {
    final now = KickDesign(id: 'k_a', base: k.base, metalDb: 2);
    final saved = now.toJson(), old = {...saved}..remove('calm');
    expect(KickDesign.fromJson(saved)!.calm, isTrue);
    final was = KickDesign.fromJson(old)!;
    expect(was.calm, isFalse);
    expect(was.copyWith(metalDb: 3).calm, isFalse);
    expect(KickDesign.fromJson(was.toJson())!.calm, isFalse);
    expect(was.sound, isNot(now.sound));
    const s = BeatStrike(homeHz: 46.25, beat: _beat, sec: _beat, sr: _sr);
    expect(strikeDesign(was, s), isNot(strikeDesign(now, s)));
  });

  test('it is a good kick, in slow and quick songs, and gallops', () {
    expect(firstKick().id, k.id);
    expect(
      (k.name, k.beats, k.move.single.gallop),
      ('Grumpy Hammer', 4, Gallop.longShort),
    );
    for (final r in readyKicks) {
      for (final at in [
        kUsualAt,
        (bpm: 150.0, homeHz: 55.0),
        (bpm: 200.0, homeHz: 41.2),
      ]) {
        expect(checkKick(r, at: at).good, isTrue, reason: '${r.name} $at');
      }
    }
  });
}
