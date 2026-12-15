import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// The side pane as in app.dart: 5 items and 11 footer items must fit the
// smallest window (1100 x 720) without scrolling the last one away.
PaneItem _nav(IconData icon, String name) => PaneItem(
  icon: Tooltip(message: name, child: Icon(icon, size: 16.0)),
  title: Text(name),
  body: Text('page $name'),
);

Widget _app() => FluentApp(
  theme: FluentThemeData.dark(),
  home: NavigationView(
    titleBar: const TitleBar(title: Text('ViPER4Windows')),
    pane: NavigationPane(
      selected: 0,
      displayMode: PaneDisplayMode.expanded,
      size: const NavigationPaneSize(compactWidth: 52, openWidth: 180),
      items: [
        _nav(FluentIcons.volume2, 'Output'),
        _nav(FluentIcons.equalizer, 'Equalizer'),
        _nav(FluentIcons.music_note, 'Tone'),
        _nav(FluentIcons.communications, 'Spatial'),
        _nav(FluentIcons.charticulator_linking_sequence, 'Dynamics'),
      ],
      footerItems: [
        _nav(FluentIcons.slider, 'Mixer'),
        _nav(FluentIcons.microphone, 'Voice'),
        _nav(FluentIcons.speech, 'Text to speech'),
        _nav(FluentIcons.dialpad, 'Soundboard'),
        _nav(FluentIcons.music_in_collection_fill, 'Remaster & Cleanify'),
        _nav(FluentIcons.lightning_bolt, 'Zaagify'),
        _nav(FluentIcons.speakers, 'Devices'),
        _nav(FluentIcons.documentation, 'Presets'),
        _nav(FluentIcons.info, 'Driver Status'),
        _nav(FluentIcons.keyboard_classic, 'Shortcuts & Backups'),
        _nav(FluentIcons.cloud_download, 'Updates'),
      ],
    ),
  ),
);

void main() {
  testWidgets('every side pane item fits at 1100 x 720', (t) async {
    t.view.physicalSize = const Size(1100, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final last = t.getRect(find.text('Updates'));
    expect(last.top, greaterThanOrEqualTo(0));
    expect(last.bottom, lessThanOrEqualTo(720));
    // The top items are not squeezed behind the footer.
    expect(
      t.getRect(find.text('Dynamics')).bottom,
      lessThanOrEqualTo(t.getRect(find.text('Mixer')).top),
    );
    // The new item sits right after text to speech.
    expect(
      t.getRect(find.text('Soundboard')).top,
      greaterThan(t.getRect(find.text('Text to speech')).top),
    );
    expect(
      t.getRect(find.text('Soundboard')).top,
      lessThan(t.getRect(find.text('Remaster & Cleanify')).top),
    );
  });
}
