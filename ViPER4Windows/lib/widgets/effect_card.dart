import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/models/effect_descriptions.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// The 3D icon of each effect.
const _effectIcons = {
  'firEqualizer': 'equalizer',
  'dynamicEq': 'wave',
  'viperBass': 'subwoofer',
  'viperBassMono': 'subwoofer',
  'psychoBass': 'subwoofer',
  'viperClarity': 'gem',
  'spectrumExtension': 'sparkles',
  'tubeSimulator': 'bulb',
  'analogX': 'vinyl',
  'fieldSurround': 'planet',
  'differentialSurround': 'swap',
  'headphoneSurroundPlus': 'headphones',
  'reverberation': 'home',
  'stereoImager': 'surround',
  'auditorySystemProtection': 'heart',
  'dynamicSystem': 'knob',
  'fetCompressor': 'gauge',
  'multibandCompressor': 'layers',
  'playbackGainControl': 'megaphone',
  'lufsTargeting': 'star',
  'speakerOptimization': 'speaker',
  'viperDdc': 'chip',
  'convolver': 'folder',
  // Cards without a description key go by their title.
  'Parametric EQ': 'pencil',
  'Voice changer': 'smile',
  'Noise suppression': 'sparkles',
  'Noise gate': 'shield',
  'Voice EQ': 'equalizer',
  'Compressor': 'gauge',
};

/// An effect's icon: lit while the effect is on, dim while it is off.
class EffectIcon extends StatelessWidget {
  final String? effect;
  final bool active;
  const EffectIcon(this.effect, {super.key, required this.active});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 12),
    child: AnimatedScale(
      scale: active ? 1 : .86,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutBack,
      child: AnimatedOpacity(
        opacity: active ? 1 : .5,
        duration: const Duration(milliseconds: 250),
        child: Icon3D(_effectIcons[effect] ?? 'knob', size: 36),
      ),
    ),
  );
}

class EffectCard extends StatelessWidget {
  final String title;

  /// Short explanation of what the effect does, shown under the title.
  /// Either given directly or looked up by [descriptionKey] (see
  /// effect_descriptions.dart) in the app's current language.
  final String? description;
  final String? descriptionKey;
  final bool enabled;
  final bool masterEnabled;
  final ValueChanged<bool> onToggle;
  final Widget child;

  const EffectCard({
    super.key,
    required this.title,
    this.description,
    this.descriptionKey,
    required this.enabled,
    this.masterEnabled = true,
    required this.onToggle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final active = enabled && masterEnabled;
    final desc =
        description ??
        (descriptionKey == null
            ? null
            : effectDescription(context, descriptionKey!));

    return AnimatedOpacity(
      opacity: masterEnabled ? 1.0 : 0.5,
      duration: const Duration(milliseconds: 200),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: AppColors.cardGradient,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active
                ? AppColors.accent.withValues(alpha: 0.3)
                : AppColors.cardBorder,
            width: 1,
          ),
        ),
        child: Expander(
          initiallyExpanded: false,
          header: Row(
            children: [
              EffectIcon(descriptionKey ?? title, active: active),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: active
                              ? AppColors.enabledText
                              : AppColors.disabledText,
                        ),
                      ),
                      if (desc != null && desc.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          desc,
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.35,
                            color: AppColors.subtitleText,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ToggleSwitch(
                checked: enabled,
                onChanged: masterEnabled ? (v) => onToggle(v) : null,
              ),
            ],
          ),
          content: AnimatedOpacity(
            opacity: active ? 1.0 : 0.5,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(ignoring: !active, child: child),
          ),
        ),
      ),
    );
  }
}

/// Title + description for effect rows that don't use [EffectCard]
/// (simple on/off effects such as Tube Simulator).
class EffectHeading extends StatelessWidget {
  final String title;
  final String descriptionKey;
  final bool active;

  const EffectHeading({
    super.key,
    required this.title,
    required this.descriptionKey,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final desc = effectDescription(context, descriptionKey);
    return Row(
      children: [
        EffectIcon(descriptionKey, active: active),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? AppColors.enabledText
                      : AppColors.disabledText,
                ),
              ),
              if (desc.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: AppColors.subtitleText,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
