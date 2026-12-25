// Zaagify and Remake on a real song file, for the kick each press plays. It
// takes minutes, so it only runs with the song in ZAAG_SONG (a copy: the
// edits are made next to it).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final song = Platform.environment['ZAAG_SONG'];

  test(
    'a kick heard after a Remake is not the next Zaagify\'s again',
    () async {
      final dir = zaagTempDir('zaag_presses_');
      final z = ZaagService.instance
        ..settingsPath = '${dir.path}/zaag.json'
        ..libraryDir = '${dir.path}/library'
        ..builtInDir = '${dir.path}/builtin'
        ..liveDir = '${dir.path}/live'
        ..load(force: true)
        ..ffmpegPath =
            Platform.environment['ZAAG_FFMPEG'] ??
            r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
      z
        ..applyPreset(presetNamed('Hardtekk')!)
        ..startOver();
      await z.zaagify(song!);
      z
        ..applyPreset(presetNamed('Terror')!)
        ..startOver();
      await z.remake();
      expect(z.error, isNull);
      final heard = z.result!.picks['Terror']!.id;
      await z.zaagify(song);
      expect(z.error, isNull);
      expect(z.result!.picks['Terror']!.id, isNot(heard));
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: song == null ? 'needs a song in ZAAG_SONG' : false,
  );
}
