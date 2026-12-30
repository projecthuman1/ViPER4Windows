// Measures what every kick of the app needs for the gallops of the kick
// designer, and writes it into lib/services/zaag/zaag_move_fit.dart. For after
// a kick was changed or added.
//
//   dart compile exe -o fit.exe tool/kick_fit.dart
//   fit.exe rows 0/3 > 0.txt      (a third of the kicks; the others beside it)
//   fit.exe write 0.txt 1.txt 2.txt
//
// Run it in the folder of the app.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';
import 'package:viper4windows/services/zaag/zaag_move_fit.dart';

import 'kick_measure.dart';

const _home = 46.25, _beat = 60 / 170, _sr = 44100;

/// How deep the kick moves that the favourite gallop is of, dB to the ear, and
/// how deep it may be before it is turned down.
const _aim = 11.6, _most = 14.0, _turnedTo = 13.0;

/// How far the low of a row of fast hits, each with its air, may be under that
/// of a whole kick, dB.
const _thin = -9.0;

/// The styles whose kick is a knock and then its bass: in a row of fast hits
/// the two fall apart (heard, and the user did not like it).
const _noRows = {'Hardtekk', 'Tekk bounce'};

BeatStrike _held(double beats, {double beat = _beat, double hz = _home}) =>
    BeatStrike(
      homeHz: hz,
      beat: beat,
      sec: beats * beat,
      held: true,
      cut: KickCut.double,
    );

BeatStrike _short(KickCut cut) =>
    BeatStrike(homeHz: _home, beat: _beat, sec: cut.beats * _beat, cut: cut);

KickDesign _with(KickBase base, Gallop g) =>
    KickDesign(id: 'fit', base: base, beats: 8, move: [BeatMove(g)]);

/// [design] as it is with [fit].
Float32List _strike(KickDesign design, KickFit fit, BeatStrike s) => shapeKick(
  strikeRaw(
    design,
    BeatStrike(
      homeHz: s.homeHz,
      beat: s.beat,
      sec: s.sec + kShapeAhead,
      held: s.held,
      cut: s.cut,
    ),
    fit: fit,
  ),
  design,
  beat: s.beat,
  hz: baseNoteHz(design.base, s.homeHz),
  frames: s.frames,
  held: s.held,
  fit: fit,
);

List<double> _metal(Float32List s, [double beat = _beat]) =>
    stepsOf(passed(middleOf(s), 700, high: true), beat);

String _letters(List<double> steps) {
  final top = steps.reduce(math.max);
  return String.fromCharCodes([
    for (final v in steps) 97 + (top - v).round().clamp(0, 25),
  ]);
}

/// How another sound the kick holds than what it starts with, dB.
double _overGap(Float32List s) {
  final x = middleOf(s), d = <double>[];
  for (var f = 130.0; f < 9000; f *= 2) {
    final y = bandOf(x, f, math.min(20000, f * 2));
    d.add(
      levelOf(y, 0.08 * _beat, 0.13 * _beat) -
          levelOf(y, 0.45 * _beat, 0.4 * _beat),
    );
  }
  final m = d.reduce((a, b) => a + b) / d.length;
  return d.fold(0.0, (s, x) => s + (x - m).abs()) / d.length;
}

/// The low of a row of [cut] against that of a whole kick, dB.
double _rowLow(KickBase base, KickCut cut) {
  double low(Float32List x, double from, double len) =>
      levelOf(bandOf(middleOf(x), 30, 110), from, len);
  final whole = low(
    strikeBase(base, _short(KickCut.whole)),
    0.15 * _beat,
    0.5 * _beat,
  );
  final len = (cut.beats * _beat * _sr).round();
  final row = Float32List(12 * len);
  final air = (math.min(0.012, 0.16 * len / _sr) * _sr).round();
  final fade = (0.006 * _sr).round();
  final one = strikeBase(base, _short(cut));
  for (var k = 0; k < 6; k++) {
    for (var i = 0; i < math.min(len, one.length ~/ 2); i++) {
      final g = ((len - air - i) / fade).clamp(0.0, 1.0);
      row[2 * (k * len + i)] = one[2 * i] * g;
      row[2 * (k * len + i) + 1] = one[2 * i + 1] * g;
    }
  }
  return low(row, len / _sr, 4 * len / _sr) - whole;
}

/// What of [base] can be pulled without anything to hear.
Set<KickPart> _dead(KickBase base, KickFit fit) {
  final x = strikeBase(base, _held(2.5));
  KickDesign d({
    double hitDb = 0,
    double fall = 0,
    double metalDb = 0,
    double dirt = 0,
  }) => KickDesign(
    id: 'fit',
    base: base,
    beats: 2,
    hitDb: hitDb,
    hitMs: 40,
    fall: fall,
    fallMs: 120,
    metalDb: metalDb,
    dirt: dirt,
  );
  double apart(KickDesign k, double from, double to) =>
      otherSound(x, _strike(k, fit, _held(2.5)), from, to);
  // Of the fall: what of the low is another one, against the low it holds.
  final hz = baseNoteHz(base, _home);
  final low = passed(middleOf(x), 2 * hz);
  final fallen = passed(
    middleOf(_strike(d(fall: 14), fit, _held(2.5))),
    2 * hz,
  );
  final other = Float64List.fromList([
    for (var i = 0; i < low.length; i++) fallen[i] - low[i],
  ]);
  return {
    if (apart(d(hitDb: -6), 0, 0.05) + apart(d(hitDb: 6), 0, 0.05) < 3)
      KickPart.hit,
    if (levelOf(other, 0.004, 0.11) - levelOf(low, 0.4, 0.5) < -12)
      KickPart.fall,
    if (apart(d(metalDb: 6), 0.02, 0.7) < 1.5) KickPart.metal,
    if (apart(d(dirt: 1), 0.02, 0.7) < 1.5) KickPart.dirt,
  };
}

KickFit _measure(KickBase base) {
  final recipe = base.style == 'KRACH';
  final plain = strikeBase(base, _held(7.15));
  final own = _metal(plain);
  final reference = _metal(
    strikeBase(
      const KickBase('KRACH', 'krach_dark'),
      // (The one the gallop was picked on.)
      _held(7.15).electric,
    ),
  );
  final fav = _with(base, Gallop.favourite);
  final still = _with(base, Gallop.still);

  final row = {
    for (final c in const [KickCut.third, KickCut.quarter, KickCut.sixth])
      c: _rowLow(base, c),
  };
  KickFit fit({
    double body = -2,
    double? floor = -24,
    double ear = 11.6,
    double evens = 0,
    bool stands = false,
    int from = 0,
    String? sways,
    Set<KickPart> dead = const {},
  }) => KickFit(
    body: body,
    over: KickFit.overFor(body),
    floor: floor,
    from: from,
    ear: ear,
    dead: dead,
    weakRow: row[KickCut.third]! < _thin || _noRows.contains(base.style),
    thirdsOnly:
        !_noRows.contains(base.style) &&
        row[KickCut.third]! >= _thin &&
        (row[KickCut.quarter]! < _thin || row[KickCut.sixth]! < _thin),
    recipe: recipe,
    moves: _letters(own),
    sways: sways,
    evens: evens,
    still: stands,
  );

  // Can it stand still, and does the gallop come out clearer when it does?
  final swings = swingOf(own);
  String? sways;
  var evens = 0.0, stands = false;
  if (recipe) {
    final rest = _metal(_strike(still, fit(floor: null), _held(7.15)));
    if (swingOf(rest) > 2.5) {
      sways = _letters(rest);
      evens = 1;
    }
    final now = _metal(
      _strike(still, fit(floor: null, sways: sways, evens: evens), _held(7.15)),
    );
    stands = swings >= 3 && swingOf(now) <= 5;
    stderr.writeln(
      '$base stands within ${swingOf(now).toStringAsFixed(1)} '
      '(before ${swingOf(rest).toStringAsFixed(1)})',
    );
  } else if (swings >= 3) {
    final tries = [
      for (final (bpm, hz) in const [(170, _home), (140, 41.2), (205, 58.3)])
        swingOf(
          _metal(
            _strike(
              still,
              fit(stands: true),
              _held(7.15, beat: 60 / bpm, hz: hz),
            ),
            60 / bpm,
          ),
        ),
    ];
    stands = tries.reduce(math.max) <= math.min(5, 0.7 * swings);
    double like(double evens) =>
        alike(_metal(_strike(fav, fit(evens: evens), _held(7.15))), reference);
    final before = like(0), after = like(1);
    if (stands && after > before + 0.03) evens = 1;
    stderr.writeln(
      '$base moves ${swings.toStringAsFixed(1)}, stands within '
      '${tries.map((v) => v.toStringAsFixed(1)).join(' ')}; favourite '
      '${before.toStringAsFixed(2)} -> ${after.toStringAsFixed(2)}',
    );
  }

  // How far the body has to give way.
  double ear(KickFit f) =>
      swingOf(stepsOf(heardOf(_strike(fav, f, _held(7.15))), _beat, from: 2));
  final int from;
  if (recipe) {
    from = 0;
  } else {
    from = _overGap(plain) > 5 ? 1 : 0;
  }
  KickFit at({double body = -2, double? floor = -24}) => fit(
    body: body,
    floor: floor,
    evens: evens,
    sways: sways,
    from: from,
    stands: stands,
  );
  KickFit found;
  if (recipe) {
    found = at(floor: null);
    if (base.kick != 'krach_dark' && ear(found) > _most) found = at();
  } else if (ear(at(floor: null)) > _aim) {
    found = at();
  } else {
    // (With the metal gone all the way.)
    var low = -9.0, high = -2.0;
    if (ear(at(body: low, floor: null)) > _aim) {
      for (var i = 0; i < 7; i++) {
        final m = (low + high) / 2;
        if (ear(at(body: m, floor: null)) > _aim) {
          low = m;
        } else {
          high = m;
        }
      }
    }
    found = at(body: (low * 10).round() / 10, floor: null);
  }
  var deep = ear(found);
  if (deep > _most) {
    var low = -24.0, high = -6.0;
    for (var i = 0; i < 7; i++) {
      final m = (low + high) / 2;
      if (ear(at(body: found.body, floor: m)) > _turnedTo) {
        low = m;
      } else {
        high = m;
      }
    }
    found = at(body: found.body, floor: (high * 10).round() / 10);
    deep = ear(found);
  }
  return fit(
    body: found.body,
    floor: found.floor,
    from: from,
    ear: deep,
    evens: evens,
    sways: sways,
    stands: stands,
    dead: _dead(base, found),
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
  // write
  final rows = {
    for (final f in args.skip(1))
      for (final l in File(f).readAsLinesSync())
        if (l.contains('|')) l.split('|')[0]: l.split('|')[1],
  };
  final file = File('lib/services/zaag/zaag_move_fit.dart');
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
    final tones = [
      for (var t = 0; t < b.tones; t++)
        rows['${b.base.withTone(t)}'] ??
            (throw StateError('No row for ${b.base.withTone(t)}')),
    ];
    out.writeln("  '${b.base.style}/${b.base.kick}': [");
    for (final r in tones) {
      final p = r.split(' ');
      out.writeln(
        p.length < 8
            ? "    '$r',"
            : "    '${p.take(7).join(' ')} '\n        '${p[7]}',",
      );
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
