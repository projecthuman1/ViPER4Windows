// The editor and its player while a render is still being decoded: a
// second press shares the decode, a job (or closing the editor) means the
// decode plays nothing, and A/B's "Before" brings back the changes of the
// render that is heard.
import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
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

ZaagResult _result(String dir, ZaagEdits? edits) {
  final a = _song();
  return ZaagResult(
    output: '$dir/Song (Zaag Edit).mp3',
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
    input: '$dir/Song.mp3',
    analysis: a.toJson(),
    options: ZaagOptions().toJson(),
    envelope: List.filled(400, -20.0),
    editsJson: edits?.toJson(),
  );
}

/// A player whose decode waits for [gate] (when set), like ffmpeg does.
class _SlowPlayer extends ZaagPlayer {
  final calls = <String>[];
  Completer<void>? gate;
  bool _playing = false, _ready = false, _loading = false;
  bool _prev = false, _hearingPrev = false;
  (double, double)? _loop;

  @override
  bool get ready => _ready;
  @override
  bool get loading => _loading;
  @override
  bool get playing => _playing;
  @override
  double get position => 0;
  @override
  double get duration => 1000;
  @override
  (double, double)? get loop => _loop;
  @override
  bool get hasPrevious => _prev && _ready;
  @override
  bool get hearingPrevious => _hearingPrev && hasPrevious;

  @override
  Future<void> load(
    String ffmpeg,
    String file, {
    bool keepPrevious = false,
  }) async {
    calls.add(keepPrevious ? 'load keep' : 'load');
    _playing = false;
    // As [ZaagPlayer.load]: keeps the render it has, drops it without
    // keepPrevious.
    if (!keepPrevious) {
      _prev = false;
    } else if (_ready) {
      _prev = true;
    }
    _hearingPrev = false;
    _ready = false;
    _loading = true;
    notifyListeners();
    await gate?.future;
    _ready = true;
    _loading = false;
    notifyListeners();
  }

  @override
  Future<void> play({double? from}) async {
    calls.add('play');
    _loop = null;
    _playing = true;
    notifyListeners();
  }

  @override
  Future<void> playLoop(double from, double to) async {
    calls.add('loop');
    _loop = (from, to);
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
    if (!hasPrevious) return;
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
  Future<void> seek(double seconds) async {}

  @override
  Future<void> stop() async {
    calls.add('stop');
    _playing = false;
    _loop = null;
    notifyListeners();
  }
}

void main() {
  late Directory tmp;
  late ZaagService z;
  late _SlowPlayer player;
  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_audio');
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
    z.result = _result(tmp.path, null);
    player = _SlowPlayer();
  });
  tearDown(() {
    z.beforeJob = null;
    z.result = null;
    z.edits = null;
    tmp.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1500, 1600);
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
    // Select the first drop (this also gives the editor the keys).
    final a = _song();
    final starts = blockStarts(a);
    final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
    final first = planKicks(a, 1, z.options).blockOn.indexOf(true);
    await t.tapAt(
      Offset(
        tl.left + (starts[first] + 0.5) / a.duration * tl.width,
        tl.top + (TimelineLanes.partsTop + TimelineLanes.partsBottom) / 2,
      ),
    );
    await t.pump();
  }

  Future<void> done(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  // Plays the current result once (decoded at once), then pauses.
  Future<void> playOnce(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(player.calls.where((c) => c == 'play'), hasLength(1));
  }

  void remake(ZaagEdits? edits) {
    z.result = _result(tmp.path, edits);
    z.notifyListeners();
  }

  ZaagEdits pitched(int p) =>
      ZaagEdits.empty(z.result!.input, blockStarts(_song()).length)
          .withPitch(p);

  testWidgets('a second press while a remake decodes keeps "Before"', (
    t,
  ) async {
    await pump(t);
    await playOnce(t);
    remake(pitched(2));
    await t.pump();
    player.calls.clear();
    player.gate = Completer<void>();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(player.loading, isTrue);
    // Space again, and L, while it decodes: they wait for that decode.
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.pump();
    player.gate!.complete();
    await t.pump();
    expect(player.calls.where((c) => c.startsWith('load')), ['load keep']);
    expect(player.hasPrevious, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.keyB);
    await t.pump();
    expect(player.calls.last, 'ab');
    await done(t);
  });

  testWidgets('a job starting while it decodes: nothing plays', (t) async {
    await pump(t);
    player.gate = Completer<void>();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(player.calls, ['load']);
    // A remake starts (it lets go of the player first).
    await z.beforeJob!();
    player.gate!.complete();
    await t.pump();
    expect(player.calls, isNot(contains('play')));
    // After the job the same render plays again without a new decode.
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(player.calls.last, 'play');
    expect(player.calls.where((c) => c.startsWith('load')), hasLength(1));
    await done(t);
  });

  testWidgets('the editor closed while it decodes: nothing plays', (t) async {
    await pump(t);
    player.gate = Completer<void>();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    await t.pumpWidget(const SizedBox());
    player.gate!.complete();
    await t.pump();
    expect(player.calls, isNot(contains('play')));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('remade twice, then "Before": its own changes come back', (
    t,
  ) async {
    await pump(t);
    await playOnce(t); // render 0: no changes
    remake(pitched(2)); // render 1, not played
    await t.pump();
    z.setEdits(pitched(5));
    remake(pitched(5)); // render 2
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.keyB);
    await t.pump();
    expect(player.calls, contains('load keep'));
    expect(player.hearingPrevious, isTrue);
    // "Before" is render 0 (the one the player had): its changes, not
    // render 1's.
    await t.tap(find.text('Use these changes'));
    await t.pump();
    expect(z.edits!.isEmpty, isTrue);
    await done(t);
  });
}
