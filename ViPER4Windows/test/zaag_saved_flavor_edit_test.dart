// Versions of an edit that are gone back to in another render, or that were kept
// before their styles had more kicks and other rhythms.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart' show PlanKick;
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_versions.dart';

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

  /// The version [v] as it is after the app was closed.
  EditVersion reopened(EditVersion v) =>
      EditVersions(z.versions.path).of(ZaagEdits.fromJson(v.edits)).first;

  /// A file of versions as the app wrote it before it kept anything of the
  /// kicks but the changes, and the one version in it.
  EditVersion oldVersion(ZaagResult r, List<Map<String, Object>> kicks) {
    final path = '$dir/old-versions.json';
    final blocks = blockStarts(Analysis.fromJson(r.analysis!)).length;
    File(path).writeAsStringSync(
      jsonEncode([
        {
          'name': 'Version 1',
          'input': r.input,
          'made': '2026-12-26T19:40:00.000',
          'edits': {
            'v': 1,
            'input': r.input,
            'blocks': blocks,
            'pitch': 0,
            'parts': <String, Object>{},
            'arrangement': null,
            'hits': {'k': kicks},
          },
        },
      ]),
    );
    return EditVersions(path).of(ZaagEdits.empty(r.input, blocks)).single;
  }

  // (A changed kick as those files have it: bank, note, level, ...)
  Map<String, Object> oldKick(double pos, int bank) => {
    'p': pos,
    'm': 'keep',
    's': [
      bank, 0, 0, 1.0, 0.5, 0.0, 0.0, 0.0, 0.0, 0.0, 0.004, 0, //
    ],
  };

  test('an old version of a KRACH edit has the kicks it was made with', () {
    final r = made(dir, kKrachStyle);
    // KRACH had 17 banks, and those of the other styles came after them.
    final own = [for (final b in SynthBank.of(ownKicks[kKrachStyle]!)) b.name];
    final then = [
      ...own.take(17),
      for (final k in ownKicks.values)
        if (k.voice != kKrachStyle)
          for (final b in SynthBank.of(k)) b.name,
    ];
    final banks = [0, 5, 16, 17, 25, then.length - 1];
    final v = oldVersion(r, [
      for (final (i, b) in banks.indexed) oldKick(32.0 + i, b),
    ]);
    expect(v.kicks, isNull);
    final c = open(kKrachStyle, r)..goToVersion(v);
    for (final (i, b) in banks.indexed) {
      final bank = c.edits.kicks.at(tickOf(32.0 + i))!.snap!.bank;
      expect(r.bankNames[bank], then[b], reason: '$b');
      expect(c.kickAt(tickOf(32.0 + i))!.hit.bank, bank);
    }
    // In an edit of any other style they have the numbers they had.
    final t = made(dir, 'Terror');
    final d = open('Terror', t)..goToVersion(v);
    for (final (i, b) in banks.indexed) {
      expect(d.edits.kicks.at(tickOf(32.0 + i))!.snap!.bank, b);
    }
  });

  test('a version finds its kicks in an edit of another style', () {
    final k = made(dir, kKrachStyle), t = made(dir, 'Terror');
    final c = open(kKrachStyle, k);
    final bark = k.bankNames.indexWhere((n) => n.contains('Bark'));
    final terror = k.bankNames.indexOf(t.bankNames[2]);
    c.goTo(
      c.edits.withKicks(
        const KickEdits().put(_kick(33, bark)).put(_kick(34, terror)),
      ),
      'a test',
    );
    final was = c.edits.kicks.toJson();
    final v = z.versions.add(c.edits, DateTime(2026), kicks: c.keptKicks);
    expect(v.kicks!.banks.length, 2);
    for (final v in [v, reopened(v)]) {
      final d = open('Terror', t)..goToVersion(v);
      String name(double pos) =>
          t.bankNames[d.edits.kicks.at(tickOf(pos))!.snap!.bank];
      expect(name(33), k.bankNames[bark]);
      expect(d.edits.kicks.at(tickOf(34))!.snap!.bank, 2);
      // Back where it was made it is as it was.
      final e = open(kKrachStyle, k)..goToVersion(v);
      expect(e.edits.kicks.toJson(), was);
    }
    // An older app reads it, and what it writes again loses nothing.
    final j = jsonDecode(jsonEncode(v.toJson())) as Map;
    expect(ZaagEdits.fromJson(j['edits'] as Map).kicks.hits, hasLength(2));
    j.removeWhere((k, _) => !{'name', 'input', 'made', 'edits'}.contains(k));
    expect(EditVersion.fromJson(j)!.kicks!.banks, v.kicks!.banks);
    expect(EditVersion.fromJson(j)!.edits, v.edits);
    // A name nobody knows any more, or none: the number stays.
    final gone = KeptKicks({bark: 'gone'}, const {});
    final x = EditVersion('x', k.input, DateTime(2026), v.edits, kicks: gone);
    expect(x.editsOn(t.bankNames).kicks.toJson(), was);
    expect(x.editsOn(const []).kicks.toJson(), was);
  });

  test('two banks of one name keep their places', () {
    final e = ZaagEdits.empty(
      'a.mp3',
      4,
    ).withKicks(const KickEdits().put(_kick(1, 1)));
    const names = ['a', 'a'];
    final v = z.versions.add(
      e,
      DateTime(2026),
      kicks: KeptKicks.of(e, names, const []),
    );
    expect(v.editsOn(names).kicks.toJson(), e.kicks.toJson());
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

  /// An edit of [style] where a kick was made four beats long over others.
  (ZaagEditorController, PlanKick, PlanKick, ZaagResult) longOne(String style) {
    final r = made(dir, style), c = open(style, r);
    final k = c.kicks.firstWhere(
      (k) =>
          k.hit.hold == null &&
          k.hit.bank < 17 && // (a kick older versions had, too)
          k.index + 4 < c.kicks.length &&
          c.kicks[k.index + 3].pos < k.pos + 3.9,
    );
    final far = c.kicks.lastWhere((x) => x.pos < k.pos + 3.9);
    c
      ..selectKick(k.tick)
      ..resizeKicks(0, to: 4);
    expect(c.lengthOf(c.kickAt(k.tick)!), closeTo(4, 0.01));
    expect(c.edits.kicks.at(far.tick)!.deleted, isTrue);
    return (c, k, far, r);
  }

  test('a long kick of a version is not cut by a rhythm that has grown', () {
    for (final style in const [kKrachStyle, kIndustrialStyle, 'Terror']) {
      final (c, k, far, r) = longOne(style);
      final all = c.edits, kept = c.keptKicks;
      expect(kept.long, {k.tick: closeTo(4, 0.01)});
      // As if the rhythm had not had the last of them when it was kept.
      final before = all.withKicks(all.kicks.remove(far.tick));
      final v = reopened(z.versions.add(before, DateTime(2026), kicks: kept));
      final d = open(style, r);
      var plans = d.revision;
      d.goToVersion(v);
      expect(d.kickAt(far.tick), isNull, reason: style);
      expect(d.lengthOf(d.kickAt(k.tick)!), closeTo(4, 0.01));
      expect(z.edits, same(d.edits));
      expect(jsonEncode(d.edits.toJson()), jsonEncode(all.toJson()));
      // (A damaged file: a length no kick has, and one of a kick that is not
      // there.)
      final j = jsonDecode(jsonEncode(v.toJson())) as Map;
      ((j['edits'] as Map)['kept'] as Map)['long'] = {
        '${k.tick}': 1e9,
        '-7': 1e9,
        'x': 'y',
      };
      final bad = open(style, r)..goToVersion(EditVersion.fromJson(j)!);
      expect(jsonEncode(bad.edits.toJson()), jsonEncode(all.toJson()));
      expect(z.edits, same(bad.edits));
      z.edits = d.edits;
      // Going there again is no step, and one Undo takes it back.
      d.goToVersion(v);
      d.undo();
      expect(d.edits.isEmpty, isTrue);
      expect(d.canUndo, isFalse);

      // One the user had put back stays, and nothing is planned twice.
      c.goTo(before, 'a test');
      expect(c.kickAt(far.tick), isNotNull);
      final cut = far.pos - k.pos;
      expect(c.keptKicks.long[k.tick], closeTo(cut, 0.01));
      final w = z.versions.add(c.edits, DateTime(2026), kicks: c.keptKicks);
      final x = open(style, r);
      plans = x.revision;
      x.goToVersion(reopened(w));
      expect(x.revision, plans + 1);
      expect(x.edits.kicks.toJson(), before.kicks.toJson());
      expect(x.kickAt(far.tick), isNotNull);
    }
  });

  test('a long kick of an old version', () {
    for (final style in const [kKrachStyle, kIndustrialStyle, 'Terror']) {
      final (c, k, far, r) = longOne(style);
      final before = c.edits.kicks.remove(far.tick).toJson()['k'] as List;
      final v = oldVersion(r, [
        for (final x in before) (x as Map).cast<String, Object>(),
      ]);
      expect(v.kicks, isNull);
      // Only where the rhythm is another one by now.
      final d = open(style, r)..goToVersion(v);
      final grown = style != 'Terror';
      expect(d.kickAt(far.tick), grown ? isNull : isNotNull, reason: style);
      // One the rhythm itself lets others play under, or that was made over
      // none, stays as it is.
      final w = oldVersion(r, [
        for (final x in before)
          if ((x as Map)['s'] != null) x.cast<String, Object>(),
      ]);
      final e = open(style, r);
      final under = e.kicks.where((x) => x.tick != k.tick).length;
      e.goToVersion(w);
      expect(e.kicks.where((x) => x.tick != k.tick).length, under);
    }
  });

  test('what a new edit leaves out keeps how long its long kicks were', () {
    final (c, k, far, r) = longOne(kIndustrialStyle);
    final a = Analysis.fromJson(r.analysis!);
    // (The render does not have the long one yet, only what it was made of.)
    final first = open(kIndustrialStyle, r);
    final times = [for (final x in first.kicks) x.hit.t];
    KeptKicks of(KickEdits e) =>
        KeptKicks.onRender(c.edits.withKicks(e), r.bankNames, a, times);
    expect(of(c.edits.kicks).toJson(), c.keptKicks.toJson());
    final cut = of(c.edits.kicks.remove(far.tick)).long[k.tick];
    expect(cut, closeTo(far.pos - k.pos, 0.01));
    final next = far.pos - 0.5;
    final more = c.edits.kicks.put(_kick(next, 0));
    expect(of(more).long[k.tick], closeTo(next - k.pos, 0.01));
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
