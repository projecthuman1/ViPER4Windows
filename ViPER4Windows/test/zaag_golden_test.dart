// The golden guard: a hash of every plan the presets make on two fixed
// songs, takes 0..3. A change that should not move the kicks must keep
// every hash; one that moves them on purpose updates only the entries it
// names (and its commit message says why).
//
// To print a fresh map instead of checking it:
//   ZAAG_GOLDEN_UPDATE=1 flutter test test/zaag_golden_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

Analysis _song(
  double bpm,
  SongKey key,
  List<double> barDb, {
  List<int> barRoots = const [],
  List<double> barBassClarity = const [],
  double bassClarity = 0,
}) {
  final beat = 60 / bpm;
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: key,
    barDb: barDb,
    barRoots: barRoots,
    duration: beats.last,
    bassClarity: bassClarity,
    barBassClarity: barBassClarity,
  );
}

/// The two songs: G is like "Claim it" (128 BPM, G major, quiet 8 bars
/// every 24, the chord moving to G# on every 4th bar); E is the terror
/// test's E minor song at 160 BPM, with an unclear bass on every 3rd bar.
final goldenSongs = <String, Analysis>{
  'G': _song(
    128,
    const SongKey(7, false, 0.6),
    [for (var b = 0; b < 96; b++) b % 24 < 8 ? -20.0 : -10.0],
    barRoots: [for (var b = 0; b < 96; b++) b % 4 == 0 ? 8 : 7],
  ),
  'E': () {
    final bars = [
      ...List.filled(8, -30.0),
      ...List.filled(16, -12.0),
      ...List.filled(8, -26.0),
      ...List.filled(16, -12.0),
    ];
    return _song(
      160,
      const SongKey(4, true, 0.8),
      bars,
      barBassClarity: [
        for (var b = 0; b < bars.length; b++) b % 3 == 0 ? 0.2 : 0.8,
      ],
      bassClarity: 0.2,
    );
  }(),
};

/// The plan as text: every hit and every section, pause, filter and level.
/// Numbers are rounded to whole units of a fixed step, so tiny float noise
/// from a refactor doesn't move a hash.
String planKey(ZaagPlan p) {
  String r(double x, double step) => '${(x / step).round()}';
  String sec(Section s) => '${r(s.start, 1e-4)}-${r(s.end, 1e-4)}';
  final b = StringBuffer();
  for (final h in p.hits) {
    b
      ..write(r(h.t, 1e-4))
      ..write('|${r(h.gain, 0.01)}')
      ..write('|${r(h.maxLen, 0.001)}')
      ..write('|${r(h.duck, 0.01)}')
      ..write('|${h.bank}|${h.step}|${h.rise}')
      ..write('|${r(h.hp, 1)}|${r(h.lp, 1)}')
      ..write('|${r(h.skip, 0.001)}|${h.shift}\n');
  }
  b.write('pauses');
  for (final s in p.pauses) {
    b.write(' ${sec(s)}:${s.cutKicks}:${s.cutMusic}');
  }
  b.write('\nmutes');
  for (final s in p.muteSpans) {
    b.write(' ${sec(s)}');
  }
  b.write('\ndrops');
  for (final t in p.dropTimes) {
    b.write(' ${r(t, 1e-4)}');
  }
  b.write('\nfilters');
  for (final f in p.filters) {
    b.write(
      ' ${sec(f)}:${f.lowPass}:${r(f.fromHz, 1)}:${r(f.toHz, 1)}:'
      '${r(f.curve, 0.01)}',
    );
  }
  b.write('\nlevels');
  for (final l in p.levels) {
    b.write(' ${sec(l)}:${r(l.fromDb, 0.01)}:${r(l.toDb, 0.01)}');
  }
  b.write('\nsections');
  for (final s in p.kickSections) {
    b.write(' ${sec(s)}');
  }
  b.write('\nbuilds');
  for (final s in p.builds) {
    b.write(' ${sec(s)}');
  }
  b
    ..write('\nblocks ${p.blockOn.map((x) => x ? '#' : '.').join()}')
    ..write('\nend ${p.endTime == null ? '-' : r(p.endTime!, 1e-4)}')
    ..write(' fake ${p.fakeEnd == null ? '-' : r(p.fakeEnd!, 1e-4)}')
    ..write(' banks ${p.banks}');
  return b.toString();
}

/// FNV-1a, 64 bit, over the UTF-16 code units, as 16 hex digits.
String fnv64(String s) {
  const prime = 0x100000001b3;
  var h = -3750763034362895579; // 0xcbf29ce484222325
  for (final c in s.codeUnits) {
    h ^= c;
    h *= prime;
  }
  // Dart ints are signed: print the two 32-bit halves.
  String hex(int x) => x.toRadixString(16).padLeft(8, '0');
  return hex(h >>> 32) + hex(h & 0xffffffff);
}

/// The plan each preset makes on [a] at [take], as the app plans it.
ZaagPlan goldenPlan(Analysis a, ZaagPreset p, int take) {
  final o = ZaagOptions();
  p.apply(o);
  return planKicks(
    a,
    tempoPlanFor(a.bpm, o).kickRatio,
    o,
    mix: o.switchUp ? switchUpStyles(o, take) : const [],
    take: take,
  );
}

void main() {
  test('every preset plans the same as recorded', () {
    final got = <String, String>{
      for (final s in goldenSongs.entries)
        for (final p in zaagPresets)
          for (var t = 0; t <= 3; t++)
            '${s.key}|${p.name}|$t': fnv64(
              planKey(goldenPlan(s.value, p, t)),
            ),
    };
    if (Platform.environment['ZAAG_GOLDEN_UPDATE'] == '1') {
      final b = StringBuffer('const _golden = <String, String>{\n');
      for (final e in got.entries) {
        b.writeln("  '${e.key}': '${e.value}',");
      }
      b.write('};');
      // ignore: avoid_print
      print(b);
      return;
    }
    final moved = [
      for (final e in got.entries)
        if (_golden[e.key] != e.value) e.key,
    ];
    expect(moved, isEmpty, reason: 'plans moved: ${moved.join(', ')}');
    expect(got.length, _golden.length);
  });
}

const _golden = <String, String>{
  'G|Uptempo|0': '2ecbf0155e3e5f77',
  'G|Uptempo|1': 'b336d885fb8f2619',
  'G|Uptempo|2': '0ed52b37fb6c4290',
  'G|Uptempo|3': '3616be6b77219270',
  'G|Hard|0': '10f5cb122bf03858',
  'G|Hard|1': 'a99b4837e3be6926',
  'G|Hard|2': 'e959c1f9283ded7c',
  'G|Hard|3': 'fe6d8cedbe4b9e48',
  'G|Raw uptempo|0': 'e1ea71b603884d6b',
  'G|Raw uptempo|1': '7006e1d7642da8ca',
  'G|Raw uptempo|2': 'c9f0b4f903f9a4f2',
  'G|Raw uptempo|3': '0f49325f89649337',
  'G|Hardstyle|0': 'f81b25fc525a33cc',
  'G|Hardstyle|1': 'b2fb18a623fa38c3',
  'G|Hardstyle|2': 'abf7cb92d628637f',
  'G|Hardstyle|3': '490823d8977341ec',
  'G|Hardtekk|0': '954db283730db40d',
  'G|Hardtekk|1': '77f4a9363e305468',
  'G|Hardtekk|2': 'a00365f92f86d6e9',
  'G|Hardtekk|3': '44f81fb52b2951d7',
  'G|Oldschool hardcore|0': '542f3025bacbb998',
  'G|Oldschool hardcore|1': '260f85390b001643',
  'G|Oldschool hardcore|2': '23d5a58f715cf2c6',
  'G|Oldschool hardcore|3': 'ac23535c99733711',
  'G|Terror|0': '59b7403ed6c5c705',
  'G|Terror|1': 'ffcac7c9a7ab585c',
  'G|Terror|2': '31db9fbd7b13c7b5',
  'G|Terror|3': '23bee983ea1fc32e',
  'G|Switch-up|0': 'b5a09df93298d939',
  'G|Switch-up|1': 'fc19bef7b6dbb33e',
  'G|Switch-up|2': 'b2bbe5ab2d4f1dd8',
  'G|Switch-up|3': 'a8e21aa92794c027',
  'G|Slowtempo|0': '314264a5dd86ded3',
  'G|Slowtempo|1': 'b2c5bf563c0d9320',
  'G|Slowtempo|2': '204def77f7ff25fa',
  'G|Slowtempo|3': 'b61fb2ba91630111',
  'G|Zaagahton|0': '3e0c953aab0154ce',
  'G|Zaagahton|1': '248e5b11f14e6ee7',
  'G|Zaagahton|2': '9a490aab290e1ed5',
  'G|Zaagahton|3': 'ee39beb6469b03fd',
  'G|Downtempo|0': '5129d79521b1db51',
  'G|Downtempo|1': 'bda8dca849195da8',
  'G|Downtempo|2': '220f244183c08ee4',
  'G|Downtempo|3': '8cd6b1e22b3d996c',
  'G|Sped up|0': '2f1ebfd626738edf',
  'G|Sped up|1': 'abc5d1450581247b',
  'G|Sped up|2': '93d280721f5baa9b',
  'G|Sped up|3': '46f3a48755ad7935',
  'G|Drops only|0': 'b2793a7cc607a3aa',
  'G|Drops only|1': '1b6d9c0f05296195',
  'G|Drops only|2': 'd738b54ad683ad95',
  'G|Drops only|3': '1a890cb09c5f1783',
  'E|Uptempo|0': '1896cf9c6a622271',
  'E|Uptempo|1': 'ad6031a77549ab37',
  'E|Uptempo|2': 'bf094f645e14e0d7',
  'E|Uptempo|3': '68e5a772d5dd2c58',
  'E|Hard|0': '98cda3ccd78941cb',
  'E|Hard|1': '1abd7947f04995d2',
  'E|Hard|2': 'ae65f8a488df2a56',
  'E|Hard|3': 'c4c559b447bc303c',
  'E|Raw uptempo|0': 'bee0b7ca4e044ca3',
  'E|Raw uptempo|1': '8bd69e478ab748a4',
  'E|Raw uptempo|2': '5f9c2f750340bde9',
  'E|Raw uptempo|3': '7c396d39fda786e2',
  'E|Hardstyle|0': '6492e6bf7bf2979c',
  'E|Hardstyle|1': 'd7d5375f181def2f',
  'E|Hardstyle|2': 'f9c128df0a0051a0',
  'E|Hardstyle|3': '4208eacdd1e62896',
  'E|Hardtekk|0': '7cfbb1b03d0f3396',
  'E|Hardtekk|1': 'c33d0d2090eb4092',
  'E|Hardtekk|2': '5c92e31f1bd2d764',
  'E|Hardtekk|3': '8764775f9f3ff506',
  'E|Oldschool hardcore|0': '05c01fdfc31fd736',
  'E|Oldschool hardcore|1': 'e85e1c9cb3cab157',
  'E|Oldschool hardcore|2': '3d051ff471ff1fd5',
  'E|Oldschool hardcore|3': '5437c086dd5b1b16',
  'E|Terror|0': 'ce19885f2b3dc2ef',
  'E|Terror|1': 'b137b244a2f4c038',
  'E|Terror|2': 'ef64722a8803a7e3',
  'E|Terror|3': '44226d7f308aef59',
  'E|Switch-up|0': '77ed2855304d5461',
  'E|Switch-up|1': '4f6529f2b90d7cfd',
  'E|Switch-up|2': 'ccc52f2dfb60c2b2',
  'E|Switch-up|3': '47a7b0110ad0f800',
  'E|Slowtempo|0': '768e7720575851e6',
  'E|Slowtempo|1': '07b920ca44f9942f',
  'E|Slowtempo|2': '2a71d8734710356d',
  'E|Slowtempo|3': '32641871f17105e2',
  'E|Zaagahton|0': '8fab099c51f67332',
  'E|Zaagahton|1': '70a89af5ac2af39e',
  'E|Zaagahton|2': '75e3c2ef4b19a8fe',
  'E|Zaagahton|3': '8619dba6f84d348d',
  'E|Downtempo|0': 'b671501a58f81cfb',
  'E|Downtempo|1': '7bd07642c613c46e',
  'E|Downtempo|2': '03959cafec16e1ac',
  'E|Downtempo|3': '10ae71e33d9c33a3',
  'E|Sped up|0': '1896cf9c6a622271',
  'E|Sped up|1': 'ad6031a77549ab37',
  'E|Sped up|2': 'bf094f645e14e0d7',
  'E|Sped up|3': '68e5a772d5dd2c58',
  'E|Drops only|0': 'ba4bfb1153c75eea',
  'E|Drops only|1': '924ec37c146c83ce',
  'E|Drops only|2': 'b6019d0ccff66dcb',
  'E|Drops only|3': 'c206bbf7eea1df3d',
};
