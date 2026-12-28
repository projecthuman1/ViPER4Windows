// The user's own kicks on the Zaagify page, and the extra gallops: what is new,
// what comes from before, and what a saved style says about them.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_my_kicks.dart';
import 'package:viper4windows/pages/zaag_tuning.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tekk.dart'
    show isTekkStyle;
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';
import 'package:viper4windows/services/zaag/zaag_taster.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;

KickDesign _kick(String id, String name, {double beats = 4, String? flavor}) =>
    readyKicks[1].copyWith(
      id: id,
      name: name,
      beats: beats,
      base: flavor == null ? null : KickBase('Terror', flavor),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = ZaagService.instance;
  late Directory dir;
  late DesignStore store;
  final asked = <ZaagOptions>[];
  late Taster taster;
  late SoloTaste solo;
  var opened = 0;
  (String?, String)? shown;

  setUpAll(() {
    dir = zaagTempDir('zaag_mine_');
    z
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin'
      ..load(force: true);
  });

  setUp(() {
    DesignRegistry.clear();
    z
      ..options = ZaagOptions()
      ..styleMix = []
      ..userStyles = []
      ..userStyle = ''
      ..result = null
      ..kicksAway = {}
      ..tuneAdvanced = false;
    z.applyPreset(presetNamed('Terror')!);
    final path = '${dir.path}/zaag-kicks.json';
    for (final p in [path, '${dir.path}/zaag-kicks.old.json']) {
      if (File(p).existsSync()) File(p).deleteSync();
    }
    var lib = KickLibrary.empty
        .putKick(_kick('k_one', 'Rusty Robot'))
        .putKick(_kick('k_two', 'Turbo Goblin', flavor: 'terror_drive'))
        .putKick(_kick('k_short', 'Tiny Tap', beats: .5));
    lib = lib.putCollection(
      KickCollection(
        id: 'c_friday',
        name: 'Friday',
        kicks: const ['k_one', 'k_two'],
      ),
    );
    store = DesignStore()..settingsPath = path;
    store
      ..put(lib)
      ..flushNow();
    asked.clear();
    opened = 0;
    const ch = MethodChannel('test/taste');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (c) async => null);
    taster = Taster(
      channel: ch,
      make: (o, {required base, songBpm}) async {
        asked.add(o);
        return Taste(Float32List(2 * 48000)..[0] = 0.5, 1, o.targetBpm);
      },
    );
    solo = SoloTaste(taster);
  });

  /// (The beat's picture jumps for as long as it plays: that never settles.)
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    if (!taster.on) await t.pumpAndSettle();
  }

  Future<void> pump(WidgetTester t, double width, {int seed = 1}) async {
    t.view.physicalSize = Size(width, 7000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(
        theme: FluentThemeData.dark(),
        home: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: z,
            builder: (_, _) => Column(
              children: [
                MyKicksCard(
                  service: z,
                  store: store,
                  solo: solo,
                  random: math.Random(seed),
                  onDesigner: ([kick, collection = '']) async {
                    opened++;
                    shown = (kick?.id, collection);
                  },
                ),
                ZaagTuningCard(service: z, solo: solo),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    solo.stop();
    store.flushNow();
    await t.pump(const Duration(seconds: 1));
  }

  Finder key(String k) => find.byKey(ValueKey(k));
  Future<void> tap(WidgetTester t, String k) async {
    await t.tap(key(k));
    await settle(t);
  }

  group('the page', () {
    for (final width in [500.0, 1100.0, 2200.0]) {
      testWidgets('it fits at $width px, in every way', (t) async {
        await pump(t, width);
        expect(t.takeException(), isNull);
        for (final id in ['k_two', 'c_friday']) {
          await tap(t, 'zaag-mine-$id');
          for (final way in ['only', 'join', 'gallop']) {
            await tap(t, 'zaag-way-$way');
            expect(z.kickUsed!.mode!.name, way);
            expect(z.kickUsedId, id);
            expect(t.takeException(), isNull, reason: '$id $way');
          }
        }
        await close(t);
      });
    }

    testWidgets('the designer opens without a song, and with no kicks', (
      t,
    ) async {
      store.put(KickLibrary.empty);
      z.picked = null;
      await pump(t, 1100);
      expect(find.text('Your saved kicks will live here.'), findsOneWidget);
      await tap(t, 'zaag-designer');
      expect(opened, 1);
      await close(t);
    });

    testWidgets('alone, with others, only its gallop, and back', (t) async {
      await pump(t, 1100);
      final own = z.options.toJson();
      expect(own['style'], 'Terror');
      z.toggleMix('Uptempo');
      await tap(t, 'zaag-mine-k_one');
      expect(z.options.style, 'own:k_one@1');
      expect(z.styleMix, isEmpty, reason: 'every kick of the song');
      expect(styleTag(z.styleState), 'My kicks');
      expect(find.text('Plays every kick'), findsOneWidget);

      await tap(t, 'zaag-way-join');
      expect(z.options.style, 'Terror', reason: 'the style there was');
      expect(z.styleMix, ['Uptempo'], reason: 'and what was mixed in');
      expect({...z.options.toJson()}..remove('designs'), own);
      z.toggleMix('Uptempo');
      expect(styleTag(z.styleState), 'Terror x My kicks');
      await tap(t, 'zaag-share-0.75');
      expect(z.kickUsed!.share, .75);
      // Another style: it joins that one.
      z.applyPreset(presetNamed('Hardstyle')!);
      await settle(t);
      expect(z.kickUsed!.mode, DesignMode.join);
      // Another kick: in the same way.
      await tap(t, 'zaag-mine-k_two');
      expect((z.kickUsedId, z.kickUsed!.share), ('k_two', .75));
      expect(z.options.style, 'Hardstyle');

      await tap(t, 'zaag-way-gallop');
      expect(z.options.style, 'Hardstyle');
      expect(z.kickUsed!.mode, DesignMode.gallop);
      // One without a gallop has none to lend: it plays alone.
      await tap(t, 'zaag-mine-k_short');
      expect(z.kickUsed!.mode, DesignMode.only);
      await tap(t, 'zaag-mine-stop');
      expect(z.options.designs, isNull);
      expect(z.options.style, 'Hardstyle');
      await close(t);
    });

    testWidgets('the style from before is kept over a new start, and what was '
        'changed since stays changed', (t) async {
      await pump(t, 1100);
      z.applyPreset(presetNamed('Hardstyle')!);
      z.update((o) => o.vocalDb = 3);
      await tap(t, 'zaag-mine-k_one');
      expect(z.stylesOfMine, ['Hardstyle']);
      z.update((o) => o.sidechain = .31);
      z.load(force: true);
      expect(z.options.style, startsWith('own:k_one@'));
      z.stopKick();
      expect(z.options.style, 'Hardstyle');
      expect((z.options.vocalDb, z.options.sidechain), (3, .31));
      expect(z.options.designs, isNull);
      await close(t);
    });

    testWidgets('recorded kicks make room for them', (t) async {
      await pump(t, 1100);
      z.update((o) => o.kickSource = KickSource.recorded);
      await tap(t, 'zaag-mine-k_one');
      await tap(t, 'zaag-way-join');
      expect(z.options.kickSourceUsed, KickSource.synth);
      await close(t);
    });

    testWidgets('a changed kick asks; one with another name does not', (
      t,
    ) async {
      await pump(t, 1100);
      await tap(t, 'zaag-mine-c_friday');
      z.update((o) => o.vocalDb = 7);
      const asks = 'Your kick has changed. Use the new one?';
      expect(find.text(asks), findsNothing);
      // Only a name: the settings follow.
      final one = store.library.kick('k_one')!;
      store.put(store.library.putKick(one.copyWith(name: 'Rusty Two')));
      await settle(t);
      expect(find.text(asks), findsNothing);
      expect(
        z.options.style,
        'own:${store.library.collection('c_friday')!.ref}',
      );
      // Another sound: he is asked.
      final was = z.options.style;
      store.put(store.library.putKick(one.copyWith(dirt: .9)));
      await settle(t);
      expect(find.text(asks), findsOneWidget);
      expect(z.options.style, was);
      await tap(t, 'zaag-mine-old');
      expect(find.text(asks), findsNothing);
      expect(z.options.style, was);
      store.put(store.library.putKick(one.copyWith(dirt: .8)));
      await settle(t);
      await tap(t, 'zaag-mine-new');
      expect(find.text(asks), findsNothing);
      expect(z.options.style, isNot(was));
      expect(z.kickUsed!.defs.any((d) => d.dirt == .8), isTrue);
      expect(z.options.vocalDb, 7, reason: 'what else is set stays');
      await close(t);
    });

    testWidgets('a deleted one still plays, and can be kept', (t) async {
      await pump(t, 1100);
      await tap(t, 'zaag-mine-k_two');
      store.put(store.library.dropKick('k_two', DateTime(2026, 12, 28)));
      await settle(t);
      expect(find.text('Only in these settings'), findsOneWidget);
      expect(find.text('Turbo Goblin'), findsOneWidget);
      await tap(t, 'zaag-mine-keep');
      expect(store.library.kick('k_two')!.name, 'Turbo Goblin');
      expect(key('zaag-mine-keep'), findsNothing);
      await close(t);
    });

    testWidgets('off the page and back; it stays so', (t) async {
      await pump(t, 1100);
      await tap(t, 'zaag-mine-k_two');
      await tap(t, 'zaag-mine-away');
      expect(key('zaag-mine-k_two'), findsNothing);
      expect(z.kickUsed, isNull);
      expect(store.library.kick('k_two'), isNotNull);
      z.load(force: true);
      expect(z.kicksAway, {'k_two'});
      await settle(t);
      await tap(t, 'zaag-mine-back');
      expect(key('zaag-mine-k_two'), findsOneWidget);
      await close(t);
    });

    testWidgets('"Open in the designer" shows the kick and its collection', (
      t,
    ) async {
      await pump(t, 1100);
      await tap(t, 'zaag-mine-c_friday');
      await tap(t, 'zaag-mine-open');
      expect(shown, ('k_one', 'c_friday'));
      expect(opened, 1);
      await close(t);
    });

    testWidgets('"Pick for me" takes one of them every time', (t) async {
      for (var seed = 0; seed < 12; seed++) {
        await pump(t, 1100, seed: seed);
        final was = z.kickUsedId;
        await tap(t, 'zaag-mine-pick');
        expect(z.kickUsed, isNotNull);
        expect(z.kickUsedId, isNot(was));
        await close(t);
      }
    });

    testWidgets('what is wrong with the file is said', (t) async {
      final blocked = DesignStore()
        // (A folder where the file should be: nothing can be written there.)
        ..settingsPath =
            '${(Directory('${dir.path}/blocked.json')..createSync()).path}/';
      addTearDown(
        () => Directory('${dir.path}/blocked.json').deleteSync(recursive: true),
      );
      store = blocked;
      blocked.put(KickLibrary.empty.putKick(_kick('k_x', 'Lost Boy')));
      blocked.flushNow();
      expect(blocked.problem, isNotNull);
      await pump(t, 700);
      expect(find.text(blocked.problem!), findsOneWidget);
      expect(find.text('Lost Boy'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      blocked.settingsPath = '${dir.path}/zaag-kicks.json';
      expect(blocked.flushNow(), isTrue);
    });
  });

  group('Hear it', () {
    testWidgets('a tile plays its kick, and changes nothing', (t) async {
      await pump(t, 1100);
      final was = jsonEncode(z.options.toJson());
      await tap(t, 'zaag-mine-play-k_two');
      expect(asked.last.style, 'own:k_two@1');
      expect(jsonEncode(z.options.toJson()), was);
      expect(solo.plays('k_two'), isTrue);
      // Another one, then stop.
      await tap(t, 'zaag-mine-play-k_one');
      expect(asked.last.style, 'own:k_one@1');
      expect(solo.plays('k_two'), isFalse);
      await tap(t, 'zaag-mine-play-k_one');
      expect(taster.on, isFalse);
      await close(t);
    });

    testWidgets('it knows a kick of the user\'s in every way', (t) async {
      await pump(t, 1100);
      await tap(t, 'zaag-mine-k_two');
      await tap(t, 'zaag-taste');
      expect(asked.last.style, 'own:k_two@1');
      await tap(t, 'zaag-way-join');
      z.applyPreset(presetNamed('Hardstyle')!);
      await settle(t);
      expect(asked.last.style, 'own:k_two@1');
      expect(find.text('You hear: Turbo Goblin'), findsOneWidget);
      await tap(t, 'zaag-taste-next');
      expect(asked.last.style, 'Hardstyle');
      await tap(t, 'zaag-taste-next');
      expect(asked.last.style, 'own:k_two@1');
      // Its gallop, on a kick of the style.
      await tap(t, 'zaag-way-gallop');
      final heard = asked.last.designs!.defs.single;
      expect(heard.base.style, 'Hardstyle');
      expect(heard.asMove!.key, store.library.kick('k_two')!.asMove!.key);
      await close(t);
    });

    testWidgets('"Hear one" plays the extra gallops', (t) async {
      z.update((o) => o.extraGallops = ExtraGallops.some);
      await pump(t, 1100);
      await tap(t, 'zaag-extra-hear');
      var k = asked.last.designs!.defs.single;
      expect(k.base.style, 'Terror');
      expect(k.move.single.gallop, Gallop.favourite);
      expect(k.rhythm, KickRhythm.ttt);
      // Without the row: heard at once.
      await tap(t, 'zaag-extra-row');
      k = asked.last.designs!.defs.single;
      expect(k.rhythm, KickRhythm.longOne);
      expect(taster.on, isTrue);
      await tap(t, 'zaag-extra-hear');
      expect(taster.on, isFalse);
      await close(t);
    });

    test('there is one to hear in every style that has them', () {
      for (final p in zaagPresets) {
        final o = ZaagOptions();
        p.apply(o);
        o.extraGallops = ExtraGallops.some;
        final can = extrasNote(o) == null;
        expect(
          extrasTry(o) != null,
          can,
          reason: '${p.name}: ${extrasNote(o)}',
        );
        if (!can) continue;
        o.extraFav = false;
        final k = extrasTry(o);
        expect(k == null || k.rhythm == KickRhythm.ttt, isTrue);
        expect(k == null, isTekkStyle(p.name), reason: p.name);
      }
    });
  });

  group('extra gallops', () {
    const main = ExtraGallops.some;

    Map<String, dynamic> saved(Map<String, dynamic> options) => {
      'percV': 2,
      'highV': 1,
      'tekkV': 1,
      'options': options,
    };

    void loadFrom(Map<String, dynamic> j) {
      File(z.settingsPath).writeAsStringSync(jsonEncode(j));
      z.load(force: true);
    }

    test('someone new, and someone from before, has them now and then', () {
      File(z.settingsPath).deleteSync();
      z.options = ZaagOptions();
      z.load(force: true);
      expect(z.options.extraGallops, main);
      final old = ZaagOptions()..style = 'Terror';
      expect(old.toJson().containsKey('extraGallops'), isFalse);
      loadFrom(saved(old.toJson()));
      expect(z.options.extraGallops, main);
      expect((z.options.extraFav, z.options.extraRow), (true, true));
    });

    test('off is a choice that stays', () {
      z.update((o) => o.extraGallops = ExtraGallops.off);
      z.load(force: true);
      expect(z.options.extraGallops, ExtraGallops.off);
      // Also with the next style; only Start over brings them back.
      z.applyPreset(presetNamed('Hardstyle')!);
      expect(z.options.extraGallops, ExtraGallops.off);
      expect(z.asItComes, isFalse);
      z.startOver();
      expect(z.options.extraGallops, main);
      expect(z.asItComes, isTrue);
    });

    test('what was made before has none', () {
      expect(
        ZaagOptions.fromJson({'style': 'Terror'}).extraGallops,
        ExtraGallops.off,
      );
      final e = ZaagEdits.fromJson({...ZaagEdits.empty('x', 4).toJson()});
      final o = ZaagOptions.fromJson({'style': 'Terror'});
      expect(e.settingsOf(o).toJson(), o.toJson());
    });

    test('a saved style from before leaves them as they are set', () {
      final old = ZaagOptions()..style = 'Terror';
      final u = UserStyle.fromJson({
        'name': 'Old',
        'options': old.toJson()
          ..removeWhere((k, _) => kAppWideOptions.contains(k)),
      })!;
      final again = UserStyle.fromJson(jsonDecode(jsonEncode(u.toJson())))!;
      z.userStyles = [again];
      for (final g in ExtraGallops.values) {
        z.update(
          (o) => o
            ..extraGallops = g
            ..extraRow = false,
        );
        z.applyUserStyle(again);
        expect((z.options.extraGallops, z.options.extraRow), (g, false));
        expect(z.styleState.modified, isFalse);
      }
    });

    test('one saved since has its own, an Off too', () {
      z.update((o) => o.extraGallops = ExtraGallops.off);
      expect(z.saveUserStyle('Calm'), isNull);
      z.load(force: true);
      z.update(
        (o) => o
          ..extraGallops = ExtraGallops.often
          ..extraFav = false,
      );
      z.applyUserStyle(z.userStyles.single);
      expect(
        (z.options.extraGallops, z.options.extraFav),
        (ExtraGallops.off, true),
      );
      expect(z.asItComes, isTrue);
      expect(z.styleState.modified, isFalse);
    });

    testWidgets('Off, Now and then, Often, and the two ticks', (t) async {
      await pump(t, 1100);
      for (final g in ExtraGallops.values) {
        await tap(t, 'zaag-tile-gallops-${g.index}');
        expect(z.options.extraGallops, g);
        expect(
          key('zaag-extra-fav'),
          g == ExtraGallops.off ? findsNothing : findsOneWidget,
        );
      }
      await tap(t, 'zaag-extra-fav');
      await tap(t, 'zaag-extra-row');
      expect((z.options.extraFav, z.options.extraRow), (false, false));
      expect(find.text('Tick one of the two to hear it.'), findsOneWidget);
      z.applyPreset(presetNamed('Euphoric hardstyle')!);
      z.update((o) => o.extraFav = true);
      await settle(t);
      expect(find.textContaining('keeps its own rhythm'), findsOneWidget);
      z
        ..tuneOpen = {'surprises'}
        ..setTuneAdvanced(true);
      await settle(t);
      expect(find.text('Extra gallops'), findsOneWidget);
      expect(find.text('Favourite gallop'), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    });

    test('"Surprise me" throws them too', () {
      final seen = <ExtraGallops>{};
      final base = z.styleBase;
      for (var i = 0; i < 40; i++) {
        surpriseMe(z.options, base, math.Random(i));
        seen.add(z.options.extraGallops);
      }
      expect(seen, ExtraGallops.values.toSet());
    });
  });
}
