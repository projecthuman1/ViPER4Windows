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
  'G|Zaagphoric|0': 'b74425fc4f2939ba',
  'G|Zaagphoric|1': '30ea0727b2f79345',
  'G|Zaagphoric|2': 'f03cad49e6adf88b',
  'G|Zaagphoric|3': '59932bb7e3b52cac',
  'G|Hard|0': 'bae7b9bf9fdd6671',
  'G|Hard|1': '1480c566c1396c58',
  'G|Hard|2': '40f9c4eef2bd9a76',
  'G|Hard|3': 'f3a194a217b35b54',
  'G|Raw uptempo|0': '2ebdb16297311b9e',
  'G|Raw uptempo|1': 'dd21c6c84c1fc0ca',
  'G|Raw uptempo|2': 'c40283bfbae6f7fc',
  'G|Raw uptempo|3': '64b05f84a903ce0c',
  'G|Frenchcore|0': '5fc5ebc324ee7817',
  'G|Frenchcore|1': 'de628aee33d2bac7',
  'G|Frenchcore|2': '4fd971180f7d5819',
  'G|Frenchcore|3': '14654a2f6bf0a9a4',
  'G|Hardstyle|0': 'da30be962487a165',
  'G|Hardstyle|1': 'a1d4756a9c3c0210',
  'G|Hardstyle|2': '4ba73dafb6f5e445',
  'G|Hardstyle|3': 'a60e1b86b7660af2',
  'G|Rawstyle|0': '0f46bb789e36cc85',
  'G|Rawstyle|1': '846942ac3d1318f7',
  'G|Rawstyle|2': 'c31f7d56e1360beb',
  'G|Rawstyle|3': 'e3bb3914e0bb1945',
  'G|Euphoric hardstyle|0': '2e395ca66b86232c',
  'G|Euphoric hardstyle|1': '832233108fa22dc6',
  'G|Euphoric hardstyle|2': 'fe275dfc118ebcdf',
  'G|Euphoric hardstyle|3': 'e60f185dc03ccbba',
  'G|Hardtekk|0': '81ebb0181f15d3f4',
  'G|Hardtekk|1': '10b3861053a46c78',
  'G|Hardtekk|2': '7a514325fe5b7f52',
  'G|Hardtekk|3': 'e133bc59e78bcbe4',
  'G|Tekk bounce|0': '92ca4b804953305e',
  'G|Tekk bounce|1': '477f6826d4f33bea',
  'G|Tekk bounce|2': '311b3956cf2f194c',
  'G|Tekk bounce|3': 'e39a140983fae2af',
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
  'G|Zaag bounce|0': '91f33c09faf75907',
  'G|Zaag bounce|1': '325faf75253c1d18',
  'G|Zaag bounce|2': '9de2d0f1dd005e37',
  'G|Zaag bounce|3': 'f035f7806a1ab9d5',
  'G|Downtempo|0': '02f9f07f03d0a94e',
  'G|Downtempo|1': 'fdf2e84e1bf51f27',
  'G|Downtempo|2': 'e906cc64e46c69f9',
  'G|Downtempo|3': '85914f87803291f9',
  'G|Sped up|0': '5a8ca63c9f340008',
  'G|Sped up|1': '7b1360324e80b73c',
  'G|Sped up|2': '05af10157f21095d',
  'G|Sped up|3': 'b8f36cc326644ac5',
  'G|Happy hardcore|0': '5a8ca63c9f340008',
  'G|Happy hardcore|1': '7b1360324e80b73c',
  'G|Happy hardcore|2': '05af10157f21095d',
  'G|Happy hardcore|3': 'b8f36cc326644ac5',
  'G|Drops only|0': '878b1094849e24f5',
  'G|Drops only|1': 'd433a2a7976315a6',
  'G|Drops only|2': 'd4a75ad95969a67e',
  'G|Drops only|3': '00af3e1c39547da4',
  'E|Uptempo|0': 'c1e17d719db65198',
  'E|Uptempo|1': '0766d025fd4c670c',
  'E|Uptempo|2': 'b6028a6e20075391',
  'E|Uptempo|3': 'cf9b13743cf473ec',
  'E|Zaagphoric|0': '5b449e0570b0ccbe',
  'E|Zaagphoric|1': '8f266c8d89e0455e',
  'E|Zaagphoric|2': '6cd315d0c87533cb',
  'E|Zaagphoric|3': '7b20a0d6f473f7ee',
  'E|Hard|0': 'a1e2a476dc6bbd12',
  'E|Hard|1': 'afe98b60563a7529',
  'E|Hard|2': '0ee64b53fa2933df',
  'E|Hard|3': '3bf7698675bd9769',
  'E|Raw uptempo|0': '4b62e32c1656e0a8',
  'E|Raw uptempo|1': '71adcd19041e7f7a',
  'E|Raw uptempo|2': '89a7a67871cd208b',
  'E|Raw uptempo|3': '4426834d2df73175',
  'E|Frenchcore|0': '12001e362c9b3bfa',
  'E|Frenchcore|1': 'f4b302a71365c982',
  'E|Frenchcore|2': '5a8dd5f601df70dd',
  'E|Frenchcore|3': 'd2dfc5108c216647',
  'E|Hardstyle|0': 'a8a653b8948d2370',
  'E|Hardstyle|1': '82c45a2ea0ff5dc3',
  'E|Hardstyle|2': '963ef64c38ee4909',
  'E|Hardstyle|3': '65d292595103e614',
  'E|Rawstyle|0': 'c50abc6385eb3d71',
  'E|Rawstyle|1': '8e34f110392f4215',
  'E|Rawstyle|2': 'c2725db1887f9129',
  'E|Rawstyle|3': 'e5dd2a851e168fb5',
  'E|Euphoric hardstyle|0': 'bf84a5ee4501597b',
  'E|Euphoric hardstyle|1': 'd5f3b7164069fde7',
  'E|Euphoric hardstyle|2': 'f5835dcbf80b20b7',
  'E|Euphoric hardstyle|3': 'bd3fc491bde58116',
  'E|Hardtekk|0': 'f408c6d118e48c0e',
  'E|Hardtekk|1': '816d6881f3dbc09e',
  'E|Hardtekk|2': '916b8f63f8b2a1ae',
  'E|Hardtekk|3': 'fac64ab85f86cc8a',
  'E|Tekk bounce|0': '9115e3d2de7f8add',
  'E|Tekk bounce|1': 'a97bd8d551fce539',
  'E|Tekk bounce|2': '077a2d698f2110f8',
  'E|Tekk bounce|3': '83921bee790661d3',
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
  'E|Zaag bounce|0': 'cb489eb8fd58a057',
  'E|Zaag bounce|1': '6bae10d6febfbb6e',
  'E|Zaag bounce|2': 'daefaa6eb65a113c',
  'E|Zaag bounce|3': 'c0b4d10e53163238',
  'E|Downtempo|0': '9a1c5887ac4ece89',
  'E|Downtempo|1': '8d791f8b1b1bb35a',
  'E|Downtempo|2': '439a9c1c08e57b18',
  'E|Downtempo|3': '934352ff2db8adf9',
  'E|Sped up|0': 'c1e17d719db65198',
  'E|Sped up|1': '0766d025fd4c670c',
  'E|Sped up|2': 'b6028a6e20075391',
  'E|Sped up|3': 'cf9b13743cf473ec',
  'E|Happy hardcore|0': 'c1e17d719db65198',
  'E|Happy hardcore|1': '0766d025fd4c670c',
  'E|Happy hardcore|2': 'b6028a6e20075391',
  'E|Happy hardcore|3': 'cf9b13743cf473ec',
  'E|Drops only|0': '9869e3bd26315bb0',
  'E|Drops only|1': 'e99a00d7a926dc16',
  'E|Drops only|2': 'fc1f0b88ef158f0b',
  'E|Drops only|3': 'd983eb330bbe33c7',
  'R|Uptempo|0': 'bdeb31ddf5ecf453',
  'R|Uptempo|1': '151ddc121bbee0ef',
  'R|Uptempo|2': '7e1ae55305bdd502',
  'R|Uptempo|3': 'a17b83cb6ece956e',
  'R|Zaagphoric|0': 'd8f17c1c26458213',
  'R|Zaagphoric|1': '02dc015fe5fad733',
  'R|Zaagphoric|2': 'd0a8d95acfc3fc89',
  'R|Zaagphoric|3': '5a6f4d14165ba027',
  'R|Hard|0': 'cf03109cd22db83f',
  'R|Hard|1': '38b1f27bbc4e9087',
  'R|Hard|2': '3d27aef74ab23505',
  'R|Hard|3': 'e07de03043ba351d',
  'R|Raw uptempo|0': 'da8f742f1310e502',
  'R|Raw uptempo|1': 'f367c386b08b63a7',
  'R|Raw uptempo|2': '407d3924b0e3d701',
  'R|Raw uptempo|3': 'da674393f005b666',
  'R|Frenchcore|0': '182767f5b0c69d2f',
  'R|Frenchcore|1': '68ec3b26eb8ae87c',
  'R|Frenchcore|2': '8ae09d3d4f7c70f5',
  'R|Frenchcore|3': '10fd73bd9155b29c',
  'R|Hardstyle|0': 'b3a875234b7fa438',
  'R|Hardstyle|1': 'ecc5182b04c29dcb',
  'R|Hardstyle|2': 'd98d1e04db0fffff',
  'R|Hardstyle|3': '9a4f80397cf3969e',
  'R|Rawstyle|0': '7879161dcec97b34',
  'R|Rawstyle|1': 'c85d55ee1b9a9989',
  'R|Rawstyle|2': 'ef41cce4c20108e2',
  'R|Rawstyle|3': '8e4eeda6acfc16a6',
  'R|Euphoric hardstyle|0': '5994bdff3fc68bcb',
  'R|Euphoric hardstyle|1': 'e0a16360b7a37ac7',
  'R|Euphoric hardstyle|2': 'a6f40e8cd2183e67',
  'R|Euphoric hardstyle|3': '9e8823ffc73b1a6d',
  'R|Hardtekk|0': '6efa8754ac3124f3',
  'R|Hardtekk|1': '9762f886663bfc98',
  'R|Hardtekk|2': '44b4884eac4a766d',
  'R|Hardtekk|3': 'afe2c45f4c5cd23f',
  'R|Tekk bounce|0': '2ff120941a903eec',
  'R|Tekk bounce|1': '327980aff775b6f2',
  'R|Tekk bounce|2': 'c63a5f5fe5ccc58d',
  'R|Tekk bounce|3': '2aef63c14c95d2b0',
  'R|Oldschool hardcore|0': 'd6b27bf66359bf63',
  'R|Oldschool hardcore|1': '8425f0e88cab800f',
  'R|Oldschool hardcore|2': '61e93d309ac3d479',
  'R|Oldschool hardcore|3': '4a227cf9a7e43d9f',
  'R|Terror|0': '3dc92a5cf7153e96',
  'R|Terror|1': '2998c999fb6e2e40',
  'R|Terror|2': '1b3e464f1c4f7ec5',
  'R|Terror|3': '50af8a33d6b9f665',
  'R|Switch-up|0': 'b704d4944a618d17',
  'R|Switch-up|1': '3d937d96b8301c33',
  'R|Switch-up|2': 'bf130240df7b0fe2',
  'R|Switch-up|3': 'd0b3716ce024dd8d',
  'R|Slowtempo|0': '603bb6886d9f4f5c',
  'R|Slowtempo|1': '3320434d59c3aff5',
  'R|Slowtempo|2': 'a98069681478e5c2',
  'R|Slowtempo|3': '5b2bd363caa73ff3',
  'R|Zaagahton|0': '6a43d3072a1c0939',
  'R|Zaagahton|1': '3f3a971db6aad6be',
  'R|Zaagahton|2': '9a45c36f5a8fc656',
  'R|Zaagahton|3': 'd93a9e39aa34ed60',
  'R|Zaag bounce|0': 'c9f30505a30fe05b',
  'R|Zaag bounce|1': 'c47849325891be74',
  'R|Zaag bounce|2': '48097ba3d09f9de1',
  'R|Zaag bounce|3': 'f6d936564fd25989',
  'R|Downtempo|0': '97db72ceef310435',
  'R|Downtempo|1': 'f3fc2e8cb41d80ca',
  'R|Downtempo|2': '14dfc83a50e558ef',
  'R|Downtempo|3': '85d86728a20f0750',
  'R|Sped up|0': '11d7479e02eeaf01',
  'R|Sped up|1': 'f95d08a99eae2a78',
  'R|Sped up|2': '7d13ed36bd1af655',
  'R|Sped up|3': 'd06b0d509a9ae6ed',
  'R|Happy hardcore|0': 'e79bd0a84dce3067',
  'R|Happy hardcore|1': 'd99667c72c3bfcac',
  'R|Happy hardcore|2': '7909e79bdba0a5f9',
  'R|Happy hardcore|3': '6722fbd707b205ca',
  'R|Drops only|0': 'bf047591f48054f1',
  'R|Drops only|1': '7e1b0f9439ebcc31',
  'R|Drops only|2': '1b2397d62e60b02e',
  'R|Drops only|3': 'fcb08468901e62a3',
};
