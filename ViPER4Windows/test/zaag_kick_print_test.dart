// The sound of every KRACH and Industrial kick, as it was approved by ear: how
// loud it is in eight bands, at its start and after it, and beside the middle,
// for a short hit, a whole one and a held one. A change of a kick that can be
// heard moves one of these by more than a tenth of a dB.
//
// To write the levels down again, after a change that was heard and wanted:
//   ZAAG_PRINT_UPDATE=1 flutter test test/zaag_kick_print_test.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';

import 'zaag_kick_prints.dart';

const _sr = 44100;

/// Where one band ends and the next one starts, Hz.
const _edges = [80.0, 200.0, 500.0, 1100.0, 2200.0, 4500.0, 9000.0];

/// Quieter than this is nothing to compare, dB.
const _floor = -60.0;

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

/// The levels of [x]: each band in the first 60 ms and in all of the rest, and
/// what is only at the sides, dB.
List<double> _print(Float32List x) {
  final n = x.length ~/ 2, cut = (0.06 * _sr).round();
  double level(Float64List v, int from, int to) {
    var s = 0.0;
    for (var i = from; i < to; i++) {
      s += v[i] * v[i];
    }
    return _db(s / math.max(1, to - from));
  }

  final side = Float64List(n), rest = Float64List(n);
  for (var i = 0; i < n; i++) {
    rest[i] = (x[2 * i] + x[2 * i + 1]) / 2;
    side[i] = (x[2 * i] - x[2 * i + 1]) / 2;
  }
  final out = <double>[];
  for (final hz in [..._edges, null]) {
    final band = Float64List.fromList(rest);
    if (hz != null) {
      _filter(band, hz);
      _filter(rest, hz, high: true);
    }
    out
      ..add(level(band, 0, cut))
      ..add(level(band, cut, n));
  }
  return [...out, level(side, 0, n)];
}

void main() {
  final update = Platform.environment['ZAAG_PRINT_UPDATE'] != null;
  final now = <String, List<double>>{};
  final known = <String>{};
  for (final style in const [kKrachStyle, kIndustrialStyle]) {
    final own = ownKicks[style]!;
    for (final f in {...own.flavors, ?own.breakDrop}) {
      for (var v = 0; v < f.variations; v++) {
        for (final (name, cut, sec, held) in const [
          ('short', KickCut.half, 0.1875, false),
          ('whole', KickCut.whole, 0.375, false),
          ('held', KickCut.double, 1.5, true),
        ]) {
          // (KRACH twice: the driven ones, and those from before them, which are in
          // saved edits.)
          final both = style == kKrachStyle && f.id != 'krach_drop';
          for (final driven in both ? const [false, true] : const [true]) {
            final id =
                '${f.id} ${v + 1} $name${both && driven ? ' driven' : ''}';
            known.add(id);
            test(id, () {
              final got = _print(
                f.strike(
                  BeatStrike(
                    homeHz: 43.65,
                    beat: 0.375,
                    sec: sec,
                    variation: v,
                    cut: cut,
                    held: held,
                    driven: driven,
                  ),
                ),
              );
              now[id] = got;
              if (update) return;
              final want = [
                for (final w in (kKickPrints[id] ?? '').split(' '))
                  ?double.tryParse(w),
              ];
              expect(
                want,
                hasLength(got.length),
                reason: 'a kick not known yet',
              );
              for (final (i, w) in want.indexed) {
                expect(
                  math.max(_floor, got[i]),
                  closeTo(math.max(_floor, w), 0.1),
                  reason:
                      'level $i (two a band, at the start and after; the last one '
                      'is the sides)',
                );
              }
            });
          }
        }
      }
    }
  }

  test('none of them is gone', () {
    String two(double x) => x.toStringAsFixed(2);
    if (!update) return expect(known, kKickPrints.keys.toSet());
    final out = StringBuffer()
      ..writeln('// Written by zaag_kick_print_test.dart: see there.')
      ..writeln()
      ..writeln('const kKickPrints = <String, String>{');
    now.forEach((id, v) {
      out
        ..writeln("  '$id':")
        ..writeln("      '${v.take(8).map(two).join(' ')} '")
        ..writeln("      '${v.skip(8).map(two).join(' ')}',");
    });
    out.writeln('};');
    File('test/zaag_kick_prints.dart').writeAsStringSync('$out');
  });
}
