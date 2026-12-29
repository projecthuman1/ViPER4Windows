// "Long KRACH kicks": Electric for everyone, Rough in what was made before there
// was a choice, and a rough one is the very kick it was.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_tuning.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_kick_krach.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;

const _beat = 60 / 170;

BeatStrike _long({bool calm = true}) => BeatStrike(
  homeHz: 46.25,
  beat: _beat,
  sec: 4 * _beat,
  sr: 44100,
  held: true,
  cut: KickCut.double,
  calm: calm,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = ZaagService.instance;

  setUpAll(() {
    final dir = zaagTempDir('zaag_long_krach_');
    z
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin'
      ..load(force: true);
  });

  group('what is saved', () {
    test('someone new, and someone from before, has the electric ones', () {
      expect(z.options.longKrach, LongKrach.electric);
      File(z.settingsPath).writeAsStringSync(
        jsonEncode({'options': (ZaagOptions()..style = 'KRACH').toJson()}),
      );
      z.load(force: true);
      expect(z.options.style, 'KRACH');
      expect(z.options.longKrach, LongKrach.electric);
    });

    test('rough is a choice that stays, until Start over', () {
      z.update((o) => o.longKrach = LongKrach.rough);
      z.load(force: true);
      expect(z.options.longKrach, LongKrach.rough);
      z.applyPreset(presetNamed('Terror')!);
      expect(z.options.longKrach, LongKrach.rough);
      z.startOver();
      expect(z.options.longKrach, LongKrach.electric);
      expect(z.asItComes, isTrue);
    });

    test('an edit from before says nothing about it, and is rough', () {
      final old = ZaagOptions.fromJson({'style': 'KRACH'});
      expect(old.longKrach, LongKrach.rough);
      expect(old.toJson().containsKey('longKrach'), isFalse);
      final e = ZaagEdits.fromJson({...ZaagEdits.empty('x', 4).toJson()});
      expect(e.settingsOf(old).toJson(), old.toJson());
      final now = ZaagOptions(longKrach: LongKrach.electric).toJson();
      expect(ZaagOptions.fromJson(now).longKrach, LongKrach.electric);
      now['longKrach'] = 'something newer';
      expect(ZaagOptions.fromJson(now).longKrach, LongKrach.rough);
    });

    test('a saved style from before leaves it as it is set', () {
      final u = UserStyle.fromJson({
        'name': 'Old',
        'options': (ZaagOptions()..style = 'KRACH').toJson(),
      })!;
      z.userStyles = [u];
      for (final k in LongKrach.values) {
        z.update((o) => o.longKrach = k);
        z.applyUserStyle(u);
        expect(z.options.longKrach, k);
      }
    });
  });

  group('the kicks', () {
    Float32List struck(LongKrach k, String flavor) {
      final s = BankStriker(
        ZaagOptions(longKrach: k)..style = 'KRACH',
        kickBeat: _beat,
        sr: 44100,
        takes: false,
      );
      final f = krachFlavors.firstWhere((f) => f.id == flavor);
      return s.strike(
        SynthBank(styleVoice('KRACH'), 0, f),
        const KickHit(0, 1, 4 * _beat, 1, sustain: true, kickBeat: _beat),
        0,
        6,
      );
    }

    test('rough ones and electric ones are struck apart', () {
      expect(
        struck(LongKrach.rough, 'krach_wall'),
        isNot(struck(LongKrach.electric, 'krach_wall')),
      );
      final keys = {
        for (final k in LongKrach.values)
          BankStriker(
            ZaagOptions(longKrach: k),
            kickBeat: _beat,
            sr: 44100,
          ).key,
      };
      expect(keys, hasLength(2));
    });

    test('a kick saved before stays rough, and so do all in a rough edit', () {
      const base = KickBase('KRACH', 'krach_wall');
      final now = KickDesign(id: 'k_a', base: base, metalDb: 2);
      final was = KickDesign.fromJson(now.toJson()..remove('calm'))!;
      final rough = strikeDesign(was, _long());
      expect(rough, strikeDesign(was, _long(calm: false)));
      expect(rough, strikeDesign(now, _long(calm: false)));
      expect(rough, isNot(strikeDesign(now, _long())));
    });
  });

  testWidgets('the choice in Advanced', (t) async {
    t.view.physicalSize = const Size(1100, 9000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    z
      ..startOver()
      ..applyPreset(presetNamed('KRACH')!)
      ..tuneAdvanced = true;
    await t.pumpWidget(
      FluentApp(
        home: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: z,
            builder: (_, _) => ZaagTuningCard(service: z),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Open all'));
    await t.pumpAndSettle();
    expect(find.text('Long KRACH kicks'), findsOneWidget);
    await t.tap(find.byType(ComboBox<LongKrach>));
    await t.pumpAndSettle();
    await t.tap(find.text(LongKrach.rough.label).last);
    await t.pumpAndSettle();
    expect(z.options.longKrach, LongKrach.rough);
    z.tuneAdvanced = false;
  });
}
