// The Melody row in the Zaagify editor: it shows for an edit with remix
// parts, a click picks and plays a note, the buttons change it, a
// double-click on an empty spot adds one.
import 'dart:io';
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/pages/zaag_melody_lane.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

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

// Two notes a few seconds apart.
const _notes = [
  RemixHit(26.0, 0.16, RemixKind.dembow, midi: 60, bar: 16),
  RemixHit(40.0, 0.16, RemixKind.dembow, midi: 67, bar: 25),
];

/// A player that only counts the single notes it is asked to play.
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
  late Directory tmp;
  late ZaagService z;
  late _Player player;
  ZaagResult result({bool remix = true}) => ZaagResult(
    output: '${tmp.path}/Song (Zaag Edit).mp3',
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
    input: '${tmp.path}/Song.mp3',
    analysis: a.toJson(),
    options: ZaagOptions().toJson(),
    envelope: List.filled(400, -20.0),
    remix: remix
        ? {
            'notes': [for (final h in _notes) h.toJson()],
            'rms': 0.1,
            'cents': 0.0,
          }
        : null,
  );
  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_melody_ui');
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z.options = ZaagOptions();
    z.styleMix = [];
    z.edits = null;
    z.editsNote = null;
    z.error = null;
    z.editorCollapsed = false;
    z.result = result();
    player = _Player();
  });
  tearDown(() {
    z.result = null;
    z.edits = null;
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1500, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(
        theme: FluentThemeData.dark(),
        home: ScaffoldPage.scrollable(
          children: [ZaagEditor(service: z, player: player)],
        ),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('zaag-track-melody')));
    await t.pump();
  }

  const lane = ValueKey('zaag-melody-lane');

  /// Where [h] sits in the row on screen.
  Offset spot(WidgetTester t, RemixHit h, {double dx = 3}) {
    final r = t.getRect(find.byKey(lane));
    final range = MelodyRange.of(
      melodyNotes(
        _notes,
        z.edits?.melody ?? MelodyEdits.none,
        RemixSound.auto,
        const [0],
      ),
      MelodyLane.rollHeight,
    );
    return Offset(
      r.left + h.t / a.duration * r.width + dx,
      r.top + range.y(h.midi) + range.row / 2,
    );
  }

  testWidgets('an edit without remix parts has no Melody row', (t) async {
    z.result = result(remix: false);
    await pump(t);
    expect(find.byKey(lane), findsNothing);
    expect(find.byKey(const ValueKey('zaag-melody-sound')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('without remix parts the row is there for the user\'s notes', (
    t,
  ) async {
    z.result = zaagResultFromMap({
      ...zaagResultToMap(result(remix: false)),
      'melodyBase': {'rms': 0.1, 'cents': 0.0, 'gain': 0.5, 'beat': 0.4},
    });
    await pump(t);
    // (The row is there to draw one in.)
    expect(find.byKey(lane), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    z.edits = ZaagEdits.empty(z.result!.input, a.bars ~/ 4).withMelody(
      const MelodyEdits(added: [AddedNote(1, 26.0, 0.4, 72, take: 1)]),
    );
    await pump(t);
    expect(find.byKey(lane), findsOneWidget);
    expect(find.byKey(const ValueKey('zaag-melody-sound')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a click picks a note and plays it; the buttons change it', (
    t,
  ) async {
    await pump(t);
    expect(t.takeException(), isNull);
    expect(find.byKey(lane), findsOneWidget);
    expect(find.text('Melody (picked part)'), findsOneWidget);
    expect(
      t.widget<Button>(find.byKey(const ValueKey('zaag-melody-up'))).onPressed,
      isNull,
    );

    await t.tapAt(spot(t, _notes[0]));
    await t.pump();
    expect(find.text('Melody (note C4)'), findsOneWidget);
    expect(player.hits, hasLength(1));
    expect(player.hits.last.any((v) => v != 0), isTrue);

    await t.tap(find.byKey(const ValueKey('zaag-melody-up')));
    await t.pump();
    expect(find.text('Melody (note C#4)'), findsOneWidget);
    expect(z.edits!.melody.notes[_notes[0].key]!.shift, 1);
    expect(player.hits, hasLength(2));

    await t.tap(find.byKey(const ValueKey('zaag-melody-delete')));
    await t.pump();
    expect(z.edits!.melody.notes[_notes[0].key]!.off, isTrue);
    expect(find.byKey(const ValueKey('zaag-melody-restore')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('zaag-melody-restore')));
    await t.pump();
    expect(z.edits!.melody.notes[_notes[0].key]!.off, isFalse);

    await t.tap(find.byKey(const ValueKey('zaag-melody-reset')));
    await t.pump();
    expect(z.edits!.melody.isEmpty, isTrue);
    expect(t.takeException(), isNull);
    // (The status line's timer.)
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('dragging a note up gives it a higher note', (t) async {
    await pump(t);
    final from = spot(t, _notes[1]);
    final row = MelodyRange.of(
      melodyNotes(_notes, MelodyEdits.none, RemixSound.auto, const [0]),
      MelodyLane.rollHeight,
    ).row;
    final g = await t.startGesture(from);
    await g.moveBy(Offset(0, -12));
    await g.moveBy(Offset(0, -3 * row));
    await g.up();
    await t.pump();
    final e = z.edits!.melody.notes[_notes[1].key];
    expect(e, isNotNull);
    expect(e!.shift, greaterThanOrEqualTo(3));
    expect(player.hits, isNotEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('a box dragged from an empty spot picks the notes in it', (
    t,
  ) async {
    await pump(t);
    final r = t.getRect(find.byKey(lane));
    // Around both notes.
    final g = await t.startGesture(
      Offset(spot(t, _notes[0]).dx - 20, r.top + 2),
    );
    await g.moveTo(Offset(spot(t, _notes[1]).dx + 20, r.bottom - 2));
    await t.pump();
    await g.up();
    await t.pump();
    expect(find.text('Melody (2 notes)'), findsOneWidget);
    // Both move together.
    await t.tap(find.byKey(const ValueKey('zaag-melody-up')));
    await t.pump();
    expect(z.edits!.melody.notes, hasLength(2));
    // Delete takes the picked notes out, and puts them back; an arrow
    // moves them.
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(z.edits!.melody.notes.values.every((e) => e.off), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(z.edits!.melody.notes.values.any((e) => e.off), isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(z.edits!.melody.isEmpty, isTrue);
    // A box around the first only.
    final a0 = spot(t, _notes[0]);
    final g2 = await t.startGesture(Offset(a0.dx - 20, r.top + 2));
    await g2.moveTo(Offset(a0.dx + 20, r.bottom - 2));
    await g2.up();
    await t.pump();
    expect(find.textContaining('Melody (note '), findsOneWidget);
    expect(z.edits!.melody.added, isEmpty);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('a double-click on an empty spot adds a note there', (t) async {
    await pump(t);
    final r = t.getRect(find.byKey(lane));
    final at = Offset(r.left + 33.0 / a.duration * r.width, r.top + 20);
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 60));
    expect(z.edits?.melody.added ?? const [], isEmpty);
    await t.tapAt(at);
    await t.pump();
    final added = z.edits!.melody.added;
    expect(added, hasLength(1));
    // On the half-beat grid (0.2 s at 150 BPM).
    expect(
      (added.single.t / 0.2 - (added.single.t / 0.2).round()).abs(),
      lessThan(1e-6),
    );
    expect((added.single.t - 33.0).abs(), lessThan(0.11));
    expect(find.textContaining('Melody (note '), findsOneWidget);
    expect(player.hits, hasLength(1));
    expect(t.takeException(), isNull);
  });
}
