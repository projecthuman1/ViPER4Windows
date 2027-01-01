// Every 3D picture that is asked for by name is there, and every kick there is
// to pick and every effect and sound has one of its own.
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/pages/zaag_icons.dart';
import 'package:viper4windows/pages/zaag_studio_widgets.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_studio.dart';

void main() {
  test('the pictures are all there', () {
    final names = {
      ...pictureNames,
      for (final x in BlockFx.values) x.icon,
      for (final x in StudioSound.values) x.icon,
      for (final x in FxPreset.values) x.icon,
      for (final x in BeatPreset.values) x.icon,
      for (final x in SimpleTab.values) x.icon,
      for (final x in StudioTrack.values) x.icon,
      for (final x in StudioDock.values) x.icon,
    };
    for (final n in names) {
      expect(File('assets/icons3d/$n.png').existsSync(), isTrue, reason: n);
    }
  });

  test('written out by name in the code: all there', () {
    final of = RegExp(r"(?:Icon3D\(\s*|\bicon: )'([a-z0-9]+)'");
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final m in of.allMatches(f.readAsStringSync())) {
        expect(
          File('assets/icons3d/${m[1]}.png').existsSync(),
          isTrue,
          reason: '${m[1]} in ${f.path}',
        );
      }
    }
  });

  test('each effect, each sound and each kick has its own', () {
    expect(
      {for (final x in BlockFx.values) x.icon}.length,
      BlockFx.values.length,
    );
    expect(
      {for (final x in StudioSound.values) x.icon}.length,
      StudioSound.values.length,
    );
    for (final k in ownKicks.values) {
      for (final f in k.partChoices) {
        expect(kickIcon(f.id), isNotNull, reason: f.id);
      }
    }
  });

  testWidgets('a name of two lines fits under its picture', (t) async {
    await t.pumpWidget(
      FluentApp(
        home: Center(
          child: PictureTile(
            icon: 'wand',
            label: 'The app decides',
            color: const Color(0xFF8040FF),
            on: true,
            onTap: () {},
          ),
        ),
      ),
    );
    final name = find.text('The app decides');
    final style = t.widget<Text>(name).style!;
    expect(
      t.getSize(name).height,
      greaterThanOrEqualTo(2 * style.fontSize! * style.height! - 1),
    );
    expect(t.takeException(), isNull);
  });
}
