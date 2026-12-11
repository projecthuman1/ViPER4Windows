// The app log stays the user's: tests never write into viper.log.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/file_logger.dart';

void main() {
  test('logging under flutter test leaves viper.log alone', () {
    expect(FileLogger.enabled, isFalse);
    final log = File(
      '${Platform.environment['APPDATA'] ?? ''}\\ViPER4Windows\\viper.log',
    );
    final before = log.existsSync() ? log.lengthSync() : -1;
    const AppLogger('Test').error('this must not reach viper.log');
    FileLogger.shared.logBatch('INFO', 'Test', ['nor this']);
    expect(log.existsSync() ? log.lengthSync() : -1, before);
  });
}
