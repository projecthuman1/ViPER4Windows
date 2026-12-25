// "What Zaagify heard": the tempo explained with the plan's own numbers,
// warnings when the analysis may be off, and the user's tempo fix.
import 'dart:io';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_analysis_test.dart' show fourOnTheFloor;
import 'zaag_plan_checks.dart' show zaagTempDir;

ZaagOptions _preset(String name) {
  final o = ZaagOptions();
  presetNamed(name)!.apply(o);
  return o;
}

/// A result as [runZaagify] makes it from [tp] for a song at [songBpm].
ZaagResult _fromPlan(double songBpm, TempoPlan tp, ZaagOptions o) =>
    _fakeResult(o, bpm: songBpm).copy(
      kickBpm: tp.kickBpm(songBpm),
      speed: tp.speed,
      atempo: tp.stretches ? tp.atempo : 1,
      songSemitones: tp.semitones,
      kicksPerBeat: tp.kicksPerBeat,
      perBar: tp.perBar,
    );

void main() {
  // Never read or write the real settings or the user's library.
  late Directory tmp;
  setUpAll(() {
    tmp = zaagTempDir('zaag_heard_');
    ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
  });

  group('the tempo explained', () {
    test('Terror on a 128 BPM song uses the plan\'s numbers', () {
      final o = _preset('Terror');
      final tp = tempoPlanFor(128, o);
      final lines = explainTempo(_fromPlan(128, tp, o));
      final all = lines.join('\n');
      expect(all, contains('${tp.speed.toStringAsFixed(2)}×'));
      expect(all, contains('${tp.kickBpm(128).round()} BPM'));
      expect(all, contains('time-stretched'));
      // The kicks are at the style's tempo: nothing to explain there.
      expect(all, isNot(contains('instead of')));
    });

    test('only a song that sped up is told so', () {
      final o = _preset('Terror');
      String told(double bpm) =>
          explainTempo(_fromPlan(bpm, tempoPlanFor(bpm, o), o)).join('\n');
      expect(told(100), contains('sped up as far'));
      // (Its kicks are over the target: the range is why.)
      expect(told(190), contains('inside the style\'s range'));
      expect(told(208), isNot(contains('sped up as far')));
      expect(told(240), isNot(contains('sped up as far')));
    });

    test('kicks moved off the style\'s tempo say what that saved', () {
      final o = _preset('Terror')
        ..feel = TempoFeel.auto
        ..setKickTempo(160);
      final r = _fakeResult(
        o,
        bpm: 128,
      ).copy(kickBpm: 150, speed: 150 / 128, atempo: 150 / 128);
      final saved = stretchDamageDb(160 / 128) - stretchDamageDb(150 / 128);
      expect(
        explainTempo(r).last,
        contains('spares the song ${saved.toStringAsFixed(1)} dB'),
      );
    });

    test('3:2 at the song\'s own speed', () {
      final o = _preset('Terror')..ratio = TempoRatio.triplet;
      final r = _fromPlan(100, const TempoPlan(1, 1, 0, 6), o);
      expect(explainTempo(r).first, startsWith('Three kicks on every two'));
      expect(explainTempo(r).first, contains('150 BPM'));
    });

    test('own speed, nightcore and a resample-and-stretch split', () {
      final o = _preset('Hardstyle');
      expect(
        explainTempo(_fromPlan(150, const TempoPlan(1, 1), o)).first,
        contains('keeps its own speed'),
      );
      final up = math.pow(2, 3 / 12).toDouble();
      expect(
        explainTempo(_fromPlan(120, TempoPlan(up, 1, 3), o)).first,
        contains('like nightcore'),
      );
      expect(
        explainTempo(_fromPlan(110, const TempoPlan(1.4, 1, 2), o)).first,
        contains('2 semitones higher by resampling'),
      );
    });
  });

  group('warnings', () {
    ZaagResult r({
      double lock = 0.9,
      double conf = 0.8,
      bool steady = true,
      double bass = 0.6,
    }) => _fakeResult(
      ZaagOptions(),
      bpm: 128,
      beatLock: lock,
      keyConfidence: conf,
      bassClarity: bass,
    ).copy(steadyTempo: steady);

    test('a clear song gets none', () {
      expect(analysisWarnings(r()), isEmpty);
      // Not measured (older results): no warning.
      expect(analysisWarnings(r(lock: 0, bass: 0)), isEmpty);
    });

    test('each threshold', () {
      expect(analysisWarnings(r(lock: 0.59)).single, contains('beat'));
      expect(analysisWarnings(r(lock: 0.6)), isEmpty);
      expect(analysisWarnings(r(conf: 0.49)).single, contains('key'));
      expect(analysisWarnings(r(conf: 0.5)), isEmpty);
      expect(analysisWarnings(r(steady: false)).single, contains('drifts'));
      expect(analysisWarnings(r(bass: 0.2)).single, contains('bass'));
      expect(analysisWarnings(r(bass: looseBassThreshold)), isEmpty);
      for (final w in analysisWarnings(
        r(lock: 0.3, conf: 0.2, steady: false, bass: 0.1),
      )) {
        expect(w, contains('may'));
      }
    });
  });

  test('tempo fixes are saved, loaded and capped', () {
    final z = ZaagService.instance..load();
    z.bpmHints = {};
    for (var i = 0; i < ZaagService.maxBpmHints + 5; i++) {
      z.setBpmHint('${tmp.path}\\song $i.mp3', 60.0 + i % 100);
    }
    expect(z.bpmHints.length, ZaagService.maxBpmHints);
    // The oldest go first.
    expect(z.bpmHints.containsKey('${tmp.path}\\song 4.mp3'), isFalse);
    expect(z.bpmHints['${tmp.path}\\song 5.mp3'], 65);
    // Setting one again makes it the newest.
    z.setBpmHint('${tmp.path}\\song 5.mp3', 70);
    expect(z.bpmHints.keys.last, '${tmp.path}\\song 5.mp3');
    z.setBpmHint('${tmp.path}\\song 6.mp3', null);
    final saved = Map.of(z.bpmHints);
    z.bpmHints = {};
    z.load(force: true);
    expect(z.bpmHints, saved);
  });

  test('a hint at half the real tempo finds half the tempo', () {
    final a = analyze(fourOnTheFloor(140), 22050, bpmHint: 70);
    expect(a.bpm, closeTo(70, 70 * 0.03));
  });

  testWidgets('a hard-to-find beat shows a warning and the tempo fixes', (
    t,
  ) async {
    t.view.physicalSize = const Size(560, 5200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final z = ZaagService.instance..load();
    z.options = ZaagOptions();
    z.styleMix = [];
    z.bpmHints = {};
    z.error = null;
    z.result = _fakeResult(z.options, bpm: 128, beatLock: 0.4);
    addTearDown(() => z.result = null);
    await t.pumpWidget(
      FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    // Shown outside the panel too.
    expect(find.textContaining('beat was hard to find'), findsWidgets);
    expect(find.text('What Zaagify heard'), findsOneWidget);
    await t.tap(find.text('What Zaagify heard'));
    await t.pumpAndSettle();
    expect(find.text('Half (64)'), findsOneWidget);
    expect(find.text('Double (256)'), findsOneWidget);
    expect(find.text('Clear tempo fix'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the tempo row names the fix the edit was made with', (t) async {
    t.view.physicalSize = const Size(560, 5200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final z = ZaagService.instance..load();
    z.options = ZaagOptions();
    z.styleMix = [];
    z.error = null;
    final plain = _fakeResult(z.options, bpm: 128);
    // A fix saved for the song, but this edit was made without it.
    z.bpmHints = {plain.input: 64};
    z.result = plain;
    addTearDown(() {
      z.result = null;
      z.bpmHints = {};
    });
    await t.pumpWidget(
      FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
    );
    await t.pump();
    await t.tap(find.text('What Zaagify heard'));
    await t.pumpAndSettle();
    expect(find.textContaining('(your tempo fix)'), findsNothing);
    expect(find.text('Clear tempo fix'), findsOneWidget);

    // Made with a fix that is no longer saved: still labelled.
    z.bpmHints = {};
    z.result = zaagResultFromMap({...zaagResultToMap(plain), 'bpmHint': 128.0});
    z.notifyListeners();
    await t.pumpAndSettle();
    expect(find.textContaining('(your tempo fix)'), findsOneWidget);
    expect(find.text('Clear tempo fix'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}

ZaagResult _fakeResult(
  ZaagOptions o, {
  double bpm = 150,
  double beatLock = 0,
  double keyConfidence = 0.8,
  double bassClarity = 0,
}) {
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
    key: SongKey(9, true, keyConfidence),
    barDb: barDb,
    duration: beats.last,
    beatLock: beatLock,
    bassHz: bassClarity > 0 ? 55 : 0,
    bassClarity: bassClarity,
  );
  final tmp = Directory.systemTemp.path;
  return ZaagResult(
    output: '$tmp/Song (Zaag Edit).mp3',
    songBpm: bpm,
    kickBpm: bpm,
    speed: 1,
    kicksPerBeat: 1,
    key: 'Am',
    kickName: 'Kick 01',
    kickSemitones: 0,
    sections: 2,
    drops: 2,
    seconds: 1,
    stats: const RenderStats(0, 0, 0, 0, 0),
    input: '$tmp/Song.mp3',
    analysis: a.toJson(),
    options: o.toJson(),
    beatLock: beatLock,
    envelope: [
      for (var i = 0; i < a.duration / 0.05; i++) -30 + 20 * ((i ~/ 40) % 2),
    ],
  );
}

extension on ZaagResult {
  ZaagResult copy({
    double? kickBpm,
    double? speed,
    double? atempo,
    double? songSemitones,
    int? kicksPerBeat,
    int? perBar,
    bool? steadyTempo,
  }) => ZaagResult(
    output: output,
    songBpm: songBpm,
    kickBpm: kickBpm ?? this.kickBpm,
    speed: speed ?? this.speed,
    atempo: atempo ?? this.atempo,
    songSemitones: songSemitones ?? this.songSemitones,
    kicksPerBeat: kicksPerBeat ?? this.kicksPerBeat,
    perBar: perBar ?? this.perBar,
    key: key,
    kickName: kickName,
    kickSemitones: kickSemitones,
    sections: sections,
    drops: drops,
    seconds: seconds,
    stats: stats,
    input: input,
    analysis: analysis,
    options: options,
    beatLock: this.beatLock,
    steadyTempo: steadyTempo ?? this.steadyTempo,
    envelope: envelope,
  );
}
