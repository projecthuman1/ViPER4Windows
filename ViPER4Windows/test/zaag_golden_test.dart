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
  'G|Uptempo|0': '65c5066dfe39a507',
  'G|Uptempo|1': '42250cdaae45a5f3',
  'G|Uptempo|2': '4ed09601cb1e3ee6',
  'G|Uptempo|3': '4b6d04872e4e50e3',
  'G|Hard|0': '232ab2e3b3fff8ba',
  'G|Hard|1': '280c56cfadd5fee0',
  'G|Hard|2': '935a323a2d21d912',
  'G|Hard|3': 'a726a2c6d8050a03',
  'G|Raw uptempo|0': '6b0eae8941fac51a',
  'G|Raw uptempo|1': '26b9cad38b6fe018',
  'G|Raw uptempo|2': '40269b659ad59709',
  'G|Raw uptempo|3': '1777d23a549fe255',
  'G|Hardstyle|0': '5cb234e45a00af34',
  'G|Hardstyle|1': '707d0dd4114f3321',
  'G|Hardstyle|2': '10ab0b57cf79e246',
  'G|Hardstyle|3': 'cb7a07f5394a2de6',
  'G|Hardtekk|0': '34d1a94937456084',
  'G|Hardtekk|1': '323271b06cd5c860',
  'G|Hardtekk|2': '26b8e04ef9f7f47a',
  'G|Hardtekk|3': 'ca6bdc4b86b3345a',
  'G|Oldschool hardcore|0': 'd0b7db8cd9caa958',
  'G|Oldschool hardcore|1': '2268e41c769d456a',
  'G|Oldschool hardcore|2': 'ee66c3892de6b08a',
  'G|Oldschool hardcore|3': '40c669def60d40a1',
  'G|Terror|0': '3d49d522bac7b82c',
  'G|Terror|1': '289a6807a91fd396',
  'G|Terror|2': 'f0e51a70be69eb36',
  'G|Terror|3': 'cc4ce501211c22e1',
  'G|Switch-up|0': '1fbdd967775c7181',
  'G|Switch-up|1': 'f8c33c0d651fe14b',
  'G|Switch-up|2': 'bd095e5009dea6fc',
  'G|Switch-up|3': '78212764c773fafa',
  'G|Slowtempo|0': 'ee655c657a3e7b73',
  'G|Slowtempo|1': 'e37c237500b5ea77',
  'G|Slowtempo|2': 'a9e86b029d1af891',
  'G|Slowtempo|3': '5b57a3ab4d8b8743',
  'G|Zaagahton|0': '1c2294522778b7f5',
  'G|Zaagahton|1': '77806cd4c9ef8a86',
  'G|Zaagahton|2': 'db4cf19d7a45dc9b',
  'G|Zaagahton|3': 'e3a63b45c9ff7cc3',
  'G|Downtempo|0': 'e2d31a0b1a9c25ab',
  'G|Downtempo|1': '633c6425dbf1ea92',
  'G|Downtempo|2': 'ea14e811605969b2',
  'G|Downtempo|3': '05d88a9f3401b5fe',
  'G|Sped up|0': 'c9dca984f97219c1',
  'G|Sped up|1': '827a332ed3914e04',
  'G|Sped up|2': '5550773276e8bbc9',
  'G|Sped up|3': '1ace319891ee9d3e',
  'G|Drops only|0': '4774252ad552d286',
  'G|Drops only|1': 'ec94805d465b667b',
  'G|Drops only|2': 'd93f98a0d5423111',
  'G|Drops only|3': 'a2e6d3a18beb86d8',
  'E|Uptempo|0': '1239a999850af1ad',
  'E|Uptempo|1': '80db8765bdbcf2b1',
  'E|Uptempo|2': 'd203c533805c652d',
  'E|Uptempo|3': '0ac5ff0a2143034e',
  'E|Hard|0': '2dc8b903f8b9c210',
  'E|Hard|1': '17876bac471bb230',
  'E|Hard|2': '5cb915b40a5c09f3',
  'E|Hard|3': '5c02da4b906be112',
  'E|Raw uptempo|0': 'c7360efcaf9de56e',
  'E|Raw uptempo|1': '2ccf8916bb6abec9',
  'E|Raw uptempo|2': '5ad574ef6914b147',
  'E|Raw uptempo|3': '8a364fb582e64a09',
  'E|Hardstyle|0': 'd52fd278dc40e7ee',
  'E|Hardstyle|1': '756d4ada066d7abe',
  'E|Hardstyle|2': 'c12262cfd2ce4ecc',
  'E|Hardstyle|3': '09df7c385936ba3e',
  'E|Hardtekk|0': '9782f7cf6593b8f3',
  'E|Hardtekk|1': '3004364b16c01ce8',
  'E|Hardtekk|2': 'eb3495517a0fff0b',
  'E|Hardtekk|3': 'b08657918a57175f',
  'E|Oldschool hardcore|0': 'c7b42be9dcbec553',
  'E|Oldschool hardcore|1': 'cd01445fb14da538',
  'E|Oldschool hardcore|2': '84c8d8981ecfa7ca',
  'E|Oldschool hardcore|3': '5f8b795143ac728e',
  'E|Terror|0': '5ca4801f5ec49fe9',
  'E|Terror|1': '5d7805e05d8feffd',
  'E|Terror|2': 'f9705e8fb8460da1',
  'E|Terror|3': '866d1865d5e51051',
  'E|Switch-up|0': 'df9d0ea5c44587c5',
  'E|Switch-up|1': 'aaed566516cecd27',
  'E|Switch-up|2': '0094067cb7e90786',
  'E|Switch-up|3': 'b1e01d34f498a2ff',
  'E|Slowtempo|0': '11c1d2d459a0427f',
  'E|Slowtempo|1': '1d05f08c4f5dc0c8',
  'E|Slowtempo|2': '83a3ea5590ba0382',
  'E|Slowtempo|3': '1b0e6b31c9fe5eae',
  'E|Zaagahton|0': 'bb584358ca4fe575',
  'E|Zaagahton|1': '5758ce5e6acf997a',
  'E|Zaagahton|2': 'c0163a67d2445718',
  'E|Zaagahton|3': 'f4b8ebfc5d580ba2',
  'E|Downtempo|0': '774545d785f84495',
  'E|Downtempo|1': 'f97836dfe8a0d4b3',
  'E|Downtempo|2': '774545d785f84495',
  'E|Downtempo|3': '03e47a057b43ec64',
  'E|Sped up|0': '1239a999850af1ad',
  'E|Sped up|1': '80db8765bdbcf2b1',
  'E|Sped up|2': 'd203c533805c652d',
  'E|Sped up|3': '0ac5ff0a2143034e',
  'E|Drops only|0': '5c921da56d757454',
  'E|Drops only|1': '145847cc6f986223',
  'E|Drops only|2': 'c8fdc4ec25899861',
  'E|Drops only|3': '8337884f1f6558e5',
};
