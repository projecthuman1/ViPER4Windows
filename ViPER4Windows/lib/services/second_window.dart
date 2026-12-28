// A second window of the app, in the same isolate as the first one.
//
// Flutter's own interface for windows is still internal and changes without
// notice, so everything of it that the app uses is in this one file. If it
// does not work (another version, another system), [SecondWindow] says
// [SecondWindow.inPanel] and the same content opens inside the main window.
// To be tried by hand after every upgrade of Flutter (see
// test/second_window_test.dart for what can be tested without a window).
//
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:ffi' hide Size;
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/src/foundation/_features.dart' as features;
import 'package:flutter/src/widgets/_window.dart';
import 'package:flutter/src/widgets/_window_win32.dart';
import 'package:viper4windows/services/file_logger.dart';

final _log = AppLogger('Window');

/// Where a window is when it is neither maximized nor minimized, its frame
/// included, in the pixels of the screens.
typedef WindowPlace = ({double x, double y, double w, double h});

/// Lets the app open more windows. Once, after the binding is there and
/// before runApp: the app's widgets are built another way with it.
void allowSecondWindows() {
  if (Platform.isWindows) features.isWindowingEnabled = true;
}

/// One more window of the app, at most once open. [SecondWindowHost] shows it.
class SecondWindow extends ChangeNotifier {
  final String title;

  /// How big its content is at first, and at least: in a smaller window it is
  /// drawn smaller (see [AtLeast]).
  final Size first, least;

  /// What is in it: a whole app, with its own theme and overlay.
  final Widget Function(SecondWindow window) content;

  /// Told where the window was when it closes.
  final void Function(WindowPlace place)? onPlace;

  /// Makes the window; tests give one that fails.
  final RegularWindowController Function(SecondWindow window) _make;

  SecondWindow({
    required this.title,
    required this.first,
    required this.least,
    required this.content,
    this.onPlace,
    @visibleForTesting RegularWindowController Function(SecondWindow)? make,
  }) : _make = make ?? _native;

  RegularWindowController? _window;
  bool _panel = false;

  /// Whether it is open: as a window of its own, or [inPanel].
  bool get isOpen => _window != null || _panel;

  /// Whether no window could be made and the main window has to show it.
  bool get inPanel => _panel;

  static bool _ready = false;

  static RegularWindowController _native(SecondWindow w) {
    if (!_ready) {
      WidgetsBinding.instance.windowingOwner = WindowingOwnerWin32();
      _ready = true;
    }
    return RegularWindowController(
      size: w.first,
      title: w.title,
      delegate: _Delegate(w),
    );
  }

  /// Opens it at [place] (null, or one that is on none of the screens any
  /// more: in the middle of the screen the app is on). If it is open already
  /// it comes to the front; there is never a second one.
  void open([WindowPlace? place]) {
    if (_panel) return;
    if (_window case final w?) {
      _try('come to the front', () => _Native.toFront(_handle(w)));
      return;
    }
    try {
      _window = _make(this);
    } catch (e) {
      _log.warning('No second window, it opens in the main one: $e');
      _panel = true;
      notifyListeners();
      return;
    }
    // (Not shown before its first picture is there, so it does not jump.)
    _try('be put in its place', () {
      final h = _handle(_window!);
      _Native.dress(h);
      if (place == null || !_Native.place(h, place)) _Native.center(h);
    });
    notifyListeners();
  }

  /// Closes it. Never asks.
  void close() {
    if (_panel) {
      _panel = false;
      notifyListeners();
      return;
    }
    final w = _window;
    if (w == null) return;
    tellPlace();
    w.destroy(); // (Windows tells the delegate, and that tells [_gone].)
  }

  /// Tells [onPlace] where the window is now, for when the app ends with the
  /// window open.
  void tellPlace() {
    final w = _window, tell = onPlace;
    if (w == null || tell == null) return;
    _try('say where it is', () {
      if (_Native.placeOf(_handle(w)) case final p?) tell(p);
    });
  }

  void _gone() {
    if (_window == null) return;
    _window = null;
    notifyListeners();
  }

  /// (What only makes the window nicer never keeps it from opening.)
  void _try(String what, void Function() f) {
    try {
      f();
    } catch (e) {
      _log.warning('The window could not $what: $e');
    }
  }

  static int _handle(RegularWindowController w) =>
      (w as WindowControllerWin32).windowHandle.address;

  /// The handle Windows has for it; 0: there is no window.
  @visibleForTesting
  int get handle => _window == null ? 0 : _handle(_window!);
}

class _Delegate with RegularWindowControllerDelegate {
  final SecondWindow window;
  _Delegate(this.window);

  @override
  void onWindowCloseRequested(RegularWindowController controller) =>
      window.close();

  @override
  void onWindowDestroyed() {
    super.onWindowDestroyed();
    window._gone();
  }
}

/// The app's [child] with [window] beside it whenever that is open. Around
/// the app itself, so that the second window has everything above it too.
class SecondWindowHost extends StatelessWidget {
  final SecondWindow window;
  final Widget child;
  const SecondWindowHost({
    super.key,
    required this.window,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: window,
    builder: (context, child) => ViewAnchor(
      view: switch (window._window) {
        null => null,
        final w => RegularWindow(
          key: ObjectKey(w),
          controller: w,
          child: window.content(window),
        ),
      },
      child: child!,
    ),
    child: child,
  );
}

/// Gives its child never less than [size]: where there is less room it is drawn
/// smaller as a whole, so that nothing is cut off. (Windows does not keep the
/// second window from being pulled smaller: the limits of the main window
/// count for every window of the app.)
class AtLeast extends StatelessWidget {
  final Size size;
  final Widget child;
  const AtLeast({super.key, required this.size, required this.child});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final room = box.biggest;
      final scale = room.isEmpty
          ? 1.0
          : math.min(
              1.0,
              math.min(room.width / size.width, room.height / size.height),
            );
      final inside = room.isEmpty ? size : room / scale;
      return FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: inside,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: inside),
            child: child,
          ),
        ),
      );
    },
  );
}

// ---------------------------------------------------------------------------
// What Flutter does not do for the window: its icon, its colour, its place

final class _Rect extends Struct {
  @Int32()
  external int left, top, right, bottom;
}

final class _Placement extends Struct {
  @Uint32()
  external int length, flags, show;
  @Int32()
  external int minX, minY, maxX, maxY;
  external _Rect normal;
}

final class _Monitor extends Struct {
  @Uint32()
  external int size;
  external _Rect all, work;
  @Uint32()
  external int flags;
}

typedef _Num2 = Int32 Function(IntPtr, Int32);
typedef _Send = IntPtr Function(IntPtr, Uint32, IntPtr, IntPtr);
typedef _Load = IntPtr Function(IntPtr, IntPtr, Uint32, Int32, Int32, Uint32);
typedef _GetPlace = Int32 Function(IntPtr, Pointer<_Placement>);
typedef _FromRect = IntPtr Function(Pointer<_Rect>, Uint32);
typedef _GetMonitor = Int32 Function(IntPtr, Pointer<_Monitor>);
typedef _GetRect = Int32 Function(IntPtr, Pointer<_Rect>);
typedef _SetPos =
    Int32 Function(IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32);
typedef _Dwm = Int32 Function(IntPtr, Uint32, Pointer<Uint32>, Uint32);

abstract final class _Native {
  static final _user = DynamicLibrary.open('user32.dll');
  static final _one = <String, int Function(int)>{};
  static int _ask(String name, int h) => (_one[name] ??= _user
      .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(name))(h);

  static final _show = _user.lookupFunction<_Num2, int Function(int, int)>(
    'ShowWindow',
  );
  static final _send = _user
      .lookupFunction<_Send, int Function(int, int, int, int)>('SendMessageW');
  static final _load = _user
      .lookupFunction<_Load, int Function(int, int, int, int, int, int)>(
        'LoadImageW',
      );
  static final _module = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
        'GetModuleHandleW',
      );
  static final _dwm = DynamicLibrary.open('dwmapi.dll')
      .lookupFunction<_Dwm, int Function(int, int, Pointer<Uint32>, int)>(
        'DwmSetWindowAttribute',
      );
  static final _getPlace = _user
      .lookupFunction<_GetPlace, int Function(int, Pointer<_Placement>)>(
        'GetWindowPlacement',
      );
  static final _setPlace = _user
      .lookupFunction<_GetPlace, int Function(int, Pointer<_Placement>)>(
        'SetWindowPlacement',
      );
  static final _fromRect = _user
      .lookupFunction<_FromRect, int Function(Pointer<_Rect>, int)>(
        'MonitorFromRect',
      );
  static final _getMonitor = _user
      .lookupFunction<_GetMonitor, int Function(int, Pointer<_Monitor>)>(
        'GetMonitorInfoW',
      );
  static final _getRect = _user
      .lookupFunction<_GetRect, int Function(int, Pointer<_Rect>)>(
        'GetWindowRect',
      );
  static final _setPos = _user
      .lookupFunction<_SetPos, int Function(int, int, int, int, int, int, int)>(
        'SetWindowPos',
      );

  static void toFront(int h) {
    // (Not "restore" for every one: that makes a maximized window small.)
    if (_ask('IsIconic', h) & 0xffffffff != 0) _show(h, 9);
    _ask('SetForegroundWindow', h);
  }

  /// The app's icon and a dark title bar in the colour of the content.
  static void dress(int h) {
    const icon = 101; // IDI_APP_ICON in windows/runner/resource.h
    final me = _module(0);
    for (final (kind, metric) in const [(0, 49), (1, 11)]) {
      final px = _ask('GetSystemMetrics', metric) & 0xffff;
      final i = _load(me, icon, 1, px, px, 0x8000); // (shared: never freed)
      if (i != 0) _send(h, 0x80, kind, i);
    }
    final v = malloc<Uint32>();
    try {
      // Dark, then (where Windows can) the violet at the top of the page.
      for (final (what, value) in const [(20, 1), (35, 0x450F1E)]) {
        v.value = value;
        _dwm(h, what, v, 4);
      }
    } finally {
      malloc.free(v);
    }
  }

  /// The room for windows (the taskbar left out) of the screen that the app's
  /// window in front is on.
  static T _onScreen<T>(T Function(_Rect work) f) {
    final m = calloc<_Monitor>();
    try {
      m.ref.size = sizeOf<_Monitor>();
      final front = _user.lookupFunction<IntPtr Function(), int Function()>(
        'GetForegroundWindow',
      )();
      final screen = _user
          .lookupFunction<
            IntPtr Function(IntPtr, Uint32),
            int Function(int, int)
          >('MonitorFromWindow')(front, 1);
      if (_getMonitor(screen, m) == 0) throw StateError('no screen');
      return f(m.ref.work);
    } finally {
      calloc.free(m);
    }
  }

  static void center(int h) => _onScreen((work) {
    final p = calloc<_Rect>();
    _getRect(h, p);
    final r = p.ref;
    final ww = work.right - work.left, wh = work.bottom - work.top;
    final w = math.min(r.right - r.left, ww);
    final t = math.min(r.bottom - r.top, wh);
    _setPos(
      h,
      0,
      work.left + (ww - w) ~/ 2,
      work.top + (wh - t) ~/ 2,
      w,
      t,
      0x14, // keeps what is in front, and does not take the keyboard
    );
    calloc.free(p);
  });

  static WindowPlace? placeOf(int h) {
    final p = calloc<_Placement>();
    try {
      p.ref.length = sizeOf<_Placement>();
      if (_getPlace(h, p) == 0) return null;
      final r = p.ref.normal;
      return (
        x: r.left.toDouble(),
        y: r.top.toDouble(),
        w: (r.right - r.left).toDouble(),
        h: (r.bottom - r.top).toDouble(),
      );
    } finally {
      calloc.free(p);
    }
  }

  /// Puts the window at [at]; false: its title bar would be on no screen, so
  /// nobody could pull it back.
  static bool place(int h, WindowPlace at) {
    if (![at.x, at.y, at.w, at.h].every((v) => v.isFinite && v.abs() < 1e5)) {
      return false;
    }
    if (at.w < 200 || at.h < 150) return false;
    final p = calloc<_Placement>();
    try {
      final r = p.ref.normal
        ..left = at.x.round() + 60
        ..top = at.y.round() + 8
        ..right = (at.x + at.w).round() - 60
        ..bottom = at.y.round() + 28;
      final bar = calloc<_Rect>()..ref = r;
      final screen = _fromRect(bar, 0);
      calloc.free(bar);
      if (screen == 0) return false;
      p.ref
        ..length = sizeOf<_Placement>()
        ..show = 0;
      r
        ..left = at.x.round()
        ..top = at.y.round()
        ..right = (at.x + at.w).round()
        ..bottom = (at.y + at.h).round();
      return _setPlace(h, p) != 0;
    } finally {
      calloc.free(p);
    }
  }
}
