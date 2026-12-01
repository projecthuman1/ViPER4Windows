/// Saves settings and exits the app (same as tray → Quit). Set by the shell
/// once the UI exists; used by the updater and `v4w-cli quit`.
Future<void> Function()? quitAppHook;

Future<void> quitApp() async {
  final hook = quitAppHook;
  if (hook != null) await hook();
}
