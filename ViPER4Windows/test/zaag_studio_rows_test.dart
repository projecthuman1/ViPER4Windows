// The Studio's rows for a beat, sounds and effects, and the same things as
// tiles in the Simple view: put in, moved, changed, taken out, and back with
// Undo.
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_piano.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_studio.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';

import 'zaag_plan_checks.dart';

const _bpm = 150.0, _beat = 60 / _bpm;

class _Player extends ZaagPlayer {
  @override
  bool get ready => false;
  @override
  bool get loading => false;
  @override
  bool get playing => true;
  @override
  double get position => 0;
  @override
  double get duration => 1000;
  @override
  Future<void> playHit(Float32List pcm) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(double seconds) async {}
  @override
  Future<void> stop() async {}
}

void main() {
  final z = ZaagService.instance;
  final barDb = [
    ...List.filled(8, -30.0),
    ...List.filled(16, -12.0),
    ...List.filled(8, -30.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * _beat];
  final a = Analysis(
    bpm: _bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );

  setUp(() {
    final tmp = zaagTempDir('zaag_studio_rows_');
    z
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin'
      ..options = ZaagOptions()
      ..styleMix = []
      ..edits = null
      ..editsNote = null
      ..error = null
      ..editorCollapsed = false
      ..editorPiano = PianoPrefs()
      ..result = ZaagResult(
        output: '${tmp.path}/Song (Zaag Edit).mp3',
        songBpm: _bpm,
        kickBpm: _bpm,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick 01',
        kickSemitones: 0,
        sections: 1,
        drops: 1,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        input: '${tmp.path}/Song.mp3',
        analysis: a.toJson(),
        options: z.options.toJson(),
        envelope: List.filled(1000, -20.0),
      );
  });
  tearDown(() {
    z
      ..result = null
      ..edits = null
      ..editorEasy = true;
  });

  Finder by(String k) => find.byKey(ValueKey(k));
  StudioEdits studio() => z.edits?.studio ?? StudioEdits.none;

  Future<void> show(WidgetTester t, {required bool easy, Size? size}) async {
    z.editorEasy = easy;
    t.view.physicalSize = size ?? const Size(1900, 1300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(
        theme: FluentThemeData.dark(),
        home: ZaagEditor(service: z, player: _Player(), window: true),
      ),
    );
    await t.pump();
    await t.pump();
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(by(key));
    await t.pumpAndSettle();
    await t.tap(by(key));
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> done(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 9));
  }

  /// Picks the drop on the row with the parts.
  Future<void> pickDrop(WidgetTester t) async {
    final tl = t.getRect(by('zaag-timeline'));
    await t.tapAt(
      Offset(tl.left + tl.width * .4, tl.top + TimelineLanes.partsTop + 12),
    );
    await t.pump();
  }

  testWidgets('an effect: put in, moved, pulled longer, only on one track, '
      'out with Delete, back with Undo', (t) async {
    await show(t, easy: false);
    await pickDrop(t);
    await tap(t, 'zaag-track-effects');
    await tap(t, 'zaag-put-underwater');
    var b = studio().blocks.single;
    expect((b.fx, b.from >= 32, b.to <= 96), (BlockFx.underwater, true, true));
    final px = t.getSize(by('zaag-timeline')).width / 128;
    final was = b;
    await t.drag(by('zaag-effect-0'), Offset(-8 * px, 0));
    await t.pump();
    b = studio().blocks.single;
    expect(b.from, closeTo(was.from - 8, .3));
    expect(b.to - b.from, closeTo(was.to - was.from, .01));
    final r = t.getRect(by('zaag-effect-0'));
    final g = await t.startGesture(r.centerRight - const Offset(2, 0));
    for (var i = 0; i < 8; i++) {
      await g.moveBy(Offset(-px, 0));
    }
    await g.up();
    await t.pump();
    expect(studio().blocks.single.to, lessThan(b.to - 4));
    expect(studio().blocks.single.from, b.from);
    // In and out with a sweep by itself; the switches say otherwise.
    expect(b.smoothIn, isTrue);
    await tap(t, 'zaag-effect-in');
    expect(studio().blocks.single.smoothIn, isFalse);
    await tap(t, 'zaag-effect-on');
    await t.pumpAndSettle();
    await t.tap(find.text('Only Kicks').last);
    await t.pumpAndSettle();
    expect(studio().blocks.single.on, MixTrack.kicks);
    expect(studio().blocks.single.smoothIn, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(studio().blocks, isEmpty);
    await t.tap(find.text('Undo'));
    await t.pump();
    expect(studio().blocks, hasLength(1));
    await done(t);
  });

  testWidgets('a sound, and the same one again', (t) async {
    await show(t, easy: false);
    await pickDrop(t);
    await tap(t, 'zaag-track-sounds');
    await tap(t, 'zaag-put-impact');
    expect(studio().clips.single.at, closeTo(32, .01));
    await tap(t, 'zaag-sound-back');
    expect(studio().clips.single.back, isTrue);
    await tap(t, 'zaag-clip-double');
    expect(studio().clips, hasLength(2));
    await tap(t, 'zaag-tool-erase');
    await tap(t, 'zaag-sound-0');
    expect(studio().clips, hasLength(1));
    await done(t);
  });

  testWidgets('the beat maker and a track\'s knobs', (t) async {
    await show(t, easy: false);
    await pickDrop(t);
    await tap(t, 'zaag-dock-beat');
    final grid = t.getRect(by('zaag-beat-grid'));
    await t.tapAt(Offset(grid.right - 20, grid.top + 6));
    await t.pump();
    final l = studio().loops.single;
    expect((l.from, l.to), (32.0, 96.0));
    expect(l.plays(BeatVoice.clap, 15), isTrue);
    await tap(t, 'zaag-beat-clear');
    expect(studio().loops, isEmpty);
    await tap(t, 'zaag-dock-mixer');
    await tap(t, 'zaag-strip-song');
    await t.drag(by('zaag-knob-drive'), const Offset(0, -40));
    await t.pump();
    expect(studio().fxOf(MixTrack.song).of(FxKnob.drive), greaterThan(.1));
    expect(studio().fxOf(MixTrack.kicks).isPlain, isTrue);
    await done(t);
  });

  testWidgets('Simple: a tile puts it in, the same tile takes it out', (
    t,
  ) async {
    await show(t, easy: true);
    await tap(t, 'zaag-block-1');
    await tap(t, 'zaag-tab-effects');
    await tap(t, 'zaag-tile-echo');
    expect(studio().blocks.single.fx, BlockFx.echo);
    await tap(t, 'zaag-tile-echo');
    expect(studio().blocks, isEmpty);
    await tap(t, 'zaag-tab-sounds');
    await tap(t, 'zaag-tile-crash');
    expect(studio().clips, hasLength(1));
    await tap(t, 'zaag-tab-beat');
    await tap(t, 'zaag-beat-claps');
    expect(studio().loops, hasLength(1));
    await tap(t, 'zaag-beat-none');
    expect(studio().loops, isEmpty);
    await done(t);
  });

  for (final easy in [true, false]) {
    testWidgets('a small window: ${easy ? 'Simple' : 'Studio'}', (t) async {
      await show(t, easy: easy, size: const Size(1280, 900));
      for (final k
          in easy
              ? [for (final s in SimpleTab.values) 'zaag-tab-${s.name}']
              : ['zaag-dock-beat', 'zaag-dock-mixer', 'zaag-dock-curve']) {
        await tap(t, k);
        expect(t.takeException(), isNull, reason: k);
      }
      await done(t);
    });
  }
}
