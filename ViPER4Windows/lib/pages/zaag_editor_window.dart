// The Zaagify editor in a window of its own, and its place on the page. It is
// one editor: opened, it moves there as it is (the song goes on playing), and
// closed it moves back.

import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/app.dart' show noSemanticsBuilder;
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/services/second_window.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

abstract final class ZaagEditorWindow {
  static final window = SecondWindow(
    title: 'Zaagify editor',
    first: const Size(1560, 960),
    least: const Size(1280, 900),
    content: (w) => const _EditorApp(),
    onPlace: (p) {
      final z = ZaagService.instance;
      if (z.editorWindow == p) return;
      z.editorWindow = p;
      z.save();
    },
  );

  /// The one editor there is, wherever it is.
  static final editor = GlobalKey();

  static void open() => window.open(ZaagService.instance.editorWindow);

  /// Keeps where the window was, for when the app ends (it does so at once).
  static void beforeQuit() {
    if (window.isOpen) window.tellPlace();
  }
}

/// The whole content of the window: an app of its own, since nothing of the
/// main window's (its theme, its overlay for menus) reaches here.
class _EditorApp extends StatelessWidget {
  const _EditorApp();

  @override
  Widget build(BuildContext context) => FluentApp(
    title: 'Zaagify editor',
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.dark,
    darkTheme: appTheme(),
    // (Without semantics as in the main window, and for the same reason.)
    builder: (context, child) => noSemanticsBuilder(
      context,
      AtLeast(size: ZaagEditorWindow.window.least, child: child!),
    ),
    home: const ZaagEditorScreen(),
  );
}

/// The editor over all the room there is.
class ZaagEditorScreen extends StatelessWidget {
  const ZaagEditorScreen({super.key, this.service});

  /// (Another one in tests.)
  final ZaagService? service;

  @override
  Widget build(BuildContext context) {
    final z = service ?? ZaagService.instance;
    return ColoredBox(
      color: const Color(0xFF120B2B),
      child: ListenableBuilder(
        listenable: z,
        builder: (context, _) {
          if (z.result?.analysis == null) {
            return const Center(
              child: Text(
                'Zaagify a song first: it opens here.',
                style: TextStyle(fontSize: 16),
              ),
            );
          }
          final editor = ZaagEditor(
            key: ZaagEditorWindow.editor,
            service: z,
            window: true,
            onWindow: ZaagEditorWindow.window.close,
          );
          // (The Studio fills the window; the Simple view is as high as it
          // needs to be.)
          return z.editorEasy
              ? LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight),
                      child: editor,
                    ),
                  ),
                )
              : editor;
        },
      ),
    );
  }
}

/// The editor over the main window where Windows gives the app no second one;
/// nothing otherwise. At the top of the main window's stack.
class ZaagEditorPanel extends StatelessWidget {
  const ZaagEditorPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final w = ZaagEditorWindow.window;
    return ListenableBuilder(
      listenable: w,
      builder: (context, _) => !w.inPanel
          ? const SizedBox.shrink()
          : FocusScope(
              autofocus: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: AtLeast(size: w.least, child: const ZaagEditorScreen()),
              ),
            ),
    );
  }
}

/// The editor on the page; while it is in its window, a word about that.
class ZaagEditorPlace extends StatelessWidget {
  const ZaagEditorPlace({super.key, required this.service});
  final ZaagService service;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ZaagEditorWindow.window,
    builder: (context, _) => !ZaagEditorWindow.window.isOpen
        ? ZaagEditor(
            key: ZaagEditorWindow.editor,
            service: service,
            onWindow: ZaagEditorWindow.open,
          )
        : Container(
            key: const ValueKey('zaag-editor-away'),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              gradient: AppColors.cardGradient,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Row(
              children: [
                const CardTitle('Zaagify editor', icon: 'pencil'),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'It is open in its own window.',
                    style: TextStyle(color: AppColors.subtitleText),
                  ),
                ),
                Button(
                  onPressed: ZaagEditorWindow.open,
                  child: const Text('Show it'),
                ),
                const SizedBox(width: 8),
                Button(
                  onPressed: ZaagEditorWindow.window.close,
                  child: const Text('Bring it back here'),
                ),
              ],
            ),
          ),
  );
}
