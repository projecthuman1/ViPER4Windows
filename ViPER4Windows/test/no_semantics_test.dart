import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/app.dart';
import 'package:viper4windows/pages/kick_designer.dart';

Widget _app(double paneWidth) => FluentApp(
  builder: noSemanticsBuilder,
  home: NavigationView(
    titleBar: const TitleBar(title: Text('t')),
    pane: NavigationPane(
      selected: 0,
      displayMode: PaneDisplayMode.expanded,
      size: NavigationPaneSize(openWidth: paneWidth),
      items: [
        PaneItem(
          icon: const Icon(FluentIcons.volume2),
          title: const Text('Output'),
          body: const Center(child: Button(onPressed: null, child: Text('x'))),
        ),
      ],
    ),
  ),
);

int _nodes(WidgetTester t) {
  var n = 0;
  bool visit(SemanticsNode node) {
    n++;
    node.visitChildren(visit);
    return true;
  }

  final root =
      t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!;
  visit(root);
  return n;
}

void main() {
  // Flutter's Windows accessibility bridge crashes when nodes move in the
  // tree (resize, pane changes). The app must expose (almost) no tree.
  testWidgets('app exposes no semantics nodes that could move', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(_app(180));
    await t.pumpAndSettle();
    final wide = _nodes(t);
    t.view.physicalSize = const Size(1500, 900);
    await t.pumpWidget(_app(52));
    await t.pumpAndSettle();
    expect(_nodes(t), wide);
    expect(wide, lessThanOrEqualTo(2));
    t.view.reset();
    handle.dispose();
  });

  testWidgets('nor does the kick designer in its own window', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(KickDesigner.window.content(KickDesigner.window));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(KickDesignerPage), findsOneWidget);
    expect(_nodes(t), lessThanOrEqualTo(2));
    handle.dispose();
  });
}
