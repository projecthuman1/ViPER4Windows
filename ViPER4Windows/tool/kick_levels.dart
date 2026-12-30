// Measures how loud every kick of the app is, and what a long one and the hits
// of a row need to go with whole kicks, and writes it into
// lib/services/zaag/zaag_kick_levels.dart. For after a kick was changed or added
// (and after kick_fit.dart).
//
//   dart compile exe -o levels.exe tool/kick_levels.dart
//   levels.exe rows 0/3 > 0.txt      (a third of the kicks; the others beside it)
//   levels.exe write 0.txt 1.txt 2.txt
//
// Run it in the folder of the app.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_kick_levels.dart';

import 'kick_measure.dart';

const _home = 46.25, _sr = 44100;

/// A long one: at most so far under whole kicks, its low and to the ear, and
/// the most it is brought up for that, dB. In between is where nothing is done.
const _low = -1.0, _ear = -2.0, _most = 4.0, _mostLoud = 3.0;

/// The low of a row is brought up to here, dB against whole kicks.
const _row = -5.0;

Float32List _strike(KickBase base, HitMove m, BeatStrike s) =>
    strikeDesign(KickDesign.moved(base, m), s);

/// Its level to the ear: the louder half of a long one and of a whole one.
double _level(KickBase base) {
  const beat = 60 / 170;
  double loud(Float32List x) {
    final h = heardOf(x), l = <double>[];
    for (var t = 0.0; (t + 0.04) * _sr <= h.length; t += 0.04) {
      l.add(math.pow(10, levelOf(h, t, 0.04) / 10).toDouble());
    }
    l.sort((a, b) => b.compareTo(a));
    final half = l.take((l.length + 1) ~/ 2);
    return dbOf(half.reduce((a, b) => a + b) / half.length);
  }

  final whole = strikeBase(
    base,
    BeatStrike(homeHz: _home, beat: beat, sec: beat),
  );
  final held = strikeBase(
    base,
    BeatStrike(
      homeHz: _home,
      beat: beat,
      sec: 4 * beat,
      cut: KickCut.double,
      held: true,
    ),
  );
  return (loud(whole) + loud(held)) / 2;
}

/// What a long one of [base] with the favourite gallop needs.
(double, double) _held(KickBase base) {
  final beat = 60 / (base.style == 'Hardstyle' ? 150 : 170);
  final n = (beat * _sr).round();
  final one = strikeBase(
    base,
    BeatStrike(homeHz: _home, beat: beat, sec: beat),
  );
  final four = Float32List(8 * n);
  for (var k = 0; k < 4; k++) {
    for (var i = 0; i < math.min(one.length, 2 * n); i++) {
      four[2 * k * n + i] = one[i];
    }
  }
  double low(Float32List s) =>
      levelOf(bandOf(middleOf(s), 30, 110), 0, 4 * beat);
  double ear(Float32List s) => levelOf(heardOf(s), 0, 4 * beat);
  final wantLow = low(four), wantEar = ear(four);
  var lowDb = 0.0, loud = 0.0;
  for (var i = 0; i < 20; i++) {
    final x = _strike(
      base,
      HitMove([BeatMove(Gallop.favourite)], lowDb: lowDb, loud: loud),
      BeatStrike(
        homeHz: _home,
        beat: beat,
        sec: 4 * beat,
        cut: KickCut.double,
        held: true,
      ),
    );
    final l = low(x) - wantLow, e = ear(x) - wantEar;
    if (l < _low && lowDb + loud < _most) {
      lowDb += 0.5;
    } else if (e < _ear && loud < _mostLoud) {
      loud += 0.5;
      // (Its low has no room for more.)
      if (l > _low + 0.5) lowDb = math.max(-2, lowDb - 0.5);
    } else {
      break;
    }
  }
  return (lowDb, loud);
}

/// The low of the row t-t-t-t-ttt against that of whole kicks, at the worst of
/// the usual tempos, dB. [sixths]: whether its last three are that quick.
double _rowLow(KickBase base, double lowDb, {required bool sixths}) {
  var worst = double.infinity;
  for (final bpm in const [150, 170, 190]) {
    final beat = 60 / bpm, n = (beat * _sr).round();
    final m = HitMove(const [BeatMove.own], lowDb: lowDb);
    Float64List hit(KickCut c, [HitMove? m]) {
      final s = BeatStrike(
        homeHz: _home,
        beat: beat,
        sec: c.beats * beat,
        cut: c,
      );
      return middleOf(m == null ? strikeBase(base, s) : _strike(base, m, s));
    }

    void put(Float64List to, Float64List x, double at, double len, double g) {
      final p = (at * n).round(), l = (len * n).round();
      final air = (math.min(0.012, 0.16 * len * beat) * _sr).round();
      for (var i = 0; i < math.min(l, x.length) && p + i < to.length; i++) {
        to[p + i] = g * x[i] * ((l - air - i) / (0.006 * _sr)).clamp(0, 1);
      }
    }

    final whole = hit(KickCut.whole), quarter = hit(KickCut.quarter, m);
    final last = sixths ? hit(KickCut.sixth, m) : quarter;
    final all = Float64List(8 * n), row = Float64List(8 * n);
    for (var k = 0; k < 8; k++) {
      put(all, whole, k / 1, 1, 1);
    }
    put(row, whole, 1, 1, 1);
    for (var k = 0; k < 4; k++) {
      put(row, quarter, 2 + k / 4, 1 / 4, 0.85);
    }
    for (var k = 0; k < (sixths ? 3 : 2); k++) {
      put(
        row,
        last,
        3 + (sixths ? k / 6 : k / 4),
        sixths ? 1 / 6 : 1 / 4,
        0.85,
      );
    }
    double low(Float64List x) =>
        levelOf(bandOf(x, 30, 110), 2 * beat, 1.5 * beat);
    worst = math.min(worst, low(row) - low(all));
  }
  return worst;
}

KickLevels _measure(KickBase base) {
  final (heldLow, heldLoud) = _held(base);
  var low = 0.0, row = _rowLow(base, 0, sixths: true);
  while (row < _row && low < _most) {
    low += 0.5;
    row = _rowLow(base, low, sixths: true);
  }
  return KickLevels(
    ear: _level(base),
    heldLow: heldLow,
    heldLoud: heldLoud,
    rowLow: low,
    row: row,
    quarters: _rowLow(base, low, sixths: false),
  );
}

void main(List<String> args) {
  if (args.first == 'rows') {
    final part = args.length > 1 ? args[1].split('/') : ['0', '1'];
    final nth = int.parse(part[0]), of = int.parse(part[1]);
    var i = 0;
    for (final b in baseKicks) {
      for (var t = 0; t < b.tones; t++) {
        if (i++ % of != nth) continue;
        final base = b.base.withTone(t);
        stdout.writeln('$base|${_measure(base).toRow()}');
      }
    }
    return;
  }
  final rows = {
    for (final f in args.skip(1))
      for (final l in File(f).readAsLinesSync())
        if (l.contains('|')) l.split('|')[0]: l.split('|')[1],
  };
  final file = File('lib/services/zaag/zaag_kick_levels.dart');
  final text = file.readAsStringSync().replaceAll('\r\n', '\n');
  final at = text.indexOf('const _table = ');
  // (What is struck here of KRACH are its driven kicks. The rows of those before
  // them, which are in saved edits, stay as they are.)
  final was = {
    for (final m in RegExp(
      r"  '(KRACH/\w+)': \[.*?\n  \],\n",
      dotAll: true,
    ).allMatches(text.substring(at, text.indexOf('\n};', at) + 1)))
      m[1]: m[0]!,
  };
  final out = StringBuffer('const _table = <String, List<String>>{\n');
  void write(BaseKick b) {
    out.writeln("  '${b.base.style}/${b.base.kick}': [");
    for (var t = 0; t < b.tones; t++) {
      final row = rows['${b.base.withTone(t)}'];
      if (row == null) throw StateError('No row for ${b.base.withTone(t)}');
      out.writeln("    '$row',");
    }
    out.writeln('  ],');
  }

  for (final b in baseKicks) {
    b.base.style == 'KRACH' ? out.write(was['KRACH/${b.base.kick}']) : write(b);
  }
  out.writeln('};\n');
  out.writeln(
    '/// The same for the driven kicks of KRACH ([BeatStrike.driven]).\n'
    'const _driven = <String, List<String>>{',
  );
  for (final b in baseKicks) {
    if (b.base.style == 'KRACH') write(b);
  }
  out.writeln('};');
  file.writeAsStringSync('${text.substring(0, at)}$out');
  stdout.writeln('${rows.length} rows written.');
}
