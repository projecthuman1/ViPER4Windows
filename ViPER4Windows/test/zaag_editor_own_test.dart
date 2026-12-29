// The user's own kicks in the editor: on a kick, on a part, and back again;
// what an edit keeps of them, what it says when one is gone or was changed
// under Mine, their gallops, and how they are heard and seen.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/kick_designer_link.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart';
import 'package:viper4windows/pages/kick_designer_use.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_editor_strikes.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart' show ownKicks;
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart'
    show KickSource, SynthBank;

// 4 quiet, 16 loud, 8 quiet, 16 loud, 4 quiet bars at 170 BPM in A minor.
Analysis _song() {
  const bpm = 170.0;
  final barDb = [
    ...List.filled(4, -30.0),
    ...List.filled(16, -12.0),
    ...List.filled(8, -30.0),
    ...List.filled(16, -12.0),
    ...List.filled(4, -30.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++) const [9, 5, 0, 7][b % 4],
    ],
    duration: beats.last,
  );
}

class _Player extends ZaagPlayer {
  final hits = <int>[];
  @override
  Future<void> playHit(Float32List pcm) async => hits.add(pcm.length);
}

class _Preview extends ZaagHitPreview {
  _Preview(super.service);
  final heard = <KickHit>[];
  @override
  Future<Float32List?> hit(
    ZaagResult r,
    Analysis a,
    KickHit h, {
    bool sub = false,
    double maxSec = 1.2,
  }) async {
    heard.add(h);
    return Float32List(96);
  }
}

KickDesign _kick(
  String id,
  String name, {
  double lowDb = 2,
  double beats = 4,
  String style = 'Terror',
  Gallop? gallop,
}) => KickDesign(
  id: id,
  name: name,
  base: baseKicks.firstWhere((b) => b.base.style == style).base,
  beats: beats,
  lowDb: lowDb,
  move: gallop == null ? [BeatMove(Gallop.own)] : [BeatMove(gallop)],
);

String _json(ZaagEditorController c) => jsonEncode(c.edits.toJson());

void main() {
  final a = _song();
  late Directory tmp;
  late ZaagService z;
  late DesignStore store;
  final hammer = _kick('k_1', 'Midnight Hammer', gallop: Gallop.classic);
  final robot = _kick('k_2', 'Rusty Robot', lowDb: -2, style: 'Hardstyle');
  final goblin = _kick('k_3', 'Turbo Goblin', beats: 1, style: 'Uptempo');

  void start(ZaagOptions o) {
    z.options = o;
    z.edits = null;
    z.result = ZaagResult(
      output: '${tmp.path}\\out.mp3',
      songBpm: 170,
      kickBpm: 170,
      speed: 1,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: 'Kick 01',
      kickSemitones: 0,
      sections: 2,
      drops: 2,
      seconds: 1,
      stats: const RenderStats(0, 0, 0, 0, 0),
      input: '${tmp.path}\\song.mp3',
      analysis: a.toJson(),
      options: z.options.toJson(),
      envelope: List.filled(800, -20.0),
      bankNames: [for (final b in SynthBank.of(ownKicks['Hardstyle']!)) b.name],
    );
  }

  setUp(() async {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_own_ui');
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z.error = null;
    z.editorCollapsed = false;
    z.editorEasy = false;
    DesignRegistry.clear();
    store = DesignStore.instance
      ..settingsPath = '${tmp.path}/kicks.json'
      ..reload();
    store.put(
      KickLibrary.empty
          .putKick(goblin)
          .putKick(robot)
          .putKick(hammer)
          .putCollection(
            KickCollection(
              id: 'c_1',
              name: 'Night set',
              kicks: const ['k_1', 'k_2', null, 'k_3'],
            ),
          ),
    );
    start(presetLibrary()['Hardstyle']!);
  });
  tearDown(() async {
    z.result = null;
    z.edits = null;
    await store.flush();
    tmp.deleteSync(recursive: true);
  });

  PlanKick lone(ZaagEditorController c, {bool? long}) => c.kicks.firstWhere(
    (k) =>
        k.bar >= 6 &&
        k.hit.hp == 0 &&
        (long == null || (k.hit.hold != null) == long),
  );

  test('one kick plays mine and gets its own one back, step by step', () {
    final c = ZaagEditorController(z);
    expect(c.canOwnKicks, isTrue);
    expect(c.hasOwnKicks, isFalse);
    final before = _json(c), k = lone(c), was = k.planned;
    c.selectKick(k.tick);
    c.useMyKick(hammer);
    final now = c.kickAt(k.tick)!;
    expect(c.ownKickOf(now)!.kick.id, 'k_1');
    expect(c.ownKickOf(now)!.pack, isNull);
    expect(c.ownByHand(now), isTrue);
    expect(c.canGiveBack, isTrue);
    expect(c.kickInfo(now), contains('Midnight Hammer'));
    expect(
      (now.hit.t, now.hit.step, now.hit.maxLen),
      (k.hit.t, k.hit.step, k.hit.maxLen),
    );
    // The others are what they were, and the edit has its copy.
    expect(c.kicks.where((x) => c.ownKickOf(x) != null).length, 1);
    expect(c.edits.designs!.defs.single.name, 'Midnight Hammer');
    c.giveBackKicks();
    expect(c.kickAt(k.tick)!.planned.bank, was.bank);
    expect(c.canGiveBack, isFalse);
    expect(_json(c), before);
    expect(c.edits.designs, isNull);
    c.undo();
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.kick.id, 'k_1');
    c.undo();
    expect(_json(c), before);
    c.redo();
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.kick.id, 'k_1');
    c.dispose();
  });

  test('a kick that was changed keeps its changes when it gets it back', () {
    final c = ZaagEditorController(z);
    final k = lone(c);
    c.selectKick(k.tick);
    c.nudgeKickLevel(-2);
    final before = _json(c);
    c.useMyKick(robot);
    c.giveBackKicks();
    expect(_json(c), before);
    c.dispose();
  });

  test('the whole kick is as long as it was made, in one step', () {
    final c = ZaagEditorController(z);
    final before = _json(c), k = lone(c, long: false);
    c.selectKick(k.tick);
    c.useMyKick(hammer, itsLength: true);
    final now = c.kickAt(k.tick)!, hold = now.hit.hold!;
    final next = c.kicks.firstWhere((x) => x.pos > now.pos);
    expect(hold.own, isTrue);
    expect(hold.beats, greaterThan(1));
    expect(next.pos, greaterThanOrEqualTo(now.pos + hold.beats - 0.01));
    c.undo();
    expect(_json(c), before);
    expect(c.canUndo, isFalse);
    c.dispose();
  });

  test('a full list of steps still takes it back in one', () {
    final c = ZaagEditorController(z);
    final k = lone(c, long: false);
    c.selectKick(k.tick);
    for (var i = 0; i < 104; i++) {
      c.nudgeKickLevel(i.isEven ? -1 : 1);
    }
    final before = _json(c);
    c.useMyKick(hammer, itsLength: true);
    c.undo();
    expect(_json(c), before);
    c.dispose();
  });

  test('a part plays mine, in its own rhythm or in the one that is there', () {
    final c = ZaagEditorController(z);
    final before = _json(c);
    final part = c.parts.firstWhere((p) => p.kicks);
    List<PlanKick> here() => [
      for (final k in c.kicks)
        if (k.block >= part.from && k.block < part.to) k,
    ];
    final spots = [for (final k in here()) k.tick];
    c.selectPartAt(part.from);
    c.useMyKickOnPart('own:c_1@${store.library.collection('c_1')!.rev}');
    expect(
      here().every((k) => c.ownKickOf(k)?.pack?.name == 'Night set'),
      isTrue,
    );
    expect(c.kicks.where((k) => c.ownKickOf(k) == null), isNotEmpty);
    expect(styleTitle(c.styleOfPart(part)), 'Night set');
    expect(c.partOwn, startsWith('own:c_1@'));
    // (Whole parts are given back as a whole.)
    c.selectKick(here().first.tick);
    expect(c.canGiveBack, isFalse);
    expect(c.selectedOwn, isNotNull);

    c.selectPartAt(part.from);
    c.useMyKickOnPart('own:${robot.ref}', rhythmHere: true);
    expect([for (final k in here()) k.tick], spots);
    expect(here().every((k) => c.ownKickOf(k)!.kick.id == 'k_2'), isTrue);
    expect(c.pickedFlavor(part), 'Rusty Robot');
    expect(c.edits.designs!.packs, isEmpty);
    expect(c.edits.designs!.defs.single.id, 'k_2');

    c.giveBackPart();
    expect(_json(c), before);
    c.dispose();
  });

  test('a kick of a part of mine is changed, and stays what it is', () {
    final c = ZaagEditorController(z);
    final part = c.parts.firstWhere((p) => p.kicks);
    c.selectPartAt(part.from);
    c.useMyKickOnPart('own:c_1@${store.library.collection('c_1')!.rev}');
    final k = lone(c), own = c.ownKickOf(k)!;
    c.selectKick(k.tick);
    c.nudgeKickLevel(-2);
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.bank, own.bank);
    expect(c.canGiveBack, isFalse);
    // Another one of mine on it, and back to the one of the part.
    c.useMyKick(goblin);
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.kick.id, 'k_3');
    expect(c.canGiveBack, isTrue);
    c.giveBackKicks();
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.bank, own.bank);
    c.dispose();
  });

  test('what is deleted under Mine still plays, and can be kept again', () {
    final c = ZaagEditorController(z);
    final k = lone(c);
    c.selectKick(k.tick);
    c.useMyKick(hammer);
    final name = c.selectedOwn!.style;
    expect(c.stateOf(name), OwnState.kept);
    expect(c.ownLabel(name), 'Midnight Hammer');
    store.put(store.library.dropKick('k_1', DateTime(2026, 5)));
    expect(c.stateOf(name), OwnState.onlyHere);
    expect(c.ownLabel(name), 'Midnight Hammer (only in this edit)');
    expect(c.kickInfo(c.selectedKicks.single), contains('only in this edit'));
    expect(
      c.ownChoices.where((x) => x.state == OwnState.onlyHere).single.name,
      name,
    );
    // The edit read again somewhere that knows none of it.
    final j = jsonDecode(_json(c)) as Map<String, dynamic>;
    DesignRegistry.clear();
    z.edits = ZaagEdits.fromJson(j);
    final d = ZaagEditorController(z);
    expect(d.ownKickOf(d.kickAt(k.tick)!)!.kick.name, 'Midnight Hammer');
    d.keepInMine(name);
    expect(store.library.kick('k_1')!.sound, hammer.sound);
    expect(d.stateOf(name), OwnState.kept);
    d.dispose();
    c.dispose();
  });

  test('a collection is kept again with its kicks at their places', () {
    final c = ZaagEditorController(z);
    c.selectPartAt(c.parts.firstWhere((p) => p.kicks).from);
    c.useMyKickOnPart('own:c_1@${store.library.collection('c_1')!.rev}');
    final name = c.partOwn!;
    store.put(KickLibrary.empty);
    expect(c.stateOf(name), OwnState.onlyHere);
    c.keepInMine(name);
    final p = store.library.collections.single;
    expect(p.name, 'Night set');
    expect(store.library.kick(p[KickJob.main])!.name, 'Midnight Hammer');
    expect(store.library.kick(p[KickJob.quick])!.name, 'Turbo Goblin');
    expect(p[KickJob.long], isNull);
    expect(c.stateOf(name), OwnState.kept);
    c.dispose();
  });

  test('a kick changed under Mine: the old one plays until I take the new', () {
    final c = ZaagEditorController(z);
    final k = lone(c);
    c.selectKick(k.tick);
    c.useMyKick(hammer);
    final name = c.selectedOwn!.style;
    // (Another name is no other kick.)
    store.put(store.library.putKick(hammer.copyWith(name: 'Midnight Saw')));
    expect(c.stateOf(name), OwnState.kept);
    store.put(
      store.library.putKick(store.library.kick('k_1')!.copyWith(lowDb: 0)),
    );
    expect(c.stateOf(name), OwnState.changed);
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.kick.lowDb, hammer.lowDb);
    final before = _json(c);
    c.useNewVersion(name);
    final now = c.ownKickOf(c.kickAt(k.tick)!)!;
    expect(now.kick.lowDb, 0);
    expect(c.stateOf(now.style), OwnState.kept);
    expect(c.edits.designs!.defs.length, 1);
    c.undo();
    expect(_json(c), before);
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.kick.lowDb, hammer.lowDb);
    c.dispose();
  });

  test('kept versions of the edit bring their kicks along', () {
    final c = ZaagEditorController(z);
    final k = lone(c);
    c.selectKick(k.tick);
    c.useMyKick(hammer);
    final v = z.versions.add(c.edits, DateTime(2026), kicks: c.keptKicks);
    c.giveBackKicks();
    store.put(KickLibrary.empty);
    expect(c.edits.designs, isNull);
    c.goToVersion(v);
    expect(c.ownKickOf(c.kickAt(k.tick)!)!.kick.name, 'Midnight Hammer');
    c.dispose();
  });

  test('a long kick gets a gallop, and loses it again', () {
    final c = ZaagEditorController(z);
    final k = lone(c, long: false);
    expect(c.canGallop(k), isFalse); // (too short to have one)
    c.selectKick(k.tick);
    c.useMyKick(hammer, itsLength: true);
    final long = c.selectedKicks.single;
    expect(c.canGallop(long), isTrue);
    expect(c.gallopOf(long), isNull);
    final before = _json(c);
    c.setKickGallop(Gallop.horse);
    expect(c.gallopOf(c.selectedKicks.single), Gallop.horse);
    expect(c.selectedKicks.single.hit.move, isNotNull);
    c.setKickGallop(Gallop.own);
    expect(_json(c), before);
    c.dispose();
  });

  test('without any of mine a step changes nothing about an edit', () {
    final c = ZaagEditorController(z);
    final k = lone(c);
    c.selectKick(k.tick);
    c.nudgeKickLevel(-1);
    final j = _json(c);
    expect(j, isNot(contains('own:')));
    expect(c.edits.designs, isNull);
    expect(jsonEncode(ZaagEdits.fromJson(jsonDecode(j)).toJson()), j);
    c.dispose();
  });

  test('recorded kicks: mine wait', () {
    start(ZaagOptions()..kickSource = KickSource.recorded);
    final c = ZaagEditorController(z);
    expect(c.canOwnKicks, isFalse);
    c.selectKick(lone(c).tick);
    final before = _json(c);
    c.useMyKick(hammer);
    c.useMyKickOnPart('own:${hammer.ref}');
    expect(_json(c), before);
    c.dispose();
  });

  test(
    'mine are struck beside the thread that draws, the same sound',
    () async {
      final c = ZaagEditorController(z);
      final k = lone(c);
      c.selectKick(k.tick);
      c.useMyKick(goblin);
      final h = c.kickAt(k.tick)!.hit, r = c.result!;
      final far = EditorPreview(z), near = ZaagHitPreview(z);
      final x = await far.hit(r, c.a, h), y = await near.hit(r, c.a, h);
      expect(x, isNotNull);
      expect(x, y);
      expect(x!.fold(0.0, (m, v) => math.max(m, v.abs())), greaterThan(0.1));
      Future<Float32List?> layer(ZaagHitPreview p) =>
          p.layer(r, c.a, c.plan.hits, h.t, h.t + 2);
      final l = await layer(far);
      expect(l, isNotNull);
      expect(l, await layer(near));

      // Of many clicks at once the last one is heard.
      final many = [for (var i = 0; i < 4; i++) far.hit(r, c.a, h)];
      expect(await many.last, x);
      // Closed in the middle of it, nobody waits for ever.
      final left = far.layer(r, c.a, c.plan.hits, 0, a.duration);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      far.close();
      expect(await left.timeout(const Duration(seconds: 5)), isNull);
      c.dispose();
    },
  );

  group('on the page', () {
    late _Player player;
    late _Preview preview;
    Future<Rect> pump(
      WidgetTester t, {
      Size size = const Size(2400, 1600),
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      player = _Player();
      preview = _Preview(z);
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [
              ZaagEditor(service: z, player: player, preview: preview),
            ],
          ),
        ),
      );
      await t.pump();
      // (The Simple view has no rows.)
      final rows = find.byKey(const ValueKey('zaag-timeline'));
      return rows.evaluate().isEmpty ? Rect.zero : t.getRect(rows);
    }

    Future<void> done(WidgetTester t) async {
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    }

    Offset at(Rect tl, PlanKick k) => Offset(
      tl.left + k.hit.t / a.duration * tl.width,
      tl.top + TimelineLanes.kickY(k.at),
    );

    Future<void> tap(WidgetTester t, String key) async {
      await t.tap(find.byKey(ValueKey(key)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    testWidgets('pick a kick, use mine, and give it back', (t) async {
      final tl = await pump(t);
      final c = ZaagEditorController(z);
      final k = lone(c);
      c.dispose();
      expect(find.byKey(const ValueKey('zaag-kick-mine')), findsNothing);
      await t.tapAt(at(tl, k));
      await t.pump();
      await tap(t, 'zaag-kick-mine');
      expect(find.text('Use my kick'), findsNWidgets(2));
      expect(find.text('Midnight Hammer'), findsOneWidget);
      preview.heard.clear();
      await tap(t, 'zaag-mine-own:${hammer.ref}');
      expect(preview.heard.single.own, contains(' own:${hammer.ref} '));
      expect(preview.heard.single.t, k.hit.t);
      expect(z.edits?.kicks.isEmpty ?? true, isTrue); // (only heard yet)
      // A kick of a collection, by its job.
      await tap(t, 'zaag-mine-own:c_1@${store.library.collection('c_1')!.rev}');
      await tap(t, 'zaag-mine-place-answer');
      expect(preview.heard.last.own, contains(' own:${robot.ref} '));
      await tap(t, 'zaag-mine-use');
      expect(find.byKey(const ValueKey('zaag-mine')), findsNothing);
      expect(z.edits!.kicks.at(k.tick)!.snap!.own, contains('own:k_2@'));
      expect(find.text('Rusty Robot'), findsOneWidget);
      store.put(store.library.dropKick('k_2', DateTime(2026, 5)));
      await t.pump();
      expect(find.text('Rusty Robot (only in this edit)'), findsOneWidget);
      await tap(t, 'zaag-kick-keep-mine');
      expect(store.library.kick('k_2'), isNotNull);
      await tap(t, 'zaag-kick-giveback');
      expect(z.edits!.kicks.at(k.tick), isNull);
      await done(t);
    });

    testWidgets('a kick from the designer waits for a click', (t) async {
      final tl = await pump(t);
      final c = ZaagEditorController(z);
      final k = lone(c);
      final part = c.partAt(k.block)!;
      c.dispose();
      final bar = find.byKey(const ValueKey('zaag-placing'));
      expect(bar, findsNothing);
      // On one kick.
      KickDesignerLink.placing.value = KickUse(
        KickUseWay.one,
        store.library.use('k_1')!,
        'Midnight Hammer',
      );
      await t.pump();
      expect(bar, findsOneWidget);
      final now = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
      expect(now.top, greaterThan(tl.top));
      // Beside the kicks: it says where, and nothing is put anywhere.
      await t.tapAt(Offset(at(now, k).dx, now.top + TimelineLanes.waveTop + 9));
      await t.pump();
      expect(find.textContaining('A little lower'), findsOneWidget);
      expect(z.edits?.kicks.at(k.tick), isNull);
      await t.tapAt(at(now, k));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(bar, findsNothing);
      expect(z.edits!.kicks.at(k.tick)!.snap!.own, contains('own:k_1@'));
      expect(preview.heard.last.own, contains('own:k_1@'));
      // On a part.
      KickDesignerLink.placing.value = KickUse(
        KickUseWay.part,
        store.library.use('c_1')!,
        'Friday',
      );
      await t.pump();
      await t.tapAt(
        Offset(
          now.left + (part.from + .5) * now.width / blockStarts(a).length,
          now.top + TimelineLanes.partsTop + 8,
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(bar, findsNothing);
      expect(
        z.edits!.parts.values.any(
          (b) => b.style?.startsWith('own:c_1') ?? false,
        ),
        isTrue,
      );
      // Not now.
      KickDesignerLink.placing.value = KickUse(
        KickUseWay.one,
        store.library.use('k_1')!,
        'Midnight Hammer',
      );
      await t.pump();
      await tap(t, 'zaag-placing-no');
      expect(KickDesignerLink.placing.value, isNull);
      expect(bar, findsNothing);
      await done(t);
    });

    testWidgets('a part plays mine from the list and from the pictures', (
      t,
    ) async {
      await pump(t);
      await tap(t, 'zaag-part-mine');
      expect(find.text('My kicks for this part'), findsOneWidget);
      await tap(t, 'zaag-mine-own:${robot.ref}');
      await tap(t, 'zaag-mine-use');
      expect(
        z.edits!.parts.values.any((b) => b.flavor == 'own:${robot.ref}'),
        isTrue,
      );
      expect(find.text('Mine: Rusty Robot'), findsWidgets);
      await tap(t, 'zaag-part-giveback');
      expect(z.edits!.parts.values.any((b) => b.flavor != null), isFalse);
      await done(t);
    });

    testWidgets('no kicks yet: it says where they come from', (t) async {
      store.put(KickLibrary.empty);
      await pump(t);
      await tap(t, 'zaag-part-mine');
      expect(find.text('Your saved kicks will live here.'), findsOneWidget);
      expect(find.byKey(const ValueKey('zaag-mine-use')), findsNothing);
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      await done(t);
    });

    testWidgets('it fits a small window, in both views', (t) async {
      final c = ZaagEditorController(z);
      c.selectKick(lone(c, long: false).tick);
      c.useMyKick(
        hammer.copyWith(name: 'A very long name for a kick'),
        itsLength: true,
      );
      c.dispose();
      for (final easy in const [true, false]) {
        z.editorEasy = easy;
        await pump(t, size: const Size(760, 700));
        expect(t.takeException(), isNull);
        await done(t);
      }
    });

    test('its colour is that of the kick it was made from', () {
      DesignRegistry.register([hammer]);
      expect(styleColor('own:${hammer.ref}'), kickColor(hammer.base));
    });
  });
}
