// What joins the kick designer to the Zaagify page: the open song reaches the
// designer, and "Use in my mix" reaches the settings.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/kick_designer.dart';
import 'package:viper4windows/pages/kick_designer_link.dart';
import 'package:viper4windows/pages/kick_designer_use.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

Analysis _song() {
  final beats = [for (var i = 0; i < 65; i++) i * 60 / 176];
  return Analysis(
    bpm: 176,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: List.filled(16, -12.0),
    barRoots: List.filled(16, 9),
    duration: beats.last,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ZaagService z;
  late KickDesignerLink link;
  final fronts = <bool>[];

  ZaagResult edit(String name, {bool bed = false}) {
    if (bed) File('${dir.path}/$name.bed').writeAsBytesSync([0]);
    return ZaagResult(
      output: '${dir.path}/$name.mp3',
      bed: '${dir.path}/$name.bed',
      songBpm: 176,
      kickBpm: 176,
      speed: 1,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: 'Kick 01',
      kickSemitones: 0,
      sections: 1,
      drops: 1,
      seconds: 1,
      kickCents: 20,
      stats: const RenderStats(0, 0, 0, 0, 0),
      input: '${dir.path}/song.mp3',
      analysis: _song().toJson(),
      options: z.options.toJson(),
    );
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('kd_link');
    DesignStore.instance.settingsPath = '${dir.path}/kicks.json';
    fronts.clear();
    z = ZaagService.instance
      ..settingsPath = '${dir.path}/zaag.json'
      ..load(force: true)
      ..ffmpegPath = '${dir.path}/none.exe'
      ..result = null
      ..picked = null
      ..input = null;
    z.applyPreset(presetNamed('Terror')!);
    link = KickDesignerLink(
      z,
      toZaagify: ({required front}) async => fronts.add(front),
    )..start();
  });
  tearDown(() {
    link.stop();
    KickDesigner.window.close();
    KickDesignerLink.placing.value = null;
    z
      ..result = null
      ..picked = null
      ..input = null
      ..setMixOn(false)
      ..stopKick();
    DesignStore.instance.flushNow();
    dir.deleteSync(recursive: true);
  });

  final hammer = readyKicks.first.copyWith(id: 'k_a');
  final lib = KickLibrary.empty.putKick(hammer);

  test('an edit: its tempo, note and style, and the drop under it', () {
    z
      ..result = edit('one', bed: true)
      ..input = '${dir.path}/song.mp3'
      ..picked = '${dir.path}/song.mp3'
      ..setMixOn(false); // (It tells everybody.)
    expect(KickDesigner.song.value, isNull, reason: 'nobody looks');
    KickDesigner.window.open();
    final s = KickDesigner.song.value!;
    expect(s.says, 'Your song: 176 beats a minute, note A');
    expect(s.at.homeHz, closeTo(55 * math.pow(2, .2 / 12), .01));
    expect((s.style, s.hasEdit), ('Terror', true));
    expect(KickDesigner.bed.value, isNotNull);
    // Another style: the same song.
    z.applyPreset(presetNamed('KRACH')!);
    expect(KickDesigner.song.value!.style, 'KRACH');
    expect(KickDesigner.song.value!.id, s.id);
    // Its file without the kicks is gone, or there never was one.
    z
      ..result = edit('two')
      ..setMixOn(false);
    expect(KickDesigner.song.value!.id, isNot(s.id));
    expect(KickDesigner.bed.value, isNull);
  });

  test('the same song while an edit is made, at the tempo of the style', () {
    final song = '${dir.path}/song.mp3';
    z.applyPreset(presetNamed('Hardstyle')!);
    z
      ..result = edit('one', bed: true)
      ..input = song
      ..picked = song;
    KickDesigner.window.open();
    expect(KickDesigner.song.value!.hasEdit, isTrue);
    double wants() => tempoPlanFor(176, z.options).kickBpm(176);
    z
      ..result = null
      ..busy = true
      ..setMixOn(false);
    for (final style in ['Terror', 'Hardstyle', 'Industrial']) {
      z.applyPreset(presetNamed(style)!);
      final s = KickDesigner.song.value!;
      expect((s.style, s.hasEdit), (style, false));
      expect(s.at.bpm, closeTo(wants(), 1e-6), reason: style);
      expect(KickDesigner.listening.value, isNull);
      expect(KickDesigner.bed.value, isNull);
    }
    // The settings of the tempo count too.
    z.update((o) => o.targetBpm = 200);
    z.update((o) => o.maxBpm = 210);
    expect(KickDesigner.song.value!.at.bpm, closeTo(wants(), 1e-6));
    // One nobody knows yet is not listened to while an edit is made.
    z
      ..picked = '${dir.path}/other.mp3'
      ..setMixOn(false);
    expect(KickDesigner.song.value, isNull);
    expect(KickDesigner.listening.value, isNull);
    z
      ..busy = false
      ..setMixOn(false);
    expect(KickDesigner.listening.value, isNotNull);
  });

  test('a song nobody has made anything of is listened to', () async {
    z.pickSong('${dir.path}/new.mp3');
    KickDesigner.window.open();
    expect(KickDesigner.song.value, isNull);
    expect(KickDesigner.listening.value, 'Listening to your song...');
    // (There is nothing here to listen with: it says no song again.)
    for (var i = 0; i < 100 && KickDesigner.listening.value != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(KickDesigner.listening.value, isNull);
  });

  test('used alone, with other styles, and only its gallop', () {
    KickUse of(KickUseWay w, DesignMode m, [List<String> styles = const []]) =>
        KickUse(w, lib.use('k_a', mode: m, share: .75)!, 'x', styles: styles);
    KickDesigner.onUse!(of(KickUseWay.only, DesignMode.only));
    expect(z.kickUsed!.mode, DesignMode.only);
    expect(z.options.style, startsWith('own:k_a@'));
    KickDesigner.onUse!(
      of(KickUseWay.join, DesignMode.join, ['Uptempo', 'Hardstyle']),
    );
    expect(z.options.style, 'Uptempo');
    expect(z.styleMix, ['Hardstyle']);
    expect((z.kickUsed!.mode, z.kickUsed!.share), (DesignMode.join, .75));
    KickDesigner.onUse!(of(KickUseWay.gallop, DesignMode.gallop));
    expect(z.options.style, 'Uptempo');
    expect(z.kickUsed!.mode, DesignMode.gallop);
    expect(fronts, [false, false, false]);
    expect(KickDesignerLink.placing.value, isNull);
  });

  test('only its gallop, after it played alone: in the style there was', () {
    z.applyPreset(presetNamed('Hardstyle')!);
    expect(KickDesigner.styles!(), ['Hardstyle']);
    KickDesigner.onUse!(
      KickUse(KickUseWay.only, lib.use('k_a', mode: DesignMode.only)!, 'x'),
    );
    expect(KickDesigner.styles!(), ['Hardstyle']);
    KickDesigner.onUse!(
      KickUse(KickUseWay.gallop, lib.use('k_a', mode: DesignMode.gallop)!, 'x'),
    );
    expect(z.options.style, 'Hardstyle');
    z.stopKick();
    expect(z.options.style, 'Hardstyle');
  });

  test('while an edit is made it waits until that is done', () {
    z.busy = true;
    KickDesigner.onUse!(
      KickUse(KickUseWay.only, lib.use('k_a', mode: DesignMode.only)!, 'x'),
    );
    expect(z.kickUsed, isNull);
    z
      ..busy = false
      ..setMixOn(false);
    expect(z.kickUsed, isNotNull);
  });

  test('for a part or one kick the editor comes to the front', () {
    z.editorCollapsed = true;
    final u = KickUse(KickUseWay.one, lib.use('k_a')!, 'x');
    KickDesigner.onUse!(u);
    expect(KickDesignerLink.placing.value, same(u));
    expect(z.editorCollapsed, isFalse);
    expect(z.kickUsed, isNull);
    expect(fronts, [true]);
  });
}
