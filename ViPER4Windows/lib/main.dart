import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/app.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/pages/kick_designer_link.dart';
import 'package:viper4windows/services/apo_registration_service.dart';
import 'package:viper4windows/services/autostart_service.dart';
import 'package:viper4windows/services/backup_service.dart';
import 'package:viper4windows/services/auto_preset_service.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/control_dispatch.dart';
import 'package:viper4windows/services/control_pipe_server.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/latency_service.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/second_window.dart';
import 'package:viper4windows/services/settings_service.dart';
import 'package:viper4windows/services/shared_memory_service.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';
import 'package:viper4windows/services/update_service.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/tts/tts_service.dart';
import 'package:viper4windows/widgets/setup_wizard.dart';
import 'package:window_manager/window_manager.dart';

typedef _CreateMutexW =
    IntPtr Function(
      Pointer lpAttributes,
      Int32 bInitialOwner,
      Pointer<Utf16> lpName,
    );
typedef _CreateMutexWDart =
    int Function(
      Pointer lpAttributes,
      int bInitialOwner,
      Pointer<Utf16> lpName,
    );
typedef _GetLastError = Uint32 Function();
typedef _GetLastErrorDart = int Function();

const _errorAlreadyExists = 183;

bool _acquireSingleInstanceLock() {
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final createMutex = kernel32.lookupFunction<_CreateMutexW, _CreateMutexWDart>(
    'CreateMutexW',
  );
  final getLastError = kernel32
      .lookupFunction<_GetLastError, _GetLastErrorDart>('GetLastError');
  final name = 'Global\\ViPER4Windows_SingleInstance'.toNativeUtf16();
  final handle = createMutex(nullptr, 1, name);
  final error = getLastError();
  calloc.free(name);
  if (handle == 0) return true;
  return error != _errorAlreadyExists;
}

final _log = AppLogger('Main');

late final bool isAutoStart;

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  allowSecondWindows();
  isAutoStart = args.contains('--autostart');
  _log.info('App starting, args=$args, autostart=$isAutoStart');

  if (!_acquireSingleInstanceLock()) {
    _log.warning('Another instance running, exiting');
    exit(0);
  }
  _log.info('Single instance lock acquired');

  await windowManager.ensureInitialized();
  const windowOptions = WindowOptions(
    size: Size(1100, 720),
    minimumSize: Size(1100, 720),
    center: true,
    title: 'ViPER4Windows - Projecthuman1 Edition',
  );
  if (!isAutoStart) {
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final shm = SharedMemoryService();
  final settings = SettingsService();
  final viperState = ViperState(shm: shm, settings: settings);

  await viperState.loadSettings();
  // Only new installs get the setup wizard, not people updating.
  if (!viperState.freshInstall && !FirstRun.done) FirstRun.markDone();
  LatencyService.instance.attach(shm);
  _log.info('Settings loaded, launching UI');

  ApoRegistrationService().ensureProtectedAudioDGDisabled();
  unawaited(AutostartService.migrate());

  // Mixer keeps routing apps even while the window is hidden in the tray.
  unawaited(MixerService.instance.start());
  unawaited(UpdateService.instance.start());
  BackupService.instance.start();
  AutoPresetService.instance.start(viperState);
  unawaited(HotkeyService.instance.start());
  // After the hotkeys: it registers the sounds' shortcuts there (the
  // registrations run one after another, so the order is safe).
  unawaited(SoundboardService.instance.start());
  unawaited(VoiceService.instance.start());
  unawaited(TtsService.instance.init());
  // (The user's own kicks, for the Zaagify page and the kick designer.)
  unawaited(DesignStore.instance.load());
  KickDesignerLink.instance.start();

  final dispatch = ControlDispatch(viperState);
  final pipeServer = ControlPipeServer(dispatch.dispatch);
  unawaited(pipeServer.start());

  runApp(
    ChangeNotifierProvider<ViperState>(
      create: (_) => viperState,
      child: const ViperApp(),
    ),
  );
}
