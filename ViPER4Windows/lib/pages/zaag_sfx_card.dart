// Zaagify's Sound FX card: air horns, tags and risers from the Soundboard,
// a file or myinstants, each with where it goes, how often, its level, its
// key and its effect, and a preview of how it will sound. The sounds and
// their settings live in ZaagService.sfx (saved apart from the style).
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/soundboard/myinstants_client.dart';
import 'package:viper4windows/services/soundboard/sound_files.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_library.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_preview.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/myinstants_browser.dart';
import 'package:viper4windows/widgets/voice_fx_editor.dart';

const _red = Color(0xFFFF5252);
const _help = TextStyle(fontSize: 11, color: AppColors.subtitleText);
const _small = TextStyle(fontSize: 12, color: AppColors.subtitleText);

class ZaagSfxCard extends StatefulWidget {
  const ZaagSfxCard({
    super.key,
    required this.service,
    this.pickFiles,
    this.board,
    this.preview,
    this.myInstantsClient,
  });

  final ZaagService service;

  /// Tests; default: the file picker. Gives the paths picked (null or
  /// empty when cancelled).
  final Future<List<String>?> Function()? pickFiles;

  /// Default: [SoundboardService.instance].
  final SoundboardService? board;

  /// Default: [ZaagSfxPreview.instance].
  final ZaagSfxPreview? preview;

  /// Tests pass one with a fake transport.
  final MyInstantsClient? myInstantsClient;

  @override
  State<ZaagSfxCard> createState() => _ZaagSfxCardState();
}

class _ZaagSfxCardState extends State<ZaagSfxCard> {
  ZaagService get _z => widget.service;
  SoundboardService get _sb => widget.board ?? SoundboardService.instance;
  ZaagSfxPreview get _preview => widget.preview ?? ZaagSfxPreview.instance;

  /// An add is on its way (copying and checking a sound).
  bool _adding = false;

  /// What went wrong last (shown until closed or the next try).
  String? _error;

  /// The sound added last opens with its settings showing.
  String? _justAdded;

  @override
  void dispose() {
    if (_preview.playingId.value != null) _preview.stop();
    super.dispose();
  }

  // ------------------------------------------------------------- editing

  /// Changes the sound with [id] (if it is still there), saved at once.
  void _edit(String id, void Function(SfxSound s) fn) {
    _z.updateSfx((x) {
      for (final s in x.sounds) {
        if (s.id == id) fn(s);
      }
    });
  }

  /// Adds [snd] when there is still room; else its copy goes again.
  bool _keep(SfxSound snd) {
    var added = false;
    _z.updateSfx((x) {
      if (!x.canAdd) return;
      x.sounds.add(snd);
      added = true;
    });
    if (!added) {
      ZaagSfxLibrary.deleteUnused(snd, _z.sfx, _z.sfxDir);
    } else {
      _justAdded = snd.id;
    }
    return added;
  }

  /// Runs an add: one at a time, errors shown on the card.
  Future<void> _run(Future<void> Function() add) async {
    if (_adding) return;
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      await add();
    } on SfxException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = "The sound couldn't be added.";
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _addFiles() => _run(() async {
    final List<String> paths;
    if (widget.pickFiles != null) {
      paths = await widget.pickFiles!() ?? const [];
    } else {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Add sound effects to Zaagify',
        type: FileType.custom,
        allowedExtensions: [for (final e in soundExtensions) e.substring(1)],
      );
      paths = [
        for (final f in files)
          if (f.path != null) f.path!,
      ];
    }
    if (paths.isEmpty) return;
    var skipped = 0;
    String? failed;
    for (final p in paths) {
      if (!_z.sfx.canAdd) {
        skipped++;
        continue;
      }
      try {
        final snd = await ZaagSfxLibrary.importFile(
          File(p),
          dir: _z.sfxDir,
          ffmpeg: _z.ffmpegPath,
        );
        if (!_keep(snd)) skipped++;
      } on SfxException catch (e) {
        failed = e.message;
      }
    }
    if (failed != null) throw SfxException(failed);
    if (skipped > 0) {
      throw SfxException(
        'Up to ${SfxSettings.maxSounds} sounds: $skipped '
        '${skipped == 1 ? "wasn't" : "weren't"} added.',
      );
    }
  });

  Future<void> _addFromBoard() async {
    final picked = await showDialog<Sound>(
      context: context,
      builder: (ctx) => _BoardPicker(
        sounds: [
          for (final s in _sb.sounds)
            if (!s.missing && isPlainSoundFileName(s.file)) s,
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await _run(() async {
      final snd = await ZaagSfxLibrary.fromBoard(
        picked,
        dir: _z.sfxDir,
        soundsDir: _sb.soundsDir,
        effectiveFx: _sb.effectiveFx(picked) ?? VoiceFxSettings(),
        ffmpeg: _z.ffmpegPath,
      );
      if (!_keep(snd)) {
        throw const SfxException(
          'Up to ${SfxSettings.maxSounds} sounds: remove one first.',
        );
      }
    });
  }

  /// MyInstantsBrowser's Add: null when added, else the error to show.
  Future<String?> _addOnline(File f, MyInstant it) async {
    if (_z.busy) return 'Wait until Zaagify is done.';
    if (!_z.sfx.canAdd) {
      return 'Up to ${SfxSettings.maxSounds} sounds: remove one first.';
    }
    try {
      final snd = await ZaagSfxLibrary.importFile(
        f,
        dir: _z.sfxDir,
        name: it.title,
        sourceUrl: '${it.soundUrl}',
        origin: 'myinstants',
        ffmpeg: _z.ffmpegPath,
      );
      if (!_keep(snd)) {
        return 'Up to ${SfxSettings.maxSounds} sounds: remove one first.';
      }
      if (mounted) setState(() {});
      return null;
    } on SfxException catch (e) {
      return e.message;
    } catch (_) {
      return "The sound couldn't be added.";
    }
  }

  Future<void> _remove(SfxSound s) async {
    // Its preview may still be reading the file: stopped (and waited for)
    // before the file goes, else Windows keeps it.
    final stopping = _preview.playingId.value == s.id ? _preview.stop() : null;
    _z.updateSfx((x) => x.sounds.removeWhere((o) => o.id == s.id));
    if (stopping != null) await stopping;
    ZaagSfxLibrary.deleteUnused(s, _z.sfx, _z.sfxDir);
  }

  Future<void> _play(SfxSound s) async {
    setState(() => _error = null);
    // The edit syncs the echo to the song's beat (not the kicks').
    final bpm = ZaagSfxPreview.echoBpm(_z.result, _z.options.targetBpm);
    try {
      await _preview.play(s, sfxDir: _z.sfxDir, bpm: bpm);
    } on SfxException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _z, builder: (context, _) => _card());

  Widget _card() {
    final sfx = _z.sfx;
    final busy = _z.busy;
    return _box([
      _label('3. Sound FX'),
      Row(
        children: [
          ToggleSwitch(
            checked: sfx.on,
            onChanged: busy
                ? null
                : (v) {
                    // The list (and its Stop) goes away with it.
                    if (!v && _preview.playingId.value != null) {
                      _preview.stop();
                    }
                    _z.updateSfx((x) => x.on = v);
                  },
            content: const Text(
              'Add sound effects',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        sfx.on
            ? 'Zaagify places each sound where it fits (around the drops, '
                  'breaks, intro and ending) and shortens its effect to the '
                  'room it has. Up to ${SfxSettings.maxSounds} sounds.'
            : 'Air horns, tags and risers from your Soundboard, a file or '
                  'myinstants, placed where they fit.',
        style: _help,
      ),
      if (sfx.on) ...[
        const SizedBox(height: 10),
        for (final s in sfx.sounds) ...[
          _sound(s, busy),
          const SizedBox(height: 8),
        ],
        if (sfx.sounds.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('No sounds yet.', style: _small),
          ),
        _addRow(busy),
        if (_error != null) ...[
          const SizedBox(height: 10),
          InfoBar(
            title: const Text('Sound FX'),
            content: Text(_error!),
            severity: InfoBarSeverity.warning,
            isLong: true,
            onClose: () => setState(() => _error = null),
          ),
        ],
        const SizedBox(height: 10),
        Expander(
          header: const Text('Search myinstants'),
          content: IgnorePointer(
            ignoring: busy,
            child: MyInstantsBrowser(
              downloadDir: Directory(_sb.previewDir),
              client: widget.myInstantsClient,
              onPreview: (f, _) => _sb.previewFile(f),
              onStopPreview: _sb.stopPreview,
              onAdd: _addOnline,
              isAdded: (it) =>
                  _z.sfx.sounds.any((s) => s.sourceUrl == '${it.soundUrl}'),
              previewPlaying: _sb.previewPlaying,
            ),
          ),
        ),
      ],
    ]);
  }

  Widget _addRow(bool busy) {
    final can = !busy && !_adding && _z.sfx.canAdd;
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Button(
          onPressed: can ? _addFromBoard : null,
          child: const Text('From the Soundboard…'),
        ),
        Button(
          onPressed: can ? _addFiles : null,
          child: const Text('From a file…'),
        ),
        if (_adding)
          const SizedBox(width: 16, height: 16, child: ProgressRing())
        else if (!_z.sfx.canAdd)
          Text('Up to ${SfxSettings.maxSounds} sounds', style: _small),
      ],
    );
  }

  String _subtitle(SfxSound s) {
    final fx = !s.fx.on
        ? 'No effect'
        : s.fx.preset.isEmpty
        ? 'Effect'
        : s.fx.preset;
    return '${s.placement.label} · ${s.amount.label} · $fx';
  }

  Widget _sound(SfxSound s, bool busy) {
    final missing = s.missingIn(_z.sfxDir);
    final id = s.id;
    final on = !busy;
    return Expander(
      key: ValueKey('sfx-$id'),
      initiallyExpanded: id == _justAdded,
      header: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    s.name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                if (missing) ...[
                  const SizedBox(width: 8),
                  const Text(
                    'Missing',
                    style: TextStyle(fontSize: 12, color: _red),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 2),
            Text(
              missing
                  ? 'Its file is gone from the Zaagify SFX folder: remove it '
                        'and add it again.'
                  : _subtitle(s),
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
              style: _help,
            ),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<String?>(
            valueListenable: _preview.playingId,
            builder: (context, playing, _) => playing == id
                ? Button(
                    onPressed: () => _preview.stop(),
                    child: const Text('Stop'),
                  )
                : Tooltip(
                    message: 'Plays it with its effect on your speakers',
                    child: Button(
                      onPressed: on && !missing ? () => _play(s) : null,
                      child: const Text('Preview'),
                    ),
                  ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Remove',
            child: IconButton(
              icon: const Icon(FluentIcons.delete, size: 14),
              onPressed: on ? () => _remove(s) : null,
            ),
          ),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _comboRow<SfxPlacementPreset>(
            'Placement',
            s.placement,
            SfxPlacementPreset.values,
            (p) => p.label,
            on ? (v) => _edit(id, (x) => x.placement = v) : null,
          ),
          _helpLine(s.placement.help),
          _comboRow<SfxAmount>(
            'How often',
            s.amount,
            SfxAmount.values,
            (a) => a.label,
            on ? (v) => _edit(id, (x) => x.amount = v) : null,
          ),
          _sliderRow(
            'Level',
            _db(s.levelDb),
            Slider(
              min: SfxSound.minLevelDb,
              max: SfxSound.maxLevelDb,
              divisions: (SfxSound.maxLevelDb - SfxSound.minLevelDb).round(),
              value: s.levelDb.clamp(SfxSound.minLevelDb, SfxSound.maxLevelDb),
              label: _db(s.levelDb),
              onChanged: on
                  ? (v) => _edit(id, (x) => x.levelDb = v.roundToDouble())
                  : null,
            ),
          ),
          _helpLine('0 dB sits just under the music; the kicks stay on top.'),
          _check(
            s.tuneToKey,
            on ? (v) => _edit(id, (x) => x.tuneToKey = v) : null,
            'Tune to the song key (for sounds with a clear note)',
          ),
          const SizedBox(height: 10),
          _effects(s, on),
        ],
      ),
    );
  }

  Widget _effects(SfxSound s, bool on) {
    final id = s.id;
    return Expander(
      key: ValueKey('sfx-fx-$id'),
      header: const Text('Effects'),
      trailing: ToggleSwitch(
        checked: s.fx.on,
        onChanged: on ? (v) => _edit(id, (x) => x.fx.on = v) : null,
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Reverb, echo and the voice changer on this sound. Zaagify '
            'shortens the tail to fit the room the sound has; Preview plays '
            'it with the effect.',
            style: _help,
          ),
          const SizedBox(height: 8),
          _check(
            s.syncEcho,
            on ? (v) => _edit(id, (x) => x.syncEcho = v) : null,
            'Sync echo to the tempo',
          ),
          const SizedBox(height: 10),
          IgnorePointer(
            ignoring: !on,
            child: Opacity(
              opacity: on ? 1 : 0.5,
              child: VoiceFxEditor(
                value: s.fx,
                compact: true,
                // The sound's own Level sets its level in the edit (the
                // effect's would be measured away).
                showLevel: false,
                onChanged: (f) => _edit(id, (x) {
                  // Picking a preset or changing an effect turns it on.
                  if (!x.fx.on && _hasEffect(f)) f.on = true;
                  x.fx = f;
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Whether [f] does anything when on (not every effect at neutral).
  static bool _hasEffect(VoiceFxSettings f) {
    final a = f.toJson()
      ..remove('on')
      ..remove('preset');
    final b = (VoiceFxSettings()..clearEffects()).toJson()
      ..remove('on')
      ..remove('preset');
    return a.entries.any((e) => b[e.key] != e.value) || f.preset.isNotEmpty;
  }

  static String _db(double v) {
    final r = v.round();
    return r == 0 ? '0 dB' : '${r > 0 ? '+' : ''}$r dB';
  }

  // ---------------------------------------------------------------- bits
  // Small copies of the Zaagify page's own (they are private there), so
  // the card looks the same.

  Widget _helpLine(String text) => Padding(
    padding: const EdgeInsets.only(left: 112, bottom: 8),
    child: Text(text, style: _help),
  );

  Widget _check(bool value, void Function(bool)? onChanged, String label) =>
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            checked: value,
            onChanged: onChanged == null ? null : (v) => onChanged(v ?? false),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: onChanged == null ? null : () => onChanged(!value),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: onChanged == null ? AppColors.disabledText : null,
                ),
              ),
            ),
          ),
        ],
      );

  Widget _sliderRow(String label, String value, Widget slider) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        SizedBox(
          width: 100,
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 12),
        Expanded(child: slider),
        const SizedBox(width: 10),
        SizedBox(
          width: 64,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ),
      ],
    ),
  );

  Widget _comboRow<T>(
    String label,
    T value,
    List<T> values,
    String Function(T) text,
    void Function(T)? onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        SizedBox(
          width: 100,
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: ComboBox<T>(
              isExpanded: true,
              value: value,
              items: [
                for (final v in values)
                  ComboBoxItem(
                    value: v,
                    child: Text(text(v), overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: onChanged == null
                  ? null
                  : (v) {
                      if (v != null) onChanged(v);
                    },
            ),
          ),
        ),
      ],
    ),
  );

  Widget _label(String s) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      s,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppColors.enabledText,
      ),
    ),
  );

  Widget _box(List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.cardBackground,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
}

/// Picks one Soundboard sound (pops with it, or nothing on Cancel).
class _BoardPicker extends StatefulWidget {
  const _BoardPicker({required this.sounds});
  final List<Sound> sounds;

  @override
  State<_BoardPicker> createState() => _BoardPickerState();
}

class _BoardPickerState extends State<_BoardPicker> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _filter.text.trim().toLowerCase();
    final shown = [
      for (final s in widget.sounds)
        if (q.isEmpty || s.name.toLowerCase().contains(q)) s,
    ];
    return ContentDialog(
      title: const Text('Add a Soundboard sound'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.sounds.isEmpty)
            const Text('No sounds on the Soundboard yet.', style: _small)
          else ...[
            const Text(
              'Zaagify keeps its own copy, with the sound\'s trims and '
              'effect.',
              style: _small,
            ),
            const SizedBox(height: 8),
            TextBox(
              controller: _filter,
              placeholder: 'Filter',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: shown.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('No sound matches.', style: _small),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final s in shown)
                          ListTile(
                            title: Text(
                              s.name,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                            onPressed: () => Navigator.pop(context, s),
                          ),
                      ],
                    ),
            ),
          ],
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
