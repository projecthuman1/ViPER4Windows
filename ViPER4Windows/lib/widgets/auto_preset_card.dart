import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/auto_preset_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// "Automatic presets per app" section of the Presets page.
class AutoPresetCard extends StatefulWidget {
  const AutoPresetCard({super.key});

  @override
  State<AutoPresetCard> createState() => _AutoPresetCardState();
}

class _AutoPresetCardState extends State<AutoPresetCard> {
  final _svc = AutoPresetService.instance;
  final _exe = TextEditingController();
  String? _preset;

  @override
  void initState() {
    super.initState();
    _svc.addListener(_changed);
  }

  @override
  void dispose() {
    _svc.removeListener(_changed);
    _exe.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  ComboBox<String> _presetBox(
    List<String> presets,
    String? value,
    ValueChanged<String?> onChanged, {
    String? placeholder,
  }) => ComboBox<String>(
    value: presets.contains(value) ? value : null,
    placeholder: Text(placeholder ?? 'Preset'),
    items: [for (final p in presets) ComboBoxItem(value: p, child: Text(p))],
    onChanged: onChanged,
  );

  @override
  Widget build(BuildContext context) {
    final presets = context.watch<ViperState>().presetCycle;
    const sub = TextStyle(fontSize: 12, color: AppColors.subtitleText);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Automatic presets per app',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.enabledText,
                  ),
                ),
              ),
              ToggleSwitch(
                checked: _svc.enabled,
                onChanged: _svc.setEnabled,
                content: Text(_svc.enabled ? 'On' : 'Off'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Switch to a preset while an app is in front, e.g. "Gaming" for '
            'your game and "Music" for Spotify. When you switch away, your '
            'previous settings come back. Changes you make while a rule is '
            'active are not kept.',
            style: sub,
          ),
          const SizedBox(height: 12),
          for (final r in _svc.rules)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  const Icon(
                    FluentIcons.app_icon_default,
                    size: 14,
                    color: AppColors.subtitleText,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(r.exe)),
                  const Text('→  ', style: sub),
                  SizedBox(
                    width: 180,
                    child: _presetBox(
                      presets,
                      r.preset,
                      (v) => v == null ? null : _svc.setRule(r.exe, v),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(
                      FluentIcons.delete,
                      size: 14,
                      color: Color(0xFFCF6679),
                    ),
                    onPressed: () => _svc.removeRule(r.exe),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: AutoSuggestBox<String>(
                  controller: _exe,
                  placeholder: 'App, e.g. cs2.exe (recent apps are listed)',
                  items: [
                    for (final a in _svc.recentApps)
                      AutoSuggestBoxItem(value: a, label: a),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 180,
                child: _presetBox(
                  presets,
                  _preset,
                  (v) => setState(() => _preset = v),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _preset == null
                    ? null
                    : () {
                        _svc.setRule(_exe.text, _preset!);
                        _exe.clear();
                      },
                child: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('When no rule matches:  ', style: sub),
              ComboBox<String>(
                value: _svc.fallback,
                items: [
                  const ComboBoxItem(
                    value: '',
                    child: Text('Go back to what I had'),
                  ),
                  for (final p in presets)
                    ComboBoxItem(value: p, child: Text('Use "$p"')),
                ],
                onChanged: (v) => _svc.setFallback(v ?? ''),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
