import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/pages/cleanify_card.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// Cleanify's own page in the side pane: the card, with Zaagify's current
/// song offered as a shortcut.
class CleanifyPage extends StatelessWidget {
  const CleanifyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage.scrollable(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Cleanify',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppColors.accent,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Cleans up a song and makes it sharp: made for AI-generated songs, '
          'safe on any other.',
          style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
        const SizedBox(height: 16),
        CleanifyCard(currentSong: ZaagService.instance.input),
      ],
    );
  }
}
