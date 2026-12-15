import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/pages/cleanify_page.dart';
import 'package:viper4windows/pages/remaster_page.dart';

/// The "Remaster & Cleanify" side pane item: two tools for a song file,
/// one tab each. Both stay alive while the other tab shows, so a running
/// remaster or cleanify keeps its progress.
class RemasterHubPage extends StatefulWidget {
  const RemasterHubPage({super.key});

  @override
  State<RemasterHubPage> createState() => _RemasterHubPageState();
}

class _RemasterHubPageState extends State<RemasterHubPage> {
  var _tab = 0;

  Widget _button(int i, String label) => ToggleButton(
    checked: _tab == i,
    onChanged: (_) => setState(() => _tab = i),
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Row(
            children: [
              _button(0, 'Remaster'),
              const SizedBox(width: 8),
              _button(1, 'Cleanify'),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: const [RemasterPage(), CleanifyPage()],
          ),
        ),
      ],
    );
  }
}
