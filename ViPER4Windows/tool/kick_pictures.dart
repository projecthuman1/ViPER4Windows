// Measures how every kick of the app looks (its low and its metal over two
// beats) and which feeling words are true of it, and writes both into
// lib/pages/kick_designer_pictures.dart. For after a kick was changed or added.
//
//   dart compile exe -o pictures.exe tool/kick_pictures.dart
//   pictures.exe > numbers.txt
//
// Run it in the folder of the app.

import 'dart:io';
import 'dart:math' as math;

import 'package:viper4windows/pages/kick_designer_outline.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_check.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';

import 'kick_measure.dart';

/// What share of the kicks each word is for: those that have most of it.
const _share = 0.3;

const _file = 'lib/pages/kick_designer_pictures.dart';

/// [x] (0 to 1) as a letter.
String _letter(double x) => String.fromCharCode(97 + (x * 25).round());

/// How much low, metal and grit there is in [base].
({double deep, double metal, double rough}) _measure(KickBase base) {
  final beat = 60 / kUsualAt.bpm, hz = baseNoteHz(base, kUsualAt.homeHz);
  final x = middleOf(
    strikeBase(
      base,
      BeatStrike(
        homeHz: kUsualAt.homeHz,
        beat: beat,
        sec: 4 * beat,
        cut: KickCut.double,
        held: true,
      ),
    ),
  );
  double power(List<double> l) {
    var s = 0.0;
    for (var i = l.length ~/ 8; i < l.length * 7 ~/ 8; i++) {
      s += l[i] * l[i];
    }
    return s;
  }

  final all = power(x);
  final low = power(passed(x, 110));
  final ring = bandOf(x, 700, 4000), top = passed(x, 700, high: true);
  // Grit: what of the metal is another one in the next wave of the low.
  final wave = 44100 / hz;
  var other = 0.0;
  for (var i = x.length ~/ 8; i < x.length * 7 ~/ 8; i++) {
    final at = i - wave, n = at.floor(), f = at - n;
    final d = top[i] - (top[n] * (1 - f) + top[n + 1] * f);
    other += d * d;
  }
  // (A metal that rings at a note of its own is metal, however little there is
  // of it, and no grit.)
  final rings = flavorOfBase(base)?.rings ?? false;
  return (
    deep: low / all,
    metal: rings ? 1 : power(ring) / all,
    rough: rings ? 0 : other / 2 / all,
  );
}

void main() {
  final all = <(BaseKick, List<double>, List<String>)>[];
  for (final b in baseKicks) {
    final sum = [0.0, 0.0, 0.0], tones = <String>[];
    for (var t = 0; t < b.tones; t++) {
      final base = b.base.withTone(t), m = _measure(base);
      sum[0] += m.deep / b.tones;
      sum[1] += m.metal / b.tones;
      sum[2] += m.rough / b.tones;
      final o = KickOutline.of(
        KickDesign(id: 'k_1', base: base, beats: 2),
        kUsualAt,
      );
      tones.add([...o.metal, ...o.low].map(_letter).join());
    }
    all.add((b, sum, tones));
  }
  final least = [
    for (var i = 0; i < 3; i++)
      ([for (final a in all) a.$2[i]]
        ..sort())[(all.length * (1 - _share)).floor()],
  ];
  const names = ['deep', 'metal', 'rough'];
  final out = StringBuffer('''
// Made by tool/kick_pictures.dart, from the sound of the kicks.

/// Per kick of the app ("style/kick"): the words for its feeling, and per tone
/// its metal and then its low in each of the 24 steps of two beats, 'a' (none)
/// to 'z'.
const kKickPictures = <String, (String, List<String>)>{
''');
  for (final (b, m, tones) in all) {
    final words = [
      for (var i = 0; i < 3; i++)
        if (m[i] >= least[i]) names[i],
    ].join(' ');
    stdout.writeln(
      '${'${b.base.style}/${b.label}'.padRight(34)}'
      '${m.map((x) => (100 * x).toStringAsFixed(1).padLeft(6)).join()}  $words',
    );
    out.writeln("  '${b.base.style}/${b.base.kick}': ('$words', [");
    for (final t in tones) {
      final n = math.min(48, t.length);
      out
        ..writeln("    '${t.substring(0, n)}'")
        ..writeln("        '${t.substring(n)}',");
    }
    out.writeln('  ]),');
  }
  out.writeln('};');
  File(_file).writeAsStringSync('$out');
}
