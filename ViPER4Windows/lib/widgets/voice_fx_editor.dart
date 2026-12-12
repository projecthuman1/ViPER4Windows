import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/labeled_slider.dart';

/// The voice changer's controls (the Voice page's presets and sliders) for
/// a [VoiceFxSettings] that is not the microphone's: the soundboard's
/// effects. [onChanged] gets a changed copy; [value] is never changed.
class VoiceFxEditor extends StatelessWidget {
  const VoiceFxEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.compact = false,
    this.showLevel = true,
  });

  final VoiceFxSettings value;
  final ValueChanged<VoiceFxSettings> onChanged;

  /// Less room around the presets (in a dialog).
  final bool compact;

  /// The effect's own Level slider (off where a level is set elsewhere).
  final bool showLevel;

  /// A copy of [value] changed by [fn]; [custom] forgets the preset name.
  void _change(void Function(VoiceFxSettings f) fn, {bool custom = true}) {
    final f = VoiceFxSettings()..load(value.toJson());
    fn(f);
    if (custom) f.preset = '';
    onChanged(f);
  }

  @override
  Widget build(BuildContext context) {
    final fx = value;
    String pct(double v) => '${(v * 100).round()}%';
    Widget slider(
      String label,
      double v,
      double min,
      double max,
      void Function(VoiceFxSettings f, double v) set, {
      String Function(double)? fmt,
      int decimals = 0,
      String unit = '',
    }) => LabeledSlider(
      label: label,
      value: v,
      min: min,
      max: max,
      decimals: decimals,
      unit: unit,
      valueFormatter: fmt,
      onChanged: (x) => _change((f) => set(f, x)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: compact ? 6 : 8,
          runSpacing: compact ? 6 : 8,
          children: [
            for (final p in voiceFxPresets)
              Tooltip(
                message: p.description,
                child: ToggleButton(
                  checked: fx.preset == p.name,
                  onChanged: (_) => _change(p.applyTo, custom: false),
                  child: Text(p.name),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                fx.preset.isEmpty ? 'Custom effect' : 'Effect: ${fx.preset}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.subtitleText,
                ),
              ),
            ),
            HyperlinkButton(
              onPressed: () => _change((f) => f.clearEffects()),
              child: const Text('Reset'),
            ),
          ],
        ),
        Expander(
          header: const Text('Customize'),
          initiallyExpanded: compact,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              slider(
                'Pitch',
                fx.pitch,
                -12,
                12,
                (f, v) => f.pitch = v,
                decimals: 1,
                fmt: (v) => v.abs() < 0.05
                    ? 'Off'
                    : '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} st',
              ),
              slider(
                'Robot (ring)',
                fx.ringHz,
                0,
                500,
                (f, v) => f.ringHz = v,
                fmt: (v) => v < 1 ? 'Off' : '${v.round()} Hz',
              ),
              slider(
                'Robot mix',
                fx.ringMix,
                0,
                1,
                (f, v) => f.ringMix = v,
                decimals: 2,
                fmt: pct,
              ),
              slider(
                'Wobble',
                fx.wobble,
                0,
                1,
                (f, v) => f.wobble = v,
                decimals: 2,
                fmt: pct,
              ),
              slider(
                'Lo-fi (crush)',
                fx.crush,
                0,
                1,
                (f, v) => f.crush = v,
                decimals: 2,
                fmt: pct,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 100,
                      child: Text(
                        'Sound like',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.subtitleText,
                        ),
                      ),
                    ),
                    ComboBox<int>(
                      value: fx.band,
                      items: [
                        for (
                          var i = 0;
                          i < VoiceFxSettings.bandNames.length;
                          i++
                        )
                          ComboBoxItem(
                            value: i,
                            child: Text(VoiceFxSettings.bandNames[i]),
                          ),
                      ],
                      onChanged: (v) => _change((f) => f.band = v ?? 0),
                    ),
                  ],
                ),
              ),
              slider(
                'Distortion',
                fx.drive,
                0,
                1,
                (f, v) => f.drive = v,
                decimals: 2,
                fmt: pct,
              ),
              slider(
                'Echo delay',
                fx.echoMs,
                0,
                1000,
                (f, v) => f.echoMs = v,
                fmt: (v) => v < 1 ? 'Off' : '${v.round()} ms',
              ),
              slider(
                'Echo repeats',
                fx.echoFb,
                0,
                0.9,
                (f, v) => f.echoFb = v,
                decimals: 2,
                fmt: pct,
              ),
              slider(
                'Echo level',
                fx.echoMix,
                0,
                1,
                (f, v) => f.echoMix = v,
                decimals: 2,
                fmt: pct,
              ),
              slider(
                'Reverb',
                fx.reverb,
                0,
                1,
                (f, v) => f.reverb = v,
                decimals: 2,
                fmt: pct,
              ),
              slider(
                'Original sound',
                fx.dry,
                0,
                1,
                (f, v) => f.dry = v,
                decimals: 2,
                fmt: pct,
              ),
              if (showLevel)
                slider(
                  'Level',
                  fx.gain,
                  -24,
                  24,
                  (f, v) => f.gain = v,
                  decimals: 1,
                  unit: ' dB',
                ),
            ],
          ),
        ),
      ],
    );
  }
}
