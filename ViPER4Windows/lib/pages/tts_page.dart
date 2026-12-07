import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/tts/tts_engines.dart';
import 'package:viper4windows/services/tts/tts_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/labeled_slider.dart';

/// 2.10: type text, ViPER speaks it into your microphone.
class TtsPage extends StatefulWidget {
  const TtsPage({super.key});

  @override
  State<TtsPage> createState() => _TtsPageState();
}

class _TtsPageState extends State<TtsPage> {
  final _tts = TtsService.instance;
  final _mixer = MixerService.instance;
  final _text = TextEditingController();
  final _focus = FocusNode();

  // Piper downloads
  List<PiperVoiceInfo>? _catalog;
  String? _catalogError;
  String _lang = 'en_US';
  final Map<String, double> _progress = {}; // key ('' = engine) -> 0..1
  String? _piperError;

  TtsEngine get _engine => _tts.voice?.engine ?? TtsEngine.windows;
  TtsEngine? _shownEngine;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _speak() {
    final t = _text.text;
    if (t.trim().isEmpty) return;
    _tts.speak(t);
    _text.clear();
    _focus.requestFocus();
  }

  Future<void> _loadCatalog() async {
    setState(() => _catalogError = null);
    try {
      final c = await PiperTts.catalog();
      if (mounted) setState(() => _catalog = c);
    } catch (e) {
      if (mounted) setState(() => _catalogError = '$e');
    }
  }

  Future<void> _run(
    String key,
    Future<void> Function(void Function(double)) job,
  ) async {
    setState(() {
      _progress[key] = 0;
      _piperError = null;
    });
    try {
      await job((p) {
        if (mounted) setState(() => _progress[key] = p);
      });
      await _tts.refreshVoices();
    } catch (e) {
      if (mounted) setState(() => _piperError = '$e');
    } finally {
      if (mounted) setState(() => _progress.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_tts, _mixer]),
      builder: (context, _) {
        final shown = _shownEngine ?? _engine;
        return ScaffoldPage.scrollable(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Text to speech',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: AppColors.accent,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Type something and ViPER says it through your microphone, so '
              'everyone in Discord, games or OBS hears it. No virtual cable '
              'needed.',
              style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
            ),
            const SizedBox(height: 16),
            if (!_mixer.micInstalled) ...[
              _setupNote(),
              const SizedBox(height: 12),
            ],
            _speakCard(),
            const SizedBox(height: 12),
            _voiceCard(shown),
            if (shown == TtsEngine.piper) ...[
              const SizedBox(height: 12),
              _piperCard(),
            ],
            const SizedBox(height: 12),
            _settingsCard(),
            if (_tts.settings.recent.isNotEmpty) ...[
              const SizedBox(height: 12),
              _recentCard(),
            ],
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

  Widget _title(String t) => Text(
    t,
    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
  );

  String? _setupError;

  Future<void> _setUpMic() async {
    setState(() => _setupError = null);
    final err = await _mixer.installMicMix();
    if (!mounted) return;
    setState(() => _setupError = err);
    if (err == null) {
      displayInfoBar(
        context,
        builder: (ctx, close) => InfoBar(
          title: const Text('Mic is set up'),
          content: const Text(
            'Text to speech now goes into your microphone. Apps that already '
            'had the mic open (Discord...) may need to rejoin the call.',
          ),
          severity: InfoBarSeverity.success,
          action: IconButton(
            icon: const Icon(FluentIcons.clear),
            onPressed: close,
          ),
        ),
      );
    }
  }

  Widget _setupNote() {
    final mic = _mixer.selectedMic;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(FluentIcons.warning, color: Color(0xFFFFAB40)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  mic == null
                      ? 'No microphone found. Plug one in to speak into the mic.'
                      : 'The ViPER Mic driver is not set up on "${mic.name}" yet, '
                            'so others will not hear the speech. Set it up once '
                            '(takes a few seconds, no restart).',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 10),
              if (_mixer.micBusy)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: ProgressRing(strokeWidth: 2.5),
                )
              else
                FilledButton(
                  onPressed: mic == null ? null : _setUpMic,
                  child: const Text('Set up mic'),
                ),
              const SizedBox(width: 8),
              Button(
                onPressed: () => openPageHook?.call(PageIndex.voice),
                child: const Text('Open Voice'),
              ),
            ],
          ),
          if (_setupError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 30),
              child: Text(
                'Setup failed: $_setupError',
                style: const TextStyle(fontSize: 12, color: Color(0xFFFF5252)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _speakCard() {
    final status = _tts.busy
        ? 'Preparing speech...'
        : _tts.speaking
        ? 'Speaking...'
        : null;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter): _speak,
                  },
                  child: TextBox(
                    controller: _text,
                    focusNode: _focus,
                    autofocus: true,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: TtsService.maxChars,
                    placeholder:
                        'Type here, press Enter to speak '
                        '(Shift+Enter for a new line)',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _tts.voice == null ? null : _speak,
                child: const Text('Speak'),
              ),
              const SizedBox(width: 8),
              Button(
                onPressed: _tts.busy || _tts.speaking ? _tts.stop : null,
                child: const Text('Stop'),
              ),
            ],
          ),
          if (status != null || _tts.error != null) ...[
            const SizedBox(height: 8),
            Text(
              _tts.error ?? status!,
              style: TextStyle(
                fontSize: 12,
                color: _tts.error != null
                    ? const Color(0xFFFF5252)
                    : AppColors.subtitleText,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _voiceCard(TtsEngine shown) {
    final voices = _tts.voicesOf(shown);
    final current = _tts.voice;
    final selected = current != null && current.engine == shown
        ? current.key
        : null;
    final note = switch (shown) {
      TtsEngine.windows =>
        'Voices built into Windows: work offline, robotic but clear. Add '
            'more languages in Windows Settings > Time & language > Speech.',
      TtsEngine.tiktok =>
        'The TikTok voices, through a free public relay (the one TTS Voice '
            'Wizard uses). Needs internet; your text is sent to the relay and '
            'TikTok. Unofficial, so it can stop working.',
      TtsEngine.piper =>
        'Natural-sounding neural voices that run on this PC (Piper, open '
            'source): private and offline once downloaded.',
    };
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title('Voice'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final e in TtsEngine.values)
                ToggleButton(
                  checked: shown == e,
                  onChanged: (_) => setState(() => _shownEngine = e),
                  child: Text(e.label),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (voices.isEmpty)
            Text(
              shown == TtsEngine.piper
                  ? 'No Piper voices yet: download one below.'
                  : 'No voices found.',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.subtitleText,
              ),
            )
          else
            ComboBox<String>(
              isExpanded: true,
              value: selected,
              placeholder: const Text('Pick a voice'),
              items: [
                for (final v in voices)
                  ComboBoxItem(
                    value: v.key,
                    child: Text(
                      v.language.isEmpty
                          ? v.name
                          : '${v.name}  ·  ${v.language}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (k) {
                if (k != null) _tts.update((s) => s.voice = k);
              },
            ),
          const SizedBox(height: 8),
          Text(
            note,
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ],
      ),
    );
  }

  Widget _piperCard() {
    final installedKeys = _tts.piperVoices.map((v) => v.id).toSet();
    final engineBusy = _progress.containsKey('');
    final langs = <String, String>{};
    for (final v in _catalog ?? const <PiperVoiceInfo>[]) {
      langs[v.langCode] = v.language;
    }
    final shown = (_catalog ?? const <PiperVoiceInfo>[])
        .where((v) => v.langCode == _lang)
        .toList();
    String mb(int b) => '${(b / 1e6).round()} MB';
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title('Piper voices'),
          const SizedBox(height: 8),
          if (!PiperTts.engineInstalled) ...[
            const Text(
              'First download the Piper engine (22 MB, from the official '
              'Piper project on GitHub).',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            engineBusy
                ? ProgressBar(value: (_progress['']! * 100))
                : FilledButton(
                    onPressed: () =>
                        _run('', (p) => PiperTts.installEngine(progress: p)),
                    child: const Text('Download Piper engine'),
                  ),
          ] else if (_catalog == null) ...[
            Row(
              children: [
                Button(
                  onPressed: _loadCatalog,
                  child: const Text('Show voices to download'),
                ),
                if (_catalogError != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _catalogError!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFFF5252),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ] else ...[
            Row(
              children: [
                const Text('Language', style: TextStyle(fontSize: 13)),
                const SizedBox(width: 10),
                Expanded(
                  child: ComboBox<String>(
                    isExpanded: true,
                    value: langs.containsKey(_lang) ? _lang : null,
                    items: [
                      for (final e in langs.entries)
                        ComboBoxItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => _lang = v ?? _lang),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Quality: "high" sounds best, "medium" is a good balance, '
              '"low" is smallest. Voices are 20 to 120 MB, from the official '
              'Piper voice collection.',
              style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
            ),
            const SizedBox(height: 6),
            for (final v in shown)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${v.name[0].toUpperCase()}${v.name.substring(1)}'
                        '  ·  ${v.quality}  ·  ${mb(v.bytes)}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    if (_progress.containsKey(v.key))
                      SizedBox(
                        width: 120,
                        child: ProgressBar(value: _progress[v.key]! * 100),
                      )
                    else if (installedKeys.contains(v.key))
                      Button(
                        onPressed: () => _run(v.key, (_) async {
                          if (_tts.settings.voice == 'piper:${v.key}') {
                            _tts.update((s) => s.voice = '');
                          }
                          await PiperTts.removeVoice(v.key);
                        }),
                        child: const Text('Remove'),
                      )
                    else
                      FilledButton(
                        onPressed: () => _run(v.key, (p) async {
                          await PiperTts.installVoice(v, progress: p);
                          if (_tts.voice == null ||
                              _tts.voice!.engine != TtsEngine.piper) {
                            _tts.update((s) => s.voice = 'piper:${v.key}');
                          }
                        }),
                        child: const Text('Download'),
                      ),
                  ],
                ),
              ),
          ],
          if (_piperError != null) ...[
            const SizedBox(height: 8),
            Text(
              _piperError!,
              style: const TextStyle(fontSize: 12, color: Color(0xFFFF5252)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _settingsCard() {
    final s = _tts.settings;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title('Sound'),
          const SizedBox(height: 8),
          LabeledSlider(
            label: 'Volume in mic',
            value: s.micVolume * 100,
            min: 0,
            max: 200,
            unit: '%',
            onChanged: (v) => _tts.update((x) => x.micVolume = v / 100),
          ),
          LabeledSlider(
            label: 'Speed',
            value: s.speed.toDouble(),
            min: -50,
            max: 50,
            valueFormatter: (v) =>
                v.round() == 0 ? 'Normal' : '${v > 0 ? '+' : ''}${v.round()}%',
            onChanged: (v) => _tts.update((x) => x.speed = v.round()),
          ),
          LabeledSlider(
            label: 'Pitch',
            value: s.pitch,
            min: -12,
            max: 12,
            decimals: 1,
            valueFormatter: (v) => v.abs() < 0.05
                ? 'Normal'
                : '${v > 0 ? 'Lighter +' : 'Deeper '}'
                      '${v.toStringAsFixed(1)} st',
            onChanged: (v) => _tts.update((x) => x.pitch = v),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Hear it myself (on your default speakers or headphones)',
                  style: TextStyle(fontSize: 13),
                ),
              ),
              ToggleSwitch(
                checked: s.hearIt,
                onChanged: (v) => _tts.update((x) => x.hearIt = v),
              ),
            ],
          ),
          if (s.hearIt)
            LabeledSlider(
              label: 'My volume',
              value: s.hearVolume * 100,
              min: 0,
              max: 100,
              unit: '%',
              onChanged: (v) => _tts.update((x) => x.hearVolume = v / 100),
            ),
          const SizedBox(height: 4),
          const Text(
            'Pitch: lower = deeper voice, higher = lighter; it keeps the '
            'speed. "st" = semitones (12 = one octave). Shortcuts (Shortcuts & '
            'Backups page): open this page, repeat the last phrase, stop '
            'speaking.',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ],
      ),
    );
  }

  Widget _recentCard() => _card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _title('Recent')),
            Tooltip(
              message: 'Forget all recent phrases',
              child: HyperlinkButton(
                onPressed: _tts.clearRecent,
                child: const Text('Clear'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _tts.settings.recent)
              Tooltip(
                message: 'Say it again',
                child: Button(
                  onPressed: () => _tts.speak(t),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(t, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}
