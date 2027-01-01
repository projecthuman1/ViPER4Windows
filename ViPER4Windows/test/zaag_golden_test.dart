// The golden guard: a hash of every plan the presets make on three fixed
// songs, takes 0..3 (Randomize off), and takes 1..3 at Some and Lots
// (_goldenRandom). A change that should not move the kicks must keep
// every hash; one that moves them on purpose updates only the entries it
// names (and its commit message says why).
//
// To print fresh maps instead of checking them:
//   ZAAG_GOLDEN_UPDATE=1 flutter test test/zaag_golden_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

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
/// Off by default: the golden plans pin the planner's own structure.
ZaagPlan goldenPlan(
  Analysis a,
  ZaagPreset p,
  int take, {
  Randomize randomize = Randomize.off,
  LongKicks longKicks = LongKicks.auto,
  KickEngine? engine,
  bool asRecorded = false,
}) {
  final o = ZaagOptions();
  p.apply(o);
  // (Latin zaag as it was before its phrases.)
  if (asRecorded) beforeFast(o).latinPhrases = false;
  if (engine != null) o.kickEngine = engine;
  o
    ..randomize = randomize
    ..longKicks = longKicks;
  return planKicks(
    a,
    tempoPlanFor(a.bpm, o).kickRatio,
    o,
    mix: o.switchUp ? switchUpStyles(o, take) : const [],
    take: take,
  );
}

/// The styles with flavors ([ownKicks]) are filed as P4.3 plays them, which
/// has to stay as it was before there were any (what they play now is in
/// [_goldenFlavors]).
KickEngine? _engineFor(ZaagPreset p) =>
    ownKicks.containsKey(p.name) ? KickEngine.p43 : null;

/// (Mix up, Industrial and KRACH came with their flavors: they have no
/// before.)
final _older = [
  for (final p in zaagPresets)
    if (!const {kMixUpStyle, kIndustrialStyle, kKrachStyle}.contains(p.name)) p,
];

/// What [p]'s plans are filed under: the style they are arranged as, but
/// for the high zaag, whose long kicks come in figures of its own.
String _filed(ZaagPreset p) =>
    p.name == kHighStyle ? p.name : arrangeStyle(p.name);

void main() {
  test('every preset plans the same as recorded', () {
    final got = <String, String>{
      for (final s in goldenSongs.entries)
        for (final p in _older)
          for (var t = 0; t <= 3; t++)
            '${s.key}|${_filed(p)}|$t': fnv64(
              planKey(
                goldenPlan(
                  s.value,
                  p,
                  t,
                  engine: _engineFor(p),
                  asRecorded: true,
                ),
              ),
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

  test('the styles with flavors plan the same as recorded', () {
    final got = <String, String>{
      for (final s in goldenSongs.entries)
        for (final voice in ownKicks.keys)
          for (var t = 0; t <= 3; t++)
            '${s.key}|$voice|$t': fnv64(
              planKey(goldenPlan(s.value, presetNamed(voice)!, t)),
            ),
    };
    if (Platform.environment['ZAAG_GOLDEN_UPDATE'] == '1') {
      final b = StringBuffer('const _goldenFlavors = <String, String>{\n');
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
        if (_goldenFlavors[e.key] != e.value) e.key,
    ];
    expect(moved, isEmpty, reason: 'plans moved: ${moved.join(', ')}');
    expect(got.length, _goldenFlavors.length);
  });

  // Recorded before there were long kicks: without them, every dice draw
  // must still fall the same.
  test('every preset plans the same at Some and Lots as recorded', () {
    final got = <String, String>{
      for (final s in goldenSongs.entries)
        for (final p in _older)
          for (final r in [Randomize.some, Randomize.lots])
            for (var t = 1; t <= 3; t++)
              '${s.key}|${_filed(p)}|${r.name}|$t': fnv64(
                planKey(
                  goldenPlan(
                    s.value,
                    p,
                    t,
                    randomize: r,
                    longKicks: LongKicks.off,
                    engine: _engineFor(p),
                    asRecorded: true,
                  ),
                ),
              ),
    };
    if (Platform.environment['ZAAG_GOLDEN_UPDATE'] == '1') {
      final b = StringBuffer('const _goldenRandom = <String, String>{\n');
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
        if (_goldenRandom[e.key] != e.value) e.key,
    ];
    expect(moved, isEmpty, reason: 'plans moved: ${moved.join(', ')}');
    expect(got.length, _goldenRandom.length);
  });

  test('long kicks change nothing outside the bars they play in', () {
    String hit(KickHit h) =>
        '${h.t} ${h.gain} ${h.maxLen} ${h.duck} ${h.bank} ${h.step} '
        '${h.rise} ${h.hp} ${h.lp} ${h.skip} ${h.shift} ${h.hold != null}';
    var with_ = 0, without = 0;
    for (final s in goldenSongs.entries) {
      for (final p in zaagPresets) {
        for (final r in [Randomize.some, Randomize.lots]) {
          for (var t = 0; t <= 3; t++) {
            final why = '${s.key}|${_filed(p)}|${r.name}|$t';
            final auto = goldenPlan(s.value, p, t, randomize: r);
            final off = goldenPlan(
              s.value,
              p,
              t,
              randomize: r,
              longKicks: LongKicks.off,
            );
            if (auto.longKicks.isEmpty) {
              without++;
              expect(planKey(auto), planKey(off), reason: why);
              continue;
            }
            with_++;
            // (The high zaag is made of long kicks, whatever the dice say.)
            if (p.name != kHighStyle) {
              expect(t, greaterThan(0), reason: '$why: take 0 rolls no dice');
            }
            // (The kick before a span may ring up to its first one.)
            List<String> rest(ZaagPlan x) => [
              for (final h in x.hits)
                if (!auto.longKicks.any(
                  (s) => h.t > s.start - 1.6 && h.t < s.end - 1e-3,
                ))
                  hit(h),
            ];
            expect(rest(auto), rest(off), reason: why);
            expect(auto.blockOn, off.blockOn, reason: why);
            expect(
              [for (final x in auto.pauses) (x.start, x.end, x.cutMusic)],
              [for (final x in off.pauses) (x.start, x.end, x.cutMusic)],
              reason: why,
            );
          }
        }
      }
    }
    expect(with_, greaterThan(20));
    expect(without, greaterThan(20));
  });

  // Off with any take: no script, take 0's arrangement, the recorded plan.
  test('Off keeps the planner\'s structure on every take', () {
    for (final s in goldenSongs.entries) {
      for (final p in zaagPresets) {
        final old = !ownKicks.containsKey(p.name);
        final first = goldenPlan(s.value, p, 0, asRecorded: old);
        expect(first.script.isNone, isTrue);
        for (var t = 1; t <= 3; t++) {
          final why = '${s.key}|${_filed(p)}|$t';
          final plan = goldenPlan(s.value, p, t, asRecorded: old);
          expect(plan.script.isNone, isTrue, reason: why);
          expect(plan.blockOn, first.blockOn, reason: why);
          expect(
            fnv64(planKey(plan)),
            (ownKicks.containsKey(p.name) ? _goldenFlavors : _golden)[why],
            reason: why,
          );
        }
      }
    }
  });
}

// (To record again whenever a flavor's rhythms, fits or lengths change.)
const _goldenFlavors = <String, String>{
  'G|Terror|0': '7511d80313673feb',
  'G|Terror|1': '93b20d3a0f32b26d',
  'G|Terror|2': '9a16dc04381d6c79',
  'G|Terror|3': '23c10d73b0b946f1',
  'G|Uptempo|0': 'a06b51132fe49d04',
  'G|Uptempo|1': '2a697bccbe6a2cf9',
  'G|Uptempo|2': '935d073d028a44c0',
  'G|Uptempo|3': '25098d133fe2e2e2',
  'G|Hardstyle|0': 'aa2f7e7019d47705',
  'G|Hardstyle|1': 'b77541182d9a7cd4',
  'G|Hardstyle|2': '714b92fcdf791894',
  'G|Hardstyle|3': '3645b063958be284',
  'G|Mix up|0': '7818c67e7890987b',
  'G|Mix up|1': '10ad6ec2860ee1b2',
  'G|Mix up|2': '27a7f8c3bf84ed5f',
  'G|Mix up|3': 'c16b9ffe29dfaa4b',
  'E|Terror|0': '4785a65887a9309d',
  'E|Terror|1': 'f0480ad0a28e65ec',
  'E|Terror|2': '17ab0677988687ff',
  'E|Terror|3': '56b3349eb4c5471b',
  'E|Uptempo|0': 'c9a1a1e33c3ded25',
  'E|Uptempo|1': '1aa909e957596a95',
  'E|Uptempo|2': '343d8a8ce0ff85db',
  'E|Uptempo|3': '94ea064758f4f921',
  'E|Hardstyle|0': '60871c591d78be30',
  'E|Hardstyle|1': '754012dd67075a5d',
  'E|Hardstyle|2': 'fb219d2249a204e3',
  'E|Hardstyle|3': '71b8c5142c847939',
  'E|Mix up|0': '90f2199579d428af',
  'E|Mix up|1': '0b6f45e518dce8a4',
  'E|Mix up|2': '21c7f9768be798f5',
  'E|Mix up|3': '98b8b1a9864179d2',
  'R|Terror|0': 'a9ea5de787284f0d',
  'R|Terror|1': '2c2211409e225442',
  'R|Terror|2': '0cc012de98fe5aaf',
  'R|Terror|3': '579cc482d0944b2a',
  'R|Uptempo|0': '5200d32e65c3d4e3',
  'R|Uptempo|1': '48e96304db301676',
  'R|Uptempo|2': '30559ddc468136e3',
  'R|Uptempo|3': 'ed0e4aa6e4842dee',
  'R|Hardstyle|0': '203f7ac54e15ff4b',
  'R|Hardstyle|1': '6cea0c1303797828',
  'R|Hardstyle|2': '27240b705c4e4c9b',
  'R|Hardstyle|3': 'f2c9fd177250748e',
  'R|Mix up|0': 'be0575dc0a07d897',
  'R|Mix up|1': 'a6bb5d433132317f',
  'R|Mix up|2': '2861f1829d927af9',
  'R|Mix up|3': '10293836a2a114d6',
  'G|Industrial|0': 'f96170e4b7ef0707',
  'G|Industrial|1': '1aab81a5a4e5be6d',
  'G|Industrial|2': 'ed28c1dfc264e6c3',
  'G|Industrial|3': '9a2a7159bae2ce8b',
  'E|Industrial|0': '266979c3f70368d6',
  'E|Industrial|1': '962bc9e9dec2af67',
  'E|Industrial|2': 'ff94f55e9f8a9283',
  'E|Industrial|3': '8c0c0943e2d3ee56',
  'R|Industrial|0': '5c4530196d28b733',
  'R|Industrial|1': '6e63ee96b9d19df7',
  'R|Industrial|2': 'a983b17d7573b1f4',
  'R|Industrial|3': '652af32a022a0227',
  'G|KRACH|0': 'c8985601b641ae44',
  'G|KRACH|1': '764e87b1e848ac5b',
  'G|KRACH|2': 'b2b3a089d73c45f3',
  'G|KRACH|3': '02839fa2e5acd2fa',
  'E|KRACH|0': '8f1afc3223c6f596',
  'E|KRACH|1': 'e7dfa12176199756',
  'E|KRACH|2': '3f83297c206ee6fc',
  'E|KRACH|3': '55c55183db11e00e',
  'R|KRACH|0': 'bb1d2dffdc28fb7b',
  'R|KRACH|1': '1200e6cd0405a9a5',
  'R|KRACH|2': '119e5bbe36a35066',
  'R|KRACH|3': '1db8a9101c099bd4',
  'G|Frenchcore|0': 'a5d20142d9238795',
  'G|Frenchcore|1': 'a904b68b10b8e5bf',
  'G|Frenchcore|2': 'c3e4d78fca6d8655',
  'G|Frenchcore|3': 'ee038cc5458c23da',
  'E|Frenchcore|0': '66dd2e089164c8f7',
  'E|Frenchcore|1': 'b06caefd575f607f',
  'E|Frenchcore|2': '9f22add97d2434b7',
  'E|Frenchcore|3': '83fe5113936f8075',
  'R|Frenchcore|0': '70388f13965c693e',
  'R|Frenchcore|1': 'f1b32b6a5320975a',
  'R|Frenchcore|2': 'f4c3663d317145b7',
  'R|Frenchcore|3': '4e14674c29c7fcfd',
};

const _golden = <String, String>{
  'G|Uptempo|0': '2eca76734fef7d83',
  'G|Uptempo|1': 'cfe679a8fd068440',
  'G|Uptempo|2': 'de6a833dc1ee73ea',
  'G|Uptempo|3': '9aa6d524808b9aa9',
  'G|Zaagphoric|0': '903a35db122f438c',
  'G|Zaagphoric|1': '56b80217852711e9',
  'G|Zaagphoric|2': '40f732ac36fa9d6c',
  'G|Zaagphoric|3': '7dfd57b23af3939a',
  'G|Hard|0': 'cac72573f4357e03',
  'G|Hard|1': '11874c44d9872210',
  'G|Hard|2': 'd8e1e04641725ed8',
  'G|Hard|3': '023bad7f670048e9',
  'G|Raw uptempo|0': 'c161165b81dcc8a1',
  'G|Raw uptempo|1': '6b28584237e4289b',
  'G|Raw uptempo|2': 'dd4b956dbf837523',
  'G|Raw uptempo|3': '7cf0968e271a3353',
  'G|Long zaag|0': '439703181405b5f6',
  'G|Long zaag|1': 'ab84ca945752ca13',
  'G|Long zaag|2': 'f5d37aa75c7d10b3',
  'G|Long zaag|3': '875dd5ef087045d2',
  'G|High zaag|0': '72acb333dae42492',
  'G|High zaag|1': '5e65b90d640cb4c2',
  'G|High zaag|2': 'a8af5fb06ebed66d',
  'G|High zaag|3': '39967b5b58c81e2b',
  'G|Frenchcore|0': 'f9c15a5aad434b67',
  'G|Frenchcore|1': '18303769245f0748',
  'G|Frenchcore|2': 'ea97dedec44472c6',
  'G|Frenchcore|3': 'ec9f685660b16a10',
  'G|Hardstyle|0': '6742825d60c13827',
  'G|Hardstyle|1': '68db358aa03c38ab',
  'G|Hardstyle|2': '37399f6158e498b4',
  'G|Hardstyle|3': '98a8968044923994',
  'G|Rawstyle|0': '394a317ea879305f',
  'G|Rawstyle|1': '12a15736953c68d1',
  'G|Rawstyle|2': '9372924569b759de',
  'G|Rawstyle|3': '04fbf74872d7b9ba',
  'G|Euphoric hardstyle|0': 'c224a4ce692db365',
  'G|Euphoric hardstyle|1': 'f1e41cd91564da2c',
  'G|Euphoric hardstyle|2': 'e7192a5906ac8c28',
  'G|Euphoric hardstyle|3': '24a6276ec910dd52',
  'G|Hardtekk|0': 'd56e1b12e657f866',
  'G|Hardtekk|1': '6c4c0cc6f34377d2',
  'G|Hardtekk|2': 'b0701b5ac477daea',
  'G|Hardtekk|3': '6bd6e6a241db33a8',
  'G|Tekk bounce|0': '6817f0baf434fc75',
  'G|Tekk bounce|1': '347b55b3ce62250f',
  'G|Tekk bounce|2': 'a0c6b69cd89d0213',
  'G|Tekk bounce|3': '184342662edbc587',
  'G|Oldschool hardcore|0': 'ab0c5204a8c5888b',
  'G|Oldschool hardcore|1': 'bf95b2ee9da5e6d3',
  'G|Oldschool hardcore|2': '62b0e0f3a89331ec',
  'G|Oldschool hardcore|3': 'a414c88df7b04a68',
  'G|Terror|0': '906b4cbea8167047',
  'G|Terror|1': 'e58ddc3f09d27d59',
  'G|Terror|2': 'd314412125526bf7',
  'G|Terror|3': '6de19cb806f19f8b',
  'G|Switch-up|0': '1d7dc94093145706',
  'G|Switch-up|1': '76ad3b2446ee0972',
  'G|Switch-up|2': '7982af2d7de12722',
  'G|Switch-up|3': 'ac8492a7c4a55feb',
  'G|Slowtempo|0': '46c079427e901958',
  'G|Slowtempo|1': '26810f890e32f064',
  'G|Slowtempo|2': '978d153d4c974e8d',
  'G|Slowtempo|3': '3ff1f02a554eb61f',
  'G|Zaagahton|0': '126d966d1fc31809',
  'G|Zaagahton|1': 'b6aed5d9a542430e',
  'G|Zaagahton|2': 'a91313f7b5867e29',
  'G|Zaagahton|3': '440cd6ca6b556493',
  'G|Zaag bounce|0': '6e84a15600ef294e',
  'G|Zaag bounce|1': 'b8b4be09d59e8c03',
  'G|Zaag bounce|2': '882c6006adceb892',
  'G|Zaag bounce|3': 'bfb39138296b10bf',
  'G|Latin zaag|0': '03e427b9b9392bd9',
  'G|Latin zaag|1': '44a64aa07d863642',
  'G|Latin zaag|2': '53135bbb21327598',
  'G|Latin zaag|3': '9b7deb7f25f01740',
  'G|Downtempo|0': '91b58112a8925301',
  'G|Downtempo|1': '3fe2e2cb9fd5ad91',
  'G|Downtempo|2': 'ee3292953ec19033',
  'G|Downtempo|3': 'ce1a57bf4b035d2b',
  'G|Sped up|0': '85c7e23c0aca2058',
  'G|Sped up|1': 'eea28f2ba5882621',
  'G|Sped up|2': '3570d24532be6f5f',
  'G|Sped up|3': 'bf96236646abac38',
  'G|Happy hardcore|0': 'bc4e008340782f13',
  'G|Happy hardcore|1': 'a542b320f36f26ad',
  'G|Happy hardcore|2': 'e4d680b6f2d6bb64',
  'G|Happy hardcore|3': '0772119ab138a994',
  'G|Drops only|0': '6564f2424cac8a3e',
  'G|Drops only|1': 'f0f1b209809e7179',
  'G|Drops only|2': '1fce1fc2618106a3',
  'G|Drops only|3': '16b9adf022726102',
  'E|Uptempo|0': 'a4337ad59deb8920',
  'E|Uptempo|1': '7bdbcf12917ee2b2',
  'E|Uptempo|2': '3df6286661bd9a09',
  'E|Uptempo|3': '8fa08215b888c4e4',
  'E|Zaagphoric|0': 'a30b1010ca72e82f',
  'E|Zaagphoric|1': '4085c1811376b618',
  'E|Zaagphoric|2': '27c32048028f365e',
  'E|Zaagphoric|3': '407fa5859039302b',
  'E|Hard|0': 'bb36616c2ca07e58',
  'E|Hard|1': '3dbacf37a6d749f4',
  'E|Hard|2': 'ee189779fad8485f',
  'E|Hard|3': 'ee2c70ce5cb26228',
  'E|Raw uptempo|0': '8ba987be361fe504',
  'E|Raw uptempo|1': '6d2e34defc98b8bf',
  'E|Raw uptempo|2': '9000693247b1275f',
  'E|Raw uptempo|3': '44badc01b9b7110c',
  'E|Long zaag|0': '2eeced22bbed1253',
  'E|Long zaag|1': '2a26192f4acc4e3c',
  'E|Long zaag|2': '993eda400a65c144',
  'E|Long zaag|3': 'fea0a3263c2b424f',
  'E|High zaag|0': '17925fd896cb35c3',
  'E|High zaag|1': '8d69abf092025456',
  'E|High zaag|2': '4ed73d09a93d8db1',
  'E|High zaag|3': '63d6c473d0f08803',
  'E|Frenchcore|0': 'd66fa5047d75d740',
  'E|Frenchcore|1': '173052aa8a08cad7',
  'E|Frenchcore|2': '626b051eca6ae8ab',
  'E|Frenchcore|3': '9c598ff44b14ec7a',
  'E|Hardstyle|0': 'd9bdccba83b45f19',
  'E|Hardstyle|1': '5b159c0f8b84647f',
  'E|Hardstyle|2': '59a8d1cc2bf83d6d',
  'E|Hardstyle|3': '9c3423a3b144ac05',
  'E|Rawstyle|0': 'def248c5d2ff75e3',
  'E|Rawstyle|1': '91de612f8f3cad73',
  'E|Rawstyle|2': '5646ad637d86de91',
  'E|Rawstyle|3': '601c576d54d1ea61',
  'E|Euphoric hardstyle|0': '9e54f14250be11cf',
  'E|Euphoric hardstyle|1': '25ba5d8563baf643',
  'E|Euphoric hardstyle|2': 'f44ddf0e9c23380a',
  'E|Euphoric hardstyle|3': 'dc0a589ae3db8b82',
  'E|Hardtekk|0': 'e69c1d5434bc4204',
  'E|Hardtekk|1': '58159bb4deb0f763',
  'E|Hardtekk|2': '58159bb4deb0f763',
  'E|Hardtekk|3': '3ee8e4d3c596085a',
  'E|Tekk bounce|0': '3c602b1784f08851',
  'E|Tekk bounce|1': '07f1eda3275c44c4',
  'E|Tekk bounce|2': '07f1eda3275c44c4',
  'E|Tekk bounce|3': 'f6d506e2b587a2a7',
  'E|Oldschool hardcore|0': '3cfee70cd6cd539c',
  'E|Oldschool hardcore|1': '9f797396d00f9106',
  'E|Oldschool hardcore|2': 'ed925f0d65073717',
  'E|Oldschool hardcore|3': '0fc0a3ab7fccee60',
  'E|Terror|0': '89daf443d52abbff',
  'E|Terror|1': '530946dcbab4b2b0',
  'E|Terror|2': 'e56fc2db1113dad5',
  'E|Terror|3': '642407d512666457',
  'E|Switch-up|0': '58c003088eeb85cb',
  'E|Switch-up|1': '529e3e7ca9db5fb9',
  'E|Switch-up|2': '1563477034d3345f',
  'E|Switch-up|3': 'd1d70878a7ebc967',
  'E|Slowtempo|0': 'caff2556dc952507',
  'E|Slowtempo|1': '6c6ca2c9cc969a12',
  'E|Slowtempo|2': '2ed7c4c596e2a911',
  'E|Slowtempo|3': 'ea952bb972359c53',
  'E|Zaagahton|0': '8f95d2ffe9716be0',
  'E|Zaagahton|1': '5de10b74a33471ab',
  'E|Zaagahton|2': 'f7ad28e708b21c59',
  'E|Zaagahton|3': 'f13a54f17a36f26d',
  'E|Zaag bounce|0': 'af50d2538d0f3c20',
  'E|Zaag bounce|1': '3d02ee30375b5835',
  'E|Zaag bounce|2': 'd0012b20c23d272d',
  'E|Zaag bounce|3': '0057d088d924cabd',
  'E|Latin zaag|0': '5921135e31590d0c',
  'E|Latin zaag|1': '652ccd70639e4935',
  'E|Latin zaag|2': '9859c08d81ad957f',
  'E|Latin zaag|3': 'e6a95a77eb92550e',
  'E|Downtempo|0': '25503920ecef3d59',
  'E|Downtempo|1': '8c5c830034a48222',
  'E|Downtempo|2': 'cf5e0335113d0740',
  'E|Downtempo|3': 'dc708841ddb93049',
  'E|Sped up|0': 'd37225ddffeaec1d',
  'E|Sped up|1': 'e486ee4289cfeae2',
  'E|Sped up|2': 'e4e6ef8a4160fac8',
  'E|Sped up|3': '5d520c23e2269bc1',
  'E|Happy hardcore|0': 'bae86b690e42a338',
  'E|Happy hardcore|1': 'a56cf93215681cc0',
  'E|Happy hardcore|2': '473dde39749d6c36',
  'E|Happy hardcore|3': '8a7a17ea856ea38c',
  'E|Drops only|0': 'cf749b3b6080fc61',
  'E|Drops only|1': '9ed96b3b3c400fbd',
  'E|Drops only|2': 'd13f0f9c1a7a0d78',
  'E|Drops only|3': 'ffba1655ccf45214',
  'R|Uptempo|0': '009824885e0394fb',
  'R|Uptempo|1': 'e5f09effa29e0a5b',
  'R|Uptempo|2': '5a1347a6f50ddcca',
  'R|Uptempo|3': 'f261f89c8ccb5d9a',
  'R|Zaagphoric|0': '9552a1b6b6a92efa',
  'R|Zaagphoric|1': 'ef57add27c59b6be',
  'R|Zaagphoric|2': '88dd3df6177ce7af',
  'R|Zaagphoric|3': '8bb756f6891732ee',
  'R|Hard|0': '6a2ffde39ef5e7ea',
  'R|Hard|1': '097f6a7161e2bf08',
  'R|Hard|2': '4c1143fa3fa47634',
  'R|Hard|3': 'fda0031be86b5108',
  'R|Raw uptempo|0': 'c65248b9a230624b',
  'R|Raw uptempo|1': '7332ca5c5866f06f',
  'R|Raw uptempo|2': '7304da95134933cb',
  'R|Raw uptempo|3': '3073bb0e1124bc1a',
  'R|Long zaag|0': 'd777938646bdf245',
  'R|Long zaag|1': '07665480f7bea580',
  'R|Long zaag|2': 'a9d856dce596686f',
  'R|Long zaag|3': '2cdce75e266b5d7d',
  'R|High zaag|0': '6039743dc98c60bc',
  'R|High zaag|1': '49a1f7abcf590040',
  'R|High zaag|2': '4119f21cfd24ff3b',
  'R|High zaag|3': '00950b24300b7d71',
  'R|Frenchcore|0': '064b0eca813fd671',
  'R|Frenchcore|1': '03e3bf670fa4c010',
  'R|Frenchcore|2': '4a56124faf0fc685',
  'R|Frenchcore|3': '255fe0858edc4f75',
  'R|Hardstyle|0': 'c976153ab3bd1b3f',
  'R|Hardstyle|1': '41330576c86c010e',
  'R|Hardstyle|2': 'ca09d6104002886e',
  'R|Hardstyle|3': 'c288c8553db3378a',
  'R|Rawstyle|0': 'ce183c960807ea49',
  'R|Rawstyle|1': 'f0b4c2ff203e8e24',
  'R|Rawstyle|2': '0464709336bbcdd9',
  'R|Rawstyle|3': '528ce949c6d45da9',
  'R|Euphoric hardstyle|0': '4127f507d8a8e439',
  'R|Euphoric hardstyle|1': '9798c453f8580fc2',
  'R|Euphoric hardstyle|2': '06014ac3fd67c634',
  'R|Euphoric hardstyle|3': '1e5b4cb6f7744787',
  'R|Hardtekk|0': '8fc540c455785a6e',
  'R|Hardtekk|1': '8fc540c455785a6e',
  'R|Hardtekk|2': '3f30c9d727cf524f',
  'R|Hardtekk|3': '563ab7f33f790551',
  'R|Tekk bounce|0': '25316ac6446d2328',
  'R|Tekk bounce|1': '29b517ff7ec56713',
  'R|Tekk bounce|2': 'a6e45a23141caee4',
  'R|Tekk bounce|3': 'a6b4d80333e62365',
  'R|Oldschool hardcore|0': 'da92b6fb651cb4ad',
  'R|Oldschool hardcore|1': '9c1632224c8fa22d',
  'R|Oldschool hardcore|2': 'b238ce826bed50e1',
  'R|Oldschool hardcore|3': '368eaacb0f238e35',
  'R|Terror|0': '5ba38806daab8aa0',
  'R|Terror|1': '29dd87ad9bdadaa0',
  'R|Terror|2': 'dc7801c2ff40480d',
  'R|Terror|3': 'a91a0912e2f8359f',
  'R|Switch-up|0': '4ca19fd9f9c668f6',
  'R|Switch-up|1': '1fe06e57d9b88c9f',
  'R|Switch-up|2': 'dab8976af0559ef2',
  'R|Switch-up|3': '104316f626c85fd9',
  'R|Slowtempo|0': 'f4727204e0bb4dd2',
  'R|Slowtempo|1': '24b5520a0a0ccccf',
  'R|Slowtempo|2': '8cedcd498625aea9',
  'R|Slowtempo|3': '848037b0bcf568d3',
  'R|Zaagahton|0': '1c9bef03b786f003',
  'R|Zaagahton|1': '2784ce5b1ddbf956',
  'R|Zaagahton|2': 'd48a9f3552de9861',
  'R|Zaagahton|3': 'd56b19c602fb4e5e',
  'R|Zaag bounce|0': 'ad3b99b4019e7f8d',
  'R|Zaag bounce|1': 'b9301743d6221e54',
  'R|Zaag bounce|2': '98c3960cd086f2b9',
  'R|Zaag bounce|3': 'c39827a673d2c307',
  'R|Latin zaag|0': '404e90498a73a1f9',
  'R|Latin zaag|1': '6a7cb3aa56a627d2',
  'R|Latin zaag|2': '6ca3624a5e77d8d3',
  'R|Latin zaag|3': '183f2dea0e5dfee4',
  'R|Downtempo|0': '433f70611eff49c1',
  'R|Downtempo|1': '21c4a347eed606a3',
  'R|Downtempo|2': '20f6055c806a8023',
  'R|Downtempo|3': 'a9249616b713aa9e',
  'R|Sped up|0': '0136e223f8051ed1',
  'R|Sped up|1': '155508badef3cf94',
  'R|Sped up|2': '1a7ce5ddc0773456',
  'R|Sped up|3': '79db1fc1c5b01683',
  'R|Happy hardcore|0': 'b36e9669c8e9eb32',
  'R|Happy hardcore|1': '54225e814ec1d23b',
  'R|Happy hardcore|2': '8dce3a227ccbeb48',
  'R|Happy hardcore|3': '5d737595cde87022',
  'R|Drops only|0': '413ad9dc88ada573',
  'R|Drops only|1': '1346634193e42364',
  'R|Drops only|2': '7c1c20931a5e4c7e',
  'R|Drops only|3': '4882bc5f16b92b73',
};

const _goldenRandom = <String, String>{
  'G|Uptempo|some|1': '963987126e6af9ae',
  'G|Uptempo|some|2': '2c9a913d03ad70b3',
  'G|Uptempo|some|3': '87c7fe71bc21598c',
  'G|Uptempo|lots|1': '5b1c6b0b4f3b876a',
  'G|Uptempo|lots|2': '7dee327d4cb05475',
  'G|Uptempo|lots|3': 'a1ef22d993b9566f',
  'G|Zaagphoric|some|1': '3d10c18fb722f011',
  'G|Zaagphoric|some|2': '2683e6c1bccc1d8f',
  'G|Zaagphoric|some|3': '111a0bd798434640',
  'G|Zaagphoric|lots|1': 'fca6710c247bf9c0',
  'G|Zaagphoric|lots|2': '93128bf28c753a63',
  'G|Zaagphoric|lots|3': '3a58765ad374571a',
  'G|Hard|some|1': 'e2e3aa5c53e47795',
  'G|Hard|some|2': 'b41cfacac64857ac',
  'G|Hard|some|3': '5f5cc3f6adb2c931',
  'G|Hard|lots|1': 'e46ea40fd26f9e26',
  'G|Hard|lots|2': 'ab1e00a9c8656e90',
  'G|Hard|lots|3': '901f85cd7ccce0fa',
  'G|Raw uptempo|some|1': '17f05a2a1c076b37',
  'G|Raw uptempo|some|2': '81c79e6bfc58ce50',
  'G|Raw uptempo|some|3': '78f98a1642724055',
  'G|Raw uptempo|lots|1': '6b2526ec83a693e0',
  'G|Raw uptempo|lots|2': '94e160efa4fea735',
  'G|Raw uptempo|lots|3': '1f797c4b1c663b6f',
  'G|Long zaag|some|1': '1b04760d73437f17',
  'G|Long zaag|some|2': '3461c440099ec83b',
  'G|Long zaag|some|3': '436729d0f00080f8',
  'G|Long zaag|lots|1': '9ca983d363512b58',
  'G|Long zaag|lots|2': '74c76f2ec6fcb336',
  'G|Long zaag|lots|3': 'ff1f564a938b48a3',
  'G|High zaag|some|1': '3c4dc768f4f63aae',
  'G|High zaag|some|2': '1dcfc4663dc75c0a',
  'G|High zaag|some|3': '8de01285360e5fff',
  'G|High zaag|lots|1': 'ad9ca8cd6c767893',
  'G|High zaag|lots|2': 'bf5ea146314a63a9',
  'G|High zaag|lots|3': '19a5e64a2194432b',
  'G|Frenchcore|some|1': 'dd16be0d26037295',
  'G|Frenchcore|some|2': '451dc91cc8f8decc',
  'G|Frenchcore|some|3': 'ccc7ab05d7e672f4',
  'G|Frenchcore|lots|1': 'f2c2cb6b911a6e42',
  'G|Frenchcore|lots|2': 'bd6486226c5bf71f',
  'G|Frenchcore|lots|3': '63e097f83d0ccfe6',
  'G|Hardstyle|some|1': 'e0c0ada684579c29',
  'G|Hardstyle|some|2': '995d2e58bb88d2bb',
  'G|Hardstyle|some|3': '3d4b3b98d9498ff3',
  'G|Hardstyle|lots|1': '83777688fb57e987',
  'G|Hardstyle|lots|2': 'bd8caf3dfa7f4020',
  'G|Hardstyle|lots|3': '114b41dae3c5c0cf',
  'G|Rawstyle|some|1': '9a6f748dd4bc4a93',
  'G|Rawstyle|some|2': '768c047d2fd2f107',
  'G|Rawstyle|some|3': '99a6a96e0da2c088',
  'G|Rawstyle|lots|1': '73f4789a0919da41',
  'G|Rawstyle|lots|2': '0d337d15874db2b4',
  'G|Rawstyle|lots|3': 'cf2c47734e252bcd',
  'G|Euphoric hardstyle|some|1': '01a34809af5e191e',
  'G|Euphoric hardstyle|some|2': '07d0702c8f876534',
  'G|Euphoric hardstyle|some|3': '57ddcdef06445715',
  'G|Euphoric hardstyle|lots|1': 'f629f570c8951ce6',
  'G|Euphoric hardstyle|lots|2': '0ff0f151f7dd3a26',
  'G|Euphoric hardstyle|lots|3': 'c7154e3f01538571',
  'G|Hardtekk|some|1': '6f7ef38c09886ca9',
  'G|Hardtekk|some|2': 'b8b24b0275bc811b',
  'G|Hardtekk|some|3': '5deebe5ce5acdafc',
  'G|Hardtekk|lots|1': '8d6da6b150307613',
  'G|Hardtekk|lots|2': 'ad076f8c848e7107',
  'G|Hardtekk|lots|3': 'd108274a89d27760',
  'G|Tekk bounce|some|1': '47fff1721f03588a',
  'G|Tekk bounce|some|2': '333de0ea73220356',
  'G|Tekk bounce|some|3': '0c4eb51186234b73',
  'G|Tekk bounce|lots|1': '14e213bf32b9e500',
  'G|Tekk bounce|lots|2': '60695e1f86fefe5a',
  'G|Tekk bounce|lots|3': 'ee88a653a2d0e3be',
  'G|Oldschool hardcore|some|1': 'a7e2019d4a3b426d',
  'G|Oldschool hardcore|some|2': 'b094da0cf0713c18',
  'G|Oldschool hardcore|some|3': '2dcf587626538064',
  'G|Oldschool hardcore|lots|1': 'aa7c265b6c16d795',
  'G|Oldschool hardcore|lots|2': '5b55ba96de33a39e',
  'G|Oldschool hardcore|lots|3': '5eca068876656689',
  'G|Terror|some|1': '3ea7f2723ae6d284',
  'G|Terror|some|2': '2461f9fbcbbc2eb4',
  'G|Terror|some|3': '6a665990316c6d82',
  'G|Terror|lots|1': '6831846c737d81e7',
  'G|Terror|lots|2': 'bf3cfa0585e8ca26',
  'G|Terror|lots|3': '1370d16a135c89cd',
  'G|Switch-up|some|1': '771418e2021dd2d1',
  'G|Switch-up|some|2': 'b9d6cdd9994e7907',
  'G|Switch-up|some|3': 'b6190e0c93fc03fe',
  'G|Switch-up|lots|1': '1de1fe78a811ca54',
  'G|Switch-up|lots|2': '1c0e478689dc20ce',
  'G|Switch-up|lots|3': 'dc4bcd2a24cb1035',
  'G|Slowtempo|some|1': '30824e6f28b3412f',
  'G|Slowtempo|some|2': '6a9ba2dae07188a4',
  'G|Slowtempo|some|3': '1755042838d656d7',
  'G|Slowtempo|lots|1': '16c5422c31f46cc2',
  'G|Slowtempo|lots|2': 'e2ddfa1e67e1646f',
  'G|Slowtempo|lots|3': '62dbf836750c7306',
  'G|Zaagahton|some|1': '938f56e68f5675fa',
  'G|Zaagahton|some|2': 'c1001a6728002ba4',
  'G|Zaagahton|some|3': '4928711bdec66da9',
  'G|Zaagahton|lots|1': 'edba94b2b3852562',
  'G|Zaagahton|lots|2': '9047ac946e959569',
  'G|Zaagahton|lots|3': '0fc9d17ae764cf1d',
  'G|Zaag bounce|some|1': '7c27e410e8460215',
  'G|Zaag bounce|some|2': '3ff687ee0c0769cd',
  'G|Zaag bounce|some|3': '5ee7a3aee58e2b11',
  'G|Zaag bounce|lots|1': '46b59c300bfc1009',
  'G|Zaag bounce|lots|2': '855bbab0a572281f',
  'G|Zaag bounce|lots|3': 'b5f86791fd59afd9',
  'G|Latin zaag|some|1': 'a82886c26c2671d1',
  'G|Latin zaag|some|2': '948cb394631787b8',
  'G|Latin zaag|some|3': '9955cdd98019a813',
  'G|Latin zaag|lots|1': '347c52254f9c6ce7',
  'G|Latin zaag|lots|2': '6cce10c6e1286dae',
  'G|Latin zaag|lots|3': '9938b20b4d14ccf9',
  'G|Downtempo|some|1': '6c5feee8845cbc30',
  'G|Downtempo|some|2': '73dc406b74fa0915',
  'G|Downtempo|some|3': '65517c2f31e737a0',
  'G|Downtempo|lots|1': '9180f217d3ea2a20',
  'G|Downtempo|lots|2': 'c29f3ac0bf5b9f79',
  'G|Downtempo|lots|3': '9472c9a0fdb6dd33',
  'G|Sped up|some|1': '7dfef95ae36ed136',
  'G|Sped up|some|2': 'b4aca638450a8de7',
  'G|Sped up|some|3': '7b7470b1f8f0f97e',
  'G|Sped up|lots|1': '978cf00272f949ac',
  'G|Sped up|lots|2': 'b91312ad0daefa09',
  'G|Sped up|lots|3': '9ac8419a6a93a55e',
  'G|Happy hardcore|some|1': '268e3017027c43ba',
  'G|Happy hardcore|some|2': '91b1550687fc3132',
  'G|Happy hardcore|some|3': '664514ee36b8f0e4',
  'G|Happy hardcore|lots|1': '148d21470e4049a5',
  'G|Happy hardcore|lots|2': '5f9ffe52833ea055',
  'G|Happy hardcore|lots|3': 'f2765b4bed072613',
  'G|Drops only|some|1': '78c8a8217ec4726a',
  'G|Drops only|some|2': 'a7efc5fb8424cc41',
  'G|Drops only|some|3': '559b9e01e4d44c2a',
  'G|Drops only|lots|1': '08b8e84748f2b285',
  'G|Drops only|lots|2': 'ae229d12dc285933',
  'G|Drops only|lots|3': 'feb62c54147a1a7a',
  'E|Uptempo|some|1': 'd4182174c0aebef2',
  'E|Uptempo|some|2': '2ced43ca2c39a20e',
  'E|Uptempo|some|3': '6dc8273ee71ed090',
  'E|Uptempo|lots|1': 'd5a7aab86e1a556f',
  'E|Uptempo|lots|2': '2c102287a2fd9c0e',
  'E|Uptempo|lots|3': '4381903fd9e30852',
  'E|Zaagphoric|some|1': '63b993c25f36f575',
  'E|Zaagphoric|some|2': '549d9efbaa38fcb4',
  'E|Zaagphoric|some|3': 'b346e8d79a1eb92b',
  'E|Zaagphoric|lots|1': '50588f3ba02d3772',
  'E|Zaagphoric|lots|2': 'ad1a63c600153cb3',
  'E|Zaagphoric|lots|3': 'c06ad0bb3b5fb765',
  'E|Hard|some|1': 'aaa36999ec49de2a',
  'E|Hard|some|2': 'c7781517e9a25372',
  'E|Hard|some|3': 'f765410c1b07c66b',
  'E|Hard|lots|1': 'aaa36999ec49de2a',
  'E|Hard|lots|2': '4bbb4a865e675f5d',
  'E|Hard|lots|3': '12e664d40d636f89',
  'E|Raw uptempo|some|1': '47d7fe178d8c3902',
  'E|Raw uptempo|some|2': 'fe3891ac8ebd44a4',
  'E|Raw uptempo|some|3': 'cb645883328b9621',
  'E|Raw uptempo|lots|1': '47d7fe178d8c3902',
  'E|Raw uptempo|lots|2': '44e6ba07429b729b',
  'E|Raw uptempo|lots|3': '02765c9e2f6eb0ab',
  'E|Long zaag|some|1': 'e0c1b65725a5b448',
  'E|Long zaag|some|2': '057b644ed5e3e412',
  'E|Long zaag|some|3': '03f9e04ee917e894',
  'E|Long zaag|lots|1': '9b9d147e183502c9',
  'E|Long zaag|lots|2': '50c0ca0bfe57f718',
  'E|Long zaag|lots|3': '26b1643e839a89d6',
  'E|High zaag|some|1': 'e4266de5e5fc4cb9',
  'E|High zaag|some|2': '20eb5ee4b2498f82',
  'E|High zaag|some|3': 'fca7bf7e284d28af',
  'E|High zaag|lots|1': '368938e6e966fcf2',
  'E|High zaag|lots|2': '685150f3d33fe034',
  'E|High zaag|lots|3': '0941dbff4b0301d6',
  'E|Frenchcore|some|1': 'd68806c78391ae1b',
  'E|Frenchcore|some|2': '626b051eca6ae8ab',
  'E|Frenchcore|some|3': '84202001c7be714d',
  'E|Frenchcore|lots|1': '611a06d47c77c384',
  'E|Frenchcore|lots|2': '816fb1abe1605eef',
  'E|Frenchcore|lots|3': '3f523673c9b94c50',
  'E|Hardstyle|some|1': 'ced798d325d507cc',
  'E|Hardstyle|some|2': '4431cce58e148c91',
  'E|Hardstyle|some|3': 'c60b5ed71fccb7ab',
  'E|Hardstyle|lots|1': 'faaf7ce64251849a',
  'E|Hardstyle|lots|2': 'd2e052c40e31bbba',
  'E|Hardstyle|lots|3': 'b5c54ab2e74d3bcf',
  'E|Rawstyle|some|1': '623a30f0b7136974',
  'E|Rawstyle|some|2': 'eac940c22932cb52',
  'E|Rawstyle|some|3': 'c2a1251d071f4cbf',
  'E|Rawstyle|lots|1': '394bf559a7d0c296',
  'E|Rawstyle|lots|2': '1dc0145bf0bd0bba',
  'E|Rawstyle|lots|3': '94d14548b96a31d7',
  'E|Euphoric hardstyle|some|1': '8af451a51740df2b',
  'E|Euphoric hardstyle|some|2': '62d601e8d2d4e6c4',
  'E|Euphoric hardstyle|some|3': 'ba91ea24a810b5d3',
  'E|Euphoric hardstyle|lots|1': '8af451a51740df2b',
  'E|Euphoric hardstyle|lots|2': '62d601e8d2d4e6c4',
  'E|Euphoric hardstyle|lots|3': 'bc47a5e8254ad224',
  'E|Hardtekk|some|1': '1efcd373077a3b27',
  'E|Hardtekk|some|2': 'ae1617b83a9b5ea4',
  'E|Hardtekk|some|3': '338bcd5d197d5869',
  'E|Hardtekk|lots|1': '1efcd373077a3b27',
  'E|Hardtekk|lots|2': 'e40f2f2c385aa01c',
  'E|Hardtekk|lots|3': '2ad9f50e6c58c43b',
  'E|Tekk bounce|some|1': '045e5f3d556dc6b7',
  'E|Tekk bounce|some|2': 'c214376beddf86f8',
  'E|Tekk bounce|some|3': '5ed5f39ce3eb168d',
  'E|Tekk bounce|lots|1': '045e5f3d556dc6b7',
  'E|Tekk bounce|lots|2': 'ce15a82099b2e0e0',
  'E|Tekk bounce|lots|3': '4095b7332f08ee3f',
  'E|Oldschool hardcore|some|1': '14d5ba1b4a1dd499',
  'E|Oldschool hardcore|some|2': 'c0f506c74b2e9cf2',
  'E|Oldschool hardcore|some|3': '61031f74eebd379c',
  'E|Oldschool hardcore|lots|1': '67f1ad8860c4cced',
  'E|Oldschool hardcore|lots|2': 'e30cd116c146e8c6',
  'E|Oldschool hardcore|lots|3': '05397d037c62837a',
  'E|Terror|some|1': 'aeadb4ff5a884a23',
  'E|Terror|some|2': '5cca8d16f2cffdac',
  'E|Terror|some|3': 'd52ab48dd92cad49',
  'E|Terror|lots|1': 'e9105093188df532',
  'E|Terror|lots|2': '3b39c4ff552bc68f',
  'E|Terror|lots|3': '4d19b9dd2251a9ec',
  'E|Switch-up|some|1': 'f4b155d23eaf03d0',
  'E|Switch-up|some|2': '22f0980525b5737c',
  'E|Switch-up|some|3': 'bab5ed97d01b4c65',
  'E|Switch-up|lots|1': 'f0ffedc1e84877c8',
  'E|Switch-up|lots|2': '1602905dc7497aab',
  'E|Switch-up|lots|3': '8af616889a838558',
  'E|Slowtempo|some|1': 'bb6ca553c25ace83',
  'E|Slowtempo|some|2': '98a11c72b5c3c38e',
  'E|Slowtempo|some|3': '2c767642f3bc08c6',
  'E|Slowtempo|lots|1': '528ce00db3d1b439',
  'E|Slowtempo|lots|2': 'c04cacd405fe8426',
  'E|Slowtempo|lots|3': 'eb76d27a3ab839df',
  'E|Zaagahton|some|1': 'e7a3b02e0d0e9c3d',
  'E|Zaagahton|some|2': '420fda8961a3fe73',
  'E|Zaagahton|some|3': '3a218ce754ac4eb6',
  'E|Zaagahton|lots|1': '8817d1578bd3ce4f',
  'E|Zaagahton|lots|2': '1fd04081efbdfea3',
  'E|Zaagahton|lots|3': 'ca50a4f2b50ab7bf',
  'E|Zaag bounce|some|1': '5999fabea21c693c',
  'E|Zaag bounce|some|2': '5e65ce9f2e0fc5a7',
  'E|Zaag bounce|some|3': 'b5fc5cfffdfbc8c7',
  'E|Zaag bounce|lots|1': '3ecc2e36e436edca',
  'E|Zaag bounce|lots|2': '79b4ba92213d872b',
  'E|Zaag bounce|lots|3': 'f7ae0c62356e1a42',
  'E|Latin zaag|some|1': 'e8db287d5ea077ae',
  'E|Latin zaag|some|2': 'c999be48365f023e',
  'E|Latin zaag|some|3': '62f7a0d8ac1db455',
  'E|Latin zaag|lots|1': 'e8db287d5ea077ae',
  'E|Latin zaag|lots|2': 'c999be48365f023e',
  'E|Latin zaag|lots|3': '493e182c13515719',
  'E|Downtempo|some|1': '84c24b5c10bbc72c',
  'E|Downtempo|some|2': '88088b8a9069a07e',
  'E|Downtempo|some|3': '98acbd2572996ab4',
  'E|Downtempo|lots|1': '84c24b5c10bbc72c',
  'E|Downtempo|lots|2': '88088b8a9069a07e',
  'E|Downtempo|lots|3': '17f68387f6093b5e',
  'E|Sped up|some|1': 'd4182174c0aebef2',
  'E|Sped up|some|2': '2ced43ca2c39a20e',
  'E|Sped up|some|3': '6dc8273ee71ed090',
  'E|Sped up|lots|1': 'd5a7aab86e1a556f',
  'E|Sped up|lots|2': '2c102287a2fd9c0e',
  'E|Sped up|lots|3': '4381903fd9e30852',
  'E|Happy hardcore|some|1': '6af180422541ea1e',
  'E|Happy hardcore|some|2': 'a6089b2902637d53',
  'E|Happy hardcore|some|3': '22816009302decbc',
  'E|Happy hardcore|lots|1': '16cc91a750cf7668',
  'E|Happy hardcore|lots|2': 'ebd8dc45f6d08b53',
  'E|Happy hardcore|lots|3': '51197800d8d0898e',
  'E|Drops only|some|1': '501758a97637d6eb',
  'E|Drops only|some|2': 'd5ba763dcc500264',
  'E|Drops only|some|3': '1418c3a9e6c936e0',
  'E|Drops only|lots|1': '501758a97637d6eb',
  'E|Drops only|lots|2': 'd5ba763dcc500264',
  'E|Drops only|lots|3': '0f94e52340465a03',
  'R|Uptempo|some|1': '72b0ba081cfd3fda',
  'R|Uptempo|some|2': '3da767e6d3af57c6',
  'R|Uptempo|some|3': 'b4ee96de2212838d',
  'R|Uptempo|lots|1': '0428f2888aaadb02',
  'R|Uptempo|lots|2': '5eca6f998ff20a24',
  'R|Uptempo|lots|3': '289995a6d61d0239',
  'R|Zaagphoric|some|1': '5293911ebd505c0f',
  'R|Zaagphoric|some|2': '05863fc0fcc06132',
  'R|Zaagphoric|some|3': 'f113a43ca9ef7ece',
  'R|Zaagphoric|lots|1': '9604751a20c4e824',
  'R|Zaagphoric|lots|2': '48037301031f123d',
  'R|Zaagphoric|lots|3': '4fd04e22ad5ab89e',
  'R|Hard|some|1': 'de9f45cb17d4a400',
  'R|Hard|some|2': 'd7502ecab4f72586',
  'R|Hard|some|3': '582b09fc334be552',
  'R|Hard|lots|1': '2bc858a0ff8f5512',
  'R|Hard|lots|2': 'e64d6f0dd234dc14',
  'R|Hard|lots|3': '4d4914071e0f4a66',
  'R|Raw uptempo|some|1': 'f0eff6e29a222a6c',
  'R|Raw uptempo|some|2': 'e381469221252e05',
  'R|Raw uptempo|some|3': 'a19d7190e5e40538',
  'R|Raw uptempo|lots|1': 'cc78048625f5092d',
  'R|Raw uptempo|lots|2': '85c631c10118be2f',
  'R|Raw uptempo|lots|3': '5097b5b32cba7ee1',
  'R|Long zaag|some|1': '9050d4eae94126c2',
  'R|Long zaag|some|2': '2b8a5c652d689ab4',
  'R|Long zaag|some|3': '3b4020f968b8069d',
  'R|Long zaag|lots|1': '5fd04e9c43afc1b7',
  'R|Long zaag|lots|2': '60ff46d7ef6f7be3',
  'R|Long zaag|lots|3': 'b50886a92c4161ed',
  'R|High zaag|some|1': '7f65bdc89a244e7e',
  'R|High zaag|some|2': '35c056e87d0af0bf',
  'R|High zaag|some|3': '6e9bbe7702cf8904',
  'R|High zaag|lots|1': '3a3543ff1e6263cd',
  'R|High zaag|lots|2': '394c53004692d846',
  'R|High zaag|lots|3': '3be410e6af8aaac1',
  'R|Frenchcore|some|1': '7c1808b704ee74b5',
  'R|Frenchcore|some|2': '9a2c4c3b7b49bc1d',
  'R|Frenchcore|some|3': '679f7a2202ac50f4',
  'R|Frenchcore|lots|1': '1e42e399106d436b',
  'R|Frenchcore|lots|2': '147511cd870ef548',
  'R|Frenchcore|lots|3': 'c92383a223bd2174',
  'R|Hardstyle|some|1': '973f443f87eb7875',
  'R|Hardstyle|some|2': 'c27d381f824b6945',
  'R|Hardstyle|some|3': '0e84ab68303782f9',
  'R|Hardstyle|lots|1': 'c6b23eb783b42cfb',
  'R|Hardstyle|lots|2': '13b28f50cb88e83b',
  'R|Hardstyle|lots|3': '0b27253fda3ed889',
  'R|Rawstyle|some|1': '7b365e4c9de6629a',
  'R|Rawstyle|some|2': 'a4f95a98671f877b',
  'R|Rawstyle|some|3': 'd530802d9ed38fe9',
  'R|Rawstyle|lots|1': '002f5812abf265a7',
  'R|Rawstyle|lots|2': 'db73da47338eaabc',
  'R|Rawstyle|lots|3': 'f07df814d24a6e8b',
  'R|Euphoric hardstyle|some|1': 'd28154e3dcdda507',
  'R|Euphoric hardstyle|some|2': '4239a9a32298e4f4',
  'R|Euphoric hardstyle|some|3': 'db1853b3fd96eeee',
  'R|Euphoric hardstyle|lots|1': '2faa5ee8bd37ffd8',
  'R|Euphoric hardstyle|lots|2': '14c3aad606c774ea',
  'R|Euphoric hardstyle|lots|3': 'b4b1c69e4bd7d457',
  'R|Hardtekk|some|1': '24a74f8e4ef1a51e',
  'R|Hardtekk|some|2': '496d2f831236b2d0',
  'R|Hardtekk|some|3': '091086d15b96af87',
  'R|Hardtekk|lots|1': 'df67e12093d05832',
  'R|Hardtekk|lots|2': '5e9bb90db6fe2030',
  'R|Hardtekk|lots|3': '7988cbb6dc242bbd',
  'R|Tekk bounce|some|1': '958d151fd786df4a',
  'R|Tekk bounce|some|2': 'c1c3ed4c3a8eb9e3',
  'R|Tekk bounce|some|3': 'fe0207449027482d',
  'R|Tekk bounce|lots|1': 'ef1dac4a16b0bcfa',
  'R|Tekk bounce|lots|2': 'a7aa3fe44aa152f3',
  'R|Tekk bounce|lots|3': 'c25df339c47f6a11',
  'R|Oldschool hardcore|some|1': '9cef6ccbf4cc0673',
  'R|Oldschool hardcore|some|2': '51cbae2b99987bbb',
  'R|Oldschool hardcore|some|3': '75d95bdb3f22183d',
  'R|Oldschool hardcore|lots|1': 'e1f2afe35a5df651',
  'R|Oldschool hardcore|lots|2': '9713f633ce06b386',
  'R|Oldschool hardcore|lots|3': 'a3182ae325114316',
  'R|Terror|some|1': 'f09c72a023f3e0d7',
  'R|Terror|some|2': '90ca6f7dd8fcdb99',
  'R|Terror|some|3': '37f29c702747c88e',
  'R|Terror|lots|1': '0ae05b6614c12f3c',
  'R|Terror|lots|2': '6f7f1ae3b03010ba',
  'R|Terror|lots|3': '369423e05f800223',
  'R|Switch-up|some|1': '383169b122ea69bd',
  'R|Switch-up|some|2': '0f6d54735233343d',
  'R|Switch-up|some|3': '13398e226fdfbdd7',
  'R|Switch-up|lots|1': '5e36fe0aec1b7985',
  'R|Switch-up|lots|2': '9f7f60e0a83823f8',
  'R|Switch-up|lots|3': 'bd9df7143925341c',
  'R|Slowtempo|some|1': '9cdd66e899de44a7',
  'R|Slowtempo|some|2': '494198dcf6cabff8',
  'R|Slowtempo|some|3': '83d99723e375d0e7',
  'R|Slowtempo|lots|1': 'fa8193172a11e813',
  'R|Slowtempo|lots|2': 'f187fdf711009238',
  'R|Slowtempo|lots|3': '9bcbd7aa8bd0f829',
  'R|Zaagahton|some|1': '1b993ec19f07dd57',
  'R|Zaagahton|some|2': '27f826a6a437d4ca',
  'R|Zaagahton|some|3': 'd7e4032f6ae2950e',
  'R|Zaagahton|lots|1': '906622bf98977243',
  'R|Zaagahton|lots|2': '84b36bd24f2f7476',
  'R|Zaagahton|lots|3': '067a4b45f31049d2',
  'R|Zaag bounce|some|1': '08aaa0f69bd00f26',
  'R|Zaag bounce|some|2': '1e2e2df275276ce0',
  'R|Zaag bounce|some|3': '07e9919095b15395',
  'R|Zaag bounce|lots|1': 'f89e0338bfcbbc65',
  'R|Zaag bounce|lots|2': 'c6626b30598882d9',
  'R|Zaag bounce|lots|3': '6e21694335d2b135',
  'R|Latin zaag|some|1': '80845b5b7651e0b2',
  'R|Latin zaag|some|2': 'ba73e0f88b669a21',
  'R|Latin zaag|some|3': '9823b161e9988de7',
  'R|Latin zaag|lots|1': '9f87dc22a6e82778',
  'R|Latin zaag|lots|2': '3551887e4f6d2f59',
  'R|Latin zaag|lots|3': '8f4e5f288bc01a92',
  'R|Downtempo|some|1': '921ed02d76f1de33',
  'R|Downtempo|some|2': 'fff262a21c783859',
  'R|Downtempo|some|3': '7a3f88ffbad2d99b',
  'R|Downtempo|lots|1': 'f693387c5fb23261',
  'R|Downtempo|lots|2': 'c552e89125c9b086',
  'R|Downtempo|lots|3': '7a687041c4738970',
  'R|Sped up|some|1': '3aeb9f7a30fed87c',
  'R|Sped up|some|2': '82b19aafedbac707',
  'R|Sped up|some|3': '739fd80724c54141',
  'R|Sped up|lots|1': 'fb904e224da50081',
  'R|Sped up|lots|2': 'f6c4544ea66c780e',
  'R|Sped up|lots|3': '654e8463dd2fad72',
  'R|Happy hardcore|some|1': '602fbde0d378bbf2',
  'R|Happy hardcore|some|2': 'daf6db4d5120918a',
  'R|Happy hardcore|some|3': '0042d47eaea96d5e',
  'R|Happy hardcore|lots|1': '4f06941b0f4c8462',
  'R|Happy hardcore|lots|2': '29d950e35192d438',
  'R|Happy hardcore|lots|3': 'dcd74b599846de2d',
  'R|Drops only|some|1': '1346634193e42364',
  'R|Drops only|some|2': 'a89b90774ffba459',
  'R|Drops only|some|3': 'c1e0e9fa08834874',
  'R|Drops only|lots|1': '69872ce4bc0ce77f',
  'R|Drops only|lots|2': '884e2072f322c720',
  'R|Drops only|lots|3': '527226469fd206f8',
};
