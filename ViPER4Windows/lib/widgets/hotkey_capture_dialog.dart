import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// Waits for a key combination and returns it (null when cancelled; Esc
/// cancels). It needs Ctrl, Alt or Win, so it doesn't get in the way of
/// typing. With [allowPlainKeys] (soundboard sounds), F13-F24 and the
/// numpad keys also work alone, after a warning.
///
/// The app's own shortcuts are off while it is open: Windows would keep
/// a registered combination from reaching the dialog and run it instead
/// (play a sound into the call, stop everything...).
Future<HotkeyBinding?> showHotkeyCaptureDialog(
  BuildContext context, {
  required String title,
  bool allowPlainKeys = false,
}) async {
  final hk = HotkeyService.instance;
  // (Not awaited: the flag stops presses at once; Windows lets the keys
  // through as soon as they are unregistered.)
  unawaited(hk.suspend());
  try {
    return await showDialog<HotkeyBinding>(
      context: context,
      builder: (ctx) =>
          _CaptureDialog(title: title, allowPlainKeys: allowPlainKeys),
    );
  } finally {
    // Not awaited: the caller registers the new shortcut right after,
    // which queues behind this.
    unawaited(hk.resume());
  }
}

class _CaptureDialog extends StatefulWidget {
  const _CaptureDialog({required this.title, required this.allowPlainKeys});
  final String title;
  final bool allowPlainKeys;

  @override
  State<_CaptureDialog> createState() => _CaptureDialogState();
}

class _CaptureDialogState extends State<_CaptureDialog> {
  final _focus = FocusNode();
  late String _hint = widget.allowPlainKeys
      ? 'Press the keys now, e.g. Ctrl + Alt + 1. A numpad key or F13-F24 '
            'also works alone.'
      : 'Press the keys now, e.g. Ctrl + Alt + V';

  /// A key without modifiers, waiting for "Use it".
  HotkeyBinding? _plain;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.handled;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.pop(context);
      return KeyEventResult.handled;
    }
    final kb = HardwareKeyboard.instance;
    var mods = 0;
    if (kb.isControlPressed) mods |= modCtrl;
    if (kb.isAltPressed) mods |= modAlt;
    if (kb.isShiftPressed) mods |= modShift;
    if (kb.isMetaPressed) mods |= modWin;
    final vk = vkFromLogicalKey(e.logicalKey);
    if (vk == null) return KeyEventResult.handled; // a modifier alone
    if (mods == 0 && widget.allowPlainKeys && isPlainHotkeyKey(vk)) {
      setState(() => _plain = HotkeyBinding(0, vk));
      return KeyEventResult.handled;
    }
    if (mods == 0 || mods == modShift) {
      setState(() {
        _plain = null;
        _hint = widget.allowPlainKeys
            ? 'Use Ctrl, Alt or Win with the key (only a numpad key or '
                  'F13-F24 works alone).'
            : 'Use Ctrl, Alt or Win with the key, so it '
                  "doesn't get in the way of typing.";
      });
      return KeyEventResult.handled;
    }
    Navigator.pop(context, HotkeyBinding(mods, vk));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final plain = _plain;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: ContentDialog(
        title: Text(widget.title),
        content: plain == null
            ? Text(_hint)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${plain.text} alone'),
                  const SizedBox(height: 8),
                  const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        FluentIcons.warning,
                        size: 14,
                        color: Color(0xFFFFAB40),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'This key will stop working in other apps while '
                          'ViPER4Windows runs.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.subtitleText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
        actions: [
          Button(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(context),
          ),
          if (plain != null)
            FilledButton(
              child: Text('Use ${plain.text}'),
              onPressed: () => Navigator.pop(context, plain),
            ),
        ],
      ),
    );
  }
}
