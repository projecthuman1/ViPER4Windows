#ifndef RUNNER_HOTKEYS_H_
#define RUNNER_HOTKEYS_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// "v4w/hotkeys" MethodChannel: system-wide keyboard shortcuts through the
// standard RegisterHotKey API (no keyboard hooks). WM_HOTKEY messages for
// [window] are forwarded to Dart as "pressed" with the shortcut id.
void RegisterHotkeysChannel(flutter::BinaryMessenger* messenger, HWND window);

// Call from the window procedure for WM_HOTKEY.
void HotkeysOnMessage(WPARAM id);

#endif  // RUNNER_HOTKEYS_H_
