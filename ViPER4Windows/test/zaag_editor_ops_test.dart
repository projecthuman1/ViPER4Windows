import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

// 16 quiet, 32 loud, 16 quiet, 32 loud, 8 quiet bars (26 blocks).
Analysis _song() {
  const bpm = 150.0;
  final barDb = [
    ...List.filled(16, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
}

String _on(List<bool> on) => [for (final b in on) b ? '#' : '.'].join();

void main() {
  final a = _song();
  late Directory tmp;
  late ZaagService z;
  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_ops');
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z.options = ZaagOptions();
    z.edits = null;
    z.error = null;
    z.editorCollapsed = false;
    z.result = ZaagResult(
      output: '${tmp.path}\\out.mp3',
      songBpm: 150,
      kickBpm: 150,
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
      envelope: List.filled(400, -20.0),
    );
  });
  tearDown(() {
    z.result = null;
    z.edits = null;
    tmp.deleteSync(recursive: true);
  });

  test('drag an edge: only the blocks it passes change, one undo', () {
    final c = ZaagEditorController(z);
    final d1 = c.parts.firstWhere((p) => p.kicks);
    final before = _on(c.plan.blockOn);
    final json = jsonEncode(c.edits.toJson());
    // The drop's end edge 8 bars later: the drop grows by 2 blocks.
    expect(c.boundaryNear(c.blockStart(d1.to) + 0.01, 0.05), d1.to);
    expect(c.boundaryNear(c.blockStart(d1.to) + 1, 0.05), isNull);
    c.selectPartAt(d1.from);
    c.moveEdge(d1.to, d1.to + 2);
    final after = c.plan.blockOn;
    for (var i = 0; i < after.length; i++) {
      final changed = i >= d1.to && i < d1.to + 2;
      expect(after[i], changed ? true : before[i] == '#', reason: 'block $i');
      expect(c.edits.parts[i]?.kicks, changed ? true : null, reason: '$i');
    }
    expect(c.selection, (d1.from, d1.to + 2)); // the part follows
    expect(c.unheard, 2);
    c.undo();
    expect(_on(c.plan.blockOn), before);
    expect(jsonEncode(c.edits.toJson()), json);
    // The start edge 8 bars earlier: the intro gets shorter.
    c.moveEdge(d1.from, d1.from - 2);
    expect(c.plan.blockOn[d1.from - 2], isTrue);
    c.dispose();
  });

  test('edges: each side keeps 2 blocks (the intro 1), not the cut', () {
    final c = ZaagEditorController(z);
    final i = c.parts.indexWhere((p) => p.kicks);
    final intro = c.parts[i - 1], d1 = c.parts[i], b1 = c.parts[i + 1];
    expect(intro.from, 0);
    expect(c.canMoveEdge(d1.from, intro.from), isFalse); // no intro left
    expect(c.canMoveEdge(d1.from, intro.from + 1), isTrue);
    expect(c.canMoveEdge(d1.from, d1.to - 2), isTrue);
    expect(c.canMoveEdge(d1.from, d1.to - 1), isFalse);
    expect(c.canMoveEdge(d1.to, d1.from + 2), isTrue);
    expect(c.canMoveEdge(d1.to, d1.from + 1), isFalse);
    expect(c.canMoveEdge(d1.to, b1.to - 2), isTrue);
    expect(c.canMoveEdge(d1.to, b1.to - 1), isFalse);
    expect(c.canMoveEdge(d1.to, d1.to), isFalse);
    expect(c.canMoveEdge(d1.from + 1, d1.from + 3), isFalse); // no edge
    expect(c.canMoveEdge(0, 2), isFalse); // the song's start
    c.moveEdge(d1.to, b1.to - 1);
    expect(c.edits.isEmpty, isTrue);
    // The ending's cut is not an edge.
    z.options.ending = Ending.lastKick;
    z.notifyListeners();
    final cut = c.parts.where((p) => p.label == 'Cut (ending)');
    if (cut.isNotEmpty) {
      expect(c.boundaryNear(c.blockStart(cut.first.from), 0.5), isNull);
      expect(c.canMoveEdge(cut.first.from, cut.first.from + 1), isFalse);
    }
    c.dispose();
  });

  test('split a drop with a break, merge it back', () {
    final c = ZaagEditorController(z);
    final drops0 = c.parts.where((p) => p.kicks).length;
    final d1 = c.parts.firstWhere((p) => p.kicks);
    expect(d1.to - d1.from, greaterThanOrEqualTo(6));
    // Too close to the drop's start.
    expect(c.canSplitAt(d1.from), isFalse);
    expect(c.canSplitAt(d1.from + 1), isTrue); // snaps to 2 blocks in
    expect(c.canSplitAt(d1.to - 1), isFalse); // and to the end
    expect(c.canSplitAt(0), isFalse); // the intro is no drop
    c.splitWithBreak(d1.from);
    expect(c.edits.isEmpty, isTrue);
    expect(c.status, contains('Too close'));
    // An odd block snaps to an even offset from the drop's start.
    c.splitWithBreak(d1.from + 3);
    final at = d1.from + 4;
    expect(c.plan.blockOn[at], isFalse);
    expect(c.plan.blockOn[at + 1], isFalse);
    expect(c.plan.blockOn[at - 1], isTrue);
    expect(c.plan.blockOn[at + 2], isTrue);
    expect(c.parts.where((p) => p.kicks).length, drops0 + 1);
    expect(c.selection, (at, at + 2));
    // Merge the first half with the next drop: one drop again.
    c.selectPartAt(d1.from);
    expect(c.canMergeWithNext, isTrue);
    c.mergeWithNext();
    expect(c.parts.where((p) => p.kicks).length, drops0);
    expect(c.selection, (d1.from, d1.to));
    expect(c.edits.parts[at]?.kicks, isTrue);
    // The last drop has nothing to merge with.
    c.selectPartAt(c.parts.lastWhere((p) => p.kicks).from);
    expect(c.canMergeWithNext, isFalse);
    c.dispose();
  });

  test('merging two drops: the first one\'s sound', () {
    final c = ZaagEditorController(z);
    final drops = c.parts.where((p) => p.kicks).toList();
    c.selectPartAt(drops[1].from);
    c.setPartStyle('Hard');
    c.selectPartAt(drops[0].from);
    c.setPartStyle('Terror');
    c.mergeWithNext();
    for (var i = drops[0].from; i < drops[1].to; i++) {
      expect(c.edits.parts[i]?.style, 'Terror', reason: 'block $i');
    }
    c.dispose();
  });

  test('merging into a drop left on default keeps the first one\'s sound', () {
    for (final viaKicks in [false, true]) {
      final c = ZaagEditorController(z);
      final drops = c.parts.where((p) => p.kicks).toList();
      // Drop 2: its own style, level and new idea; drop 1 untouched.
      c.selectPartAt(drops[1].from);
      c.setPartStyle('Terror');
      c.nudgePartKickDb(-4);
      c.rerollSelection();
      if (viaKicks) {
        // Kicks on in the break between them joins them too.
        c.selection = (drops[0].to, drops[1].from);
        c.setKicks(true);
      } else {
        c.selectPartAt(drops[0].from);
        c.mergeWithNext();
      }
      final merged = c.partAt(drops[0].from)!;
      expect(merged.to, drops[1].to, reason: 'one drop (kicks: $viaKicks)');
      final run = runEdit(c.edits, merged.from, merged.to);
      expect(run.style, isNull, reason: 'kicks: $viaKicks');
      expect(run.kickDb, 0);
      expect(run.reroll, 0);
      expect(c.styleOfPart(merged), c.songStyle);
      c.dispose();
      z.edits = null;
    }
  });

  test('a drop\'s style: the style mix\'s turn, or the song\'s own', () {
    z.styleMix = ['Hard'];
    addTearDown(() => z.styleMix = []);
    z.options.style = 'Uptempo';
    final c = ZaagEditorController(z);
    final drops = c.parts.where((p) => p.kicks).toList();
    c.selectPartAt(drops[0].from);
    expect(c.autoPartStyle, 'Uptempo');
    c.selectPartAt(drops[1].from);
    // Automatic is the mix's turn, not the song's style.
    expect(c.autoPartStyle, 'Hard');
    expect(c.styleOfPart(drops[1]), 'Hard');
    expect(c.pinnableSongStyle, isNull); // a preset: it is in the list
    c.setPartStyle('Uptempo');
    expect(c.styleOfPart(c.partAt(drops[1].from)!), 'Uptempo');
    // A My style as the song's style can be picked for a drop too.
    z.options.style = 'My zaag';
    expect(c.pinnableSongStyle, 'My zaag');
    c.setPartStyle('My zaag');
    expect(c.shownRun.style, 'My zaag');
    c.setPartStyle('Not a style');
    c.setPartStyle('');
    expect(c.shownRun.style, 'My zaag');
    // Custom has no name to pick.
    z.options.style = '';
    expect(c.pinnableSongStyle, isNull);
    c.dispose();
  });

  test('the changes of an earlier render come back, of this take only', () {
    final c = ZaagEditorController(z);
    final r = z.result!;
    ZaagResult render(ZaagEdits? e, int take) => ZaagResult(
      output: r.output,
      songBpm: r.songBpm,
      kickBpm: r.kickBpm,
      speed: r.speed,
      kicksPerBeat: r.kicksPerBeat,
      key: r.key,
      kickName: r.kickName,
      kickSemitones: r.kickSemitones,
      sections: r.sections,
      drops: r.drops,
      seconds: r.seconds,
      stats: r.stats,
      input: r.input,
      analysis: r.analysis,
      options: r.options,
      envelope: r.envelope,
      editsJson: e?.toJson(),
      take: take,
    );
    final e3 = ZaagEdits.empty(r.input, c.blocks).withPitch(3);
    c.restoreEditsOf(render(e3, r.take + 1)); // another take: no
    expect(c.edits.isEmpty, isTrue);
    c.restoreEditsOf(render(e3, r.take));
    expect(c.edits.pitch, 3);
    c.restoreEditsOf(render(null, r.take)); // none: all back to auto
    expect(c.edits.isEmpty, isTrue);
    c.undo();
    expect(c.edits.pitch, 3);
    c.dispose();
  });

  test('copy and paste: pitch, stops and sound, never pins', () {
    final c = ZaagEditorController(z);
    final drops = c.parts.where((p) => p.kicks).toList();
    final d1 = drops[0], d2 = drops[1];
    c.selectPartAt(d1.from);
    c.nudgePitch(2);
    c.setStop(PartStop.silence);
    c.setPartGroove(Groove.broken);
    c.rerollSelection();
    final reroll = c.shownRun.reroll;
    c.setKicks(true); // pins the drop
    expect(c.canPaste, isFalse);
    c.copySelection();
    expect(c.canPaste, isTrue);
    c.selectPartAt(d2.from);
    c.pasteToSelection();
    final len1 = d1.to - d1.from;
    for (var i = d2.from; i < d2.to; i++) {
      final b = c.edits.parts[i]!;
      final src = c.edits.parts[d1.from + (i - d2.from) % len1]!;
      expect(b.kicks, isNull, reason: 'block $i: no pin');
      expect(b.pitch, src.pitch, reason: 'block $i');
      expect(b.stop, src.stop, reason: 'block $i');
      expect(b.groove, Groove.broken);
      expect(b.reroll, reroll);
    }
    // One undo takes the paste back.
    c.undo();
    expect(c.edits.parts[d2.from], isNull);
    // A break's clip has no sound: pasting it leaves a drop's sound.
    c.selectPartAt(d2.from);
    c.setPartStyle('Hard');
    c.selectPartAt(0);
    c.copySelection();
    c.selectPartAt(d2.from);
    c.pasteToSelection();
    expect(c.shownRun.style, 'Hard');
    c.dispose();
  });

  test('Shift+arrows grow and shrink the selection; S cycles the stop', () {
    final c = ZaagEditorController(z);
    final d1 = c.parts.firstWhere((p) => p.kicks);
    c.selectPartAt(d1.from);
    c.extendSelection(1);
    expect(c.selection, (d1.from, d1.to + 1));
    c.extendSelection(-1);
    c.extendSelection(-1);
    expect(c.selection, (d1.from, d1.to - 1));
    // Past the anchor it grows the other way.
    for (var i = 0; i < d1.to - d1.from - 1; i++) {
      c.extendSelection(-1);
    }
    expect(c.selection, (d1.from - 1, d1.from + 1));
    // Nothing selected: it starts at the given block.
    c.clearSelection();
    c.extendSelection(1, from: 3);
    expect(c.selection, (3, 4));
    c.selectAll();
    expect(c.selection, (0, c.blocks));

    c.selectPartAt(d1.from);
    final stops = <PartStop>[];
    for (var i = 0; i < 4; i++) {
      c.cycleStop();
      stops.add(c.shownStop);
    }
    expect(stops, [
      PartStop.none,
      PartStop.kicks,
      PartStop.silence,
      PartStop.auto,
    ]);
    c.dispose();
  });

  test('how a drop starts and its stops: every block of the drop, undo', () {
    final c = ZaagEditorController(z);
    final drops = c.parts.where((p) => p.kicks).toList();
    final d1 = drops[0], d2 = drops[1];
    c.selectPartAt(d2.from);
    expect(c.selectionIsDrop, isTrue);
    expect(c.shownOpen, DropOpen.auto);
    expect(c.shownStopCount, isNull);
    final json0 = jsonEncode(c.edits.toJson());

    c.setOpen(DropOpen.kickSolo);
    c.setStopCount(2);
    for (var i = d2.from; i < d2.to; i++) {
      final b = c.edits.parts[i]!;
      expect(b.open, DropOpen.kickSolo, reason: 'block $i');
      expect(b.stopCount, 2, reason: 'block $i');
      expect(b.toJson()['op'], 'kickSolo');
      expect(b.toJson()['sc'], 2);
    }
    // Only this drop.
    for (var i = 0; i < c.blocks; i++) {
      if (i >= d2.from && i < d2.to) continue;
      expect(c.edits.parts[i]?.open ?? DropOpen.auto, DropOpen.auto);
      expect(c.edits.parts[i]?.stopCount, isNull, reason: 'block $i');
    }
    expect(c.shownOpen, DropOpen.kickSolo);
    expect(c.shownStopCount, 2);
    // A change waiting for a remake.
    expect(c.unheard, d2.to - d2.from);
    // Out of range counts are clamped; null is the take's own again.
    c.setStopCount(9);
    expect(c.shownStopCount, 4);
    c.setStopCount(null);
    expect(c.shownStopCount, isNull);
    expect(c.edits.parts[d2.from]!.toJson().containsKey('sc'), isFalse);

    // One undo per change, back to nothing.
    c.undo(); // null -> 4
    expect(c.shownStopCount, 4);
    c.undo(); // 4 -> 2
    c.undo(); // 2 -> none
    expect(c.shownStopCount, isNull);
    expect(c.shownOpen, DropOpen.kickSolo);
    c.undo();
    expect(c.shownOpen, DropOpen.auto);
    expect(jsonEncode(c.edits.toJson()), json0);
    c.redo();
    expect(c.shownOpen, DropOpen.kickSolo);

    // Copy and paste carry them to another drop, like its sound.
    c.copySelection();
    c.selectPartAt(d1.from);
    c.pasteToSelection();
    expect(c.shownOpen, DropOpen.kickSolo);
    for (var i = d1.from; i < d1.to; i++) {
      expect(c.edits.parts[i]?.open, DropOpen.kickSolo, reason: 'block $i');
    }

    // Nothing selected, or a part that is no drop: nothing changes.
    final json1 = jsonEncode(c.edits.toJson());
    c.clearSelection();
    c.setOpen(DropOpen.halfTime);
    c.setStopCount(1);
    c.selectPartAt(0);
    expect(c.selectionIsDrop, isFalse);
    c.setOpen(DropOpen.halfTime);
    c.setStopCount(1);
    expect(jsonEncode(c.edits.toJson()), json1);
    c.dispose();
  });

  test('a drop that grows keeps its start and stops on all its blocks', () {
    final c = ZaagEditorController(z);
    final d1 = c.parts.firstWhere((p) => p.kicks);
    c.selectPartAt(d1.from);
    c.setOpen(DropOpen.filtered);
    c.setStopCount(1);
    c.resize(2);
    final p = c.partAt(d1.from)!;
    expect(p.to, d1.to + 2);
    for (var i = p.from; i < p.to; i++) {
      expect(c.edits.parts[i]?.open, DropOpen.filtered, reason: 'block $i');
      expect(c.edits.parts[i]?.stopCount, 1, reason: 'block $i');
    }
    c.dispose();
  });

  test('a drop on Latin chops takes no stops: it chops itself', () {
    final c = ZaagEditorController(z);
    final drops = c.parts.where((p) => p.kicks).toList();
    final d2 = drops[1];
    c.selectPartAt(d2.from);
    expect(c.dropChopsItself, isFalse);
    expect(c.maxStopCount, greaterThan(0));
    c.setPartFills(Fills.phrase);
    expect(c.dropChopsItself, isTrue);
    expect(c.maxStopCount, 0);
    // The other drops keep their room.
    c.selectPartAt(drops[0].from);
    expect(c.dropChopsItself, isFalse);
    expect(c.maxStopCount, greaterThan(0));
    c.dispose();
  });

  test('auto says what the take does: the opening, the stops, the room', () {
    final c = ZaagEditorController(z);
    final d1 = c.parts.firstWhere((p) => p.kicks);
    c.selectPartAt(d1.from);
    // The first drop of this song gets the muted-bass start.
    final t = c.blockStart(d1.from);
    final op = c.plan.openers.where((o) => (o.start - t).abs() < 1).toList();
    expect(op, hasLength(1));
    expect(op.single.kind, DropOpen.mutedBass);
    expect(c.autoOpen, DropOpen.mutedBass);
    final sec = c.plan.kickSections.firstWhere((s) => (s.start - t).abs() < 1);
    expect(c.autoStopCount, stopBarsIn(c.plan, a, sec).length);
    // Room: the phrase ends after bar 8 of the first drop.
    final sp = c.plan.scriptParts.firstWhere((s) => s.firstBlock == d1.from);
    expect(
      c.maxStopCount,
      stopCandidates(sp, z.options.pauses, open: DropOpen.mutedBass).length,
    );
    expect(c.maxStopCount, inInclusiveRange(1, 3));
    // A drop with no opening starts straight in.
    final d2 = c.parts.where((p) => p.kicks).elementAt(1);
    c.selectPartAt(d2.from);
    expect(c.autoOpen, DropOpen.full);
    expect(c.maxStopCount, greaterThan(0));
    // Without pauses there is no room for stops.
    z.options.pauses = Pauses.off;
    z.notifyListeners();
    expect(c.maxStopCount, 0);
    c.dispose();
  });

  test('auto still says what the take does once the user picked', () {
    final c = ZaagEditorController(z);
    final d1 = c.parts.firstWhere((p) => p.kicks);
    c.selectPartAt(d1.from);
    final open = c.autoOpen;
    final stops = c.autoStopCount;
    expect(open, DropOpen.mutedBass);
    // The user's picks are in the plan, but Auto is what the take does
    // without them.
    c.setOpen(DropOpen.kickSolo);
    c.setStopCount(stops == 0 ? 2 : 0);
    final t = c.blockStart(d1.from);
    expect(
      c.plan.openers.where((o) => (o.start - t).abs() < 1).single.kind,
      DropOpen.kickSolo,
    );
    expect(c.autoOpen, open);
    expect(c.autoStopCount, stops);
    // Back to Auto: the plan does what Auto said.
    c.setOpen(DropOpen.auto);
    c.setStopCount(null);
    expect(c.autoOpen, open);
    expect(c.autoStopCount, stops);
    c.dispose();
  });

  group('widget', () {
    Future<Rect> pump(WidgetTester t) async {
      t.view.physicalSize = const Size(1500, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(children: [ZaagEditor(service: z)]),
        ),
      );
      await t.pump();
      return t.getRect(find.byKey(const ValueKey('zaag-timeline')));
    }

    double partsY(Rect tl) =>
        tl.top + (TimelineLanes.partsTop + TimelineLanes.partsBottom) / 2;

    testWidgets('drag the end of drop 1: 8 bars longer', (t) async {
      final tl = await pump(t);
      final starts = blockStarts(a);
      final on = planKicks(a, 1, z.options).blockOn;
      final first = on.indexOf(true);
      final end = on.indexOf(false, first);
      double x(double sec) => tl.left + sec / a.duration * tl.width;
      final blockW = x(starts[1]) - x(starts[0]);
      await t.dragFrom(
        Offset(x(starts[end]), partsY(tl)),
        Offset(2 * blockW, 0),
      );
      await t.pump();
      expect(z.edits!.parts[end]?.kicks, isTrue);
      expect(z.edits!.parts[end + 1]?.kicks, isTrue);
      expect(z.edits!.parts[end + 2]?.kicks, isNull);
      expect(find.text('Save song (2 changes)'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('keys: zoom to a part, grow it, cycle its stop, help', (
      t,
    ) async {
      final tl = await pump(t);
      final starts = blockStarts(a);
      final on = planKicks(a, 1, z.options).blockOn;
      final first = on.indexOf(true);
      final end = on.indexOf(false, first);
      await t.tapAt(
        Offset(
          tl.left + (starts[first] + 0.5) / a.duration * tl.width,
          partsY(tl),
        ),
      );
      await t.pump();
      // Z: the drop fills about 90% of the view.
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.pumpAndSettle();
      final zoomed = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
      double x(double sec) => zoomed.left + sec / a.duration * zoomed.width;
      final dropEnd = end < starts.length ? starts[end] : a.duration;
      final w = x(dropEnd) - x(starts[first]);
      expect(w / tl.width, closeTo(0.9, 0.02));
      expect(x(starts[first]) - tl.left, closeTo(0.05 * tl.width, 2));
      // 0: the whole song again.
      await t.sendKeyEvent(LogicalKeyboardKey.digit0);
      await t.pumpAndSettle();
      expect(
        t.getRect(find.byKey(const ValueKey('zaag-timeline'))).width,
        closeTo(tl.width, 0.5),
      );

      // Shift+Right: one block more.
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
      expect(find.text('Bars ${4 * first + 1}-${4 * (end + 1)}'), findsWidgets);
      // S three times: no stop, kick stop, silence at the end.
      for (var i = 0; i < 3; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.keyS);
        await t.pump();
      }
      expect(z.edits!.stopAt(end), PartStop.silence);

      // The shortcut help.
      await t.tap(find.byKey(const ValueKey('zaag-keys')));
      await t.pumpAndSettle();
      expect(find.text('Keyboard shortcuts'), findsWidgets);
      expect(find.textContaining('Ctrl+S'), findsOneWidget);
      expect(find.text('Zoom to the part'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('with a style mix, automatic says the mix\'s style', (t) async {
      z.styleMix = ['Hard'];
      addTearDown(() => z.styleMix = []);
      z.options.style = 'Uptempo';
      final tl = await pump(t);
      final starts = blockStarts(a);
      final on = planKicks(a, 1, z.options).blockOn;
      final drop2 = partsOf(on).where((p) => p.kicks).elementAt(1);
      await t.tapAt(
        Offset(
          tl.left + (starts[drop2.from] + 0.5) / a.duration * tl.width,
          partsY(tl),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('zaag-quick-sound')), findsOneWidget);
      expect(find.text('Same as the song'), findsNothing);
      expect(find.text('Style mix (Hard)'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a drop\'s start and stops: auto says what it does', (t) async {
      final c0 = ZaagEditorController(z);
      final d1 = c0.parts.firstWhere((p) => p.kicks);
      c0.selectPartAt(d1.from);
      final max = c0.maxStopCount;
      final auto = c0.autoStopCount;
      c0.dispose();
      expect(max, lessThan(4)); // something to disable

      final tl = await pump(t);
      final starts = blockStarts(a);
      await t.tapAt(
        Offset(
          tl.left + (starts[d1.from] + 0.5) / a.duration * tl.width,
          partsY(tl),
        ),
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('zaag-track-extra')));
      await t.pump();
      expect(find.text('HOW THIS DROP STARTS'), findsOneWidget);
      expect(find.text('STOPS / CHOPS IN THIS DROP'), findsOneWidget);
      expect(
        find.text('Auto (now: Bass muted first, then the full drop)'),
        findsOneWidget,
      );
      expect(find.text('Auto (now: $auto)'), findsOneWidget);
      // Randomize Off: a new idea keeps the start and stops.
      const idea =
          'A new idea for this part also rolls a new start and new stops.';
      expect(z.options.randomize, Randomize.off);
      expect(find.text(idea), findsNothing);
      z.update((o) => o.randomize = Randomize.some);
      await t.pump();
      expect(find.text(idea), findsOneWidget);
      z.update((o) => o.randomize = Randomize.off);
      await t.pump();

      // Counts above the room are disabled.
      await t.tap(
        find.descendant(
          of: find.byKey(const ValueKey('zaag-drop-stops')),
          matching: find.byType(ComboBox<int>),
        ),
      );
      await t.pumpAndSettle();
      for (var n = 0; n <= 4; n++) {
        final item = t.widget<ComboBoxItem<int>>(
          find
              .ancestor(
                of: find.text(n == 0 ? 'None' : '$n'),
                matching: find.byType(ComboBoxItem<int>),
              )
              .last,
        );
        expect(item.enabled, n <= max, reason: '$n stops');
      }
      expect(find.byTooltip('This drop is too short for more'), findsWidgets);
      expect(
        find.byTooltip('Stops are off (Pauses is Off under Make it yours)'),
        findsNothing,
      );
      await t.tap(find.text('None').last);
      await t.pumpAndSettle();
      expect(runEdit(z.edits, d1.from, d1.to).stopCount, 0);

      // Pick a start: Auto still says the take's own.
      await t.tap(find.byType(ComboBox<DropOpen>));
      await t.pumpAndSettle();
      await t.tap(find.text(DropOpen.kickSolo.label).last);
      await t.pumpAndSettle();
      expect(runEdit(z.edits, d1.from, d1.to).open, DropOpen.kickSolo);
      // The list shows the Auto item.
      await t.tap(find.byType(ComboBox<DropOpen>));
      await t.pumpAndSettle();
      expect(find.text('Auto (now: ${DropOpen.kickSolo.label})'), findsNothing);
      expect(
        find.text('Auto (now: Bass muted first, then the full drop)'),
        findsOneWidget,
      );
      await t.tap(find.text(DropOpen.kickSolo.label).last);
      await t.pumpAndSettle();

      // Pauses Off: no stops at all, and the disabled counts say so.
      z.update((o) => o.pauses = Pauses.off);
      await t.pump();
      await t.tap(
        find.descendant(
          of: find.byKey(const ValueKey('zaag-drop-stops')),
          matching: find.byType(ComboBox<int>),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.byTooltip('Stops are off (Pauses is Off under Make it yours)'),
        findsNWidgets(4),
      );
      expect(find.byTooltip('This drop is too short for more'), findsNothing);
      await t.tap(find.text('None').last);
      await t.pumpAndSettle();

      // Follow the song: no start or stops to pick, a line says why.
      z.update((o) => o.structure = Structure.off);
      await t.pump();
      expect(find.byType(ComboBox<DropOpen>), findsNothing);
      expect(find.byKey(const ValueKey('zaag-drop-stops')), findsNothing);
      expect(
        find.text(
          'Start and stops need a Structure other than Follow the song '
          '(Make it yours, Advanced).',
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('right-click a part: its menu', (t) async {
      final tl = await pump(t);
      final starts = blockStarts(a);
      final first = planKicks(a, 1, z.options).blockOn.indexOf(true);
      await t.tapAt(
        Offset(
          tl.left + (starts[first] + 1) / a.duration * tl.width,
          partsY(tl),
        ),
        buttons: kSecondaryButton,
      );
      await t.pumpAndSettle();
      expect(find.text('Merge with next drop'), findsOneWidget);
      expect(find.text('Split with a break at the playhead'), findsOneWidget);
      await t.tap(find.text('Merge with next drop'));
      await t.pumpAndSettle();
      final c = z.edits!;
      expect(c.parts.values.where((b) => b.kicks == true), isNotEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}
