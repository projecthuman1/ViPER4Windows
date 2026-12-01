import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/update_service.dart';

void main() {
  test('version comparison', () {
    expect(UpdateService.isNewer('2.5.0', '2.4.0'), isTrue);
    expect(UpdateService.isNewer('v2.10.0-ph1', '2.9.9'), isTrue);
    expect(UpdateService.isNewer('2.4.0', '2.4.0'), isFalse);
    expect(UpdateService.isNewer('v2.4.0-ph1', '2.5.0'), isFalse);
    expect(UpdateService.isNewer('3.0.0', '2.99.99'), isTrue);
  });

  // Talks to GitHub and downloads the installer; opt in with V4W_NETWORK_TESTS=1.
  test(
    'check + download latest release',
    () async {
      final up = UpdateService.instance;
      await up.check();
      expect(up.phase, isNot(UpdatePhase.error), reason: up.error);
      final rel = up.latest!;
      // ignore: avoid_print
      print(
        'latest ${rel.tag} -> ${up.phase}, asset ${rel.setupSize} bytes, '
        'sha256 ${rel.sha256 ?? "(none)"}',
      );
      expect(rel.setupUrl, isNotNull);
      await up.download();
      expect(up.phase, UpdatePhase.ready, reason: up.error);
      final f = File(
        '${Directory.systemTemp.path}\\ViPER4Windows-update\\'
        'ViPER4Windows_Setup-${rel.version}.exe',
      );
      expect(f.lengthSync(), rel.setupSize);
      f.deleteSync();
    },
    skip: Platform.environment['V4W_NETWORK_TESTS'] == '1'
        ? false
        : 'network test (set V4W_NETWORK_TESTS=1)',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
