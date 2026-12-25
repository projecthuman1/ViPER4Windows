// Someone who opens Zaagify for the first time has a style picked, with its
// own tempo and kicks, and not settings of no style.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

void main() {
  test('a first start is on Uptempo, as it comes', () {
    final z = ZaagService.instance;
    final dir = zaagTempDir('zaag_first_');
    z
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin'
      ..load(force: true);
    expect(File(z.settingsPath).existsSync(), isFalse);
    expect(z.styleState.base, 'Uptempo');
    expect(z.styleState.modified, isFalse);
    expect(z.asItComes, isTrue);
    expect(z.options.kickFinish, KickFinish.studio);
    expect(z.options.randomize, Randomize.some);
    expect(tempoPlanFor(128, z.options).speed, greaterThan(1.4));

    // And it stays so once saved.
    final was = z.options.toJson();
    z
      ..save()
      ..load(force: true);
    expect(z.options.toJson(), was);
  });
}
