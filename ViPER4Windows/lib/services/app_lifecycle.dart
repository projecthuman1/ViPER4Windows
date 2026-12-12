/// Saves settings and exits the app (same as tray → Quit). Set by the shell
/// once the UI exists; used by the updater and `v4w-cli quit`.
Future<void> Function()? quitAppHook;

Future<void> quitApp() async {
  final hook = quitAppHook;
  if (hook != null) await hook();
}

/// Opens a page of the main window by its navigation index. Set by the shell.
void Function(int index)? openPageHook;

/// Navigation indexes used outside the shell.
abstract final class PageIndex {
  static const voice = 6;
  static const tts = 7;
  static const soundboard = 8;
  static const driver = 13;
}
