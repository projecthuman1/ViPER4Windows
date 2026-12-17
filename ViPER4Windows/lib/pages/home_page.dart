import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// One thing to do, in plain words, and the page that does it.
class HomeTask {
  final String icon, title, help;
  final int page;
  final List<Color> colors;
  const HomeTask(this.icon, this.title, this.help, this.page, this.colors);
}

const homeTasks = [
  HomeTask(
    'sparkles',
    'Better sound',
    'Pick a ready-made sound for music, games or films.',
    PageIndex.presets,
    [Color(0xFF8A3DFF), Color(0xFF4A2BD8)],
  ),
  HomeTask(
    'subwoofer',
    'More bass',
    'Deeper bass and clearer voices.',
    PageIndex.tone,
    [Color(0xFFFF4D6D), Color(0xFFB81F8F)],
  ),
  HomeTask(
    'saw',
    'Zaagify a song',
    'Turn any song into a hard kick edit.',
    PageIndex.zaagify,
    [Color(0xFFFF8A1F), Color(0xFFE3266F)],
  ),
  HomeTask(
    'gem',
    'Clean up a song',
    'Make a song sound sharp and new.',
    PageIndex.remaster,
    [Color(0xFF17B5E8), Color(0xFF2E55E6)],
  ),
  HomeTask(
    'pads',
    'Soundboard',
    'Play funny sounds in your calls.',
    PageIndex.soundboard,
    [Color(0xFFE34DE0), Color(0xFF7A2BE0)],
  ),
  HomeTask(
    'mic',
    'My voice',
    'A clearer mic, or a funny voice.',
    PageIndex.voice,
    [Color(0xFFFF4FA3), Color(0xFF9A2BD6)],
  ),
  HomeTask(
    'speech',
    'Let the PC talk',
    'Type something and it says it for you.',
    PageIndex.tts,
    [Color(0xFF12B8A6), Color(0xFF1F6FD8)],
  ),
  HomeTask(
    'faders',
    'App volumes',
    'Music softer, game louder: you choose.',
    PageIndex.mixer,
    [Color(0xFF3D7BFF), Color(0xFF5A2BD8)],
  ),
  HomeTask(
    'shield',
    'No sound?',
    'Check if everything works, and fix it.',
    PageIndex.driver,
    [Color(0xFF10B57A), Color(0xFF0E7FA8)],
  ),
];

/// The first page: a big on/off button, one choice of sound, and a tile for
/// each thing the app can do.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ViperState>();
    return ScaffoldPage.scrollable(
      padding: const EdgeInsets.all(20),
      children: [
        HomePowerCard(
          on: state.masterEnabled,
          onChanged: (v) => state.masterEnabled = v,
          presets: state.presetCycle,
          preset: state.activePresetName,
          onPreset: state.applyNamedPreset,
        ),
        const SizedBox(height: 18),
        const Align(
          alignment: Alignment.centerLeft,
          child: GradientText(
            'What do you want to do?',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 12),
        const HomeTiles(),
      ],
    );
  }
}

/// The big on/off button and the choice of sound.
class HomePowerCard extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onChanged;
  final List<String> presets;
  final String preset;
  final ValueChanged<String> onPreset;
  const HomePowerCard({
    super.key,
    required this.on,
    required this.onChanged,
    required this.presets,
    required this.preset,
    required this.onPreset,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0x44FFFFFF)),
        gradient: LinearGradient(
          colors: on
              ? const [Color(0xE60FA77A), Color(0xE62E55E6)]
              : const [Color(0xCC3A2F66), Color(0xCC241A4A)],
        ),
      ),
      child: Wrap(
        spacing: 22,
        runSpacing: 14,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Bouncy(
            lift: 1.08,
            child: IconButton(
              style: const ButtonStyle(
                padding: WidgetStatePropertyAll(EdgeInsets.all(4)),
                shape: WidgetStatePropertyAll(CircleBorder()),
              ),
              icon: AnimatedOpacity(
                opacity: on ? 1 : .45,
                duration: const Duration(milliseconds: 250),
                child: const Icon3D('power', size: 84),
              ),
              onPressed: () => onChanged(!on),
            ),
          ),
          SizedBox(
            width: 250,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  on ? 'Your sound is ON' : 'Your sound is OFF',
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  on
                      ? 'Everything you hear sounds better. Click the round '
                            'button to turn it off.'
                      : 'Click the round button to make everything sound '
                            'better.',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xE6FFFFFF),
                  ),
                ),
              ],
            ),
          ),
          if (presets.isNotEmpty)
            SizedBox(
              width: 250,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Pick a sound you like',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                  const SizedBox(height: 6),
                  ComboBox<String>(
                    isExpanded: true,
                    value: presets.contains(preset) ? preset : null,
                    placeholder: const Text('Choose…'),
                    items: [
                      for (final p in presets)
                        ComboBoxItem(
                          value: p,
                          child: Text(p, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: on
                        ? (v) {
                            if (v != null) onPreset(v);
                          }
                        : null,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The tiles, up to three in a row.
class HomeTiles extends StatelessWidget {
  const HomeTiles({super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      const gap = 14.0;
      final n = (box.maxWidth / 250).floor().clamp(1, 3);
      final w = ((box.maxWidth - gap * (n - 1)) / n).floorToDouble();
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final (i, t) in homeTasks.indexed)
            PopIn(
              index: i,
              child: SizedBox(width: w, height: 116, child: _tile(t)),
            ),
        ],
      );
    },
  );

  Widget _tile(HomeTask t) => Bouncy(
    child: Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: t.colors,
        ),
        boxShadow: [
          BoxShadow(
            color: t.colors.last.withValues(alpha: .4),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Button(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => Color(s.isHovered ? 0x22FFFFFF : 0x00FFFFFF),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: Color(0x44FFFFFF)),
            ),
          ),
        ),
        onPressed: () => openPageHook?.call(t.page),
        child: Row(
          children: [
            Icon3D(t.icon, size: 68),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Flexible(
                    child: Text(
                      t.help,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.start,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.enabledText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
