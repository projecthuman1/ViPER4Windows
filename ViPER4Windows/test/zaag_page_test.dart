import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;

void main() {
  // Never read or write the real settings or the user's library; the
  // folder goes when the tests are done.
  setUpAll(() {
    final d = zaagTempDir('zaag_page_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
    // (Now, not when a test first shows the page.)
    ZaagService.instance.load(force: true);
  });

  test('presets set every option', () {
    for (final p in zaagPresets) {
      final a = ZaagOptions(
        targetBpm: 170,
        feel: TempoFeel.keep,
        pitchWithSpeed: true,
        amount: KickAmount.drops,
        kickDb: -9,
        followChords: false,
        variety: KickVariety.one,
        fills: Fills.off,
        pattern: KickPattern.bounce,
        ending: Ending.tapeStop,
        variation: Variation.wild,
        vocalDb: 8,
        kicks: KickKind.tekk,
        structure: Structure.off,
        pauses: Pauses.off,
        sidechain: 0,
        builds: false,
        dropStops: false,
        groove: Groove.broken,
        ratio: TempoRatio.triplet,
        randomize: Randomize.lots,
        intro: IntroStyle.kicks,
        opener: DropOpen.kickSolo,
        buildStyle: BuildStyle.dive,
        dropLen: DropLength.long,
        breakLen: BreakLength.short,
        stopAmount: StopAmount.more,
        perc: Percussion.full,
        percDb: 5,
        longKicks: LongKicks.always,
      );
      final b = ZaagOptions();
      p.apply(a);
      p.apply(b);
      expect(a.toJson(), b.toJson(), reason: p.name);
    }
  });

  test('options survive a save and load', () {
    final o = ZaagOptions(
      targetBpm: 210,
      feel: TempoFeel.half,
      pitchWithSpeed: true,
      amount: KickAmount.whole,
      kickDb: 3,
      followChords: false,
      variety: KickVariety.perPhrase,
      fills: Fills.lots,
      pattern: KickPattern.dembow,
      ending: Ending.lastKick,
      variation: Variation.subtle,
      vocalDb: 6,
      kicks: KickKind.oldschool,
      structure: Structure.tight,
      pauses: Pauses.lots,
      sidechain: 0.4,
      builds: false,
    );
    expect(ZaagOptions.fromJson(o.toJson()).toJson(), o.toJson());
  });

  // 560 = a small window with the side menu open; 1700 = full HD.
  for (final width in [560.0, 1700.0]) {
    testWidgets('Zaagify page fits at $width px', (t) async {
      ZaagService.instance
        ..tuneAdvanced = false
        ..tuneOpen = {};
      t.view.physicalSize = Size(width, 5200); // the whole page, no scroll
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Add sounds…'), findsOneWidget);
      expect(find.text('Zaagify!'), findsOneWidget);
      for (final p in zaagPresets) {
        // The style button (its style-mixer toggle is an advanced option).
        expect(find.text(p.name), findsOneWidget);
      }
      // No kicks yet: the main button waits for them.
      if (ZaagService.instance.kicks.isEmpty) {
        final b = t.widget<FilledButton>(
          find.ancestor(
            of: find.text('Zaagify!'),
            matching: find.byType(FilledButton),
          ),
        );
        expect(b.onPressed, isNull);
      }
      // Open the fine-tune options: still no overflow.
      await t.tap(find.text('Advanced'));
      await t.pumpAndSettle();
      await t.tap(find.text('Open all'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Kick tempo'), findsOneWidget);
      for (final e in find.byType(Slider).evaluate()) {
        final box = e.renderObject! as RenderBox;
        expect(box.size.width, greaterThanOrEqualTo(70), reason: '$width px');
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('Fine-tune: the arrangement rows', (t) async {
    final z = ZaagService.instance;
    final before = z.options;
    addTearDown(() => z.options = before);
    z.options = ZaagOptions(randomize: Randomize.some);
    z
      ..tuneAdvanced = false
      ..tuneOpen = {};
    t.view.physicalSize = const Size(560, 6800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
    );
    await t.pump();
    await t.tap(find.text('Advanced'));
    await t.pumpAndSettle();
    await t.tap(find.text('Open all'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Arrangement'), findsOneWidget);
    for (final row in [
      'Randomize',
      'Intro',
      'First drop',
      'Build kind',
      'Drop length',
      'Break length',
      'Stops and chops',
    ]) {
      expect(find.text(row), findsOneWidget, reason: row);
    }
    // Some: Auto varies (intro, first drop, build kind, stops and chops).
    expect(find.text('Auto (varies each take)'), findsNWidgets(4));
    expect(find.textContaining('a new structure each take'), findsOneWidget);
    // Other rows' own Auto (the song tempo's).
    final plainAuto = find.text('Auto').evaluate().length;

    // Randomize Off: Auto is one fixed choice again.
    await t.tap(find.byType(ComboBox<Randomize>));
    await t.pumpAndSettle();
    await t.tap(find.text(Randomize.off.label).last);
    await t.pumpAndSettle();
    expect(z.options.randomize, Randomize.off);
    expect(find.text('Auto (varies each take)'), findsNothing);
    expect(find.text('Auto'), findsNWidgets(plainAuto + 4));
    expect(find.textContaining('a new structure each take'), findsNothing);

    // Build kind follows the Kick roll switch; Stops and chops the Pauses.
    ComboBox<T> combo<T>() => t.widget<ComboBox<T>>(find.byType(ComboBox<T>));
    expect(combo<BuildStyle>().onChanged, isNotNull);
    expect(combo<StopAmount>().onChanged, isNotNull);
    expect([
      for (final i in combo<BuildStyle>().items!) i.value,
    ], isNot(contains(BuildStyle.none)));
    z.update((o) => o.builds = false);
    await t.pump();
    expect(combo<BuildStyle>().onChanged, isNull);
    z.update((o) => o.pauses = Pauses.off);
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNull);
    // Latin chops take no stops: off with them, on again with a style
    // mixed in that plays fills, or with Switch-up.
    z.update((o) => o.pauses = Pauses.some);
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNotNull);
    z.update((o) => o.fills = Fills.phrase);
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNull);
    z.update((o) => o.switchUp = true);
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNotNull);
    z.update((o) => o.switchUp = false);
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNull);
    // A drop the editor gives other fills takes the stops: on again.
    final editsBefore = z.edits;
    z.setEdits(
      const ZaagEdits(
        input: 'song.mp3',
        blocks: 8,
        parts: {2: BlockEdit(fills: Fills.some)},
      ),
    );
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNotNull);
    z.setEdits(editsBefore);
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNull);
    z.update((o) => o.fills = Fills.some);
    await t.pump();
    expect(combo<StopAmount>().onChanged, isNotNull);

    // Picking a value sets it, and the summary says it.
    z.update((o) => o.builds = true);
    await t.pump();
    await t.tap(find.byType(ComboBox<BuildStyle>));
    await t.pumpAndSettle();
    await t.tap(find.text(BuildStyle.long.label).last);
    await t.pumpAndSettle();
    expect(z.options.buildStyle, BuildStyle.long);
    expect(find.textContaining('long roll builds'), findsOneWidget);

    // Follow the song has no structure to arrange: every row is off, a
    // line says why and the summary leaves them out.
    const why = 'Needs a Structure other than Follow the song.';
    expect(find.text(why), findsNothing);
    z.update((o) => o.randomize = Randomize.some);
    z.update((o) => o.structure = Structure.off);
    await t.pump();
    expect(find.text(why), findsOneWidget);
    expect(combo<Randomize>().onChanged, isNull);
    expect(combo<IntroStyle>().onChanged, isNull);
    expect(combo<DropOpen>().onChanged, isNull);
    expect(combo<BuildStyle>().onChanged, isNull);
    expect(combo<DropLength>().onChanged, isNull);
    expect(combo<BreakLength>().onChanged, isNull);
    expect(combo<StopAmount>().onChanged, isNull);
    expect(combo<Structure>().onChanged, isNotNull);
    expect(find.text('Auto (varies each take)'), findsNothing);
    expect(find.textContaining('long roll builds'), findsNothing);
    expect(find.textContaining('a new structure each take'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the result card says what this take did', (t) async {
    final z = ZaagService.instance;
    final before = (z.options, z.result);
    addTearDown(() {
      z.options = before.$1;
      z.result = before.$2;
    });
    z.options = ZaagOptions();
    final r = _fakeResult(
      z.options,
      notes: const [
        'Intro: kick tease',
        'Drop 2 (1:32): climbing build, 3 stops',
      ],
    );
    z.result = r;
    t.view.physicalSize = const Size(560, 5200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
    );
    await t.pump();
    expect(
      find.text(
        'This take: Intro: kick tease · Drop 2 (1:32): climbing build, '
        '3 stops',
      ),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
    // No notes (Randomize off, nothing changed): no line.
    z.result = _fakeResult(z.options);
    z.notifyListeners();
    await t.pump();
    expect(find.textContaining('This take:'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the result card says how the kicks were tuned', (t) async {
    final z = ZaagService.instance;
    final before = (z.options, z.result);
    addTearDown(() {
      z.options = before.$1;
      z.result = before.$2;
    });
    z.options = ZaagOptions();
    const pool = [
      KickTuneInfo('Slow Kick 04 G', 2),
      KickTuneInfo('Slow Kick 02 A#', -1),
      KickTuneInfo('Slow Kick 03 F#', 3),
    ];
    z.result = _fakeResult(
      z.options,
      kickName: 'Slow Kick 04 G / Slow Kick 02 A# / Slow Kick 03 F#',
      kickNotes: 3,
      kickTunings: pool,
      kickCents: -37,
    );
    t.view.physicalSize = const Size(560, 5200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
    );
    await t.pump();
    // Each kick moves by its own semitones (not the first kick's "+2").
    expect(
      find.text(
        'Kick sounds: Slow Kick 04 G / Slow Kick 02 A# / Slow Kick 03 F#, each '
        'kick tuned to the chords (-37 cents), playing 3 notes with the '
        'chords.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('tuned +2 semitones'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  test('the kick tuning words and log line', () {
    final o = ZaagOptions();
    // One kick on one note: its semitones (and the cents, when any).
    String label(List<KickTuneInfo> k, [double c = 0, int notes = 1]) =>
        kickTuneLabel(
          _fakeResult(o, kickTunings: k, kickCents: c, kickNotes: notes),
        );
    expect(label(const [KickTuneInfo('Kick 01', 2)]), 'tuned +2 semitones');
    expect(
      label(const [KickTuneInfo('Kick 01', -3)], -36),
      'tuned -3 semitones (-36 cents)',
    );
    expect(label(const [KickTuneInfo('Kick 01', 0)]), 'already in key');
    expect(
      label(const [KickTuneInfo('Kick 01', null)]),
      'played as it is (no note found)',
    );
    expect(
      label(const [KickTuneInfo('Kick 01', 2)], 12, 3),
      'each kick tuned to the chords (+12 cents)',
    );
    // A result from before: kickSemitones.
    expect(label(const []), 'already in key');

    final r = zaagResultFromMap(
      zaagResultToMap(
        _fakeResult(
          o,
          kickName: 'Slow Kick 04 G / Slow Kick 02 A# / Slow Kick 03 F#',
          kickTunings: const [
            KickTuneInfo('Slow Kick 04 G', 2),
            KickTuneInfo('Slow Kick 02 A#', -1),
            KickTuneInfo('Slow Kick 03 F#', 3),
          ],
          kickCents: -37,
        ),
      ),
    );
    expect(
      kickTuningSummary(r),
      'Slow Kick 04 G +2 / Slow Kick 02 A# -1 / Slow Kick 03 F# +3 st, '
      '-37 c (harmony)',
    );
    final line = zaagLogLine(r);
    expect(
      line,
      contains(
        'kick Slow Kick 04 G +2 / Slow Kick 02 A# -1 / Slow Kick 03 F# +3 '
        'st, -37 c (harmony),',
      ),
    );
    // No file names or paths in the log.
    expect(line, isNot(contains(r.input)));
    expect(line, isNot(contains(Directory.systemTemp.path)));
    expect(line, isNot(contains('Song')));
    // Bass cents, a kick with no note, and kicks at the correction limit.
    final m = zaagResultToMap(r)
      ..['kickTunings'] = [
        {'name': 'Tekk Kick 03', 'semis': null},
      ]
      ..['kickCentsSource'] = 'bass'
      ..['kickTuneSaturated'] = 1;
    expect(
      kickTuningSummary(zaagResultFromMap(m)),
      'Tekk Kick 03 untuned, -37 c (bass), 1 at the tail-correction limit',
    );
    // Results saved before: the first kick's semitones, no cents.
    final old = zaagResultToMap(_fakeResult(o))
      ..remove('kickTunings')
      ..remove('kickCents')
      ..remove('kickCentsSource')
      ..remove('kickTuneSaturated');
    expect(kickTuningSummary(zaagResultFromMap(old)), 'Kick 01 +0 st');
  });

  test('the summary names the arrangement choices', () {
    // Each option's words, by the Fine-tune summary's rules.
    final cases = <String, void Function(ZaagOptions)>{
      'bold new structures each take': (o) => o.randomize = Randomize.lots,
      'clean intro': (o) => o.intro = IntroStyle.clean,
      'kick tease intro': (o) => o.intro = IntroStyle.kicks,
      'first drop: kicks alone first': (o) => o.opener = DropOpen.kickSolo,
      'climbing builds': (o) => o.buildStyle = BuildStyle.climb,
      'half-time builds': (o) => o.buildStyle = BuildStyle.halfTime,
      'short roll builds': (o) => o.buildStyle = BuildStyle.short,
      'short drops': (o) => o.dropLen = DropLength.short,
      'long breaks': (o) => o.breakLen = BreakLength.long,
      'fewer stops': (o) => o.stopAmount = StopAmount.fewer,
      'more stops': (o) => o.stopAmount = StopAmount.more,
    };
    for (final c in cases.entries) {
      final o = ZaagOptions();
      c.value(o);
      expect(arrangementSummary(o), contains(c.key), reason: c.key);
      expect(arrangementSummary(ZaagOptions()), isNot(contains(c.key)));
    }
  });

  test('the summary says only what the take will do, each thing once', () {
    // Never a label with "build" or "(2 bars)" in front of "builds".
    for (final b in BuildStyle.values) {
      final words = arrangementSummary(ZaagOptions(buildStyle: b));
      expect(words.where((w) => w.contains('build build')), isEmpty);
      expect(words.where((w) => w.contains('(')), isEmpty);
    }
    // Rows that are off say nothing: no builds, no pauses, no structure.
    expect(
      arrangementSummary(
        ZaagOptions(builds: false, buildStyle: BuildStyle.dive),
      ),
      isNot(contains('dive builds')),
    );
    expect(
      arrangementSummary(
        ZaagOptions(pauses: Pauses.off, stopAmount: StopAmount.more),
      ),
      isNot(contains('more stops')),
    );
    // Nor with Latin chops in every part (they take no stops); a style
    // mixed in that plays fills, or Switch-up, takes them.
    for (final amount in [StopAmount.more, StopAmount.fewer]) {
      final latin = ZaagOptions();
      presetNamed('Latin zaag')!.apply(latin);
      latin.stopAmount = amount;
      final words = '${amount.name} stops';
      expect(latinChopsOnly(latin), isTrue);
      expect(arrangementSummary(latin), isNot(contains(words)));
      expect(arrangementSummary(latin, ['Latin zaag']), isNot(contains(words)));
      expect(latinChopsOnly(latin, ['Uptempo']), isFalse);
      expect(arrangementSummary(latin, ['Uptempo']), contains(words));
      // A drop the editor gives other fills or a style with fills takes
      // them too (the setting plays there); Latin chops or the main style
      // there don't.
      for (final (b, only) in [
        (const BlockEdit(fills: Fills.some), false),
        (const BlockEdit(style: 'Uptempo'), false),
        (const BlockEdit(style: 'No such style'), false),
        (const BlockEdit(fills: Fills.phrase), true),
        (const BlockEdit(style: 'Latin zaag'), true),
        (const BlockEdit(style: 'Uptempo', fills: Fills.phrase), true),
        (const BlockEdit(kicks: true), true),
      ]) {
        expect(latinChopsOnly(latin, const [], [b]), only, reason: '$b');
        expect(
          arrangementSummary(latin, const [], [b]),
          only ? isNot(contains(words)) : contains(words),
        );
      }
      latin.switchUp = true;
      expect(arrangementSummary(latin), contains(words));
    }
    expect(
      arrangementSummary(
        ZaagOptions(
          structure: Structure.off,
          randomize: Randomize.lots,
          intro: IntroStyle.kicks,
          dropLen: DropLength.short,
          stopAmount: StopAmount.more,
        ),
      ),
      isEmpty,
    );
    // Tight is short drops and breaks: said once, also with short drops
    // picked (Tekk bounce); a longer pick is said instead.
    for (final d in [DropLength.auto, DropLength.short]) {
      final words = arrangementSummary(
        ZaagOptions(structure: Structure.tight, dropLen: d),
      );
      expect(words.where((w) => w.contains('short')), [
        'short drops and breaks',
      ]);
    }
    expect(
      arrangementSummary(
        ZaagOptions(structure: Structure.tight, dropLen: DropLength.long),
      ),
      containsAllInOrder(['long drops', 'short breaks']),
    );
    final tekk = ZaagOptions();
    presetNamed('Tekk bounce')!.apply(tekk);
    expect(
      arrangementSummary(tekk).where((w) => w.contains('short drops')),
      hasLength(1),
    );
  });

  group('editor', () {
    late ZaagService z;
    setUp(() {
      z = ZaagService.instance;
      z.options = ZaagOptions();
      z.edits = null;
      z.editsNote = null;
      z.error = null;
      z.editorCollapsed = false;
      z.editorEasy = false;
      z.result = _fakeResult(z.options);
    });
    tearDown(() {
      z.result = null;
      z.edits = null;
    });

    for (final width in [560.0, 900.0, 1280.0, 1700.0]) {
      testWidgets('the page with an edit fits at $width px', (t) async {
        t.view.physicalSize = Size(width, 5200);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
        );
        await t.pump();
        expect(t.takeException(), isNull);
        expect(find.text('Zaagify editor'), findsOneWidget);
        expect(find.text('Whole song'), findsOneWidget);
        expect(find.text('Edit'), findsOneWidget);
        final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
        final panel = t.getRect(
          find
              .ancestor(
                of: find.text('Whole song'),
                matching: find.byType(Container),
              )
              .first,
        );
        if (width >= 1700) {
          expect(panel.left, greaterThan(tl.right));
        } else if (width <= 900) {
          expect(panel.top, greaterThan(tl.bottom));
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      });
    }

    testWidgets('pick a part, change it, undo, play', (t) async {
      t.view.physicalSize = const Size(1500, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final player = _FakePlayer();
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [ZaagEditor(service: z, player: player)],
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      final a = Analysis.fromJson(z.result!.analysis!);
      final starts = blockStarts(a);
      final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
      Offset at(double sec, double y) =>
          Offset(tl.left + sec / a.duration * tl.width, tl.top + y);

      // Click the first drop in the parts row.
      final plan = planKicks(a, 1, z.options);
      final first = plan.blockOn.indexOf(true);
      await t.tapAt(at(starts[first + 1] + 0.5, _partsY));
      await t.pump();
      expect(find.text('Drop 1'), findsWidgets);
      expect(
        find.textContaining('song 150 → kicks 150 BPM (x1) · key Am'),
        findsOneWidget,
      );
      expect(find.text('Beat unsure'), findsNothing);
      expect(find.text('Save song'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('zaag-track-parts')));
      await t.pump();
      // Make it a break: one change waiting for a remake.
      await t.tap(find.text('No kicks (break)'));
      await t.pump();
      expect(find.textContaining('Save song ('), findsOneWidget);
      expect(find.text('Set by you'), findsOneWidget);

      // Kick pitch up a semitone in this part.
      await t.tap(find.byKey(const ValueKey('zaag-track-kicks')));
      await t.pump();
      // (No kicks here now, so nothing of theirs to set: put them back.)
      expect(find.textContaining('KICK PITCH'), findsNothing);
      await t.tap(find.text('Put kicks here'));
      await t.pump();
      // (The first + is the zoom's, in the row of tools.)
      await t.tap(find.text('+').at(1));
      await t.pump();
      expect(find.text('+1 st'), findsOneWidget);
      expect(z.edits!.shiftAt(first), 1);

      // Ctrl+Z takes it back (the editor handles it, not the app).
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(find.text('+1 st'), findsNothing);
      expect(z.edits!.shiftAt(first), 0);

      // Click the waveform: the playhead moves; Space plays from there.
      final t0 = starts[first + 2];
      await t.tapAt(at(t0, _waveY));
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(player.calls.first, 'load');
      expect(player.calls.last, startsWith('play '));
      final from = double.parse(player.calls.last.substring(5));
      expect(from, closeTo(t0, a.duration / tl.width * 2));
      await t.pump(const Duration(milliseconds: 100));
      // A click elsewhere while playing jumps there.
      await t.tapAt(at(starts[1], _kicksY));
      await t.pump();
      expect(player.calls.last, startsWith('play '));
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(player.calls.last, 'pause');

      // Esc: back to the whole song.
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.text('KICK PITCH FOR THE WHOLE SONG'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the sound of a drop: pick a style', (t) async {
      // (No kick library here: with recorded kicks, Ctrl+R's remake stops
      // at once instead of starting a render.)
      z.options.kickSource = KickSource.recorded;
      addTearDown(() => z.options.kickSource = kMainKickSource);
      t.view.physicalSize = const Size(1500, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [ZaagEditor(service: z, player: _FakePlayer())],
          ),
        ),
      );
      await t.pump();
      final a = Analysis.fromJson(z.result!.analysis!);
      final starts = blockStarts(a);
      final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
      final first = planKicks(a, 1, z.options).blockOn.indexOf(true);
      await t.tapAt(
        Offset(
          tl.left + (starts[first] + 0.5) / a.duration * tl.width,
          tl.top + _partsY,
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('zaag-quick-sound')), findsOneWidget);
      await t.tap(find.text('Same as the song'));
      await t.pumpAndSettle();
      await t.tap(find.text('Terror').last);
      await t.pumpAndSettle();
      final drop = blockAt(starts, starts[first] + 0.5);
      final p = partsOf(
        planKicks(a, 1, z.options).blockOn,
      ).firstWhere((p) => p.kicks);
      expect(runEdit(z.edits, drop, p.to).style, 'Terror');
      expect(find.text('Save song (${p.to - p.from} changes)'), findsOneWidget);

      // The build into it: no dive into the first drop.
      await t.tap(find.byKey(const ValueKey('zaag-track-extra')));
      await t.pump();
      expect(find.text('BUILD INTO THIS DROP'), findsOneWidget);
      await t.tap(find.byType(ComboBox<BuildStyle>));
      await t.pumpAndSettle();
      final dive = t.widget<ComboBoxItem<BuildStyle>>(
        find.ancestor(
          of: find.text(BuildStyle.dive.label),
          matching: find.byType(ComboBoxItem<BuildStyle>),
        ),
      );
      expect(dive.enabled, isFalse);
      await t.tap(find.text(BuildStyle.long.label).last);
      await t.pumpAndSettle();
      expect(runEdit(z.edits, drop, p.to).build, BuildStyle.long);

      await t.tap(find.byKey(const ValueKey('zaag-track-kicks')));
      await t.pump();
      // R: a new idea for the drop; Ctrl+R remakes instead.
      expect(find.text('Back to the first idea'), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.keyR);
      await t.pump();
      final r1 = runEdit(z.edits, drop, p.to).reroll;
      expect(r1, greaterThan(0));
      expect(find.text('Back to the first idea'), findsOneWidget);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyR);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(runEdit(z.edits, drop, p.to).reroll, r1);
      await t.tap(find.byKey(const ValueKey('zaag-magic-newIdea')));
      await t.pump();
      expect(runEdit(z.edits, drop, p.to).reroll, greaterThan(r1));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('loop a part; compare with the render before a remake', (
      t,
    ) async {
      t.view.physicalSize = const Size(1500, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final player = _FakePlayer();
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [ZaagEditor(service: z, player: player)],
          ),
        ),
      );
      await t.pump();
      final a = Analysis.fromJson(z.result!.analysis!);
      final starts = blockStarts(a);
      final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
      final first = planKicks(a, 1, z.options).blockOn.indexOf(true);
      await t.tapAt(
        Offset(
          tl.left + (starts[first] + 0.5) / a.duration * tl.width,
          tl.top + _partsY,
        ),
      );
      await t.pump();
      ToggleButton toggle(String label) => t.widget<ToggleButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(ToggleButton),
        ),
      );
      // Nothing to compare yet.
      expect(toggle('Before').onChanged, isNull);

      // L loops the selected drop; L again plays on.
      await t.sendKeyEvent(LogicalKeyboardKey.keyL);
      await t.pump();
      expect(player.calls, contains('load'));
      expect(
        player.calls.last,
        startsWith('loop ${starts[first].toStringAsFixed(2)}-'),
      );
      expect(toggle('Loop').checked, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.keyL);
      await t.pump();
      expect(player.calls.last, 'stopLoop');
      expect(toggle('Loop').checked, isFalse);

      // A remake of the same take (changes were made): the player keeps
      // the render before, and B switches to it.
      final c0 = ZaagEdits.empty(z.result!.input, starts.length).withPitch(3);
      final old = z.result!;
      z.result = ZaagResult(
        output: old.output,
        songBpm: old.songBpm,
        kickBpm: old.kickBpm,
        speed: old.speed,
        kicksPerBeat: old.kicksPerBeat,
        key: old.key,
        kickName: old.kickName,
        kickSemitones: old.kickSemitones,
        sections: old.sections,
        drops: old.drops,
        seconds: old.seconds,
        stats: old.stats,
        input: old.input,
        analysis: old.analysis,
        options: old.options,
        envelope: old.envelope,
        editsJson: c0.toJson(),
        take: old.take,
      );
      z.notifyListeners();
      await t.pump();
      expect(toggle('Before').onChanged, isNotNull);
      await t.sendKeyEvent(LogicalKeyboardKey.keyB);
      await t.pump();
      expect(player.calls, contains('load keep'));
      expect(player.calls.last, 'ab');
      expect(toggle('Before').checked, isTrue);
      // The render before had no changes: they can come back.
      await t.sendKeyEvent(LogicalKeyboardKey.equal);
      await t.pump();
      expect(z.edits!.isEmpty, isFalse);
      expect(find.text('Use these changes'), findsOneWidget);
      await t.tap(find.text('Use these changes'));
      await t.pump();
      expect(z.edits!.isEmpty, isTrue);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the song on the timeline: chords, ruler, an unsure beat', (
      t,
    ) async {
      z.result = _fakeResult(z.options, beatLock: 0.4);
      t.view.physicalSize = const Size(1500, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final player = _FakePlayer();
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [ZaagEditor(service: z, player: player)],
          ),
        ),
      );
      await t.pump();
      expect(find.text('Beat unsure'), findsOneWidget);
      // The ruler counts bars or time.
      await t.tap(find.byKey(const ValueKey('zaag-ruler')));
      await t.pump();
      expect(t.takeException(), isNull);
      // A click in the chords row plays from there.
      final a = Analysis.fromJson(z.result!.analysis!);
      final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
      await t.tapAt(
        Offset(
          tl.left + 40 / a.duration * tl.width,
          tl.top + (TimelineLanes.chordsTop + TimelineLanes.chordsBottom) / 2,
        ),
      );
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(
        double.parse(player.calls.last.substring(5)),
        closeTo(40, a.duration / tl.width * 2),
      );
      expect(
        TimelineGeometry.laneAt(
          (TimelineLanes.chordsTop + TimelineLanes.chordsBottom) / 2,
        ),
        TimelineLane.chords,
      );
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('remake: a note when saved as a new file, cancel', (t) async {
      t.view.physicalSize = const Size(560, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      z.remakeNote =
          'Style changed: saved as Song (Hard Zaag Edit).mp3. '
          'The earlier file is kept.';
      addTearDown(() => z.remakeNote = null);
      final player = _FakePlayer();
      // The page rebuilds the editor when the service changes.
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ListenableBuilder(
            listenable: z,
            builder: (_, _) => ScaffoldPage.scrollable(
              children: [ZaagEditor(service: z, player: player)],
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.text('Saved as a new file'), findsOneWidget);
      expect(find.textContaining('The earlier file is kept.'), findsOneWidget);
      final close = find.descendant(
        of: find.byType(InfoBar),
        matching: find.byType(IconButton),
      );
      await t.tap(close.first);
      await t.pump();
      expect(find.text('Saved as a new file'), findsNothing);
      expect(z.remakeNote, isNull);

      // While remaking: a Cancel button, usable only when the job can stop.
      z.busy = true;
      z.remaking = true;
      addTearDown(() {
        z.busy = false;
        z.remaking = false;
      });
      z.notifyListeners();
      await t.pump();
      final cancel = t.widget<Button>(
        find.ancestor(of: find.text('Cancel'), matching: find.byType(Button)),
      );
      expect(cancel.onPressed == null, !z.canCancel);
      expect(t.takeException(), isNull);
      z.busy = false;
      z.remaking = false;
      z.notifyListeners();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a drop\'s panel fits at 560 px', (t) async {
      t.view.physicalSize = const Size(560, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [ZaagEditor(service: z, player: _FakePlayer())],
          ),
        ),
      );
      await t.pump();
      final a = Analysis.fromJson(z.result!.analysis!);
      final starts = blockStarts(a);
      final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
      final first = planKicks(a, 1, z.options).blockOn.indexOf(true);
      await t.tapAt(
        Offset(
          tl.left + (starts[first] + 0.5) / a.duration * tl.width,
          tl.top + _partsY,
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('zaag-quick-sound')), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('remake lets go of the player first; a failure keeps it all', (
      t,
    ) async {
      t.view.physicalSize = const Size(1500, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final player = _FakePlayer();
      final ff = z.ffmpegPath;
      z.ffmpegPath = '${Directory.systemTemp.path}/no-ffmpeg-here.exe';
      addTearDown(() => z.ffmpegPath = ff);
      z.kicks = [ZaagKick('k.wav', 'Kick 01', 0)];
      final choice = z.kickChoice;
      z.kickChoice = 'k.wav';
      addTearDown(() {
        z.kicks = const [];
        z.kickChoice = choice;
      });
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [ZaagEditor(service: z, player: player)],
          ),
        ),
      );
      await t.pump();
      z.setEdits(
        ZaagEdits.empty(
          z.result!.input,
          z.result!.analysis!['barDb'].length ~/ 4,
        ).withPitch(2),
      );
      await t.pump();
      final before = z.result;
      await t.runAsync(() => z.remake());
      await t.pump();
      expect(player.calls, contains('stop'));
      expect(z.result, same(before));
      expect(z.edits!.pitch, 2);
      expect(find.text('The new version failed'), findsOneWidget);
      expect(find.text('Zaagify editor'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}

// The middle of each row on the timeline.
const _partsY = (TimelineLanes.partsTop + TimelineLanes.partsBottom) / 2;
const _waveY = (TimelineLanes.waveTop + TimelineLanes.waveBottom) / 2;
const _kicksY = (TimelineLanes.kicksTop + TimelineLanes.kicksBottom) / 2;

ZaagResult _fakeResult(
  ZaagOptions o, {
  double beatLock = 0,
  List<String> notes = const [],
  String kickName = 'Kick 01',
  int kickNotes = 1,
  List<KickTuneInfo> kickTunings = const [],
  double kickCents = 0,
}) {
  const bpm = 150.0;
  final barDb = [
    ...List.filled(16, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  final a = Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
  final tmp = Directory.systemTemp.path;
  return ZaagResult(
    output: '$tmp/Song (Zaag Edit).mp3',
    songBpm: bpm,
    kickBpm: bpm,
    speed: 1,
    kicksPerBeat: 1,
    key: 'Am',
    kickName: kickName,
    kickSemitones: 0,
    sections: 2,
    drops: 2,
    seconds: 1,
    stats: const RenderStats(0, 0, 0, 0, 0),
    input: '$tmp/Song.mp3',
    analysis: a.toJson(),
    options: o.toJson(),
    beatLock: beatLock,
    notes: notes,
    kickNotes: kickNotes,
    kickTunings: kickTunings,
    kickCents: kickCents,
    envelope: [
      for (var i = 0; i < a.duration / 0.05; i++) -30 + 20 * ((i ~/ 40) % 2),
    ],
  );
}

class _FakePlayer extends ZaagPlayer {
  final calls = <String>[];
  bool _playing = false, _ready = false;
  double _pos = 0;
  @override
  bool get ready => _ready;
  @override
  bool get playing => _playing;
  @override
  bool get loading => false;
  @override
  double get position => _pos;
  @override
  double get duration => 1000;
  (double, double)? _loop;
  bool _hasPrev = false, _hearingPrev = false;
  @override
  (double, double)? get loop => _loop;
  @override
  bool get hasPrevious => _hasPrev;
  @override
  bool get hearingPrevious => _hearingPrev;

  @override
  Future<void> load(
    String ffmpeg,
    String file, {
    bool keepPrevious = false,
  }) async {
    calls.add(keepPrevious ? 'load keep' : 'load');
    _hasPrev = keepPrevious && _ready;
    _hearingPrev = false;
    _ready = true;
    notifyListeners();
  }

  @override
  Future<void> play({double? from}) async {
    _pos = from ?? _pos;
    _loop = null;
    calls.add('play ${_pos.toStringAsFixed(2)}');
    _playing = true;
    notifyListeners();
  }

  @override
  Future<void> playLoop(double from, double to) async {
    _pos = from;
    _loop = (from, to);
    calls.add('loop ${from.toStringAsFixed(2)}-${to.toStringAsFixed(2)}');
    _playing = true;
    notifyListeners();
  }

  @override
  Future<void> stopLoop() async {
    calls.add('stopLoop');
    _loop = null;
    notifyListeners();
  }

  @override
  Future<void> toggleAB() async {
    if (!_hasPrev) return;
    calls.add('ab');
    _hearingPrev = !_hearingPrev;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    _playing = false;
    _loop = null;
    notifyListeners();
  }

  @override
  Future<void> seek(double seconds) async {
    _pos = seconds;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    _playing = false;
    _loop = null;
    notifyListeners();
  }
}
