import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/effect_card.dart';
import 'package:viper4windows/widgets/labeled_slider.dart';

/// Microphone: voice effects, mic monitoring and ducking.
class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  final _voice = VoiceService.instance;
  final _mixer = MixerService.instance;
  String? _installError;

  static const _channelNames = {'game': 'Game', 'media': 'Media', 'aux': 'Aux'};

  Future<void> _install() async {
    setState(() => _installError = null);
    final err = await _mixer.installMicMix();
    if (mounted) setState(() => _installError = err);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_voice, _mixer]),
      builder: (context, _) {
        final s = _voice.settings;
        final st = _voice.status;
        return ScaffoldPage.scrollable(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Voice',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: AppColors.accent,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Make your microphone sound better in every app (Discord, games, '
              'OBS, Zoom...): remove background noise, even out your level, '
              'hear yourself, and lower game or music while you talk.',
              style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
            ),
            const SizedBox(height: 16),
            _setupCard(st),
            const SizedBox(height: 12),
            _mainCard(s, st),
            const SizedBox(height: 12),
            _changerCard(s),
            const SizedBox(height: 12),
            ..._effectCards(s, st),
            const SizedBox(height: 12),
            _monitorCard(s, st),
            const SizedBox(height: 8),
            _duckCard(s),
          ],
        );
      },
    );
  }

  Widget _card({required Widget child}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.cardBackground,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: child,
  );

  Widget _setupCard(VoiceStatus st) {
    final mic = _mixer.selectedMic;
    final installed = _mixer.micInstalled;
    final (color, text) = !installed
        ? (
            const Color(0xFFFFAB40),
            'The ViPER Mic driver is not active on this microphone: not set '
                'up yet, set up by a version before 2.10 (click Set up again so '
                'it also works with apps that bypass system audio processing, '
                'like Discord), or Windows attached its own Voice Clarity '
                'effect, which blocks it. Set up replaces Voice Clarity with '
                'ViPER (restored if you remove ViPER) and restarts Windows '
                'audio for a moment.',
          )
        : st.apoActive
        ? (
            const Color(0xFF00E676),
            'Working on this microphone (${st.rate} Hz, ${st.channels} ch).',
          )
        : (
            const Color(0xFF64B5F6),
            'Set up. It starts as soon as an app uses the microphone.',
          );
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 90,
                child: Text('Microphone', style: TextStyle(fontSize: 13)),
              ),
              Expanded(
                child: ComboBox<String>(
                  isExpanded: true,
                  value: mic?.id,
                  items: [
                    for (final d in _mixer.captureDevices)
                      ComboBoxItem(
                        value: d.id,
                        child: Text(
                          d.isDefault ? '${d.name} (default)' : d.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => _mixer.setMicDevice(id),
                  placeholder: const Text('No microphone found'),
                ),
              ),
              const SizedBox(width: 8),
              if (_mixer.micBusy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: ProgressRing(strokeWidth: 2),
                )
              else if (!installed)
                FilledButton(
                  onPressed: mic == null ? null : _install,
                  child: const Text('Set up'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.subtitleText,
                  ),
                ),
              ),
            ],
          ),
          if (_installError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Setup failed: $_installError',
                style: const TextStyle(fontSize: 12, color: Color(0xFFFF5252)),
              ),
            ),
          if (_voice.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _voice.error!,
                style: const TextStyle(fontSize: 12, color: Color(0xFFFF5252)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _mainCard(VoiceSettings s, VoiceStatus st) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Voice effects',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
              ToggleSwitch(
                checked: s.enabled,
                onChanged: (v) => _voice.update((x) => x.enabled = v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in voicePresets)
                Tooltip(
                  message: p.description,
                  child: Button(
                    onPressed: () => _voice.applyPreset(p),
                    child: Text(p.name),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _meter('Mic in', st.apoActive ? st.inPeak : 0),
          const SizedBox(height: 6),
          _meter('Voice out', st.apoActive ? st.outPeak : 0),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            children: [
              _badge('Talking', st.apoActive && st.talking),
              if (s.enabled && s.ns)
                _badge(
                  st.nsSupported
                      ? 'Noise removal'
                      : 'Noise removal off '
                            '(mic rate ${st.rate} Hz not supported)',
                  st.nsActive,
                ),
              if (s.enabled && s.gate) _badge('Gate open', st.gateGain > 0.5),
              if (s.enabled && s.comp)
                Text(
                  'Compressor: -${st.compGr.toStringAsFixed(1)} dB',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.subtitleText,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 2.10: voice changer (pitch, robot, radio, echo...).
  Widget _changerCard(VoiceSettings s) {
    final fx = s.fx;
    String pct(double v) => '${(v * 100).round()}%';
    Widget slider(
      String label,
      double value,
      double min,
      double max,
      void Function(VoiceFxSettings f, double v) set, {
      String Function(double)? fmt,
      int decimals = 0,
      String unit = '',
    }) => LabeledSlider(
      label: label,
      value: value,
      min: min,
      max: max,
      decimals: decimals,
      unit: unit,
      valueFormatter: fmt,
      onChanged: (v) => _voice.updateFx((f) => set(f, v)),
    );
    return EffectCard(
      title: 'Voice changer',
      description:
          'Change how you sound in every app: pick a voice or build your own. '
          'Turn on "Hear yourself" below to listen. Pitch shifting adds about '
          '25 ms delay.',
      enabled: fx.on,
      onToggle: (v) => _voice.updateFx((f) => f.on = v, custom: false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in voiceFxPresets)
                Tooltip(
                  message: p.description,
                  child: ToggleButton(
                    checked: fx.on && fx.preset == p.name,
                    onChanged: (_) => _voice.applyFxPreset(p),
                    child: Text(p.name),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                fx.preset.isEmpty ? 'Custom voice' : 'Voice: ${fx.preset}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.subtitleText,
                ),
              ),
              const Spacer(),
              HyperlinkButton(
                onPressed: () =>
                    _voice.updateFx((f) => f.clearEffects(), custom: true),
                child: const Text('Reset'),
              ),
            ],
          ),
          Expander(
            header: const Text('Customize'),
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
                        width: 120,
                        child: Text(
                          'Sound like',
                          style: TextStyle(fontSize: 13),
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
                        onChanged: (v) =>
                            _voice.updateFx((f) => f.band = v ?? 0),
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
                  'Original voice',
                  fx.dry,
                  0,
                  1,
                  (f, v) => f.dry = v,
                  decimals: 2,
                  fmt: pct,
                ),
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
      ),
    );
  }

  Widget _meter(String label, double peak) {
    final db = 20 * math.log(math.max(peak, 1e-6)) / math.ln10;
    final frac = ((db + 60) / 60).clamp(0.0, 1.0);
    final color = db > -3
        ? const Color(0xFFFF5252)
        : db > -12
        ? const Color(0xFFFFD740)
        : const Color(0xFF00E676);
    return Row(
      children: [
        SizedBox(
          width: 70,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ),
        Expanded(
          child: Container(
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.cardBorder,
              borderRadius: BorderRadius.circular(4),
            ),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: frac,
              child: Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          width: 60,
          child: Text(
            peak <= 1e-6 ? '-inf dB' : '${db.toStringAsFixed(0)} dB',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
        ),
      ],
    );
  }

  Widget _badge(String text, bool on) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? const Color(0xFF00E676) : AppColors.disabledText,
        ),
      ),
      const SizedBox(width: 6),
      Text(
        text,
        style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
    ],
  );

  List<Widget> _effectCards(VoiceSettings s, VoiceStatus st) {
    String db(double v) => '${v.toStringAsFixed(0)} dB';
    return [
      EffectCard(
        title: 'Noise suppression',
        description:
            'Removes fans, keyboard clicks, traffic and hum with RNNoise (a '
            'small neural network). Adds 20 ms delay.',
        masterEnabled: s.enabled,
        enabled: s.ns,
        onToggle: (v) => _voice.update((x) => x.ns = v),
        child: Column(
          children: [
            const SizedBox(height: 8),
            LabeledSlider(
              label: 'Strength',
              value: s.nsAmount * 100,
              min: 0,
              max: 100,
              unit: '%',
              onChanged: (v) => _voice.update((x) => x.nsAmount = v / 100),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Voice only: also block claps, keyboard clicks, knocks '
                    'and anything else that is not your voice (adds 20 ms '
                    'delay).',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(width: 12),
                ToggleSwitch(
                  checked: s.nsIsolate,
                  onChanged: s.enabled && s.ns
                      ? (v) => _voice.update((x) => x.nsIsolate = v)
                      : null,
                ),
              ],
            ),
          ],
        ),
      ),
      EffectCard(
        title: 'Noise gate',
        description:
            'Silences the mic between words. Set the threshold just above '
            'the "Mic in" level when you are quiet.',
        masterEnabled: s.enabled,
        enabled: s.gate,
        onToggle: (v) => _voice.update((x) => x.gate = v),
        child: Column(
          children: [
            const SizedBox(height: 8),
            LabeledSlider(
              label: 'Threshold',
              value: s.gateThreshold,
              min: -80,
              max: -10,
              unit: ' dB',
              onChanged: (v) => _voice.update((x) => x.gateThreshold = v),
            ),
          ],
        ),
      ),
      EffectCard(
        title: 'Voice EQ',
        description:
            'Low cut removes rumble and desk bumps; presence makes speech '
            'clearer; air adds sparkle.',
        masterEnabled: s.enabled,
        enabled: s.eq,
        onToggle: (v) => _voice.update((x) => x.eq = v),
        child: Column(
          children: [
            const SizedBox(height: 8),
            LabeledSlider(
              label: 'Low cut',
              value: s.lowCut,
              min: 0,
              max: 300,
              unit: ' Hz',
              valueFormatter: (v) => v < 1 ? 'Off' : '${v.round()} Hz',
              onChanged: (v) => _voice.update((x) => x.lowCut = v),
            ),
            LabeledSlider(
              label: 'Warmth',
              value: s.bass,
              min: -12,
              max: 12,
              decimals: 1,
              unit: ' dB',
              valueFormatter: db,
              onChanged: (v) => _voice.update((x) => x.bass = v),
            ),
            LabeledSlider(
              label: 'Presence',
              value: s.presence,
              min: -12,
              max: 12,
              decimals: 1,
              unit: ' dB',
              valueFormatter: db,
              onChanged: (v) => _voice.update((x) => x.presence = v),
            ),
            LabeledSlider(
              label: 'Air',
              value: s.air,
              min: -12,
              max: 12,
              decimals: 1,
              unit: ' dB',
              valueFormatter: db,
              onChanged: (v) => _voice.update((x) => x.air = v),
            ),
          ],
        ),
      ),
      EffectCard(
        title: 'Compressor',
        description:
            'Evens out your level: loud parts get quieter, then everything '
            'is turned up (makeup).',
        masterEnabled: s.enabled,
        enabled: s.comp,
        onToggle: (v) => _voice.update((x) => x.comp = v),
        child: Column(
          children: [
            const SizedBox(height: 8),
            LabeledSlider(
              label: 'Threshold',
              value: s.compThreshold,
              min: -50,
              max: 0,
              unit: ' dB',
              onChanged: (v) => _voice.update((x) => x.compThreshold = v),
            ),
            LabeledSlider(
              label: 'Ratio',
              value: s.compRatio,
              min: 1,
              max: 20,
              decimals: 1,
              valueFormatter: (v) => '${v.toStringAsFixed(1)}:1',
              onChanged: (v) => _voice.update((x) => x.compRatio = v),
            ),
            LabeledSlider(
              label: 'Makeup',
              value: s.compMakeup,
              min: 0,
              max: 24,
              unit: ' dB',
              onChanged: (v) => _voice.update((x) => x.compMakeup = v),
            ),
          ],
        ),
      ),
      AnimatedOpacity(
        opacity: s.enabled ? 1 : 0.5,
        duration: const Duration(milliseconds: 200),
        child: _card(
          child: LabeledSlider(
            label: 'Output gain',
            value: s.outGain,
            min: -24,
            max: 24,
            decimals: 1,
            unit: ' dB',
            enabled: s.enabled,
            onChanged: (v) => _voice.update((x) => x.outGain = v),
          ),
        ),
      ),
    ];
  }

  Widget _monitorCard(VoiceSettings s, VoiceStatus st) {
    final outputs = _mixer.devices;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hear yourself (mic monitoring)',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Plays your processed voice to your headphones so you '
                      'can check how you sound. Use headphones: speakers '
                      'cause feedback.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.subtitleText,
                      ),
                    ),
                  ],
                ),
              ),
              ToggleSwitch(
                checked: s.monitor,
                onChanged: (v) => _voice.updateMonitor((x) => x.monitor = v),
              ),
            ],
          ),
          if (s.monitor) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const SizedBox(
                  width: 90,
                  child: Text('Play on', style: TextStyle(fontSize: 13)),
                ),
                Expanded(
                  child: ComboBox<String>(
                    isExpanded: true,
                    value: s.monitorDevice ?? '',
                    items: [
                      const ComboBoxItem(
                        value: '',
                        child: Text('Default output'),
                      ),
                      for (final d in outputs)
                        ComboBoxItem(
                          value: d.id,
                          child: Text(d.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (id) => _voice.updateMonitor(
                      (x) => x.monitorDevice = (id == null || id.isEmpty)
                          ? null
                          : id,
                    ),
                  ),
                ),
              ],
            ),
            LabeledSlider(
              label: 'Volume',
              value: s.monitorVolume * 100,
              min: 0,
              max: 100,
              unit: '%',
              onChanged: (v) =>
                  _voice.updateMonitor((x) => x.monitorVolume = v / 100),
            ),
            if (st.monitorError.isNotEmpty)
              Text(
                st.monitorError,
                style: const TextStyle(fontSize: 12, color: Color(0xFFFF5252)),
              )
            else if (!st.apoActive)
              const Text(
                'Nothing to play yet: the microphone is not in use, or the '
                'ViPER Mic driver is not set up.',
                style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
              ),
          ],
        ],
      ),
    );
  }

  Widget _duckCard(VoiceSettings s) {
    final attenuation = _voice.duck.attenuationDb;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ducking',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Turns game or music down while someone talks. Works on '
                      'apps you placed in Mixer channels.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.subtitleText,
                      ),
                    ),
                  ],
                ),
              ),
              ToggleSwitch(
                checked: s.duck,
                onChanged: (v) => _voice.updateDuck((x) => x.duck = v),
              ),
            ],
          ),
          if (s.duck) ...[
            const SizedBox(height: 10),
            Checkbox(
              checked: s.duckOnMyVoice,
              content: const Text('When I talk (needs the ViPER Mic driver)'),
              onChanged: (v) =>
                  _voice.updateDuck((x) => x.duckOnMyVoice = v ?? false),
            ),
            const SizedBox(height: 6),
            Checkbox(
              checked: s.duckOnChat,
              content: const Text(
                'When apps in the Chat channel play sound (e.g. Discord)',
              ),
              onChanged: (v) =>
                  _voice.updateDuck((x) => x.duckOnChat = v ?? false),
            ),
            const SizedBox(height: 10),
            LabeledSlider(
              label: 'Lower by',
              value: s.duckAmount,
              min: 1,
              max: 40,
              unit: ' dB',
              onChanged: (v) => _voice.updateDuck((x) => x.duckAmount = v),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Lower:', style: TextStyle(fontSize: 13)),
                for (final e in _channelNames.entries)
                  Checkbox(
                    checked: s.duckChannels.contains(e.key),
                    content: Text(e.value),
                    onChanged: (v) => _voice.updateDuck((x) {
                      if (v == true) {
                        x.duckChannels.add(e.key);
                      } else {
                        x.duckChannels.remove(e.key);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              attenuation > 0.1
                  ? 'Ducking now: -${attenuation.toStringAsFixed(0)} dB'
                  : 'Not ducking right now',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.subtitleText,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
