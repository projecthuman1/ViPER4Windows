// The Studio of the Zaagify editor by hand: its tools on the rows and in the
// big notes, what each track shows, the volume line, and the editor's own
// window (as far as it goes without one: over the main window).
import 'dart:io';
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/pages/zaag_editor_widgets.dart';
import 'package:viper4windows/pages/zaag_editor_window.dart';
import 'package:viper4windows/pages/zaag_note_roll.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_piano.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';

import 'zaag_plan_checks.dart';

const _bpm = 150.0, _beat = 60 / _bpm;

/// 4 quiet, 16 loud, 4 quiet bars.
Analysis _song() {
  final barDb = [
    ...List.filled(4, -30.0),
    ...List.filled(16, -12.0),
    ...List.filled(4, -30.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * _beat];
  return Analysis(
    bpm: _bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
}

class _Player extends ZaagPlayer {
  final hits = <Float32List>[];
  @override
  bool get ready => false;
  @override
  bool get loading => false;
  @override
  bool get playing => false;
  @override
  double get position => 0;
  @override
  double get duration => 1000;
  @override
  Future<void> playHit(Float32List pcm) async => hits.add(pcm);
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(double seconds) async {}
  @override
  Future<void> stop() async {}
}

void main() {
  final a = _song();
  final z = ZaagService.instance;
  late _Player player;
  final notes = [
    for (var i = 0; i < 4; i++)
      RemixHit((24 + 8.0 * i) * _beat, 2 * _beat, RemixKind.lead, midi: 69),
  ];

  setUp(() {
    // Never the real settings.
    final tmp = zaagTempDir('zaag_studio_view_');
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
      ..editorEasy = false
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
        envelope: List.filled(800, -20.0),
        remix: {
          'notes': [for (final n in notes) n.toJson()],
          'rms': 0.1,
          'cents': 0.0,
        },
      );
    player = _Player();
  });
  tearDown(() {
    z
      ..result = null
      ..edits = null
      ..editorEasy = true;
  });

  Finder by(String k) => find.byKey(ValueKey(k));

  Future<void> show(WidgetTester t, Widget child, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(FluentApp(theme: FluentThemeData.dark(), home: child));
    await t.pump();
  }

  Future<Rect> pump(WidgetTester t) async {
    await show(
      t,
      ScaffoldPage.scrollable(
        children: [ZaagEditor(service: z, player: player)],
      ),
      const Size(2900, 1800),
    );
    return t.getRect(by('zaag-timeline'));
  }

  Future<void> done(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(by(key));
    await t.pump();
  }

  List<PlanKick> kicks() {
    final c = ZaagEditorController(z);
    final r = c.kicks.toList();
    c.dispose();
    return r;
  }

  Offset at(Rect tl, PlanKick k) => Offset(
    tl.left + k.hit.t / a.duration * tl.width,
    tl.top + TimelineLanes.kickY(k.at),
  );

  testWidgets('each track shows its own settings, and only those', (t) async {
    await pump(t);
    const only = {
      'parts': 'What happens here',
      'vocals': 'zaag-quick-vocals-louder',
      'song': 'zaag-quick-pump',
      'melody': 'zaag-melody-sound',
      'kicks': 'zaag-quick-louder',
      'extra': 'zaag-quick-ending',
    };
    for (final (i, track) in only.keys.indexed) {
      await tap(t, 'zaag-track-$track');
      for (final (j, key) in only.values.indexed) {
        if (j == 0) continue;
        expect(by(key), i == j ? findsOneWidget : findsNothing, reason: track);
      }
    }
    // A click on a part keeps the track that is open.
    await tap(t, 'zaag-track-vocals');
    final tl = t.getRect(by('zaag-timeline'));
    await t.tapAt(Offset(tl.right - 9, tl.top + TimelineLanes.partsTop + 9));
    await t.pump();
    expect(by('zaag-quick-louder'), findsNothing);
    // A click in a track's row opens it.
    await t.tapAt(
      Offset(tl.left + tl.width / 2, tl.top + TimelineLanes.extraTop + 9),
    );
    await t.pump();
    expect(by('zaag-quick-ending'), findsOneWidget);
    await done(t);
  });

  testWidgets('the singing on its own: why not, where it cannot be', (t) async {
    addTearDown(() => z.stemsExe = z.stemsModel = null);
    final settings = z.settingsPath;
    const missing = 'Needs the Studio cleaning model',
        two = 'remix of two songs';
    z.stemsExe = z.stemsModel = '$settings.not-there';
    await pump(t);
    await tap(t, 'zaag-track-vocals');
    expect(find.textContaining(missing), findsOneWidget);
    expect(find.textContaining('Then you can mute'), findsNothing);
    // Its helper and model are there: what it is good for.
    final there = File('$settings.there')..writeAsStringSync('x');
    z.stemsExe = z.stemsModel = there.path;
    expect(z.splitWhyNot, isNull);
    await tap(t, 'zaag-track-kicks');
    await tap(t, 'zaag-track-vocals');
    expect(find.textContaining('Then you can mute'), findsOneWidget);
    expect(find.textContaining(missing), findsNothing);
    // Two songs in one: another reason, model or not.
    final r = z.result!;
    z.result = ZaagResult(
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
      melodyBase: {'two': true},
    );
    expect(z.splitWhyNot, contains(two));
    z.result = r;
    await done(t);
  });

  testWidgets('the tools on the row of kicks', (t) async {
    final tl = await pump(t);
    final was = kicks();
    final k = was.firstWhere((k) => (k.pos - 36).abs() < 0.01);
    // Listen: heard, nothing picked or changed.
    await tap(t, 'zaag-tool-hear');
    await t.tapAt(at(tl, k));
    await t.pump();
    expect(z.edits?.kicks.isEmpty ?? true, isTrue);
    expect(by('zaag-kick-info'), findsNothing);
    // Erase: gone, one Undo back.
    await tap(t, 'zaag-tool-erase');
    await t.tapAt(at(tl, k));
    await t.pump();
    expect(kicks().any((x) => x.tick == k.tick), isFalse);
    await tap(t, 'zaag-undo');
    expect(kicks().length, was.length);
    // Stretch: a drag from anywhere on it makes it longer.
    final beat = tl.width / a.duration * _beat;
    await tap(t, 'zaag-tool-stretch');
    await t.dragFrom(
      at(tl, k) + const Offset(2, 0),
      Offset(4 * beat, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    final long = kicks().firstWhere((x) => x.tick == k.tick);
    expect(long.hit.hold!.beats, greaterThanOrEqualTo(3));
    // Cut: two kicks, the second from where it was clicked.
    await tap(t, 'zaag-tool-cut');
    await t.tapAt(at(tl, long) + Offset(2 * beat, 0));
    await t.pump();
    expect(
      kicks().where((x) => x.pos > 35.9 && x.pos < 38.6).map((x) => x.pos),
      [36, 38],
    );
    // Draw: one click on an empty spot is a new kick.
    final n = kicks().length;
    await tap(t, 'zaag-tool-draw');
    final free = Offset(
      tl.left + 36.75 * beat,
      tl.top + TimelineLanes.kicksBottom - 12,
    );
    await t.tapAt(free);
    await t.pump();
    expect(kicks().length, n + 1);
    // Pick: a click on an empty spot lets go of everything again.
    await tap(t, 'zaag-tool-pick');
    await t.tapAt(free + const Offset(0, -70));
    await t.pump();
    expect(kicks().length, n + 1);
    expect(by('zaag-kick-info'), findsNothing);
    await done(t);
  });

  testWidgets('song parts: cut one, drag one, take it back', (t) async {
    final tl = await pump(t);
    List<(int, int)> parts() {
      final c = ZaagEditorController(z);
      final r = [for (final p in c.parts) (p.from, p.to)];
      c.dispose();
      return r;
    }

    final was = parts();
    expect(was, [(0, 1), (1, 5), (5, 6)]);
    final block = tl.width / 6, y = tl.top + TimelineLanes.partsTop + 12;
    await tap(t, 'zaag-tool-cut');
    await t.tapAt(Offset(tl.left + 3.1 * block, y));
    await t.pump();
    expect(parts(), [(0, 1), (1, 3), (3, 5), (5, 6)]);
    // The break at the start dragged behind the first drop.
    await tap(t, 'zaag-tool-pick');
    await t.tapAt(Offset(tl.left + .5 * block, y));
    await t.pump();
    final g = await t.startGesture(
      Offset(tl.left + .5 * block, y),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 5; i++) {
      await g.moveBy(Offset(.45 * block, 0));
      await t.pump();
    }
    await g.up();
    await t.pump();
    expect(parts(), [(0, 2), (2, 3), (3, 5), (5, 6)]);
    await tap(t, 'zaag-undo');
    await tap(t, 'zaag-undo');
    expect(parts(), was);
    await done(t);
  });

  testWidgets('the mixer: volume, mute, hear only one, all as it was', (
    t,
  ) async {
    await pump(t);
    TrackMix of(MixTrack m) => z.edits?.mix.of(m) ?? TrackMix.plain;
    await tap(t, 'zaag-dock-mixer');
    // Not split: the song and its singing have one volume.
    expect(by('zaag-mixer-vocals'), findsNothing);
    expect(find.text('Music'), findsNothing);
    expect(find.text('Song'), findsWidgets);
    // A drag down is quieter, and one Undo step.
    await t.drag(by('zaag-mixer-kicks'), const Offset(0, 30));
    await t.pump();
    final low = of(MixTrack.kicks).db;
    expect(low, lessThan(0));
    expect(of(MixTrack.song).isPlain, isTrue);
    await tap(t, 'zaag-undo');
    expect(of(MixTrack.kicks).db, 0);
    await t.tap(by('zaag-redo'));
    await t.pump();
    expect(of(MixTrack.kicks).db, low);
    // M is in the song, S only for listening.
    await tap(t, 'zaag-mute-song');
    expect(of(MixTrack.song).mute, isTrue);
    final json = z.edits!.toJson().toString();
    await tap(t, 'zaag-mixer-solo-melody');
    await tap(t, 'zaag-mixer-solo-melody');
    expect(z.edits!.toJson().toString(), json);
    // A volume line: a point at the very bottom is silence.
    await tap(t, 'zaag-dock-curve');
    await tap(t, 'zaag-curve-kicks');
    final r = t.getRect(by('zaag-curve'));
    await t.tapAt(r.bottomLeft + const Offset(300, -1));
    await t.pump();
    expect(of(MixTrack.kicks).curve.single.$2, kCurveSilentDb);
    await tap(t, 'zaag-dock-mixer');
    await tap(t, 'zaag-mix-reset');
    expect(z.edits?.mix.isEmpty ?? true, isTrue);
    await done(t);
  });

  group('the big notes', () {
    /// Where a note is in the notes of [from]..[to) beats.
    late Rect roll;
    late ZaagEditorController c;

    Future<void> only(
      WidgetTester t,
      EditTool tool, {
      bool melody = true,
    }) async {
      await show(
        t,
        Center(
          child: SizedBox(
            width: 1322, // 1280 for 64 beats: 20 a beat
            height: 400,
            child: ListenableBuilder(
              listenable: c,
              builder: (_, _) => NoteRoll(
                c: c,
                melody: melody,
                from: 1,
                to: 5,
                tool: tool,
                snap: .5,
                playhead: ValueNotifier(0),
                onHearKick: (_) {},
                onHearNote: (_) {},
                onSeek: (_) {},
              ),
            ),
          ),
        ),
        const Size(1400, 600),
      );
      roll = t.getRect(find.byType(NoteRoll));
    }

    double x(double beat) => roll.left + NoteRoll.names + (beat - 16) * 20;

    /// The y of the first melody note (they are all on one).
    double y() => roll.top + _rowOf(roll, 69);

    setUp(() {
      c = ZaagEditorController(z);
    });
    tearDown(() => c.dispose());

    testWidgets('melody: pick, drag, stretch, draw, erase', (t) async {
      await only(t, EditTool.pick);
      final first = c.melody.first;
      Offset on(double beat) => Offset(x(beat), y());
      // A drag: a beat later, two notes up.
      final row = _rowOf(roll, 68) - _rowOf(roll, 69);
      var g = await t.startGesture(on(24.5), kind: PointerDeviceKind.mouse);
      await g.moveBy(Offset(20, -2 * row));
      await g.up();
      await t.pump();
      final moved = c.noteOf(first.key)!;
      expect(moved.hit.t, closeTo(25 * _beat, 1e-6));
      expect(moved.hit.midi, 71);
      c.undo();
      expect(c.noteOf(first.key)!.hit.midi, 69);
      // Stretch: twice as long.
      await only(t, EditTool.stretch);
      g = await t.startGesture(on(24.5), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(40, 0));
      await g.up();
      await t.pump();
      expect(c.noteOf(first.key)!.hit.len, closeTo(4 * _beat, .02));
      // Draw: a note where it was clicked, on the grid.
      final n = c.melody.length;
      await only(t, EditTool.draw);
      await t.tapAt(on(29.7));
      await t.pump();
      expect(c.melody.length, n + 1);
      expect(
        c.melody.any((m) => (m.hit.t - 29.5 * _beat).abs() < 1e-6),
        isTrue,
      );
      // Erase: a drag over notes takes them all out, one Undo back.
      await only(t, EditTool.erase);
      int off() => c.melody.where((m) => m.off).length;
      final before = c.melody.length - off();
      g = await t.startGesture(on(32.5), kind: PointerDeviceKind.mouse);
      for (var i = 0; i < 9; i++) {
        await g.moveBy(const Offset(20, 0));
      }
      await g.up();
      await t.pump();
      expect(c.melody.length - off(), before - 2);
      c.undo();
      expect(c.melody.length - off(), before);
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('kicks: a box picks them, an empty spot lets go', (t) async {
      await only(t, EditTool.pick, melody: false);
      var g = await t.startGesture(
        Offset(x(20), roll.top + 20),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveTo(Offset(x(28), roll.bottom - 4));
      await g.up();
      await t.pump();
      final inBox = c.kicks.where((k) => k.pos > 20.5 && k.pos < 27.5);
      expect(inBox, isNotEmpty);
      expect(c.hitSel, containsAll(inBox.map((k) => k.tick)));
      await t.tapAt(Offset(x(60), roll.top + 24));
      await t.pump();
      expect(c.hitSel, isEmpty);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('the volume line: a point, dragged, and gone again', (t) async {
    var pts = <(double, double)>[];
    final said = <bool>[];
    await show(
      t,
      Center(
        child: SizedBox(
          width: 1000,
          height: 330, // 10 a dB
          child: StatefulBuilder(
            builder: (_, set) => CurveEditor(
              points: pts,
              beats: 100,
              color: TrackColors.kicks,
              marks: const [(0, 'Intro')],
              onChanged: (p, done) => set(() {
                pts = p;
                said.add(done);
              }),
            ),
          ),
        ),
      ),
      const Size(1200, 500),
    );
    final r = t.getRect(find.byType(CurveEditor));
    Offset at(double beat, double db) =>
        Offset(r.left + beat * 10, r.top + (9 - db) * 10);
    await t.tapAt(at(20, 0));
    await t.pump();
    expect(pts, [(20.0, 0.0)]);
    // Before it, and dragged down; it never passes its neighbour.
    final g = await t.startGesture(at(10, 0), kind: PointerDeviceKind.mouse);
    await g.moveTo(at(40, -12));
    await g.up();
    await t.pump();
    expect(pts.length, 2);
    expect(pts.first.$1, lessThan(20));
    expect(pts.first.$2, -12);
    expect(said.last, isTrue);
    expect(said.where((d) => !d), isNotEmpty); // (heard while it moves)
    await t.tapAt(at(20, 0), buttons: kSecondaryButton);
    await t.pump();
    expect(pts.length, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('its own window: the same editor goes there and back', (t) async {
    await show(
      t,
      Stack(
        children: [
          ScaffoldPage.scrollable(children: [ZaagEditorPlace(service: z)]),
          const Positioned.fill(child: ZaagEditorPanel()),
        ],
      ),
      const Size(1500, 1000),
    );
    final state = t.state(find.byType(ZaagEditor));
    await tap(t, 'zaag-tool-draw');
    await tap(t, 'zaag-window');
    await t.pump(const Duration(milliseconds: 300));
    expect(ZaagEditorWindow.window.isOpen, isTrue);
    expect(by('zaag-editor-away'), findsOneWidget);
    // The same one: the tool in hand is still in hand.
    expect(t.state(find.byType(ZaagEditor)), same(state));
    expect(t.widget<ToggleButton>(by('zaag-tool-draw')).checked, isTrue);
    expect(t.takeException(), isNull);
    for (final key in ['zaag-mode-easy', 'zaag-mode-advanced']) {
      await tap(t, key);
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull, reason: key);
    }
    await tap(t, 'zaag-window-close');
    await t.pump(const Duration(milliseconds: 300));
    expect(ZaagEditorWindow.window.isOpen, isFalse);
    expect(by('zaag-editor-away'), findsNothing);
    expect(t.state(find.byType(ZaagEditor)), same(state));
    await done(t);
  });

  test('where the window was is kept', () {
    z
      ..editorWindow = (x: 10, y: 20, w: 1500, h: 950)
      ..save();
    expect(File(z.settingsPath).readAsStringSync(), contains('editorWindow'));
    z.editorWindow = null;
    z.load(force: true);
    expect(z.editorWindow, (x: 10.0, y: 20.0, w: 1500.0, h: 950.0));
    z.editorWindow = null;
  });

  test('every row of the timeline belongs to a track', () {
    for (final t in StudioTrack.values) {
      final (top, bottom) = TimelineLanes.of(t);
      expect(bottom, greaterThan(top));
      expect(
        TimelineGeometry.laneAt((top + bottom) / 2),
        isNot(anyOf(TimelineLane.none, TimelineLane.ruler)),
      );
    }
    expect(ZaagEdits.empty('x', 3).isEmpty, isTrue);
  });
}

/// The middle of the row of [note] in notes that are all on 69: the 14 rows
/// around it, over the height of [roll].
double _rowOf(Rect roll, int note) => (76 - note + .5) * roll.height / 14;
