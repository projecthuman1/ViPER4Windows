// The editor's kicks row: a click selects a kick and plays it alone, the
// keys mark it, Delete takes it out, a double-click adds one, a drag moves
// it (and its note), the volume slider sets the editor's level (saved),
// and Regenerate is one Undo step.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

// 4 quiet, 16 loud, 4 quiet bars at 150 BPM in A minor (A, F, C, G).
Analysis _song() {
  const bpm = 150.0;
  final barDb = [
    ...List.filled(4, -30.0),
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
  final volumes = <double>[];
  @override
  Future<void> playHit(Float32List pcm) async => hits.add(pcm.length);
  @override
  Future<void> setVolume(double v, {bool apply = true}) {
    volumes.add(v);
    return super.setVolume(v, apply: apply);
  }
}

class _Preview extends ZaagHitPreview {
  _Preview(super.service);
  final heard = <double>[];
  @override
  Future<Float32List?> hit(
    ZaagResult r,
    Analysis a,
    KickHit h, {
    bool sub = false,
    double maxSec = 1.2,
  }) async {
    heard.add(h.t);
    return Float32List(96);
  }
}

void main() {
  final a = _song();
  late Directory tmp;
  late ZaagService z;
  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_kick_ui');
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z.options = ZaagOptions();
    z.edits = null;
    z.error = null;
    z.editorCollapsed = false;
    z.editorVolume = 1;
    z.editorSnapToScale = false;
    z.result = ZaagResult(
      output: '${tmp.path}\\out.mp3',
      songBpm: 150,
      kickBpm: 150,
      speed: 1,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: 'Kick 01',
      kickSemitones: 0,
      sections: 1,
      drops: 1,
      seconds: 1,
      stats: const RenderStats(0, 0, 0, 0, 0),
      input: '${tmp.path}\\song.mp3',
      analysis: a.toJson(),
      options: z.options.toJson(),
      envelope: List.filled(800, -20.0),
    );
  });
  tearDown(() {
    z.result = null;
    z.edits = null;
    z.editorSnapToScale = true;
    tmp.deleteSync(recursive: true);
  });

  late _Player player;
  late _Preview preview;

  Future<Rect> pump(WidgetTester t, {double width = 2400}) async {
    t.view.physicalSize = Size(width, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    player = _Player();
    preview = _Preview(z);
    await t.pumpWidget(
      FluentApp(
        theme: FluentThemeData.dark(),
        home: ScaffoldPage.scrollable(
          children: [ZaagEditor(service: z, player: player, preview: preview)],
        ),
      ),
    );
    await t.pump();
    return t.getRect(find.byKey(const ValueKey('zaag-timeline')));
  }

  Future<void> done(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  // The editor's kicks, as a second controller on the same edit sees them.
  List<PlanKick> kicksNow() {
    final c = ZaagEditorController(z);
    final k = c.kicks;
    c.dispose();
    return k;
  }

  Offset at(Rect tl, PlanKick k) {
    final h = k.hit;
    final note = (h.step + h.rise + h.shift).clamp(-12, 24);
    return Offset(
      tl.left + h.t / a.duration * tl.width,
      tl.top + TimelineLanes.kickY(note),
    );
  }

  // A kick in the drop with no other kick within a 16th either side.
  PlanKick alone(List<PlanKick> ks, {int from = 0}) {
    for (var i = from + 1; i < ks.length - 1; i++) {
      if (ks[i].bar < 6) continue;
      if (ks[i].pos - ks[i - 1].pos >= 0.5 &&
          ks[i + 1].pos - ks[i].pos >= 0.5) {
        return ks[i];
      }
    }
    throw StateError('no lone kick');
  }

  testWidgets('a click selects a kick and plays it; K, X, C, Delete', (
    t,
  ) async {
    final tl = await pump(t);
    final k = alone(kicksNow());
    await t.tapAt(at(tl, k));
    await t.pump();
    expect(preview.heard, [k.hit.t]);
    expect(player.hits, [96]);
    expect(find.textContaining('bar ${k.bar + 1}, beat'), findsWidgets);

    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.pump();
    expect(z.edits!.kicks.at(k.tick)!.mark, KickMark.keep);
    expect(z.edits!.kicks.at(k.tick)!.locked, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.keyX);
    await t.pump();
    expect(z.edits!.kicks.at(k.tick)!.mark, KickMark.bad);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.pump();
    expect(z.edits!.kicks.at(k.tick), isNull);
    // The Keep button does what K does.
    await t.tap(find.byKey(const ValueKey('zaag-kick-keep')));
    await t.pump();
    expect(z.edits!.kicks.at(k.tick)!.mark, KickMark.keep);

    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(z.edits!.kicks.at(k.tick)!.deleted, isTrue);
    expect(kicksNow().any((x) => x.tick == k.tick), isFalse);
    // Ctrl+Z brings it back.
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(kicksNow().any((x) => x.tick == k.tick), isTrue);
    await done(t);
  });

  testWidgets('a double-click in the kicks row adds a kept kick', (t) async {
    final tl = await pump(t, width: 3000);
    final ks = kicksNow();
    final k = alone(ks);
    // A 16th after a lone kick: free.
    final pos = k.pos + 0.25;
    final p = Offset(
      tl.left + kickTimeOf(a, pos) / a.duration * tl.width,
      tl.top + TimelineLanes.kickRoot,
    );
    await t.tapAt(p);
    await t.pump(const Duration(milliseconds: 100));
    await t.tapAt(p);
    await t.pump();
    final e = z.edits!.kicks.at(tickOf(pos))!;
    expect(e.added, isTrue);
    expect(e.mark, KickMark.keep);
    expect(kicksNow().length, ks.length + 1);
    expect(preview.heard, isNotEmpty); // the new kick is heard
    await done(t);
  });

  testWidgets('drag a kick: a 16th later and two semitones up', (t) async {
    final tl = await pump(t);
    final ks = kicksNow();
    final k = alone(ks);
    final pxPerSec = tl.width / a.duration;
    final sixteenth = pxPerSec * a.beatSec / 4;
    await t.dragFrom(
      at(tl, k),
      Offset(sixteenth, -2 * TimelineLanes.semiPx),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    final to = tickOf(k.pos + 0.25);
    final e = z.edits!.kicks.at(to)!;
    expect(e.from, k.pos);
    expect(e.semi, 2);
    expect(e.mark, KickMark.keep);
    final now = kicksNow();
    expect(now.any((x) => x.tick == k.tick), isFalse);
    expect(now.singleWhere((x) => x.tick == to).hit.shift, 2);
    // No click came with the drag's release; the moved kick is heard.
    expect(preview.heard.length, 1);
    await done(t);
  });

  testWidgets('drag a box over kicks: they are selected', (t) async {
    final tl = await pump(t);
    final ks = kicksNow();
    final k = alone(ks);
    final start = Offset(at(tl, k).dx - 2, tl.top + TimelineLanes.kicksTop + 2);
    await t.dragFrom(
      start,
      Offset(
        tl.width / a.duration * 4 * a.beatSec,
        TimelineLanes.kicksBottom - TimelineLanes.kicksTop - 4,
      ),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    expect(find.textContaining('kicks selected'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.keyX);
    await t.pump();
    final bad = z.edits!.kicks.hits.values.where((e) => e.mark == KickMark.bad);
    expect(bad.length, greaterThan(1));
    expect(bad.any((e) => e.tick == k.tick), isTrue);
    await done(t);
  });

  testWidgets('the volume slider sets the editor\'s level and keeps it', (
    t,
  ) async {
    await pump(t);
    final slider = find.byKey(const ValueKey('zaag-volume'));
    expect(slider, findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    final r = t.getRect(slider);
    await t.dragFrom(
      r.centerRight - const Offset(4, 0),
      Offset(-r.width * 0.6, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    expect(player.volume, lessThan(0.8));
    expect(player.volume, greaterThan(0));
    expect(z.editorVolume, closeTo(player.volume, 0.011));
    expect(find.text('100%'), findsNothing);
    final saved = File(z.settingsPath).readAsStringSync();
    expect(saved, contains('"editorVolume"'));
    // Read back as the next session would.
    final v = z.editorVolume;
    z.editorVolume = 1;
    z.load(force: true);
    expect(z.editorVolume, closeTo(v, 1e-9));
    await done(t);
  });

  testWidgets('Regenerate section is one Undo step; kept kicks stay', (
    t,
  ) async {
    final tl = await pump(t);
    final k = alone(kicksNow());
    await t.tapAt(at(tl, k));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.pump();
    final kept = z.edits!.toJson().toString();
    await t.tap(find.byKey(const ValueKey('zaag-regen-section')));
    await t.pump();
    expect(z.edits!.kicks.owned, isNotEmpty);
    expect(z.edits!.kicks.at(k.tick)!.locked, isTrue);
    expect(find.textContaining('new kicks'), findsOneWidget);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(z.edits!.toJson().toString(), kept);
    await done(t);
  });

  testWidgets('drag a kick\'s right end, Shift+arrows: a long kick', (t) async {
    final tl = await pump(t);
    final ks = kicksNow();
    final k = ks.firstWhere((k) => (k.pos - 36).abs() < 0.01); // bar 10's 1
    final beatPx = tl.width / a.duration * a.beatSec;
    await t.tapAt(at(tl, k));
    await t.pump();
    // Just past its bar is its end: 3 beats and a bit, to the 16th grid.
    await t.dragFrom(
      at(tl, k) + const Offset(5, 0),
      Offset(3.06 * beatPx, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    var e = z.edits!.kicks.at(k.tick)!;
    expect(e.snap!.hold!.beats, 3);
    expect(e.mark, KickMark.keep);
    expect(preview.heard, hasLength(2)); // the click, then the new length
    expect(find.textContaining('long, 3 beats'), findsWidgets);
    // Drawn as long as it rings, and a click anywhere on it takes it.
    var now = kicksNow();
    expect(
      now.where((x) => x.pos > k.pos + 0.01 && x.pos < k.pos + 2.9),
      isEmpty,
    );
    final c = ZaagEditorController(z);
    final g = TimelineGeometry(tl.width / a.duration, c.starts, a.duration);
    final r = kickRect(c, g, c.kickAt(k.tick)!);
    expect(r.width, closeTo(3 * beatPx, 8));
    final first = kickRect(c, g, c.kicks.first);
    expect(first.width, lessThan(10));
    c.dispose();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.textContaining('Click one kick in its row'), findsWidgets);
    await t.tapAt(at(tl, k) + Offset(1.8 * beatPx, 0));
    await t.pump();
    expect(find.textContaining('long, 3 beats'), findsWidgets);

    // Its drawn end drags it shorter again.
    await t.dragFrom(
      at(tl, k) + Offset(3 * beatPx - 2, 0),
      Offset(-beatPx, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    expect(z.edits!.kicks.at(k.tick)!.snap!.hold!.beats, 2);

    Future<void> shift(LogicalKeyboardKey key) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(key);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
    }

    await shift(LogicalKeyboardKey.arrowRight);
    expect(z.edits!.kicks.at(k.tick)!.snap!.hold!.beats, 2.25);
    await shift(LogicalKeyboardKey.arrowLeft);
    await shift(LogicalKeyboardKey.arrowLeft);
    expect(z.edits!.kicks.at(k.tick)!.snap!.hold!.beats, 1.75);
    await t.tap(find.byKey(const ValueKey('zaag-kick-longer')));
    await t.pump();
    expect(z.edits!.kicks.at(k.tick)!.snap!.hold!.beats, 2);

    // One Undo step each: back to the planner's own kicks.
    for (var i = 0; i < 6; i++) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
    }
    expect(z.edits!.kicks.isEmpty, isTrue);
    now = kicksNow();
    expect(now.map((x) => x.tick), ks.map((x) => x.tick));
    await done(t);
  });
  testWidgets('kick length the easy ways: [ ], the length menu, Shift+drag', (
    t,
  ) async {
    final tl = await pump(t);
    final k = kicksNow().firstWhere((k) => (k.pos - 36).abs() < 0.01);
    final beatPx = tl.width / a.duration * a.beatSec;
    double beats() => z.edits!.kicks.at(k.tick)!.snap!.hold!.beats;
    await t.tapAt(at(tl, k));
    await t.pump();
    // The menu: one click for a whole bar.
    await t.tap(find.byKey(const ValueKey('zaag-kick-length')));
    await t.pumpAndSettle();
    await t.tap(find.text('1 bar').last);
    await t.pumpAndSettle();
    expect(beats(), 4);
    expect(find.textContaining('Length: 4 beats'), findsOneWidget);
    // The bracket keys: a 16th each.
    await t.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
    await t.pump();
    expect(beats(), 3.75);
    await t.sendKeyEvent(LogicalKeyboardKey.bracketRight);
    await t.sendKeyEvent(LogicalKeyboardKey.bracketRight);
    await t.pump();
    expect(beats(), 4.25);
    // Shift: a drag anywhere on the kick changes its length.
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.dragFrom(
      at(tl, k) + Offset(1.5 * beatPx, 0),
      Offset(-2.25 * beatPx, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(beats(), 2);
    // Its end has a big grab area: a third of the bar and the handle
    // past it.
    await t.dragFrom(
      at(tl, k) + Offset(2 * beatPx - 0.3 * 2 * beatPx, 6),
      Offset(beatPx, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    expect(beats(), 3);
    await t.dragFrom(
      at(tl, k) + Offset(3 * beatPx + 8, -7),
      Offset(-beatPx, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    expect(beats(), 2);
    // Up to the next kick.
    await t.tap(find.byKey(const ValueKey('zaag-kick-length')));
    await t.pumpAndSettle();
    await t.tap(find.text('Up to the next kick').last);
    await t.pumpAndSettle();
    final now = kicksNow();
    final me = now.firstWhere((x) => x.tick == k.tick);
    final next = now[now.indexOf(me) + 1];
    expect(beats(), closeTo(next.pos - me.pos, 0.26));
    expect(t.takeException(), isNull);
    await done(t);
  });

  testWidgets('a picked kick\'s tools; the Simple view and back', (t) async {
    addTearDown(() => z.editorEasy = false);
    final tl = await pump(t);
    expect(z.editorEasy, isFalse);
    final k = kicksNow().firstWhere((k) => (k.pos - 36).abs() < 0.01);
    await t.tapAt(at(tl, k));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('zaag-kick-longer')));
    await t.tap(find.byKey(const ValueKey('zaag-kick-longer')));
    await t.pump();
    expect(z.edits!.kicks.at(k.tick)!.snap!.hold, isNotNull);
    await t.tap(find.text('Delete'));
    await t.pump();
    expect(kicksNow().where((x) => x.tick == k.tick), isEmpty);
    // Simple: a tile for everything there is to change and three big buttons, no rows of kicks.
    await t.tap(find.byKey(const ValueKey('zaag-mode-easy')));
    await t.pump();
    expect(z.editorEasy, isTrue);
    for (final tab in SimpleTab.values) {
      expect(find.byKey(ValueKey('zaag-tab-${tab.name}')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('zaag-timeline')), findsNothing);
    expect(find.byKey(const ValueKey('zaag-regen-section')), findsNothing);
    // The Studio brings everything back.
    await t.tap(find.byKey(const ValueKey('zaag-mode-advanced')));
    await t.pump();
    expect(z.editorEasy, isFalse);
    expect(find.byKey(const ValueKey('zaag-regen-section')), findsOneWidget);
    expect(t.takeException(), isNull);
    await done(t);
  });
  testWidgets('Louder and Quieter: a picked kick, 2 dB a press', (t) async {
    final tl = await pump(t);
    final k = kicksNow().firstWhere((k) => (k.pos - 36).abs() < 0.01);
    final was = k.hit.gain;
    await t.tapAt(at(tl, k));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('zaag-kick-louder')));
    await t.pump();
    double gain() => kicksNow().firstWhere((x) => x.tick == k.tick).hit.gain;
    expect(20 * math.log(gain() / was) / math.ln10, closeTo(2, 0.01));
    expect(z.edits!.kicks.at(k.tick)!.mark, KickMark.keep);
    await t.tap(find.byKey(const ValueKey('zaag-kick-quieter')));
    await t.tap(find.byKey(const ValueKey('zaag-kick-quieter')));
    await t.pump();
    expect(20 * math.log(gain() / was) / math.ln10, closeTo(-2, 0.01));
    // Never past twice its level.
    for (var i = 0; i < 12; i++) {
      await t.tap(find.byKey(const ValueKey('zaag-kick-louder')));
    }
    await t.pump();
    expect(gain(), lessThanOrEqualTo(2.0));
    expect(t.takeException(), isNull);
    await done(t);
  });
  testWidgets('a long kick\'s fade out: picked per kick, removed in one '
      'press; the song\'s ending', (t) async {
    final was = z.options.ending;
    addTearDown(() => z.options.ending = was);
    final tl = await pump(t);
    final k = kicksNow().firstWhere((k) => (k.pos - 36).abs() < 0.01);
    await t.tapAt(at(tl, k));
    await t.pump();
    expect(find.byKey(const ValueKey('zaag-kick-end')), findsNothing);
    await t.tap(find.byKey(const ValueKey('zaag-kick-length')));
    await t.pumpAndSettle();
    await t.tap(find.text('1 bar').last);
    await t.pumpAndSettle();
    HoldEnd end() => z.edits!.kicks.at(k.tick)!.snap!.hold!.end;
    await t.tap(find.byKey(const ValueKey('zaag-kick-end')));
    await t.pumpAndSettle();
    await t.tap(find.text('Fades out').last);
    await t.pumpAndSettle();
    expect(end(), HoldEnd.fade);
    expect(find.textContaining('Remove fade outs ('), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('zaag-quick-nofade')));
    await t.pump();
    expect(end(), HoldEnd.cut);
    expect(find.text('No fade outs'), findsOneWidget);
    // The ending: no cut at the end of the song.
    await t.tap(find.byKey(const ValueKey('zaag-track-extra')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('zaag-quick-ending')));
    await t.pumpAndSettle();
    await t.tap(find.text('Cut, one last kick').last);
    await t.pumpAndSettle();
    // (This edit's own; the settings stay for the next new one.)
    expect(z.edits!.ending, Ending.lastKick);
    expect(z.options.ending, was);
    expect(find.text('Cut, one last kick'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('zaag-quick-ending')));
    await t.pumpAndSettle();
    await t.tap(find.text('Play out (no cut)').last);
    await t.pumpAndSettle();
    expect(z.edits!.ending ?? z.options.ending, Ending.natural);
    expect(t.takeException(), isNull);
    await done(t);
  });
  testWidgets('Chop: a picked long kick into pieces, one Undo back', (t) async {
    final tl = await pump(t);
    final before = kicksNow().length;
    final k = kicksNow().firstWhere((k) => (k.pos - 36).abs() < 0.01);
    await t.tapAt(at(tl, k));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('zaag-kick-length')));
    await t.pumpAndSettle();
    await t.tap(find.text('1 bar').last);
    await t.pumpAndSettle();
    final long = kicksNow();
    expect(find.text('Chop this kick'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('zaag-quick-chop')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('On every beat').last);
    await t.pumpAndSettle();
    final now = kicksNow();
    // Four pieces of a beat on the kick's own note, all kept.
    final pieces = [
      for (final x in now)
        if (x.pos >= k.pos - 0.01 && x.pos < k.pos + 3.99) x,
    ];
    expect(pieces.map((x) => x.pos - k.pos), [0, 1, 2, 3]);
    for (final x in pieces) {
      expect(
        x.hit.step + x.hit.rise + x.hit.shift,
        pieces.first.hit.step + pieces.first.hit.rise + pieces.first.hit.shift,
      );
      expect(x.hit.maxLen, closeTo(a.beatSec, 0.02));
      expect(z.edits!.kicks.at(x.tick)!.mark, KickMark.keep);
    }
    expect(now.length, long.length + 3);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(kicksNow().length, long.length);
    expect(before, greaterThan(0));
    expect(t.takeException(), isNull);
    await done(t);
  });
  testWidgets('the handle at a kick\'s start: shorter or longer from the '
      'front, its end stays', (t) async {
    final tl = await pump(t);
    final k = kicksNow().firstWhere((k) => (k.pos - 36).abs() < 0.01);
    final beatPx = tl.width / a.duration * a.beatSec;
    await t.tapAt(at(tl, k));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('zaag-kick-length')));
    await t.pumpAndSettle();
    await t.tap(find.text('1 bar').last);
    await t.pumpAndSettle();
    PlanKick long() => kicksNow().firstWhere(
      (x) => x.hit.hold != null && x.pos > 33 && x.pos < 39,
    );
    expect(long().pos, 36);
    // A beat later: 3 beats left, ending where it did.
    await t.dragFrom(
      at(tl, k) + const Offset(-7, 0),
      Offset(beatPx, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    expect(long().pos, 37);
    expect(long().hit.hold!.beats, 3);
    // Two beats earlier: 5 beats, the kicks under its new front gone.
    final now = long();
    await t.dragFrom(
      at(tl, now) + const Offset(-7, 0),
      Offset(-2 * beatPx, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    expect(long().pos, 35);
    expect(long().hit.hold!.beats, 5);
    expect(kicksNow().where((x) => x.pos > 35.01 && x.pos < 39.99), isEmpty);
    expect(z.edits!.kicks.at(long().tick)!.mark, KickMark.keep);
    expect(t.takeException(), isNull);
    await done(t);
  });
  testWidgets('hold a kick and scroll: its effect steps on; the Effect '
      'menu', (t) async {
    final tl = await pump(t);
    final k = kicksNow().firstWhere(
      (k) =>
          k.bar >= 6 &&
          k.hit.hp == 0 &&
          k.hit.lp == 0 &&
          k.hit.skip == 0 &&
          k.hit.hold == null,
    );
    PlanKick now() => kicksNow().firstWhere((x) => x.tick == k.tick);
    Future<void> scroll(double dy) async {
      await t.sendEventToBinding(
        PointerScrollEvent(
          position: at(tl, k),
          scrollDelta: Offset(0, dy),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await t.pump();
    }

    // Not picked: held down, the wheel leaves it alone (and Alt+wheel too).
    var g = await t.startGesture(at(tl, k), kind: PointerDeviceKind.mouse);
    await t.pump();
    await scroll(-100);
    expect(now().hit.lp, 0);
    expect(z.edits?.kicks.at(k.tick), isNull);
    await g.up();
    await t.pump(const Duration(milliseconds: 500));
    // (The release picked it: let go of it with a click on an empty spot.)
    final next = kicksNow().firstWhere((x) => x.hit.t > k.hit.t);
    final empty = Offset((at(tl, k).dx + at(tl, next).dx) / 2, at(tl, k).dy);
    await t.tapAt(empty);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('bar ${k.bar + 1}, beat'), findsNothing);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await scroll(-100);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(now().hit.maxLen, k.hit.maxLen);
    expect(z.edits?.kicks.at(k.tick), isNull);

    // Picked: held down, the wheel steps its effect.
    await t.tapAt(at(tl, k));
    await t.pump(const Duration(milliseconds: 500));
    g = await t.startGesture(at(tl, k), kind: PointerDeviceKind.mouse);
    await t.pump();

    // Up: the next effect. Down: back, and round to the last one.
    await scroll(-100);
    expect(now().hit.lp, 1400);
    expect(z.edits!.kicks.at(k.tick)!.mark, KickMark.keep);
    await scroll(-100);
    expect(now().hit.lp, 600);
    await scroll(100);
    await scroll(100);
    expect(now().hit.lp, 0);
    await scroll(100);
    expect(now().hit.skip, closeTo(0.035, 1e-9));
    await g.up();
    await t.pump();
    // It stays picked, with its effect, after the button is let go.
    expect(find.textContaining('Effect: Soft start'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('zaag-kick-fx')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Muffled').last);
    await t.pumpAndSettle();
    expect(now().hit.lp, 600);
    expect(now().hit.skip, 0);
    expect(t.takeException(), isNull);
    await done(t);
  });
  testWidgets('Sound profile: another kind of kick for the whole song, '
      'and back', (t) async {
    await pump(t);
    Set<KickKind?> sounds() => {for (final b in z.edits!.parts.values) b.sound};
    Future<void> pick(String what) async {
      await t.tap(find.byKey(const ValueKey('zaag-quick-profile')));
      await t.pumpAndSettle();
      await t.tap(find.text('Whole song').last);
      await t.pumpAndSettle();
      await t.tap(find.text(what).last);
      await t.pumpAndSettle();
    }

    await pick('Hardstyle');
    expect(sounds(), contains(KickKind.hardstyle));
    expect(editSoundKinds(z.edits), {KickKind.hardstyle});
    // Saved with the edit and read back.
    final back = ZaagEdits.fromJson(z.edits!.toJson());
    expect(editSoundKinds(back), {KickKind.hardstyle});
    await pick("The style's own");
    expect(editSoundKinds(z.edits), isEmpty);
    expect(t.takeException(), isNull);
    await done(t);
  });
}
