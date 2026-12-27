// Edits of the styles with flavors that were saved before their pools of kicks
// grew, and changes that were saved in another style.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_flavor_ui_test.dart' show made;
import 'zaag_plan_checks.dart' show zaagTempDir;

KickEdit _kick(double pos, int bank) => KickEdit(
  pos,
  mark: KickMark.keep,
  snap: KickSnap.of(KickHit(1, 1, 0, 1, bank: bank)),
);

void main() {
  final z = ZaagService.instance;
  late String dir;

  setUp(() {
    dir = zaagTempDir('zaag_saved_').path;
    z
      ..settingsPath = '$dir/zaag.json'
      ..libraryDir = '$dir/library'
      ..builtInDir = '$dir/builtin'
      ..load(force: true);
  });

  ZaagEditorController open(String style, ZaagResult r) {
    z
      ..applyPreset(presetNamed(style)!)
      ..startOver()
      ..edits = null
      ..result = r;
    final c = ZaagEditorController(z);
    addTearDown(c.dispose);
    return c;
  }

  for (final style in const [kKrachStyle, kIndustrialStyle]) {
    test('an old $style edit plays its own kicks', () {
      final now = made(dir, style), own = ownKicks[style]!;
      final whole = SynthBank.of(own).length;
      expect(now.banks, whole);
      expect(banksNow(now.bankNames), now.bankNames);
      for (final gone in const [0, 11]) {
        for (final others in const [true, false]) {
          final map = zaagResultToMap(now);
          map['bankNames'] = [
            ...now.bankNames.take(whole - gone),
            if (others) ...now.bankNames.skip(whole),
          ];
          map['banks'] = whole - gone;
          final r = zaagResultFromMap(map);
          expect(r.banks, whole);
          expect(r.bankNames.take(whole), now.bankNames.take(whole));
          final c = open(style, r);
          expect(c.plan.hits, isNotEmpty);
          for (final h in c.plan.hits) {
            final id = SynthBank.named(r.bankNames[h.bank])?.flavor?.id;
            expect(id, startsWith(style.toLowerCase()));
          }
        }
      }
    });
  }

  test('a changed kick of another style stays that kick', () {
    final now = made(dir, kKrachStyle);
    final whole = SynthBank.of(ownKicks[kKrachStyle]!).length;
    const gone = 11;
    final names = [
      ...now.bankNames.take(whole - gone),
      for (final b in SynthBank.of(ownKicks['Terror']!)) b.name,
    ];
    final edits = const KickEdits()
        .put(_kick(33, whole - gone + 2))
        .put(_kick(34, 5));
    final map = zaagResultToMap(now);
    map['bankNames'] = names;
    map['banks'] = whole - gone;
    map['editsJson'] = ZaagEdits(
      input: now.input,
      blocks: 4,
    ).withKicks(edits).toJson();
    final r = zaagResultFromMap(map);
    final had = ZaagEdits.fromJson(r.editsJson!).kicks;
    expect(
      r.bankNames[had.at(tickOf(33))!.snap!.bank],
      names[whole - gone + 2],
    );
    expect(had.at(tickOf(34))!.snap!.bank, 5);
    // Read again, it stays there.
    final again = zaagResultFromMap(zaagResultToMap(r));
    expect(again.editsJson, r.editsJson);
  });

  test('melody notes stay on beats that are read elsewhere', () {
    Analysis song(double Function(int beat) late) => Analysis(
      bpm: 120,
      beats: [for (var i = 0; i <= 64; i++) 0.3 + 0.5 * i + late(i)],
      downbeat: 0,
      key: const SongKey(9, true, 0.8),
      barDb: List.filled(16, -11),
      barRoots: List.filled(16, 9),
      duration: 33,
    );
    final a = song((_) => 0), b = song((i) => i < 32 ? 0 : 0.002 * (i - 32));
    final was = EditGrid.fromJson(jsonDecode(jsonEncode(EditGrid.of(a))))!;
    expect(was.movedIn(EditGrid.of(a)), isFalse);
    expect(was.movedIn(EditGrid.of(b)), isTrue);
    for (final pos in const [0.0, 7.5, 40.0, 50.25, 63.5]) {
      final t = was.onBeatOf(EditGrid.of(b), kickTimeOf(a, pos));
      expect(kickPosOf(b, t), closeTo(pos, 1e-3));
    }
    // Saved without its beats, it is on a straight line as before.
    final bare = EditGrid.fromJson(EditGrid.of(a).toJson().take(3).toList())!;
    expect(bare.movedIn(EditGrid.of(b)), isFalse);
    // And known by them once it is open.
    final e = ZaagEdits(input: '', blocks: 4, grid: bare).at(a);
    expect(e.grid!.beats, hasLength(65));
    expect(identical(e.at(a), e), isTrue);
  });

  test('a long kick the user made is not cut by a rhythm that has grown', () {
    for (final style in const [kKrachStyle, kIndustrialStyle, 'Terror']) {
      final first = made(dir, style);
      final c = open(style, first);
      // A kick made long over some others, which are taken out for it.
      final k = c.kicks.firstWhere(
        (k) =>
            k.hit.hold == null &&
            k.index + 4 < c.kicks.length &&
            c.kicks[k.index + 3].pos < k.pos + 3.9,
      );
      final far = c.kicks.lastWhere((x) => x.pos < k.pos + 3.9);
      c
        ..selectKick(k.tick)
        ..resizeKicks(0, to: 4);
      final edits = c.edits;
      expect(c.lengthOf(c.kickAt(k.tick)!), closeTo(4, 0.01));
      expect(edits.kicks.at(far.tick)!.deleted, isTrue);
      // As if the rhythm had not had the last of them when it was saved.
      final before = edits.withKicks(edits.kicks.remove(far.tick));
      final played = [for (final x in c.kicks) x.hit.t];
      ZaagEditorController again(List<double> times) {
        final map = zaagResultToMap(first);
        map['editsJson'] = before.toJson();
        map['kickTimes'] = times;
        z
          ..result = zaagResultFromMap(map)
          ..edits = before;
        final c = ZaagEditorController(z);
        addTearDown(c.dispose);
        return c;
      }

      final d = again(played);
      expect(d.kickAt(far.tick), isNull, reason: style);
      expect(d.lengthOf(d.kickAt(k.tick)!), closeTo(4, 0.01));
      expect(z.edits!.kicks.at(far.tick)!.deleted, isTrue);
      expect(d.unheard, 0);
      // One the user had put back stays.
      final x = again([...played, far.hit.t]..sort());
      expect(x.kickAt(far.tick), isNotNull);
      expect(z.edits!.kicks.at(far.tick), isNull);
    }
  });

  test('the banks of a style without flavors are left as they are', () {
    expect(banksNow(const []), isEmpty);
    expect(banksNow(const ['a', 'b']), ['a', 'b']);
    expect(mainVoiceOf(const ['a']), isNull);
  });

  test('a louder kick of a run that steps up is no moved one', () {
    var seen = 0;
    for (final up in StepUp.values) {
      final c = open(
        'Hardstyle',
        made(dir, 'Hardstyle', change: (o) => o.stepUp = up),
      );
      final moved = [
        for (final k in c.kicks)
          if (k.planned.shift != 0) k,
      ];
      if (moved.isEmpty) continue;
      seen++;
      final k = moved.last;
      c
        ..selectKick(k.tick)
        ..nudgeKickLevel(1);
      final e = c.edits.kicks.at(k.tick)!;
      expect(e.movedBy(keeps: true), 0);
      // Metal keeps its pitch, so it plays only what the user moved.
      final edits = c.edits;
      final d = open(kIndustrialStyle, made(dir, kIndustrialStyle));
      z.edits = edits;
      final there = ZaagEditorController(z);
      addTearDown(there.dispose);
      final x = there.kickAt(k.tick);
      if (x != null && x.keeps) expect(x.hit.shift, 0);
      expect(d.kicks, isNotEmpty);
    }
    expect(seen, isPositive);
  });
}
