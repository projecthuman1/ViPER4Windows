import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/clean/clean_service.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// Cleanify's card (shown on CleanifyPage): repairs a song (AI-made ones
/// above all)
/// into "Song (Cleanify).mp3" next to it. One strength, a tuning switch and
/// the kick punch; progress, cancel, and an A/B preview of the result
/// against the original. The work happens in CleanifyService.
class CleanifyCard extends StatefulWidget {
  /// The song Zaagify has (offered as "Cleanify Zaagify's song").
  final String? currentSong;

  /// Tests pass their own service and player.
  final CleanifyService? service;
  final ZaagPlayer? player;

  const CleanifyCard({super.key, this.currentSong, this.service, this.player});

  @override
  State<CleanifyCard> createState() => _CleanifyCardState();
}

// As Zaagify's song picker: ffmpeg reads them all (a video's sound too).
const _songExtensions = [
  'mp3',
  'wav',
  'flac',
  'ogg',
  'opus',
  'm4a',
  'aac',
  'wma',
  'aiff',
  'aif',
  'alac',
  'ape',
  'wv',
  'mka',
  'mp4',
  'mkv',
  'webm',
];

class _CleanifyCardState extends State<CleanifyCard> {
  late final CleanifyService _c;
  ZaagPlayer? _player;
  String? _previewOf; // the result the player has loaded

  ZaagPlayer get _p {
    var p = _player;
    if (p == null) {
      p = _player = widget.player ?? ZaagPlayer();
      p.addListener(_changed);
    }
    return p;
  }

  @override
  void initState() {
    super.initState();
    _c = widget.service ?? CleanifyService.instance;
    _c.load();
    _c.addListener(_changed);
    _c.beforeJob = () async => _player?.stop();
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    _c.beforeJob = null;
    _player?.removeListener(_changed);
    if (widget.player == null) _player?.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _choose() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Choose a song to cleanify',
      type: FileType.custom,
      allowedExtensions: _songExtensions,
    );
    final path = files.isNotEmpty ? files.first.path : null;
    if (path != null) await _run(path);
  }

  /// Cleanifies [song]; Studio mode without its model asks first whether
  /// to download it (declined: the fast mode, and Studio is turned off).
  Future<void> _run(String song) async {
    if (_c.options.studio && !_c.studioReady) {
      final ok = await _askDownload();
      if (!mounted) return;
      if (ok != true) {
        _c.setOptions(_c.options.copyWith(studio: false));
      } else if (!await _c.downloadModel()) {
        return; // failed or cancelled: the card says so
      }
    }
    if (mounted) await _c.cleanify(song);
  }

  /// The download question: what, how big, from where, where it goes.
  Future<bool?> _askDownload() => showDialog<bool>(
    context: context,
    builder: (ctx) => ContentDialog(
      title: const Text('Download the Studio stem model?'),
      content: Text(
        'Studio mode splits the song into vocals, drums, bass and the rest '
        'with an AI stem model (Demucs htdemucs by Meta, converted to ONNX) '
        'and repairs each part on its own.\n\n'
        'The model is downloaded once: ${_c.modelStore.sizeMb} MB from Hugging '
        'Face (huggingface.co/StemSplitio/htdemucs-onnx), checked, and saved '
        'in ${_c.modelStore.dir}. After that it works offline. A song takes '
        'about a minute and up to 5 GB of memory while the model runs.\n\n'
        'Not now: Cleanify uses its fast mode (no model).',
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Download (${_c.modelStore.sizeMb} MB)'),
        ),
      ],
    ),
  );

  Future<void> _confirmRemoveModel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Remove the stem model?'),
        content: Text(
          'The Studio stem model (${_c.modelStore.sizeMb} MB) is deleted from '
          '${_c.modelStore.dir}. Cleanify uses its fast mode until it is '
          'downloaded again.',
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) _c.removeModel();
  }

  Widget _studioRow(bool busy) {
    final o = _c.options;
    final ready = _c.studioReady;
    final dl = _c.downloading;
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message:
              'Splits the song into vocals, drums, bass and synths with an AI '
              'model and repairs each on its own (about a minute a song). Off: '
              'the fast mode, on the whole mix',
          child: ToggleSwitch(
            checked: o.studio,
            onChanged: busy || dl
                ? null
                : (v) => _c.setOptions(o.copyWith(studio: v)),
            content: const Text(
              'Studio mode (AI stems)',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ),
        if (!dl)
          Text(
            ready
                ? 'Stem model ready (${_c.modelStore.sizeMb} MB, offline)'
                : 'Stem model not downloaded',
            style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
        if (!dl && ready)
          HyperlinkButton(
            onPressed: busy ? null : _confirmRemoveModel,
            child: const Text('Remove model', style: TextStyle(fontSize: 11)),
          ),
        if (!dl && !ready && o.studio)
          HyperlinkButton(
            onPressed: busy
                ? null
                : () async {
                    if (await _askDownload() == true) await _c.downloadModel();
                  },
            child: Text(
              'Download (${_c.modelStore.sizeMb} MB)',
              style: const TextStyle(fontSize: 11),
            ),
          ),
      ],
    );
  }

  /// Studio mode's Repetition Rebuild: on/off and how far.
  Widget _rebuildRow(bool busy) {
    final o = _c.options;
    final on = o.rebuild > 0;
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message:
              'Rebuilds the song\'s repeated sounds from their repetitions: '
              'every kick, clap and hat against the other hits of the same '
              'sound, every bass and synth bar against the bars that repeat '
              'it, and bass notes off the key moved onto it. Random AI damage '
              'that differs from copy to copy is taken out. Vocals are not '
              'touched; a song that sounds clean gets little',
          child: ToggleSwitch(
            checked: on,
            onChanged: busy
                ? null
                : (v) => _c.setOptions(o.copyWith(rebuild: v ? 1.0 : 0.0)),
            content: const Text(
              'Repetition Rebuild',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ),
        if (on)
          SizedBox(
            width: 160,
            child: Slider(
              value: o.rebuild.clamp(0.05, 1.0),
              min: 0.05,
              max: 1,
              divisions: 19,
              label: '${(o.rebuild * 100).round()}%',
              onChanged: busy
                  ? null
                  : (v) => _c.setOptions(
                      o.copyWith(rebuild: (v * 20).round() / 20),
                    ),
            ),
          ),
        if (on)
          Text(
            '${(o.rebuild * 100).round()}%',
            style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
      ],
    );
  }

  /// Studio mode's kick style (hard dance only; other music keeps its
  /// kick, which the hint says).
  Widget _kickStyleRow(bool busy) {
    final o = _c.options;
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message:
              'Clean classic: a fresh classic hardstyle kick made for the '
              'song (a clear tok, a punchy body and a long clean tail on the '
              'song\'s notes, no mud). Hard / raw: a harder, distorted kick. '
              'Either replaces the song\'s kick hit for hit, on the beat',
          child: _combo<KickStyle>(
            'Kick style',
            o.kickStyle,
            KickStyle.values,
            (k) => switch (k) {
              KickStyle.auto => "Keep the song's kick (Auto)",
              KickStyle.classic => 'Clean classic',
              KickStyle.raw => 'Hard / raw',
            },
            busy ? null : (k) => _c.setOptions(o.copyWith(kickStyle: k)),
            width: 210,
          ),
        ),
        const Text(
          'For hard dance (hardstyle, hardcore, uptempo: four on the floor '
          'at 135-210 BPM); other songs keep their kick',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ],
    );
  }

  Widget _downloadRow() => Row(
    children: [
      Expanded(child: ProgressBar(value: _c.downloadProgress * 100)),
      const SizedBox(width: 10),
      Text(
        'Downloading the stem model ${(_c.downloadProgress * 100).floor()}%',
        style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
      const SizedBox(width: 10),
      Button(onPressed: _c.cancelDownload, child: const Text('Cancel')),
    ],
  );

  Future<void> _preview(CleanResult r) async {
    if (_previewOf != r.output) {
      // The original first, then the result: A/B hears the one before.
      await _p.load(_c.ffmpegPath, r.input);
      await _p.load(_c.ffmpegPath, r.output, keepPrevious: true);
      _previewOf = r.output;
    }
    await _p.play();
  }

  static String _name(String path) => path.split(RegExp(r'[\\/]')).last;

  @override
  Widget build(BuildContext context) {
    final busy = _c.busy;
    final o = _c.options;
    final song = widget.currentSong;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Cleanify',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.enabledText,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Repairs AI-made songs (and any other): tunes an off-key song to '
            'A440, tames harsh vocals and sharp esses, restores soft kicks '
            'and attacks, folds a wide sub to mono and masters it to -1 dBTP. '
            'It measures the song first and only fixes what it finds, and '
            'backs off wherever the vocal is, so a good mix is barely '
            'touched. Saved as "Song (Cleanify).mp3" next to the song. '
            'Studio mode first splits the song into stems with an AI model and '
            'repairs each on its own (clean vocals, punchy drums with a fresh '
            'kick on hard dance, a tight mono bass, room for the voice): '
            '"Song (Cleanify Studio).mp3".',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          const SizedBox(height: 10),
          _studioRow(busy),
          if (o.studio && _c.studioReady) ...[
            const SizedBox(height: 8),
            _rebuildRow(busy),
            const SizedBox(height: 8),
            _kickStyleRow(busy),
          ],
          if (_c.downloading) ...[const SizedBox(height: 8), _downloadRow()],
          if (!_c.downloading && _c.downloadError != null) ...[
            const SizedBox(height: 8),
            InfoBar(
              title: const Text('Stem model download failed'),
              content: Text(_c.downloadError!),
              severity: InfoBarSeverity.warning,
              isLong: true,
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _combo<CleanStrength>(
                'Strength',
                o.strength,
                CleanStrength.values,
                (s) => switch (s) {
                  CleanStrength.gentle => 'Gentle',
                  CleanStrength.auto => 'Auto',
                  CleanStrength.strong => 'Strong',
                },
                busy ? null : (s) => _c.setOptions(o.copyWith(strength: s)),
              ),
              _combo<KickPunchMode>(
                'Kick punch',
                o.kickPunch,
                KickPunchMode.values,
                (k) => switch (k) {
                  KickPunchMode.auto => 'Auto',
                  KickPunchMode.on => 'On',
                  KickPunchMode.off => 'Off',
                },
                busy ? null : (k) => _c.setOptions(o.copyWith(kickPunch: k)),
              ),
              Tooltip(
                message:
                    'Moves the song to A440 when it is clearly off, also '
                    'when its tuning drifts',
                child: Checkbox(
                  checked: o.fixTuning,
                  onChanged: busy
                      ? null
                      : (v) => _c.setOptions(o.copyWith(fixTuning: v ?? true)),
                  content: const Text(
                    'Fix tuning',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: busy || _c.downloading ? null : _choose,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.auto_enhance_on, size: 14),
                      SizedBox(width: 8),
                      Text('Cleanify a song…'),
                    ],
                  ),
                ),
              ),
              if (song != null)
                Tooltip(
                  message: _name(song),
                  child: Button(
                    onPressed: busy || _c.downloading ? null : () => _run(song),
                    child: const Text("Cleanify Zaagify's song"),
                  ),
                ),
            ],
          ),
          if (busy) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: ProgressBar(value: _c.progress * 100)),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    '${_c.step}…',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.subtitleText,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Button(
                  onPressed: _c.canCancel ? _c.cancel : null,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ],
          if (!busy && _c.step == 'Cancelled' && _c.error == null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Cancelled: nothing was saved.',
                style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
              ),
            ),
          if (_c.error != null) ...[
            const SizedBox(height: 12),
            InfoBar(
              title: const Text('Cleanify failed'),
              content: Text(_c.error!),
              severity: InfoBarSeverity.error,
              isLong: true,
            ),
          ],
          if (_c.result != null && !busy) ...[
            const SizedBox(height: 12),
            _result(_c.result!),
          ],
        ],
      ),
    );
  }

  Widget _result(CleanResult r) {
    final p = _player;
    final playing = p != null && p.playing && _previewOf == r.output;
    final loading = p != null && p.loading;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x1400E676),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0x5500E676)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                FluentIcons.completed,
                size: 14,
                color: Color(0xFF00E676),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Saved ${_name(r.output)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final l in r.report.notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                l,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.subtitleText,
                ),
              ),
            ),
          Text(
            'Made in ${r.seconds.toStringAsFixed(0)} s.',
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                onPressed: loading
                    ? null
                    : playing
                    ? () => _p.pause()
                    : () => _preview(r),
                child: Text(
                  loading
                      ? 'Loading…'
                      : playing
                      ? 'Pause'
                      : 'Preview',
                ),
              ),
              Tooltip(
                message:
                    'Switches between the original and the cleaned song at '
                    'the same moment',
                child: Button(
                  onPressed:
                      p != null && p.hasPrevious && _previewOf == r.output
                      ? () => _p.toggleAB()
                      : null,
                  child: Text(
                    p != null && p.hearingPrevious
                        ? 'A/B: hearing the original'
                        : 'A/B: hearing Cleanify',
                  ),
                ),
              ),
              Button(
                onPressed: () => Process.run('explorer.exe', [r.output]),
                child: const Text('Open'),
              ),
              Button(
                onPressed: () =>
                    Process.run('explorer.exe', ['/select,', r.output]),
                child: const Text('Show in folder'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _combo<T>(
    String label,
    T value,
    List<T> values,
    String Function(T) text,
    void Function(T)? onChanged, {
    double width = 110,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: const TextStyle(fontSize: 12)),
      const SizedBox(width: 8),
      SizedBox(
        width: width,
        child: ComboBox<T>(
          isExpanded: true,
          value: value,
          items: [
            for (final v in values)
              ComboBoxItem(value: v, child: Text(text(v))),
          ],
          onChanged: onChanged == null
              ? null
              : (v) {
                  if (v != null) onChanged(v);
                },
        ),
      ),
    ],
  );
}
