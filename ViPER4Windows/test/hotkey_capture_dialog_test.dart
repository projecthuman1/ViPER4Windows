import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/widgets/hotkey_capture_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('v4w/hotkeys');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final hk = HotkeyService.instance;
  final calls = <String>[];
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('v4w_capture_');
    hk.settingsPath = '${dir.path}\\hotkeys.json';
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    dir.deleteSync(recursive: true);
  });

  testWidgets('the shortcuts are off while the dialog is open', (t) async {
    final pressed = <HotkeyAction>[];
    hk.onAction = pressed.add;
    addTearDown(() => hk.onAction = null);
    HotkeyBinding? got;
    late BuildContext ctx;
    await t.pumpWidget(
      FluentApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final done = showHotkeyCaptureDialog(
      ctx,
      title: 'Pick',
    ).then((b) => got = b);
    await t.pumpAndSettle();
    // (The channel answers in real time.)
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    expect(hk.suspended, isTrue);
    expect(calls, contains('unregisterAll'));
    expect(calls, isNot(contains('register')));
    // What Windows would still send is ignored: nothing fires.
    hk.pressed(HotkeyAction.soundboardStop.index + 1);
    expect(pressed, isEmpty);

    calls.clear();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyX);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyX);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    await done;
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    expect(got!.text, 'Ctrl + Alt + X');
    expect(hk.suspended, isFalse);
    expect(calls, contains('register'), reason: 'on again after');
  });
}
