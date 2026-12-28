// The kick designer's window, as far as it can be tried without one: where no
// window can be made (as here, in a test) it opens inside the main window.
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/kick_designer.dart';
import 'package:viper4windows/services/second_window.dart';

SecondWindow _window({void Function()? made}) => SecondWindow(
  title: 'Test',
  first: const Size(1400, 900),
  least: const Size(1180, 760),
  content: (_) => const SizedBox(),
  make: (_) {
    made?.call();
    throw UnsupportedError('no windows here');
  },
);

int _below = 0;

Widget _app(SecondWindow w) => SecondWindowHost(
  window: w,
  child: FluentApp(
    home: Stack(
      children: [
        Positioned.fill(
          child: Button(
            onPressed: () => _below++,
            child: const Text('The main window'),
          ),
        ),
        Positioned.fill(child: KickDesignerPanel(window: w)),
      ],
    ),
  ),
);

void main() {
  setUp(() => _below = 0);

  testWidgets('without windows it opens in the main one, and closes', (
    t,
  ) async {
    var made = 0;
    final w = _window(made: () => made++);
    await t.pumpWidget(_app(w));
    expect(find.byType(KickDesignerPage), findsNothing);
    await t.tap(find.byType(Button));
    expect(_below, 1);
    for (var i = 1; i <= 20; i++) {
      w.open();
      w.open(); // (Never a second one.)
      await t.pump();
      expect((w.isOpen, w.inPanel, made), (true, true, i));
      expect(find.byType(KickDesignerPage), findsOneWidget);
      if (i.isEven) {
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await t.tap(find.byIcon(FluentIcons.chrome_close));
      }
      await t.pump(const Duration(seconds: 1));
      expect(w.isOpen, isFalse);
      expect(find.byType(KickDesignerPage), findsNothing);
    }
    await t.pumpAndSettle();
  });

  testWidgets('nothing under the panel can be clicked', (t) async {
    final w = _window()..open();
    await t.pumpWidget(_app(w));
    await t.pump();
    await t.tapAt(const Offset(400, 400));
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(_below, 0);
    w.close();
    await t.pumpAndSettle();
    await t.tapAt(const Offset(400, 400));
    expect(_below, 1);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the real one says it has no windows here, and nothing breaks', (
    t,
  ) async {
    await KickDesigner.open();
    expect(KickDesigner.window.inPanel, isTrue);
    await KickDesigner.beforeQuit();
    KickDesigner.window.close();
    expect(KickDesigner.window.isOpen, isFalse);
  });

  testWidgets('in a small window everything is drawn smaller, not cut off', (
    t,
  ) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    late Size seen;
    var lives = 0;
    Future<void> at(Size size) async {
      t.view.physicalSize = size;
      await t.pumpWidget(
        FluentApp(
          home: AtLeast(
            size: const Size(1180, 760),
            child: _Life(
              () => lives++,
              child: Builder(
                builder: (context) {
                  seen = MediaQuery.sizeOf(context);
                  return Align(
                    alignment: Alignment.bottomRight,
                    child: Button(
                      onPressed: () => _below++,
                      child: const Text('x'),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
    }

    await at(const Size(1400, 900));
    expect(seen, const Size(1400, 900));
    for (final size in const [
      Size(1100, 720),
      Size(590, 900),
      Size(284, 111),
      Size(1920, 1000),
    ]) {
      await at(size);
      expect(seen.width, greaterThanOrEqualTo(1179.9));
      expect(seen.height, greaterThanOrEqualTo(759.9));
      final b = t.getRect(find.byType(Button));
      expect(b.right, closeTo(size.width, .1));
      expect(b.bottom, closeTo(size.height, .1));
      _below = 0;
      await t.tapAt(b.center);
      expect(_below, 1);
    }
    await at(Size.zero); // (minimized)
    await t.pump(const Duration(seconds: 1)); // (the buttons rest again)
    expect(t.takeException(), isNull);
    expect(lives, 1, reason: 'the content is never built anew');
  });
}

class _Life extends StatefulWidget {
  final VoidCallback born;
  final Widget child;
  const _Life(this.born, {required this.child});

  @override
  State<_Life> createState() => _LifeState();
}

class _LifeState extends State<_Life> {
  @override
  void initState() {
    super.initState();
    widget.born();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
