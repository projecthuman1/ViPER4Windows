// The golden guard: a hash of every plan the presets make on three fixed
// songs, takes 0..3 (Randomize off). A change that should not move the
// kicks must keep every hash; one that moves them on purpose updates only
// the entries it names (and its commit message says why).
//
// To print a fresh map instead of checking it:
//   ZAAG_GOLDEN_UPDATE=1 flutter test test/zaag_golden_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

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

/// The three songs: G is like "Claim it" (128 BPM, G major, quiet 8 bars
/// every 24, the chord moving to G# on every 4th bar); E is the terror
/// test's E minor song at 160 BPM, with an unclear bass on every 3rd bar;
/// R is the Rechnung regression song (see [rechnungSong]).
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
  'R': rechnungSong(),
};

/// The plan each preset makes on [a] at [take], as the app plans it.
ZaagPlan goldenPlan(Analysis a, ZaagPreset p, int take) {
  final o = ZaagOptions();
  p.apply(o);
  // Off: the golden plans pin the planner's own structure.
  o.randomize = Randomize.off;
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
  'G|Uptempo|0': '782bcd677793efec',
  'G|Uptempo|1': '2b2490da4f760afb',
  'G|Uptempo|2': 'ac0a3380870f4a87',
  'G|Uptempo|3': 'f406449970464e5e',
  'G|Hard|0': 'bae7b9bf9fdd6671',
  'G|Hard|1': '1480c566c1396c58',
  'G|Hard|2': '40f9c4eef2bd9a76',
  'G|Hard|3': 'f3a194a217b35b54',
  'G|Raw uptempo|0': '2ebdb16297311b9e',
  'G|Raw uptempo|1': 'dd21c6c84c1fc0ca',
  'G|Raw uptempo|2': 'c40283bfbae6f7fc',
  'G|Raw uptempo|3': '64b05f84a903ce0c',
  'G|Hardstyle|0': 'da30be962487a165',
  'G|Hardstyle|1': 'a1d4756a9c3c0210',
  'G|Hardstyle|2': '4ba73dafb6f5e445',
  'G|Hardstyle|3': 'a60e1b86b7660af2',
  'G|Hardtekk|0': '81ebb0181f15d3f4',
  'G|Hardtekk|1': '10b3861053a46c78',
  'G|Hardtekk|2': '7a514325fe5b7f52',
  'G|Hardtekk|3': 'e133bc59e78bcbe4',
  'G|Oldschool hardcore|0': 'a54a930c2da73947',
  'G|Oldschool hardcore|1': '9754d8cb9679c774',
  'G|Oldschool hardcore|2': '0b9d01560624595f',
  'G|Oldschool hardcore|3': '4acfb8d90419a876',
  'G|Terror|0': 'c8ff6a1c8fb1e795',
  'G|Terror|1': '4be5fc7a75d7a89f',
  'G|Terror|2': '045d5c93c0fce9bc',
  'G|Terror|3': 'bfe9a4996ac16ba4',
  'G|Switch-up|0': '4d6d4647d0c84c37',
  'G|Switch-up|1': '98a977ea68f8d86b',
  'G|Switch-up|2': '9cd089847d08cd80',
  'G|Switch-up|3': '1cb0c1518526aa11',
  'G|Slowtempo|0': 'c6b6cb0a8fdf781c',
  'G|Slowtempo|1': 'f448679b430777af',
  'G|Slowtempo|2': 'd09da5738555146c',
  'G|Slowtempo|3': '8ccb8cb55581754b',
  'G|Zaagahton|0': 'e3f3ce581f8786f9',
  'G|Zaagahton|1': '3cd16e069bd483a2',
  'G|Zaagahton|2': '4ed5d5eb143125cf',
  'G|Zaagahton|3': '38fbf0e20d212e61',
  'G|Downtempo|0': '02f9f07f03d0a94e',
  'G|Downtempo|1': 'fdf2e84e1bf51f27',
  'G|Downtempo|2': 'e906cc64e46c69f9',
  'G|Downtempo|3': '85914f87803291f9',
  'G|Sped up|0': '5a8ca63c9f340008',
  'G|Sped up|1': '7b1360324e80b73c',
  'G|Sped up|2': '05af10157f21095d',
  'G|Sped up|3': 'b8f36cc326644ac5',
  'G|Drops only|0': '878b1094849e24f5',
  'G|Drops only|1': 'd433a2a7976315a6',
  'G|Drops only|2': 'd4a75ad95969a67e',
  'G|Drops only|3': '00af3e1c39547da4',
  'E|Uptempo|0': 'c1e17d719db65198',
  'E|Uptempo|1': '0766d025fd4c670c',
  'E|Uptempo|2': 'b6028a6e20075391',
  'E|Uptempo|3': 'cf9b13743cf473ec',
  'E|Hard|0': 'a1e2a476dc6bbd12',
  'E|Hard|1': 'afe98b60563a7529',
  'E|Hard|2': '0ee64b53fa2933df',
  'E|Hard|3': '3bf7698675bd9769',
  'E|Raw uptempo|0': '4b62e32c1656e0a8',
  'E|Raw uptempo|1': '71adcd19041e7f7a',
  'E|Raw uptempo|2': '89a7a67871cd208b',
  'E|Raw uptempo|3': '4426834d2df73175',
  'E|Hardstyle|0': 'a8a653b8948d2370',
  'E|Hardstyle|1': '82c45a2ea0ff5dc3',
  'E|Hardstyle|2': '963ef64c38ee4909',
  'E|Hardstyle|3': '65d292595103e614',
  'E|Hardtekk|0': 'f408c6d118e48c0e',
  'E|Hardtekk|1': '816d6881f3dbc09e',
  'E|Hardtekk|2': '916b8f63f8b2a1ae',
  'E|Hardtekk|3': 'fac64ab85f86cc8a',
  'E|Oldschool hardcore|0': '55fcf2bba8c59132',
  'E|Oldschool hardcore|1': '2cfdea59d9ac343f',
  'E|Oldschool hardcore|2': '51e0ad63882fe16a',
  'E|Oldschool hardcore|3': '389b924e1c010042',
  'E|Terror|0': '30b6eb292be99acb',
  'E|Terror|1': '3034a8dae5a8112e',
  'E|Terror|2': 'ea3c165bbcf060ad',
  'E|Terror|3': '5d1de140083fb13c',
  'E|Switch-up|0': '79c390ad79d57861',
  'E|Switch-up|1': '57f0179ea76ac81c',
  'E|Switch-up|2': '0ec300acc2d114c7',
  'E|Switch-up|3': '0ba59d2c5c90a663',
  'E|Slowtempo|0': '5a24d4c578936380',
  'E|Slowtempo|1': '14e47f51c5ca6339',
  'E|Slowtempo|2': '990490147f5d90f8',
  'E|Slowtempo|3': '2da35afea64f3cb4',
  'E|Zaagahton|0': '517ba6b271b12a19',
  'E|Zaagahton|1': '51633413a4cea20b',
  'E|Zaagahton|2': '365026bc9a55e15e',
  'E|Zaagahton|3': '3b822e49a2386697',
  'E|Downtempo|0': '9a1c5887ac4ece89',
  'E|Downtempo|1': '8d791f8b1b1bb35a',
  'E|Downtempo|2': '439a9c1c08e57b18',
  'E|Downtempo|3': '934352ff2db8adf9',
  'E|Sped up|0': 'c1e17d719db65198',
  'E|Sped up|1': '0766d025fd4c670c',
  'E|Sped up|2': 'b6028a6e20075391',
  'E|Sped up|3': 'cf9b13743cf473ec',
  'E|Drops only|0': '9869e3bd26315bb0',
  'E|Drops only|1': 'e99a00d7a926dc16',
  'E|Drops only|2': 'fc1f0b88ef158f0b',
  'E|Drops only|3': 'd983eb330bbe33c7',
  'R|Uptempo|0': '6f8795d073141b35',
  'R|Uptempo|1': '4f59f2c216461943',
  'R|Uptempo|2': 'e086f1d0be387551',
  'R|Uptempo|3': 'ae78f783bb86e3c9',
  'R|Hard|0': '8a5672cc93f5c209',
  'R|Hard|1': '601e4b0c4d120557',
  'R|Hard|2': '22b959c7b2d647ef',
  'R|Hard|3': '1e019da72929948b',
  'R|Raw uptempo|0': 'c0d8f733c557cc8c',
  'R|Raw uptempo|1': '81456d08721c79ff',
  'R|Raw uptempo|2': '115c66bf70bbbbdb',
  'R|Raw uptempo|3': 'e0afd9b2a4db44fc',
  'R|Hardstyle|0': 'c2925b480f57b5fd',
  'R|Hardstyle|1': '53c1ea2e577267b3',
  'R|Hardstyle|2': '57a1f51ad78d136c',
  'R|Hardstyle|3': '050c536e3efce93f',
  'R|Hardtekk|0': '9b09bff588f31fdc',
  'R|Hardtekk|1': 'f97252df2f35aba3',
  'R|Hardtekk|2': 'c06608f5e8b52870',
  'R|Hardtekk|3': '22f5427897666f7c',
  'R|Oldschool hardcore|0': 'f7f161c233af1198',
  'R|Oldschool hardcore|1': '8f28ea57663ba578',
  'R|Oldschool hardcore|2': '6a1a3cbbffca9c86',
  'R|Oldschool hardcore|3': '0920306cb2f1463c',
  'R|Terror|0': '0f838ca432262a2a',
  'R|Terror|1': '6e056efc397f845b',
  'R|Terror|2': '523eddb005e85dc4',
  'R|Terror|3': 'b63891b94bd8541e',
  'R|Switch-up|0': 'fb227dff8c831d8e',
  'R|Switch-up|1': '808ec4a78eeb5c77',
  'R|Switch-up|2': '725ffd354f4f5c17',
  'R|Switch-up|3': 'c318dda71ed77d7c',
  'R|Slowtempo|0': '905984600e4b8e20',
  'R|Slowtempo|1': '28e7c3348ad343a5',
  'R|Slowtempo|2': '141c61fa93edb472',
  'R|Slowtempo|3': 'c07f94261b8a0dfe',
  'R|Zaagahton|0': 'eb4291d879d96d8a',
  'R|Zaagahton|1': 'ce1c620be13b48f7',
  'R|Zaagahton|2': 'fd736c18e5bf3657',
  'R|Zaagahton|3': '4d4e5b13884eff39',
  'R|Downtempo|0': '9b24ca73921c619d',
  'R|Downtempo|1': '6a957e292f3bc077',
  'R|Downtempo|2': 'daf608d42b94a695',
  'R|Downtempo|3': '0fece1d7c301fd69',
  'R|Sped up|0': '6be90f0eb82f0848',
  'R|Sped up|1': 'd559033810c0dd0e',
  'R|Sped up|2': '200c5a00a9110713',
  'R|Sped up|3': '1af02a0825775652',
  'R|Drops only|0': 'bf047591f48054f1',
  'R|Drops only|1': '7e1b0f9439ebcc31',
  'R|Drops only|2': '1b2397d62e60b02e',
  'R|Drops only|3': 'fcb08468901e62a3',
};
