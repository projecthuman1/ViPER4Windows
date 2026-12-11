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
  'G|Uptempo|0': '3df025dbb61884d9',
  'G|Uptempo|1': '8b4a6982a615812d',
  'G|Uptempo|2': 'cadc052f36a3bbd4',
  'G|Uptempo|3': 'a8310844ee7a5e6c',
  'G|Hard|0': 'bb32974a0fed6ab3',
  'G|Hard|1': '5830ff93bddef64f',
  'G|Hard|2': '88bf01b2071d008f',
  'G|Hard|3': '20ff36b9bf3d00b3',
  'G|Raw uptempo|0': '5082882c11e42f9e',
  'G|Raw uptempo|1': '6b5c460a9c341009',
  'G|Raw uptempo|2': '40c8a7db24ae6551',
  'G|Raw uptempo|3': '559a592676e3c2cc',
  'G|Hardstyle|0': 'c2886f98a668aa15',
  'G|Hardstyle|1': '62661c2781af0ff8',
  'G|Hardstyle|2': 'ed15ebc018e7a0ba',
  'G|Hardstyle|3': '986f3287440bd425',
  'G|Hardtekk|0': '9f29cf3e7667fbce',
  'G|Hardtekk|1': 'f4deb17363e63a57',
  'G|Hardtekk|2': 'd1ea477bcb1ee246',
  'G|Hardtekk|3': '174646bfbe115290',
  'G|Oldschool hardcore|0': '3cde219504254303',
  'G|Oldschool hardcore|1': '9ed087df11db7b18',
  'G|Oldschool hardcore|2': '3c865f6f7bd679bd',
  'G|Oldschool hardcore|3': '8a12d895c315919e',
  'G|Terror|0': '7a53c2771f810396',
  'G|Terror|1': 'e22baa1e3f1add13',
  'G|Terror|2': 'dafbbab728bbd9ed',
  'G|Terror|3': '5536ac1124877259',
  'G|Switch-up|0': 'f8c4f19cce2f765b',
  'G|Switch-up|1': '9b181beb48f1ca56',
  'G|Switch-up|2': 'da372915f2993c4d',
  'G|Switch-up|3': 'b9557904beec456f',
  'G|Slowtempo|0': '5c2f6a2e003174fe',
  'G|Slowtempo|1': '6fb9ad6b3cb90c51',
  'G|Slowtempo|2': '7f9166d16d086d99',
  'G|Slowtempo|3': '6473c3f360ac4450',
  'G|Zaagahton|0': '9935961e442e2201',
  'G|Zaagahton|1': '27ae865caf89f1ca',
  'G|Zaagahton|2': 'd1b71f40dce1d570',
  'G|Zaagahton|3': '87c8334f9f6886b4',
  'G|Downtempo|0': '02f9f07f03d0a94e',
  'G|Downtempo|1': 'fdf2e84e1bf51f27',
  'G|Downtempo|2': 'e906cc64e46c69f9',
  'G|Downtempo|3': '85914f87803291f9',
  'G|Sped up|0': 'bd16c13b64cae778',
  'G|Sped up|1': '6f3fa6856283d522',
  'G|Sped up|2': '3bb816c6152fd52a',
  'G|Sped up|3': 'bde07713351597de',
  'G|Drops only|0': '878b1094849e24f5',
  'G|Drops only|1': 'd433a2a7976315a6',
  'G|Drops only|2': 'd4a75ad95969a67e',
  'G|Drops only|3': '00af3e1c39547da4',
  'E|Uptempo|0': '09c0f7634c4d37a3',
  'E|Uptempo|1': '1e8cc3cbdc56fa15',
  'E|Uptempo|2': '0907ae8d7dba8279',
  'E|Uptempo|3': '7da0b087a04f99c8',
  'E|Hard|0': 'f2bd556bfcc2cf07',
  'E|Hard|1': 'c11d06ffaed1917a',
  'E|Hard|2': '8ad6e771f7e703ca',
  'E|Hard|3': '02ec14ac2f451074',
  'E|Raw uptempo|0': '1b8e9b1a32894b7d',
  'E|Raw uptempo|1': '99c34a9894c65978',
  'E|Raw uptempo|2': '61012100f3e1c7cb',
  'E|Raw uptempo|3': '71e361448e9adb98',
  'E|Hardstyle|0': 'cc25289202da15ec',
  'E|Hardstyle|1': 'b261e1012d68dfb9',
  'E|Hardstyle|2': '93bcbd342e8b9738',
  'E|Hardstyle|3': 'c3044a433a89e1fa',
  'E|Hardtekk|0': 'e711a38a13438268',
  'E|Hardtekk|1': '064b3928121d7ce6',
  'E|Hardtekk|2': '24f6fea0369553c4',
  'E|Hardtekk|3': '3a04070998a4ac26',
  'E|Oldschool hardcore|0': '3097f01c72425f62',
  'E|Oldschool hardcore|1': '84d95ecf2b2e586b',
  'E|Oldschool hardcore|2': '0ae70a73b371cebd',
  'E|Oldschool hardcore|3': '615cfebd5c1d7bd2',
  'E|Terror|0': 'e2a9a8bd96f16557',
  'E|Terror|1': '2992a95e5f48f41c',
  'E|Terror|2': '9b5f8f2a92f5a747',
  'E|Terror|3': 'aee6c585d264ed27',
  'E|Switch-up|0': '7e0bda6e217f05db',
  'E|Switch-up|1': 'a9c500b754ed2271',
  'E|Switch-up|2': 'edc1c17e38429df0',
  'E|Switch-up|3': '1dfae4eb3a12bcee',
  'E|Slowtempo|0': 'f5b8c82cc042ac58',
  'E|Slowtempo|1': '1160898de048e78d',
  'E|Slowtempo|2': '1545325b9e1d7f3f',
  'E|Slowtempo|3': '0e4e7563e31b88c4',
  'E|Zaagahton|0': 'd1bc1f946000fc7e',
  'E|Zaagahton|1': '652e3b1ac3fced74',
  'E|Zaagahton|2': 'e0654c37b7320f94',
  'E|Zaagahton|3': '54fd5645ff7a2b9b',
  'E|Downtempo|0': '9a1c5887ac4ece89',
  'E|Downtempo|1': '8d791f8b1b1bb35a',
  'E|Downtempo|2': '439a9c1c08e57b18',
  'E|Downtempo|3': '934352ff2db8adf9',
  'E|Sped up|0': '09c0f7634c4d37a3',
  'E|Sped up|1': '1e8cc3cbdc56fa15',
  'E|Sped up|2': '0907ae8d7dba8279',
  'E|Sped up|3': '7da0b087a04f99c8',
  'E|Drops only|0': '9869e3bd26315bb0',
  'E|Drops only|1': 'e99a00d7a926dc16',
  'E|Drops only|2': 'fc1f0b88ef158f0b',
  'E|Drops only|3': 'd983eb330bbe33c7',
};
