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
  static const home = 0;
  static const output = 1;
  static const equalizer = 2;
  static const tone = 3;
  static const spatial = 4;
  static const dynamics = 5;
  static const mixer = 6;
  static const voice = 7;
  static const tts = 8;
  static const soundboard = 9;
  static const remaster = 10;
  static const zaagify = 11;
  static const devices = 12;
  static const presets = 13;
  static const driver = 14;
  static const settings = 15;
  static const updates = 16;
}
