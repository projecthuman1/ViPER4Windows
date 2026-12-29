// A song in the editor without its page, for the tests of the parts and the
// magic tools (zaag_editor_parts_test.dart, zaag_editor_magic_test.dart).
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

/// 8 quiet, 32 loud, 16 quiet, 32 loud, 8 quiet, 16 loud, 10 quiet bars (30
/// blocks and two bars left over); a chord for every bar, beats that are not
/// quite even, and a pickup of two beats.
Analysis studioSong() {
  const bpm = 150.0;
  final barDb = [
    ...List.filled(8, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
    ...List.filled(16, -12.0),
    ...List.filled(10, -30.0),
  ];
  final beats = [
    for (var i = 0; i < barDb.length * 4 + 3; i++)
      0.1 + i * 60 / bpm + 0.004 * math.sin(i * 0.7),
  ];
  const roots = [9, 5, 0, 7];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 2,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: [for (var b = 0; b < barDb.length; b++) roots[b ~/ 2 % 4]],
    duration: beats.last + 1.1,
  );
}

/// A melody note in every other bar.
final studioNotes = [
  for (var b = 0; b < 122; b += 2)
    RemixHit(
      studioSong().beats[2 + 4 * b + 1],
      0.2,
      RemixKind.lead,
      midi: 69,
      bar: b,
    ),
];

ZaagService studioService() {
  final z = ZaagService.instance;
  setUp(() {
    // Never the real settings.
    final tmp = zaagTempDir('zaag_studio_');
    z
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin'
      ..styleMix = []
      ..edits = null
      ..error = null;
  });
  tearDown(() {
    z
      ..result = null
      ..edits = null
      ..options = ZaagOptions();
  });
  return z;
}

/// [song] made in [style], in the editor.
ZaagEditorController studio(
  ZaagService z,
  String style, {
  Analysis? song,
  ZaagOptions? options,
  bool notes = true,
  Map<String, dynamic>? melodyBase,
}) {
  final a = song ?? studioSong();
  z.options = options ?? preset(style, randomize: Randomize.some);
  z.edits = null;
  z.result = ZaagResult(
    output: '${Directory.systemTemp.path}\\none.mp3',
    songBpm: a.bpm,
    kickBpm: a.bpm,
    speed: 1,
    kicksPerBeat: 1,
    key: 'Am',
    kickName: 'Kick 01',
    kickSemitones: 0,
    sections: 2,
    drops: 2,
    seconds: 1,
    stats: const RenderStats(0, 0, 0, 0, 0),
    input: '${Directory.systemTemp.path}\\song.mp3',
    analysis: a.toJson(),
    options: z.options.toJson(),
    // (As loud as the time it is at, to see where it went.)
    envelope: [
      for (var t = 0.0; t < a.duration; t += ZaagResult.envelopeStep) -t / 10,
    ],
    melodyBase: melodyBase,
    remix: notes
        ? {
            'notes': [for (final h in studioNotes) h.toJson()],
            'rms': 0.1,
            'cents': 0.0,
          }
        : null,
  );
  final c = ZaagEditorController(z);
  addTearDown(c.dispose);
  return c;
}

/// No kick outside a drop or after the ending, none in the middle of a long
/// one, one attack at a time.
void expectSoundKicks(ZaagEditorController c, [String reason = '']) {
  for (final (i, k) in c.kicks.indexed) {
    final why = '$reason: kick at beat ${k.pos}';
    // (The planner's builds and landings are beside it.)
    if (k.block >= c.blocks || !c.plan.blockOn[k.block]) {
      expect(c.editAt(k.tick)?.added ?? false, isFalse, reason: why);
    }
    if (i == 0) continue;
    final was = c.kicks[i - 1];
    expect(
      kickTimeOf(c.a, k.pos) - kickTimeOf(c.a, was.pos),
      greaterThan(0.03),
      reason: why,
    );
    if (was.planned.hold case final h?) {
      expect(was.pos + h.beats, lessThan(k.pos + 0.06), reason: why);
    }
  }
}
