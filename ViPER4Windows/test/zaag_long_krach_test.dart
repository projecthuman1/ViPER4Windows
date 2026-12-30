// "KRACH kicks": Driven for everyone, Rough in what was made before there was
// a choice, and what was saved with other kicks keeps the very ones it had.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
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
    test('someone new, and someone from before, has the driven ones', () {
      expect(z.options.longKrach, LongKrach.driven);
      File(z.settingsPath).writeAsStringSync(
        jsonEncode({'options': (ZaagOptions()..style = 'KRACH').toJson()}),
      );
      z.load(force: true);
      expect(z.options.style, 'KRACH');
      expect(z.options.longKrach, LongKrach.driven);
    });

    test('settings that came with the electric ones get the driven ones', () {
      z.update((o) => o.longKrach = LongKrach.electric);
      z.load(force: true);
      expect(z.options.longKrach, LongKrach.driven);
    });

    test('rough is a choice that stays, until Start over', () {
      z.update((o) => o.longKrach = LongKrach.rough);
      z.load(force: true);
      expect(z.options.longKrach, LongKrach.rough);
      z.applyPreset(presetNamed('Terror')!);
      expect(z.options.longKrach, LongKrach.rough);
      z.startOver();
      expect(z.options.longKrach, LongKrach.driven);
      expect(z.asItComes, isTrue);
    });

    test('an edit from before says nothing about it, and is rough', () {
      final old = ZaagOptions.fromJson({'style': 'KRACH'});
      expect(old.longKrach, LongKrach.rough);
      expect(old.toJson().containsKey('longKrach'), isFalse);
      final e = ZaagEdits.fromJson({...ZaagEdits.empty('x', 4).toJson()});
      expect(e.settingsOf(old).toJson(), old.toJson());
      // (One made with the electric or the driven ones keeps them.)
      for (final k in [LongKrach.electric, LongKrach.driven]) {
        final o = ZaagOptions(longKrach: k).toJson();
        expect(ZaagOptions.fromJson(o).longKrach, k);
      }
      final now = ZaagOptions(longKrach: LongKrach.driven).toJson();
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

    test('all three are struck apart', () {
      final all = [for (final k in LongKrach.values) struck(k, 'krach_wall')];
      expect(all[0], isNot(all[1]));
      expect(all[1], isNot(all[2]));
      expect(all[0], isNot(all[2]));
      final keys = {
        for (final k in LongKrach.values)
          BankStriker(
            ZaagOptions(longKrach: k),
            kickBeat: _beat,
            sr: 44100,
          ).key,
      };
      expect(keys, hasLength(3));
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

    test('one saved with an electric kick keeps it, with its gallop too', () {
      const base = KickBase('KRACH', 'krach_wall');
      for (final move in [
        <BeatMove>[],
        [BeatMove(Gallop.favourite)],
      ]) {
        final now = KickDesign(
          id: 'k_a',
          base: base,
          beats: 4,
          metalDb: 2,
          move: move,
        );
        expect(now.toJson()['driven'], isTrue);
        final was = KickDesign.fromJson(now.toJson()..remove('driven'))!;
        expect(was.calm, isTrue);
        expect(was.driven, isFalse);
        expect(was.copyWith(lowDb: 1).driven, isFalse);
        expect(was.sound, isNot(now.sound));
        final electric = strikeDesign(was, _long());
        expect(electric, strikeDesign(was, _long().electric));
        expect(electric, strikeDesign(now, _long().electric));
        expect(electric, isNot(strikeDesign(now, _long())));
      }
    });

    test('the ready-made kicks are those that were picked', () {
      for (final k in readyKicks) {
        expect(k.base.style == 'KRACH' && k.driven, isFalse);
      }
    });

    group('a driven one', () {
      double low(Float32List x, double from, double to) {
        const hz = 46.25;
        final n = x.length ~/ 2;
        var a = 0.0, b = 0.0, c = 0;
        for (
          var i = (from * _beat * 44100).round();
          i < math.min(n, (to * _beat * 44100).round());
          i++
        ) {
          final v = (x[2 * i] + x[2 * i + 1]) / 2;
          final t = 2 * math.pi * hz * i / 44100;
          a += v * math.cos(t);
          b += v * math.sin(t);
          c++;
        }
        return 20 * math.log(2 * math.sqrt(a * a + b * b) / c) / math.ln10;
      }

      for (final f in krachFlavors) {
        test('${f.id}: whole, deep and without a gap', () {
          for (var v = 0; v < 3; v++) {
            for (final held in [false, true]) {
              final beats = held ? 4.0 : 1.0;
              final s = BeatStrike(
                homeHz: 46.25,
                beat: _beat,
                sec: beats * _beat,
                held: held,
                cut: held ? KickCut.double : KickCut.whole,
                variation: v,
              );
              final x = f.strike(s);
              expect(x, f.strike(s), reason: 'the same every time');
              expect(x, hasLength(2 * s.frames));
              var top = 0.0;
              for (final y in x) {
                expect(y.isFinite, isTrue);
                top = math.max(top, y.abs());
              }
              expect(top, inInclusiveRange(0.6, 0.8901));
              if (!held) continue;
              // The low of a long one is one note: as loud in every beat, and
              // in every half of them.
              final all = [
                for (var h = 2; h < 8; h++) low(x, h / 2, (h + 1) / 2),
              ];
              expect(
                all.reduce(math.max) - all.reduce(math.min),
                lessThan(3),
                reason: '$all',
              );
              expect(all.reduce(math.min), greaterThan(-12));
            }
          }
        });
      }

      test('a gallop moves its metal, and never its low', () {
        for (final f in krachFlavors) {
          final base = KickBase('KRACH', f.id);
          final k = KickDesign(
            id: 'k_a',
            base: base,
            beats: 4,
            move: [BeatMove(Gallop.favourite)],
          );
          expect(krachChain(f.id, 0), isNotNull, reason: f.id);
          final plain = strikeRaw(KickDesign(id: 'k_b', base: base), _long());
          final x = strikeRaw(k, _long());
          expect(x, isNot(plain), reason: f.id);
          // The hit is the same one.
          for (var i = 0; i < 2 * 0.035 * 44100; i++) {
            expect(x[i], closeTo(plain[i], 0.12), reason: '${f.id} $i');
          }
          final all = [for (var h = 2; h < 8; h++) low(x, h / 2, (h + 1) / 2)];
          expect(
            all.reduce(math.max) - all.reduce(math.min),
            lessThan(2),
            reason: '${f.id} $all',
          );
        }
      });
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
    expect(find.text('KRACH kicks'), findsOneWidget);
    await t.tap(find.byType(ComboBox<LongKrach>));
    await t.pumpAndSettle();
    await t.tap(find.text(LongKrach.rough.label).last);
    await t.pumpAndSettle();
    expect(z.options.longKrach, LongKrach.rough);
    z.tuneAdvanced = false;
  });
}
