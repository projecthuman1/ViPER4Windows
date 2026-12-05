import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';

PaneItem _nav(IconData icon, String name) => PaneItem(
  icon: Tooltip(message: name, child: Icon(icon, size: 16.0)),
  title: Text(name),
  body: Text('page $name'),
);

Widget _app(double width) => FluentApp(
  home: NavigationView(
    titleBar: const TitleBar(title: Text('t')),
    pane: NavigationPane(
      selected: 0,
      displayMode: PaneDisplayMode.expanded,
      size: NavigationPaneSize(compactWidth: 52, openWidth: width),
      items: [
        _nav(FluentIcons.volume2, 'Output'),
        _nav(FluentIcons.equalizer, 'Equalizer'),
      ],
      footerItems: [_nav(FluentIcons.keyboard_classic, 'Shortcuts & Backups')],
    ),
  ),
);

void main() {
  testWidgets('side pane collapses to icons by width only', (t) async {
    t.view.physicalSize = const Size(1100, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(180));
    await t.pumpAndSettle();
    final wide = t
        .getSize(
          find
              .ancestor(
                of: find.text('Output'),
                matching: find.byType(AnimatedContainer),
              )
              .last,
        )
        .width;
    await t.pumpWidget(_app(52));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final narrow = t
        .getSize(
          find
              .ancestor(
                of: find.text('Output'),
                matching: find.byType(AnimatedContainer),
              )
              .last,
        )
        .width;
    expect(wide, 180);
    expect(narrow, 52);
    // Same items, still labelled (for screen readers).
    expect(find.text('Equalizer'), findsOneWidget);
  });
}
