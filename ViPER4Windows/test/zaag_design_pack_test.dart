// Kicks and collections of the user's own in an edit: which kick every hit
// plays, wherever they are used, and that every way to hear one gives the
// same samples.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_pack.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart'
    show DjEdges, SecondSong;
import 'package:viper4windows/services/zaag/zaag_edits.dart' hide kTicksPerBeat;
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_key_bank.dart';
import 'package:viper4windows/services/zaag/zaag_kick_levels.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart'
    show LongSound;
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_notes.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';

import 'zaag_golden_test.dart' show goldenSongs;

KickBase _base(String style, int nth) =>
    baseKicks.where((b) => b.base.style == style).elementAt(nth).base;

const _pack = 'own:c_1@1', _single = 'own:k_0@1', _metal = 'own:c_2@1';

/// Eight kicks of three styles, one per place; a collection of all of them,
/// one with struck metal in it, and one with two places only.
KickLibrary _library() {
  var lib = KickLibrary.empty;
  final kicks = [
    (_base('Terror', 0), 1.0),
    (_base('Hardstyle', 0), 1.0),
    (_base('Terror', 1), 4.0),
    (_base('Uptempo', 0), 0.5),
    (_base('Hardstyle', 1), 0.5),
    (_base('Terror', 2), 2.0),
    (_base('Uptempo', 1), 1.0),
    (_base(kIndustrialStyle, 0), 2.0),
  ];
  for (final (i, (base, beats)) in kicks.indexed) {
    lib = lib.putKick(
      KickDesign(id: 'k_$i', name: 'Kick $i', base: base, beats: beats),
    );
  }
  final ids = [for (var i = 0; i < 8; i++) 'k_$i'];
  return lib
      .putCollection(
        KickCollection(
          id: 'c_1',
          name: 'Seven',
          lean: 'Terror',
          kicks: [...ids.take(7), null],
        ),
      )
      .putCollection(
        KickCollection(id: 'c_2', name: 'Metal', lean: 'Terror', kicks: ids),
      )
      .putCollection(
        KickCollection(id: 'c_3', lean: 'Terror', kicks: ['k_0', null, 'k_2']),
      );
}

ZaagOptions _options(String name) {
  final o = ZaagOptions();
  presetNamed(name)!.apply(o);
  return o;
}

ZaagPlan _plan(Analysis a, ZaagOptions o, int take, {ZaagEdits? edits}) =>
    planKicks(
      a,
      tempoPlanFor(a.bpm, o).kickRatio,
      o,
      take: take,
      edits: edits,
      styleLib: presetLibrary(),
    );

/// The place [h] of [p] plays; null: it is no kick of the user's.
int? _place(ZaagPlan p, KickHit h) {
  final f = p.flavors[h.bank];
  if (f is! DesignFlavor) return null;
  final first = p.flavors.entries
      .where((e) => identical(e.value, f))
      .map((e) => e.key)
      .reduce(math.min);
  return h.bank - first;
}

double _rms(Float32List x) {
  var e = 1e-20;
  for (final v in x) {
    e += v * v;
  }
  return 10 * math.log(e / x.length) / math.ln10;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lib = _library();
  setUp(() {
    DesignRegistry.clear();
    for (final id in ['c_1', 'c_2', 'c_3']) {
      DesignRegistry.use(lib.use(id));
    }
    forgetTastes();
  });
  tearDownAll(DesignRegistry.clear);

  test('nothing changes and nothing is written while none is used', () {
    final fresh = ZaagOptions().toJson();
    for (final k in ['designs', 'extraGallops', 'extraFav', 'extraRow']) {
      expect(fresh.containsKey(k), isFalse, reason: k);
    }
    String all() => [
      for (final p in zaagPresets)
        for (final (i, h) in _plan(
          goldenSongs['E']!,
          _options(p.name),
          2,
        ).hits.indexed)
          '$i ${h.t} ${h.bank} ${h.gain} ${h.maxLen} ${h.step} ${h.rise} '
              '${h.own} ${h.move?.key} ${h.hold?.toJson()}',
    ].join('\n');
    final known = all();
    DesignRegistry.clear();
    expect(all(), known);
    expect(known, isNot(contains('own:')));
  });

  group('a collection as a style', () {
    test('every hit of a drop plays the place its job names', () {
      final own = DesignRegistry.own(_pack)!;
      // (Every hit the rhythms write, by its place in the bar.)
      final written = <int, Set<int>>{};
      for (final g in own.flavors.single.grooves) {
        for (final bar in [...g.bars, ...g.smallFills, ...g.bigFills]) {
          for (final s in bar) {
            expect(s.variation, isNotNull, reason: g.id);
            (written[s.tick] ??= {}).add(s.variation!);
          }
        }
      }
      final played = <int>{}, off = <String>[];
      var checked = 0, total = 0;
      for (final s in goldenSongs.entries) {
        final o = _options(_pack);
        for (var take = 0; take < 3; take++) {
          final p = _plan(s.value, o, take);
          var n = 0;
          for (final (i, h) in p.hits.indexed) {
            if (!p.kickSections.any((k) => h.t >= k.start && h.t < k.end)) {
              continue;
            }
            final at = _place(p, h), why = '${s.key} $take ${h.t}';
            expect(at, isNotNull, reason: why);
            played.add(at!);
            n++;
            if (i == p.hits.length - 1) continue;
            final k = s.value.beatSec / tempoPlanFor(s.value.bpm, o).kickRatio;
            final beat = (h.t - s.value.barStart(0)) / k;
            final tick = (beat * kTicksPerBeat).round() % kTicksPerBar;
            if (written[tick] case final jobs?) {
              checked++;
              if (!jobs.contains(at)) off.add('$why tick $tick place $at');
            }
          }
          expect(n, greaterThan(50), reason: '${s.key} $take');
          total += n;
        }
      }
      expect(off, isEmpty, reason: '${off.length} of $checked of $total');
      expect(checked, greaterThan(total * 0.8));
      expect(played.length, greaterThanOrEqualTo(6));
    });

    test('an empty place has a kick, and a small one is never silent', () {
      final f = DesignRegistry.own('own:c_3@1')!.flavors.single as DesignFlavor;
      expect(f.places, hasLength(kPlaces));
      expect({for (final d in f.places) d.id}, {'k_0', 'k_2'});
      expect(f.place(KickJob.quick.index).id, 'k_0');
    });

    test('without a main kick it goes by the one that stands in for it', () {
      final some = lib.putCollection(
        KickCollection(
          id: 'c_a',
          kicks: [null, null, null, null, 'k_1', null, null, null],
        ),
      );
      expect(some.collection('c_a')!.lean, isEmpty);
      final use = some.use('c_a', mode: DesignMode.join)!;
      DesignRegistry.use(use);
      const name = 'own:c_a@1';
      expect(DesignRegistry.soundsLike(name), 'Hardstyle');
      expect(styleVoice(name).name, name);
      for (final o in [_options(name), _options('Terror')..designs = use]) {
        final p = _plan(goldenSongs['G']!, o, 1);
        expect(p.hits.where((h) => _place(p, h) != null), isNotEmpty);
      }
      // (A lean that can be no style.)
      DesignRegistry.register(use.defs, [
        use.packs.single.copyWith(lean: name),
      ]);
      expect(DesignRegistry.soundsLike(name), 'Hardstyle');
    });

    test('kicks of several styles come nearer to the main one', () {
      final f = DesignRegistry.own(_metal)!.flavors.single as DesignFlavor;
      final main = kickLevelsOf(f.place(0).base).ear;
      for (var i = 0; i < kPlaces; i++) {
        final k = f.place(i), was = lib.kick('k_$i')!;
        final apart = kickLevelsOf(k.base).ear - main;
        expect(k.copyWith(loud: was.loud).sound, was.sound);
        if (i == 0) expect(k.loud, was.loud);
        expect((apart + k.loud - was.loud).abs(), lessThan(apart.abs() + 0.06));
      }
      // (One kick in all places: nothing is done.)
      const base = KickBase('KRACH', 'krach_triplet');
      final same = [
        for (var i = 0; i < 3; i++) KickDesign(id: 'k_$i', base: base),
      ];
      expect(evenPlaces(same), same);
      expect(evenDb(base, driven: false), lessThan(-3));
    });

    test('each place is its own kick, as low as alone', () {
      final f = DesignRegistry.own(_metal)!.flavors.single as DesignFlavor;
      BeatStrike strike(int v) =>
          BeatStrike(homeHz: 49, beat: 0.3, sec: 0.3, variation: v);
      for (var i = 0; i < kPlaces; i++) {
        final x = f.strike(strike(i));
        expect(x, strikeDesign(f.place(i), strike(0)), reason: '$i');
        expect(f.harderTone(i), i);
        final hz = baseNoteHz(f.place(i).base, 49);
        final octaves = math.log(hz / 49) / math.ln2;
        expect(octaves, closeTo(octaves.roundToDouble(), 1e-6), reason: '$i');
        expect(_rms(x), greaterThan(-20), reason: '$i');
      }
      expect(f.turning, 1);
      expect(f.gainDb, 0);
    });

    test('with struck metal in it nothing climbs', () {
      expect(DesignRegistry.own(_metal)!.flavors.single.ownMetal, isTrue);
      for (final s in goldenSongs.entries) {
        for (var take = 0; take < 3; take++) {
          final p = _plan(s.value, _options(_metal), take);
          for (final h in p.hits) {
            if (_place(p, h) == null) continue;
            expect(h.rise, 0, reason: '${s.key} $take ${h.t}');
          }
        }
      }
    });

    test('a single kick, DJ mode and long kicks of every sort', () {
      for (final name in [_single, _pack]) {
        for (final dj in [false, true]) {
          for (final long in LongKicks.values) {
            final o = _options(name)
              ..djMode = dj
              ..longKicks = long;
            final p = _plan(goldenSongs['G']!, o, 1);
            expect(p.hits, isNotEmpty);
            expect(
              p.hits.where((h) => _place(p, h) != null).length,
              greaterThan(p.hits.length * 0.9),
              reason: '$name $dj $long',
            );
          }
        }
      }
    });

    test('its name is shown, never what it is filed under', () {
      final o = _options(_pack);
      final s = styleStateOf(o, const []);
      expect(s.base, _pack);
      expect(s.modified, isFalse);
      expect(styleDisplay(s), 'Seven');
      expect(styleTag(s), kMyKicks);
      expect(presetNamed('own:c_9@1'), isNull);
      // (Saved and read, also where nobody knows it yet.)
      final j = jsonDecode(jsonEncode(o.toJson())) as Map;
      DesignRegistry.clear();
      expect(ZaagOptions.fromJson(j).toJson(), o.toJson());
      expect(presetNamed(_pack), isNotNull);
    });
  });

  group('beside the other kicks', () {
    ZaagOptions joined(double share) =>
        _options('Hardstyle')
          ..designs = lib.use('c_1', mode: DesignMode.join, share: share);

    test('it gets its share of the drops, and the rest stay as they are', () {
      final a = goldenSongs['G']!;
      for (var take = 0; take < 3; take++) {
        final plain = _plan(a, _options('Hardstyle'), take);
        var last = 0;
        for (final share in [0.25, 0.75]) {
          final p = _plan(a, joined(share), take);
          final mine = p.hits.where((h) => _place(p, h) != null).length;
          expect(mine, greaterThan(0), reason: '$take $share');
          expect(mine, lessThan(p.hits.length), reason: '$take $share');
          expect(mine, greaterThanOrEqualTo(last));
          last = mine;
          expect(p.dropTimes, plain.dropTimes);
        }
      }
    });

    test('it always gets a real drop, never only bars to mix in', () {
      for (final MapEntry(key: song, value: a) in goldenSongs.entries) {
        for (final style in ['Hardstyle', 'Terror']) {
          for (var take = 0; take < 40; take++) {
            final o = _options(style)
              ..djMode = true
              ..designs = lib.use('c_1', mode: DesignMode.join, share: 0.25);
            // (Eight bars to mix in, a break, the song, and bars to mix out.)
            final dj = DjEdges(8, a.bars - 8, a.bars, a.bars - 8);
            final p = planKicks(
              a,
              tempoPlanFor(a.bpm, o).kickRatio,
              o,
              take: take,
              styleLib: presetLibrary(),
              dj: dj,
            );
            final his = [
              for (final h in p.hits)
                if (!dj.edge(((h.t - a.barStart(0)) / a.beatSec / 4).floor()))
                  _place(p, h) != null,
            ];
            expect(his, contains(true), reason: '$song $style $take');
            expect(his, contains(false), reason: '$song $style $take');
          }
        }
      }
    });

    test('the kick an edit ends on is his where the last part is', () {
      for (final style in ['KRACH', 'Latin zaag', 'Industrial', 'Terror']) {
        for (final MapEntry(key: song, value: a) in goldenSongs.entries) {
          for (final (id, name) in [('k_1', 'own:k_1@1'), ('c_1', _pack)]) {
            DesignRegistry.use(lib.use(id));
            final o = _options(style)..ending = Ending.lastKick;
            final edits = ZaagEdits.fromJson({
              'v': 1,
              'input': 'x',
              'blocks': a.bars ~/ 4,
              'parts': {
                for (var b = 0; b < a.bars ~/ 4; b++) '$b': {'fl': name},
              },
              'arrangement': null,
              'hits': {'k': <Object>[], 'own': <int>[]},
            });
            final p = _plan(a, o, 0, edits: edits);
            expect(
              _place(p, p.hits.last),
              id == 'k_1' ? 0 : KickJob.last.index,
              reason: '$style $song $name',
            );
          }
        }
      }
    });

    test('a saved style knows whether it is used', () {
      final u = UserStyle('Mine', joined(0.5).toJson());
      expect(u.matches(joined(0.5)), isTrue);
      expect(u.matches(joined(0.75)), isFalse);
      expect(u.matches(_options('Hardstyle')), isFalse);
      final s = styleStateOf(joined(0.5), const []);
      expect(s.mix, [_pack]);
      expect(styleTag(s), contains(kMyKicks));
    });

    test('one part, and one kick on another one', () {
      final a = goldenSongs['G']!, o = _options('Hardstyle');
      final names = SynthBank.of(ownKicks['Hardstyle']!);
      final kick = SynthBank.of(DesignRegistry.own('own:k_3@1')!).single.name;
      final at = _plan(a, o, 0);
      final hit = at.hits.firstWhere((h) => h.t > at.kickSections.first.start);
      final pos = kickPosOf(a, hit.t);
      final edits = ZaagEdits.fromJson({
        'v': 1,
        'input': 'x',
        'blocks': a.bars ~/ 4,
        'parts': {
          for (var b = 0; b < a.bars ~/ 4; b++)
            if (b >= a.bars ~/ 8) '$b': {'st': _pack},
        },
        'arrangement': null,
        'hits': {
          'k': [
            KickEdit(
              pos,
              snap: KickSnap.of(hit).withBank(0, own: kick),
            ).toJson(),
          ],
          'own': [(pos / 4).floor()],
        },
      }).withDesigns(DesignRegistry.copies([_pack, kick])!);
      // (Read again where nobody knows them.)
      final j = jsonDecode(jsonEncode(edits.toJson())) as Map<String, dynamic>;
      DesignRegistry.clear();
      final p = _plan(a, o, 0, edits: ZaagEdits.fromJson(j));
      final parts = p.hits.where((h) => _place(p, h) != null).length;
      expect(parts, greaterThan(20));
      final changed = p.hits.singleWhere((h) => (h.t - hit.t).abs() < 1e-3);
      expect(changed.own, kick);
      expect(names.map((b) => b.name), isNot(contains(kick)));
    });

    test('two versions of one kick at once', () {
      final other = lib.kick('k_0')!.copyWith(base: _base('Uptempo', 0));
      final lib2 = lib.putKick(other);
      final now = lib2.kick('k_0')!;
      expect(now.rev, 2);
      DesignRegistry.use(lib2.use('k_0'));
      final (x, y) = (
        DesignRegistry.own(_single)!.flavors.single as DesignFlavor,
        DesignRegistry.own('own:k_0@2')!.flavors.single as DesignFlavor,
      );
      expect(x.places.single.base, lib.kick('k_0')!.base);
      expect(y.places.single.base, now.base);
    });

    test('a deleted kick still plays in an edit that has it', () {
      final o = joined(0.5);
      final j = jsonDecode(jsonEncode(o.toJson())) as Map;
      DesignRegistry.clear();
      final p = _plan(goldenSongs['G']!, ZaagOptions.fromJson(j), 0);
      expect(p.hits.where((h) => _place(p, h) != null), isNotEmpty);
    });
  });

  group('the same samples everywhere', () {
    final a = goldenSongs['E']!;
    final o = ZaagOptions(
      style: _pack,
      kickSource: KickSource.synth,
      longSound: LongSound.kick,
    )..designs = lib.use('c_1', mode: DesignMode.only);
    final names = [for (final b in SynthBank.of(designStyleOf())) b.name];

    test('struck here, beside, and in an isolate that knows nothing', () async {
      final striker = BankStriker(o, kickBeat: 0.3, sr: zaagSampleRate);
      final jobs = <String, StrikeAhead>{};
      for (final (i, name) in names.indexed) {
        final h = KickHit(0.6 * i, 1, 0.25, 1, bank: i);
        jobs['$i'] = (bank: name, hit: h, semis: 0, note: 4, frames: null);
      }
      final beside = await strikeBeside(striker, jobs, workers: 3);
      expect(beside, hasLength(names.length));
      final options = o.toJson();
      final apart = await Isolate.run(() {
        final s = BankStriker(
          ZaagOptions.fromJson(options),
          kickBeat: 0.3,
          sr: zaagSampleRate,
        );
        return {
          for (final j in jobs.entries)
            j.key: s.strike(
              SynthBank.named(j.value.bank)!,
              j.value.hit,
              j.value.semis,
              j.value.note,
            ),
        };
      });
      final heard = <String>{};
      for (final MapEntry(:key, value: j) in jobs.entries) {
        final here = striker.strike(
          SynthBank.named(j.bank)!,
          j.hit,
          j.semis,
          j.note,
        );
        expect(beside[key], here, reason: j.bank);
        expect(apart[key], here, reason: j.bank);
        heard.add(base64Encode(here.buffer.asUint8List()));
      }
      expect(heard.length, greaterThanOrEqualTo(7));
    });

    test('the taste, in an isolate and here', () async {
      final name = o.toJson();
      final x = await makeTaste(
        ZaagOptions.fromJson(name),
        base: ZaagOptions(),
      );
      forgetTastes();
      final y = await makeTaste(
        ZaagOptions.fromJson(name),
        base: ZaagOptions(),
        run: <R>(f) async => await f(),
      );
      expect(x.pcm, y.pcm);
      final other = ZaagOptions.fromJson({
        ...name,
        'style': _single,
        'designs': lib.use('k_0', mode: DesignMode.only)!.toJson(),
      });
      expect(
        tasteKey(other, ZaagOptions()),
        isNot(tasteKey(ZaagOptions.fromJson(name), ZaagOptions())),
      );
    });

    test('a kick made after the edit plays itself', () async {
      ZaagResult result(List<String> banks) => ZaagResult(
        output: 'x.mp3',
        songBpm: a.bpm,
        kickBpm: a.bpm,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Em',
        kickName: banks.join(' / '),
        kickSemitones: 0,
        sections: 1,
        drops: 1,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        options: _options('Hardstyle').toJson(),
        bankNames: banks,
      );
      final usual = [
        for (final b in SynthBank.of(ownKicks['Hardstyle']!)) b.name,
      ];
      final made = lib.putKick(
        KickDesign(id: 'k_new', base: _base('Uptempo', 2)),
      );
      DesignRegistry.use(made.use('k_new'));
      final name = SynthBank.of(DesignRegistry.own('own:k_new@1')!).single.name;
      final p = ZaagHitPreview.apart(const [], (_) => throw StateError('none'));
      Future<Float32List?> play(KickHit h, List<String> banks) =>
          p.layer(result(banks), a, [h], 0, 0.4);
      const h = KickHit(0, 1, 0.25, 1);
      final plain = await play(h, usual);
      final mine = await play(h.onBank(0, name), usual);
      final listed = await play(h.onBank(usual.length, null), [...usual, name]);
      expect(mine, isNot(plain));
      expect(mine, listed);

      // The keys play it too: made in isolates that know none of them, the
      // same as here.
      // (Never the real settings.)
      final tmp = Directory.systemTemp.createTempSync('zaag_pack');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final service = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
      Future<Float32List> key(String? own, KeyBankRunner? run) async {
        final notes = _Notes();
        final bank = ZaagKeyBank(notes, service, run: run);
        await bank.prepareKicks(
          result(usual),
          a,
          KeyKicks(
            KickHit(0, 1, 0.25, 1, own: own),
            hold: KickHold(1, beatSec: a.beatSec),
          ),
        );
        expect(bank.problem, isNull);
        final x = notes.sounds[bank.idFor(33)]!;
        bank.dispose();
        return x;
      }

      final keys = await key(name, null);
      expect(keys, await key(name, (work) async => await work()));
      expect(keys, isNot(await key(null, null)));
    });
  });

  test('a whole edit with one, made in the background', () async {
    const ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
    if (!File(ffmpeg).existsSync()) return;
    final tmp = Directory.systemTemp.createTempSync('zaag_pack');
    addTearDown(() => tmp.deleteSync(recursive: true));
    // A minute of a beat with a bass, quiet and loud by turns.
    const sr = 44100;
    final pcm = Int16List(2 * 64 * sr);
    final dice = math.Random(1);
    for (var i = 0; i < pcm.length ~/ 2; i++) {
      final t = i / sr, beat = t % 0.4, loud = (t ~/ 12.8).isOdd ? 1.0 : 0.25;
      final v =
          0.5 *
              math.exp(-12 * beat) *
              math.sin(2 * math.pi * 60 * beat * (1 + math.exp(-40 * beat))) +
          0.2 * math.sin(2 * math.pi * 110 * t) +
          0.1 * math.sin(2 * math.pi * 440 * t) * ((t ~/ 0.8).isOdd ? 1 : 0) +
          0.1 * math.exp(-60 * ((t + 0.2) % 0.4)) * (dice.nextDouble() - 0.5);
      pcm[2 * i] = pcm[2 * i + 1] = (loud * v * 30000).round();
    }
    final head = BytesBuilder()
      ..add(ascii.encode('RIFF'))
      ..add(_u32(36 + 2 * pcm.length))
      ..add(ascii.encode('WAVEfmt '))
      ..add(_u32(16))
      ..add([1, 0, 2, 0])
      ..add(_u32(sr))
      ..add(_u32(4 * sr))
      ..add([4, 0, 16, 0])
      ..add(ascii.encode('data'))
      ..add(_u32(2 * pcm.length))
      ..add(pcm.buffer.asUint8List());
    final song = '${tmp.path}/song.wav';
    File(song).writeAsBytesSync(head.takeBytes());
    final o = _options(_pack);
    final port = ReceivePort()..listen((_) {});
    addTearDown(port.close);
    Future<ZaagResult> run(String to) => runZaagifyInBackground(
      ffmpeg: ffmpeg,
      input: song,
      output: '${tmp.path}/$to.mp3',
      kicks: const [],
      options: o,
      progress: port.sendPort,
    );
    final r = await run('a');
    expect(r.bankNames.where((n) => n.contains(_pack)), hasLength(kPlaces));
    expect(ZaagOptions.fromJson(r.options!).designs?.packs.single.id, 'c_1');
    final here = await runZaagify(
      ffmpeg: ffmpeg,
      input: song,
      output: '${tmp.path}/b.mp3',
      kicks: const [],
      o: ZaagOptions.fromJson(o.toJson()),
    );
    expect(here.bankNames, r.bankNames);
    expect(here.kickTimes, r.kickTimes);
    expect(
      File('${r.output}.part.mp3').readAsBytesSync(),
      File(here.output).readAsBytesSync(),
    );
    // Two songs share it.
    final two = await runZaagify(
      ffmpeg: ffmpeg,
      input: song,
      output: '${tmp.path}/c.mp3',
      kicks: const [],
      o: ZaagOptions.fromJson(o.toJson())..djMode = true,
      second: SecondSong(song),
    );
    expect(two.bankNames.where((n) => n.contains(_pack)), hasLength(kPlaces));
    expect(two.kickTimes, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));
}

/// Keeps what it is given instead of playing it.
class _Notes extends ZaagNotes {
  final sounds = <int, Float32List>{};
  @override
  Future<void> load(int id, Float32List pcm) async => sounds[id] = pcm;
  @override
  Future<void> unload(int id) async => sounds.remove(id);
}

/// The collection as a style, before any test has registered it.
OwnKick designStyleOf() {
  DesignRegistry.use(_library().use('c_1'));
  return DesignRegistry.own(_pack)!;
}

List<int> _u32(int x) => [for (var i = 0; i < 4; i++) (x >> (8 * i)) & 255];
