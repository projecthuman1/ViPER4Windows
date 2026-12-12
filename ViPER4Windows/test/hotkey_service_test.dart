import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/hotkey_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('v4w/hotkeys');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final hk = HotkeyService.instance;
  final calls = <MethodCall>[];
  // Shortcut ids Windows refuses.
  final refused = <int>{};
  late Directory dir;
  // The next register call waits for this (a slow registration).
  Completer<void>? hold;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('v4w_hotkeys_');
    hk.settingsPath = '${dir.path}\\hotkeys.json';
    calls.clear();
    refused.clear();
    hold = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'register') {
        final h = hold;
        hold = null;
        if (h != null) await h.future;
        return !refused.contains((call.arguments as Map)['id']);
      }
      return null;
    });
    hk.soundHotkeys = null;
    hk.onSound = null;
    hk.onAction = null;
    await hk.reload();
    calls.clear();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    hk.soundHotkeys = null;
    hk.onSound = null;
    dir.deleteSync(recursive: true);
  });

  List<int> registeredIds() => [
    for (final c in calls)
      if (c.method == 'register') (c.arguments as Map)['id'] as int,
  ];

  test('action ids are unchanged; the soundboard ones come last', () {
    final names = HotkeyAction.values.map((a) => a.name).toList();
    expect(names.indexOf('ttsStop'), 10);
    expect(names.sublist(11), ['soundboardStop', 'soundboardOpen']);
    final stop = hk.bindings[HotkeyAction.soundboardStop]!;
    expect(stop.text, 'Ctrl + Alt + X');
    expect(stop.enabled, isTrue);
    final open = hk.bindings[HotkeyAction.soundboardOpen]!;
    expect(open.text, 'Ctrl + Alt + P');
    expect(open.enabled, isFalse);
    // Every default is unique.
    final combos = {for (final b in hk.bindings.values) '${b.mods}+${b.vk}'};
    expect(combos.length, HotkeyAction.values.length);
  });

  test('sound shortcuts get ids from 0x1000 and call onSound', () async {
    hk.soundHotkeys = () => [
      SoundHotkey('sa', 'Honk', const HotkeyBinding(modCtrl, 0x61)),
      SoundHotkey(
        'sb',
        'Off',
        const HotkeyBinding(modCtrl, 0x62, enabled: false),
      ),
      SoundHotkey('sc', 'Boom', const HotkeyBinding(0, 0x63)),
    ];
    String? pressedSound;
    HotkeyAction? pressedAction;
    hk.onSound = (id) => pressedSound = id;
    hk.onAction = (a) => pressedAction = a;
    await hk.refresh();
    final ids = registeredIds();
    // The enabled actions keep index + 1.
    expect(ids, contains(HotkeyAction.ttsStop.index + 1));
    expect(ids, contains(HotkeyAction.soundboardStop.index + 1));
    expect(ids, isNot(contains(HotkeyAction.soundboardOpen.index + 1)));
    expect(ids.where((i) => i >= HotkeyService.soundIdBase), [0x1000, 0x1001]);
    hk.pressed(0x1000);
    expect(pressedSound, 'sa');
    hk.pressed(0x1001);
    expect(pressedSound, 'sc');
    pressedSound = null;
    hk.pressed(0x1002); // not registered
    expect(pressedSound, isNull);
    hk.pressed(HotkeyAction.soundboardStop.index + 1);
    expect(pressedAction, HotkeyAction.soundboardStop);
  });

  test('a sound shortcut Windows refuses is reported', () async {
    hk.soundHotkeys = () => [
      SoundHotkey('sa', 'Honk', const HotkeyBinding(modCtrl, 0x61)),
      SoundHotkey('sb', 'Boom', const HotkeyBinding(modCtrl, 0x62)),
    ];
    refused.add(0x1001);
    await hk.refresh();
    expect(hk.soundConflicts, {'sb'});
    refused.clear();
    await hk.refresh();
    expect(hk.soundConflicts, isEmpty);
  });

  test('whoUses finds clashes and skips what is being changed', () {
    hk.soundHotkeys = () => [
      SoundHotkey('sa', 'Honk', const HotkeyBinding(modCtrl, 0x61)),
      SoundHotkey(
        'sb',
        'Off',
        const HotkeyBinding(modCtrl, 0x62, enabled: false),
      ),
    ];
    final v = hk.bindings[HotkeyAction.toggleEffects]!;
    // Sound vs action.
    expect(hk.whoUses(v.mods, v.vk), HotkeyAction.toggleEffects.label);
    expect(
      hk.whoUses(v.mods, v.vk, ignoreAction: HotkeyAction.toggleEffects),
      isNull,
    );
    // Action or sound vs sound.
    expect(hk.whoUses(modCtrl, 0x61), 'Soundboard: Honk');
    expect(hk.whoUses(modCtrl, 0x61, ignoreSoundId: 'sa'), isNull);
    // A disabled one is free.
    expect(hk.whoUses(modCtrl, 0x62), isNull);
    // A disabled action is free too.
    final open = hk.bindings[HotkeyAction.soundboardOpen]!;
    expect(hk.whoUses(open.mods, open.vk), isNull);
  });

  test('two refreshes never interleave', () async {
    hk.soundHotkeys = () => [
      SoundHotkey('sa', 'Honk', const HotkeyBinding(modCtrl, 0x61)),
    ];
    hold = Completer<void>();
    final h = hold!;
    final a = hk.refresh();
    final b = hk.refresh();
    await pumpEventQueue();
    h.complete();
    await Future.wait([a, b]);
    final methods = calls.map((c) => c.method).toList();
    final perPass = 1 + methods.where((m) => m == 'register').length ~/ 2;
    expect(methods.where((m) => m == 'unregisterAll').length, 2);
    // unregisterAll, all registers, unregisterAll, all registers.
    expect(methods.first, 'unregisterAll');
    expect(methods[perPass], 'unregisterAll');
    expect(methods.sublist(1, perPass).every((m) => m == 'register'), isTrue);
  });

  test('reload keeps the sound shortcuts', () async {
    hk.soundHotkeys = () => [
      SoundHotkey('sa', 'Honk', const HotkeyBinding(modCtrl, 0x61)),
    ];
    await hk.reload();
    expect(registeredIds(), contains(0x1000));
  });

  test('numpad operators and F13-F24 can be plain keys', () {
    expect(vkFromLogicalKey(LogicalKeyboardKey.numpadMultiply), 0x6A);
    expect(vkFromLogicalKey(LogicalKeyboardKey.numpadAdd), 0x6B);
    expect(vkFromLogicalKey(LogicalKeyboardKey.numpadSubtract), 0x6D);
    expect(vkFromLogicalKey(LogicalKeyboardKey.numpadDecimal), 0x6E);
    expect(vkFromLogicalKey(LogicalKeyboardKey.numpadDivide), 0x6F);
    expect(vkFromLogicalKey(LogicalKeyboardKey.numpad7), 0x67);
    expect(vkFromLogicalKey(LogicalKeyboardKey.f13), 0x7C);
    expect(vkName(0x6A), 'Num *');
    expect(vkName(0x6F), 'Num /');
    expect(const HotkeyBinding(0, 0x6B).text, 'Num +');
    expect(isPlainHotkeyKey(0x61), isTrue);
    expect(isPlainHotkeyKey(0x6D), isTrue);
    expect(isPlainHotkeyKey(0x7C), isTrue);
    expect(isPlainHotkeyKey(0x87), isTrue);
    expect(isPlainHotkeyKey(0x70), isFalse); // F1
    expect(isPlainHotkeyKey(0x41), isFalse); // A
  });

  test('while a shortcut is picked, none is registered or fires', () async {
    final pressed = <HotkeyAction>[];
    hk.onAction = pressed.add;
    await hk.suspend();
    expect(calls.map((c) => c.method), ['unregisterAll']);
    expect(hk.suspended, isTrue);
    hk.pressed(HotkeyAction.toggleEffects.index + 1);
    expect(pressed, isEmpty);
    // A refresh meanwhile keeps them off.
    calls.clear();
    await hk.refresh();
    expect(registeredIds(), isEmpty);
    calls.clear();
    await hk.resume();
    expect(hk.suspended, isFalse);
    expect(registeredIds(), isNotEmpty);
    hk.pressed(HotkeyAction.toggleEffects.index + 1);
    expect(pressed, [HotkeyAction.toggleEffects]);
  });

  test('turning on an action whose keys a sound has is refused', () async {
    final open = hk.bindings[HotkeyAction.soundboardOpen]!;
    expect(open.enabled, isFalse);
    hk.soundHotkeys = () => [
      SoundHotkey('s1', 'Airhorn', open.copyWith(enabled: true)),
    ];
    await hk.refresh();
    final who = await hk.setEnabled(HotkeyAction.soundboardOpen, true);
    expect(who, 'Soundboard: Airhorn');
    expect(hk.bindings[HotkeyAction.soundboardOpen]!.enabled, isFalse);
    expect(hk.soundConflicts, isEmpty);
    // Off is always fine.
    expect(await hk.setEnabled(HotkeyAction.toggleEffects, false), isNull);
    expect(hk.bindings[HotkeyAction.toggleEffects]!.enabled, isFalse);
  });

  test('a sound with an action\'s keys says which action has them', () async {
    final stop = hk.bindings[HotkeyAction.soundboardStop]!;
    hk.soundHotkeys = () => [
      SoundHotkey('s1', 'Airhorn', stop),
      SoundHotkey('s2', 'Bruh', const HotkeyBinding(modCtrl, 0x61)),
    ];
    refused.add(HotkeyService.soundIdBase + 1);
    await hk.refresh();
    expect(
      hk.soundConflictText('s1'),
      contains(HotkeyAction.soundboardStop.label),
    );
    // (Not handed to Windows at all.)
    expect(
      calls.where(
        (c) =>
            c.method == 'register' &&
            (c.arguments as Map)['vk'] == stop.vk &&
            (c.arguments as Map)['id'] as int >= HotkeyService.soundIdBase,
      ),
      isEmpty,
    );
    expect(hk.soundConflictText('s2'), isNull);
  });

  test('a wrong "enabled" value in a file does not throw', () {
    expect(
      HotkeyBinding.fromJson({'mods': 2, 'vk': 65, 'enabled': 'yes'})!.enabled,
      isTrue,
    );
  });
}
