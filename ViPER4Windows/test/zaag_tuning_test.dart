// "Make it yours": the picture tiles, the moods, "Hear it", and the
// advanced groups with "Past the limits".

import 'dart:io';
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_tuning.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_limits.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';
import 'package:viper4windows/services/zaag/zaag_taster.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = ZaagService.instance;
  late Directory dir;
  final sent = <MethodCall>[];
  final asked = <ZaagOptions>[];
  final askedBpm = <double?>[];
  var fails = false;
  late Taster taster;

  setUpAll(() {
    dir = zaagTempDir('zaag_tuning_');
    z
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin';
  });

  setUp(() {
    z
      ..load()
      ..options = ZaagOptions()
      ..styleMix = []
      ..userStyles = []
      ..userStyle = ''
      ..result = null
      ..tuneAdvanced = false
      ..tuneMore = false
      ..tuneWide = false
      ..tuneOpen = {};
    z.applyPreset(presetNamed('Uptempo')!);
    sent.clear();
    asked.clear();
    askedBpm.clear();
    fails = false;
    const ch = MethodChannel('test/taste');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (c) async {
          sent.add(c);
          return null;
        });
    taster = Taster(
      channel: ch,
      make: (o, {required base, songBpm}) async {
        asked.add(o);
        askedBpm.add(songBpm);
        if (fails) throw StateError('no');
        return Taste(Float32List(2 * 48000)..[0] = 0.5, 1, o.targetBpm);
      },
    );
  });

  Future<void> pump(WidgetTester t, double width, {double text = 1}) async {
    t.view.physicalSize = Size(width, 7000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(
        theme: FluentThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: z,
            builder: (_, _) => ZaagTuningCard(service: z, taster: taster),
          ),
        ),
      ),
    );
    await t.pump();
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    taster.stop();
    await t.pump(const Duration(seconds: 1));
  }

  Finder tile(String q, int i) => find.byKey(ValueKey('zaag-tile-$q-$i'));

  // 500 = the smallest window with the side menu open.
  for (final width in [500.0, 900.0, 1300.0, 2200.0]) {
    testWidgets('every view fits at $width px', (t) async {
      z.applyPreset(presetNamed('Latin Growl')!);
      z.tuneMore = true;
      z.options
        ..remixParts = true
        ..melody = KickMelody.remix
        ..djMode = true;
      await pump(t, width);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      z
        ..setTuneAdvanced(true)
        ..setTuneWide(true);
      await t.pumpAndSettle();
      await t.tap(find.text('Open all'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Kick tempo'), findsOneWidget);
      for (final e in find.byType(Slider).evaluate()) {
        expect(
          (e.renderObject! as RenderBox).size.width,
          greaterThanOrEqualTo(90),
        );
      }
      await close(t);
    });
  }

  // With everything that can come up: the notes under the questions, the
  // answers that can't do anything, a beat on or that failed.
  for (final width in [480.0, 860.0, 1000.0, 2500.0]) {
    testWidgets('large text fits at $width px, with a beat on', (t) async {
      z.applyPreset(presetNamed('Downtempo')!);
      z.tuneMore = true;
      z.options
        ..melody = KickMelody.low
        ..feel = TempoFeel.keep;
      await pump(t, width, text: 1.3);
      await t.tap(find.text('Hear it'));
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 600));
      expect(taster.on, isTrue);
      expect(find.text('You hear this one in your song'), findsNWidgets(7));
      expect(t.takeException(), isNull);
      z.setTuneAdvanced(true);
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('Stop'), findsOneWidget);
      expect(t.takeException(), isNull);
      taster.stop();
      fails = true;
      await t.pump();
      await t.tap(find.text('Hear it'));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('could not be made'), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    });
  }

  testWidgets('a tile answers its question', (t) async {
    await pump(t, 1200);
    await t.tap(tile('power', 3));
    await t.pumpAndSettle();
    expect(z.options.power, KickPower.max);
    final c = simpleQuestion('power').choices[3];
    expect(find.text(c.help), findsOneWidget);
    await t.tap(tile('melodies', 1));
    await t.pumpAndSettle();
    expect(z.options.remixParts, isTrue);
    expect(find.byKey(const ValueKey('zaag-remix-sound')), findsOneWidget);
    // Start over brings the style back.
    await t.tap(find.text('Start over'));
    await t.pumpAndSettle();
    expect(z.options.power, KickPower.balanced);
    expect(z.styleState.modified, isFalse);
    await close(t);
  });

  test('Start over and Reset bring every style back whole', () {
    for (final p in zaagPresets) {
      z.applyPreset(p);
      z.startOver();
      expect(z.asItComes, isTrue, reason: p.name);
      expect(z.styleState.modified, isFalse, reason: p.name);
      final before = z.options.toJson();
      for (final m in simpleMoods) {
        z.update((o) => m.apply(o, z.styleBase));
      }
      z.update(
        (o) => o
          ..remixParts = true
          ..djMode = true
          ..screech = true
          ..kickEngine = KickEngine.values.first
          ..highZaag = HighZaag.off,
      );
      expect(z.asItComes, isFalse, reason: p.name);
      z.resetStyle();
      expect(z.styleState.modified, isFalse, reason: p.name);
      // (High notes go with every style: Reset leaves them.)
      expect(z.options.highZaag, HighZaag.off);
      z.startOver();
      expect(z.options.toJson(), before, reason: p.name);
      expect(z.options.highZaag, HighZaag.auto);
    }
  });

  test('Start over: a style saved before v3.6 gets the sound of now', () {
    z.applyPreset(presetNamed('Frenchcore')!);
    z.update((o) => o.kickDb = 2);
    // (Written before the app had these options.)
    final old = z.options.toJson()
      ..removeWhere((k, _) => kAppWideOptions.contains(k));
    z.userStyles = [
      UserStyle.fromJson({'name': 'Old one', 'percV': 2, 'options': old})!,
    ];
    z.startOver();
    z.applyUserStyle(z.userStyles.single);
    expect(z.asItComes, isTrue);
    final now = z.options.toJson();
    expect(now['kickFinish'], KickFinish.studio.name);
    z.startOver();
    expect(z.options.toJson(), now);
    // What it doesn't name goes back to the app's, its own stays.
    z.update(
      (o) => o
        ..kickVowel = KickVowel.values.last
        ..landing = Landing.values.firstWhere((v) => v != o.landing)
        ..kickDb = -3,
    );
    expect(z.asItComes, isFalse);
    z.startOver();
    expect(z.options.toJson(), now);
    expect(z.options.kickDb, 2);
    // Only the kick vowel changed: that can go back too.
    z.update((o) => o.kickVowel = KickVowel.values.last);
    expect(z.asItComes, isFalse);
    z.startOver();
    expect(z.options.kickVowel, KickVowel.byStyle);
    // A saved style that names them keeps its own.
    z.update((o) => o.kickFinish = KickFinish.classic);
    z.saveUserStyle('New one');
    z.update((o) => o.kickFinish = KickFinish.studio);
    z.startOver();
    expect(z.options.kickFinish, KickFinish.classic);
  });

  test('Start over brings a saved style\'s mix back', () {
    z.applyPreset(presetNamed('Hard')!);
    z.toggleMix('Terror');
    z.saveUserStyle('Mixed');
    expect(z.asItComes, isTrue);
    z.setMixOn(false);
    expect(z.styleState.modified, isTrue);
    expect(z.asItComes, isFalse);
    z.startOver();
    expect(z.styleMix, ['Terror']);
    expect(z.styleState.modified, isFalse);
    expect(z.asItComes, isTrue);
    // The saved style's own list is not the one in use.
    z.toggleMix('Terror');
    expect(z.userStyles.single.styleMix, ['Terror']);
  });

  test('"Sometimes" is for this style: the next has its high notes', () {
    final long = simpleQuestion('long');
    final sweet = simpleMoods.first;
    void sometimes() =>
        z.updateSimple((o) => long.choices[1].apply(o, z.styleBase));
    z.startOver();
    expect(z.options.highZaag, HighZaag.auto);
    for (final press in [
      sometimes,
      () => z.updateSimple((o) => sweet.apply(o, z.styleBase)),
    ]) {
      z.applyPreset(presetNamed('Raw uptempo')!);
      press();
      // While it is picked it means it.
      expect(z.options.highZaag, HighZaag.some);
      expect(long.selected(z.options, z.styleBase), 1);
      z.update((o) => o.kickDb = 2);
      expect(z.options.highZaag, HighZaag.some);
      // Another style, also after a restart.
      z.load(force: true);
      expect(z.options.highZaag, HighZaag.some);
      z.applyPreset(presetNamed('Rawstyle')!);
      expect(z.options.highZaag, HighZaag.auto);
      expect(long.selected(z.options, z.styleBase), 2);
    }
    // The same for a reset.
    sometimes();
    z.resetStyle();
    expect(z.options.highZaag, HighZaag.auto);
    // The user's own pick in Advanced goes with every style.
    z.update((o) => o.highZaag = HighZaag.some);
    sometimes();
    z.applyPreset(presetNamed('Frenchcore')!);
    expect(z.options.highZaag, HighZaag.some);
    // A saved style keeps its "Sometimes", and to itself.
    z.startOver();
    sometimes();
    z.saveUserStyle('Now and then');
    z.applyPreset(presetNamed('Hard')!);
    expect(z.options.highZaag, HighZaag.auto);
    z.applyUserStyle(z.userStyles.single);
    expect(z.options.highZaag, HighZaag.some);
    z.applyPreset(presetNamed('Hard')!);
    expect(z.options.highZaag, HighZaag.auto);
    // Also when Start over brought it back.
    z.applyUserStyle(z.userStyles.single);
    z.updateSimple((o) => long.choices[2].apply(o, z.styleBase));
    expect(z.options.highZaag, HighZaag.auto);
    z.startOver();
    expect(z.options.highZaag, HighZaag.some);
    z.applyPreset(presetNamed('Hard')!);
    expect(z.options.highZaag, HighZaag.auto);
  });

  testWidgets('Surprise me changes nothing out of sight', (t) async {
    await pump(t, 1200);
    final o = z.options;
    final before = (o.ending, o.perc, o.amount);
    for (var i = 0; i < 25; i++) {
      await t.tap(find.text('Surprise me'));
      await t.pump(const Duration(milliseconds: 20));
      final o = z.options;
      expect((o.ending, o.perc, o.amount), before);
    }
    await close(t);
  });

  testWidgets('every arrow back works', (t) async {
    z
      ..tuneAdvanced = true
      ..tuneOpen = {'levels', 'plan', 'tune'};
    await pump(t, 1300);
    z.update(
      (o) => o
        ..djMode = true
        ..djIntro = false
        ..remixParts = true
        ..remixSound = RemixSound.values.last
        ..synthTone = SynthTone.values.last
        ..kickDb = 3,
    );
    await t.pumpAndSettle();
    final arrows = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey(:final String value) => value.startsWith('zaag-back-'),
        _ => false,
      },
    );
    expect(arrows.evaluate().length, greaterThanOrEqualTo(6));
    // (From the last: Remix parts takes its rows with it.)
    for (var n = arrows.evaluate().length; n > 0; n--) {
      expect(arrows, findsNWidgets(n));
      await t.tap(arrows.last);
      await t.pumpAndSettle();
    }
    expect(z.styleState.modified, isFalse);
    expect(z.options.djMode, isFalse);
    expect(z.options.djIntro, isTrue);
    expect(z.options.remixSound, RemixSound.auto);
    expect(z.options.synthTone, SynthTone.classic);
    await close(t);
  });

  testWidgets('a drag back from past the limits doesn\'t jump', (t) async {
    z
      ..tuneAdvanced = true
      ..tuneOpen = {'levels'};
    z.options.kickDb = 12;
    await pump(t, 700);
    final level = find.descendant(
      of: find
          .ancestor(of: find.text('Kick level'), matching: find.byType(Row))
          .first,
      matching: find.byType(Slider),
    );
    Slider slider() => t.widget<Slider>(level);
    expect(slider().max, kKickDbRange.wideMax);
    // (Where the thumb is, about.)
    final box = t.getRect(level);
    final g = await t.startGesture(
      Offset(box.left + box.width * 32 / 35, box.center.dy),
    );
    await t.pump(const Duration(milliseconds: 200));
    var last = z.options.kickDb;
    for (var i = 0; i < 40; i++) {
      await g.moveBy(Offset(-box.width / 70, 0));
      await t.pump();
      expect((last - z.options.kickDb).abs(), lessThan(1.6));
      expect(slider().max, kKickDbRange.wideMax);
      last = z.options.kickDb;
    }
    expect(last, lessThan(kKickDbRange.max));
    await g.up();
    await t.pumpAndSettle();
    expect(z.options.kickDb, last);
    expect(slider().max, kKickDbRange.max);
    await close(t);
  });

  testWidgets('a screen reader hears what is picked and open', (t) async {
    final handle = t.ensureSemantics();
    await pump(t, 1200);
    final on = z.options.power.index;
    for (var i = 0; i < 4; i++) {
      final label = simpleQuestion('power').choices[i].label;
      expect(
        t.getSemantics(
          find.descendant(of: tile('power', i), matching: find.text(label)),
        ),
        isSemantics(
          label: label,
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
          hasSelectedState: true,
          isSelected: i == on,
        ),
      );
    }
    expect(
      t.getSemantics(find.text('Simple')),
      isSemantics(label: 'Simple', isButton: true, isSelected: true),
    );
    z.setTuneAdvanced(true);
    await t.pumpAndSettle();
    final group = find.byKey(const ValueKey('zaag-group-rhythm'));
    for (final open in [false, true]) {
      expect(
        t.getSemantics(find.text('Rhythm')),
        isSemantics(
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
          hasExpandedState: true,
          isExpanded: open,
        ),
      );
      await t.tap(group);
      await t.pumpAndSettle();
    }
    handle.dispose();
    await close(t);
  });

  testWidgets('a mood sets many at once', (t) async {
    await pump(t, 1200);
    await t.tap(find.byKey(const ValueKey('zaag-mood-Monster')));
    await t.pumpAndSettle();
    expect(z.options.power, KickPower.max);
    expect(z.options.variation, Variation.wild);
    expect(find.text('Monster!!'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('zaag-mood-Next door')));
    await t.pumpAndSettle();
    expect(z.options.tone, KickTone.muffled);
    expect(find.text('Monster!!'), findsNothing);
    await close(t);
  });

  testWidgets('Hear it: plays, follows every change, stops', (t) async {
    await pump(t, 1200);
    await t.tap(find.text('Hear it'));
    await t.pump(const Duration(milliseconds: 50));
    expect(taster.on, isTrue);
    expect(asked, hasLength(1));
    expect(sent.map((c) => c.method), ['stopClips', 'playClip']);
    final pcm = (sent.last.arguments as Map)['pcm'] as Float32List;
    expect(pcm.length, Taster.playSec * 2 * 48000);
    // Two quick changes: one new beat.
    await t.tap(tile('power', 3));
    await t.pump(const Duration(milliseconds: 30));
    await t.tap(tile('tone', 1));
    await t.pump(const Duration(milliseconds: 30));
    expect(asked, hasLength(1));
    await t.pump(const Duration(milliseconds: 200));
    expect(asked, hasLength(2));
    expect(asked.last.power, KickPower.max);
    expect(asked.last.tone, KickTone.dark);
    await t.tap(find.text('Stop'));
    await t.pump(const Duration(milliseconds: 50));
    expect(taster.on, isFalse);
    expect(sent.last.method, 'stopClips');
    // Off: a change makes nothing.
    await t.tap(tile('power', 0));
    await t.pump(const Duration(milliseconds: 300));
    expect(asked, hasLength(2));
    // It ends by itself.
    await t.tap(find.text('Hear it'));
    await t.pump(const Duration(milliseconds: 50));
    expect(taster.on, isTrue);
    await t.pump(const Duration(seconds: 41));
    expect(taster.on, isFalse);
    await close(t);
  });

  testWidgets('Hear it: says which questions need the song', (t) async {
    const note = 'You hear this one in your song';
    addTearDown(() => z.picked = null);
    z.picked = 'C:/songs/a.wav';
    await pump(t, 1200);
    expect(find.text(note), findsNothing);
    await t.tap(find.text('Hear it'));
    await t.pump(const Duration(milliseconds: 50));
    // The tune, the order of the song and the new melodies.
    expect(find.text(note), findsNWidgets(3));
    // The song's own speed: not known yet.
    await t.tap(tile('speed', 3));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text(note), findsNWidgets(4));
    // Known: it plays.
    final made = asked.length;
    z.bpmHints['C:/songs/a.wav'] = 131;
    addTearDown(() => z.bpmHints.remove('C:/songs/a.wav'));
    z.updateSimple((_) {});
    await t.pump(const Duration(milliseconds: 300));
    expect(asked, hasLength(made + 1));
    expect(askedBpm.last, 131);
    expect(find.text(note), findsNWidgets(3));
    await t.tap(find.text('Stop'));
    await t.pump();
    expect(find.text(note), findsNothing);
    await close(t);
  });

  testWidgets('Hear it in Advanced says what it is doing', (t) async {
    z.tuneAdvanced = true;
    await pump(t, 900);
    await t.tap(find.text('Hear it'));
    await t.pump();
    expect(find.text('One moment…'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Stop'), findsOneWidget);
    await t.tap(find.text('Stop'));
    await t.pump();
    fails = true;
    await t.tap(find.text('Hear it'));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Hear it'), findsOneWidget);
    expect(find.textContaining('could not be made'), findsOneWidget);
    await close(t);
  });

  testWidgets('Hear it: a beat that can\'t be made says so', (t) async {
    await pump(t, 900);
    fails = true;
    await t.tap(find.text('Hear it'));
    await t.pump(const Duration(milliseconds: 50));
    expect(taster.on, isFalse);
    expect(find.textContaining('could not be made'), findsOneWidget);
    await close(t);
  });

  testWidgets('Hear it goes quiet when the edit plays', (t) async {
    await pump(t, 900);
    await t.tap(find.text('Hear it'));
    await t.pump(const Duration(milliseconds: 50));
    expect(taster.on, isTrue);
    ZaagPlayer.onStart!();
    await t.pump();
    expect(taster.on, isFalse);
    await close(t);
  });

  testWidgets('past the limits: further, finer, and shown', (t) async {
    z
      ..tuneAdvanced = true
      ..tuneOpen = {'speed', 'levels'};
    await pump(t, 700);
    Slider slider(String label) => t.widget<Slider>(
      find.descendant(
        of: find
            .ancestor(of: find.text(label), matching: find.byType(Row))
            .first,
        matching: find.byType(Slider),
      ),
    );
    expect(slider('Kick level').max, kKickDbRange.max);
    await t.tap(find.byKey(const ValueKey('zaag-tune-wide')));
    await t.pumpAndSettle();
    expect(z.tuneWide, isTrue);
    expect(slider('Kick level').max, kKickDbRange.wideMax);
    expect(slider('Kick tempo').min, kKickBpmRange.wideMin);
    slider('Kick level').onChanged!(12.5);
    slider('Vocals').onChanged!(-6);
    await t.pumpAndSettle();
    expect(find.text('+12.5 dB'), findsOneWidget);
    expect(find.text('-6 dB'), findsOneWidget);
    // It is kept: saved, and still there with the limits back on.
    expect(ZaagOptions.fromJson(z.options.toJson()).kickDb, 12.5);
    await t.tap(find.byKey(const ValueKey('zaag-tune-wide')));
    await t.pumpAndSettle();
    expect(z.options.kickDb, 12.5);
    expect(slider('Kick level').max, kKickDbRange.wideMax);
    expect(slider('Ducking').max, kDuckRange.max);
    // Back to the style's, one setting at a time.
    await t.tap(find.byKey(const ValueKey('zaag-back-Kick level')));
    await t.pumpAndSettle();
    expect(z.options.kickDb, z.styleBase.kickDb);
    expect(z.options.vocalDb, -6);
    expect(slider('Kick level').max, kKickDbRange.max);
    await close(t);
  });

  testWidgets('groups open and close; a setting is found by its name', (
    t,
  ) async {
    z.tuneAdvanced = true;
    await pump(t, 1300);
    expect(find.text('Groove'), findsNothing);
    await t.tap(find.byKey(const ValueKey('zaag-group-rhythm')));
    await t.pumpAndSettle();
    expect(find.text('Groove'), findsOneWidget);
    expect(z.tuneOpen, {'rhythm'});
    await t.enterText(find.byType(TextBox), 'duck');
    await t.pumpAndSettle();
    expect(find.text('Ducking'), findsOneWidget);
    expect(find.text('Groove'), findsNothing);
    await t.enterText(find.byType(TextBox), 'vocals');
    await t.pumpAndSettle();
    for (final name in ['Vocals', 'Voice boost', 'Vocal pump']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    await t.enterText(find.byType(TextBox), 'zzz');
    await t.pumpAndSettle();
    expect(find.text('No setting is called that.'), findsOneWidget);
    await close(t);
  });

  test('the view is saved with the settings', () {
    z
      ..setTuneAdvanced(true)
      ..setTuneMore(true)
      ..setTuneWide(true)
      ..setTuneOpen({'drums'});
    z
      ..tuneAdvanced = false
      ..tuneMore = false
      ..tuneWide = false
      ..tuneOpen = {}
      ..load(force: true);
    expect(z.tuneAdvanced && z.tuneMore && z.tuneWide, isTrue);
    expect(z.tuneOpen, {'drums'});
  });
}
