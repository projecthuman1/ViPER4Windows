import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/soundboard/safe_volume.dart';
import 'package:viper4windows/services/soundboard/sound_files.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';
import 'package:viper4windows/services/virtual_mic_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/hotkey_capture_dialog.dart';
import 'package:viper4windows/widgets/labeled_slider.dart';
import 'package:viper4windows/widgets/mic_setup_note.dart';
import 'package:viper4windows/widgets/myinstants_browser.dart';
import 'package:viper4windows/widgets/voice_fx_editor.dart';

const _red = Color(0xFFFF5252);
const _orange = Color(0xFFFFAB40);
const _chipBg = Color(0xFF0F1A33);

/// Sounds you play into your microphone with a shortcut each.
class SoundboardPage extends StatefulWidget {
  const SoundboardPage({super.key});

  @override
  State<SoundboardPage> createState() => _SoundboardPageState();
}

class _SoundboardPageState extends State<SoundboardPage>
    with WidgetsBindingObserver {
  final _sb = SoundboardService.instance;
  final _hk = HotkeyService.instance;
  final _filter = TextEditingController();

  int? _added; // files added so far while adding
  int _adding = 0; // files being added
  final List<String> _addErrors = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A file put back in the folder plays again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sb.recheckFiles();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sb.recheckFiles();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _sb,
        MixerService.instance,
        _hk,
        VirtualMicService.instance,
      ]),
      builder: (context, _) => ScaffoldPage.scrollable(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Soundboard',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppColors.accent,
                  ),
                ),
              ),
              _shortcutsButton(),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Play sounds into your mic with a shortcut. Everyone in your call '
            'hears them.',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          if (!_sb.settings.shortcutsOn) ...[
            const SizedBox(height: 4),
            _note(
              'Sound shortcuts are off. Each sound keeps its keys for when '
              'you turn them on again.',
              color: _orange,
            ),
          ],
          const SizedBox(height: 16),
          if (_sb.settings.output == SoundboardSettings.micOutput &&
              !_sb.micReady()) ...[
            const MicSetupNote(
              what: 'the sounds',
              doneMessage: 'Sounds now play into your microphone.',
            ),
            const SizedBox(height: 12),
          ],
          _playbackCard(),
          const SizedBox(height: 12),
          _soundsCard(),
          const SizedBox(height: 12),
          _onlineCard(),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- helpers

  /// Turns all sound shortcuts off and on again.
  Widget _shortcutsButton() {
    final on = _sb.settings.shortcutsOn;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          on ? FluentIcons.blocked2 : FluentIcons.keyboard_classic,
          size: 14,
        ),
        const SizedBox(width: 8),
        Text(on ? 'Disable shortcuts' : 'Enable shortcuts'),
      ],
    );
    void toggle() => _sb.setShortcutsOn(!on);
    return Tooltip(
      message: on
          ? 'Turns off the shortcut keys of all sounds. "Stop all sounds" '
                'keeps working.'
          : 'The shortcut keys play your sounds again.',
      child: on
          ? Button(onPressed: toggle, child: content)
          : FilledButton(onPressed: toggle, child: content),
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

  Widget _note(String t, {Color color = AppColors.subtitleText}) =>
      Text(t, style: TextStyle(fontSize: 12, color: color));

  // ---------------------------------------------------- which microphone

  /// "Send sounds to": the mic mix or a virtual mic, setting up VB-CABLE,
  /// your voice in it, and "Mute my voice".
  Widget _micTarget() {
    final mx = MixerService.instance;
    final vm = VirtualMicService.instance;
    final s = _sb.settings;
    final virtuals = [
      for (final d in mx.devices)
        if (isVbCableInput(d.name) || mx.virtualDevices.contains(d)) d,
    ];
    final micName = mx.selectedMic?.name ?? 'your microphone';
    final current = s.output;
    final known =
        current == SoundboardSettings.micOutput ||
        virtuals.any((d) => d.id == current);
    final onVirtual = current != SoundboardSettings.micOutput;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 120,
                child: Text('Send sounds to', style: TextStyle(fontSize: 13)),
              ),
              Expanded(
                child: ComboBox<String>(
                  isExpanded: true,
                  value: known ? current : null,
                  placeholder: const Text('Virtual mic not found'),
                  items: [
                    ComboBoxItem(
                      value: SoundboardSettings.micOutput,
                      child: Text(
                        'Microphone: $micName (Mic Mix)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final d in virtuals)
                      ComboBoxItem(
                        value: d.id,
                        child: Text(
                          'Virtual mic: ${virtualMicName(d.name)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => _setTarget(v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _note(
            onVirtual
                ? 'In Discord, games or OBS, pick '
                      '"${_virtualMicLabel(virtuals, current)}" as your '
                      'microphone. Your real mic is left as it is.'
                : 'Sounds are mixed into $micName (set up on the Voice page). '
                      'Or use a virtual mic to leave your real mic alone.',
          ),
          if (!vm.installed) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                FilledButton(
                  onPressed: vm.busy ? null : _setupVirtualMic,
                  child: const Text('Set up virtual mic'),
                ),
                const SizedBox(width: 10),
                if (vm.busy) ...[
                  const SizedBox(width: 16, height: 16, child: ProgressRing()),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: _note(
                    vm.status ??
                        'Installs VB-CABLE, a free virtual audio cable by '
                            'VB-Audio, straight from vb-audio.com. No restart.',
                  ),
                ),
              ],
            ),
          ],
          if (vm.error != null) ...[
            const SizedBox(height: 4),
            _note(vm.error!, color: const Color(0xFFFF5252)),
          ],
          if (onVirtual) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(
                  width: 120,
                  child: Text('My voice from', style: TextStyle(fontSize: 13)),
                ),
                Expanded(
                  child: ComboBox<String>(
                    isExpanded: true,
                    value: mx.virtualMicVoiceMic?.id,
                    items: [
                      for (final d in mx.captureDevices)
                        if (!isVbCableInput(virtualMicName(d.name)) &&
                            !d.name.toLowerCase().contains('cable output'))
                          ComboBoxItem(
                            value: d.id,
                            child: Text(
                              d.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                    ],
                    onChanged: (v) => mx.setVirtualMic(
                      mx.virtualMicId ?? current,
                      voiceMicId: v,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                ToggleSwitch(
                  checked: mx.virtualMicVoice,
                  onChanged: (v) =>
                      mx.setVirtualMic(mx.virtualMicId ?? current, voice: v),
                ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          _switchRow(
            'Mute my voice (only sounds go through, until you turn it off)',
            mx.voiceMuted,
            (v) => mx.setVoiceMuted(v),
          ),
          if (mx.voiceMuted)
            _note(
              onVirtual
                  ? 'Your voice is kept out of the virtual mic.'
                  : mx.micInstalled
                  ? 'Your voice is silenced in $micName; sounds, text to '
                        'speech and Mic Mix apps still go through. It is back '
                        'to normal when ViPER4Windows is closed.'
                  : 'Needs the mic set up on the Voice page.',
              color: _orange,
            ),
        ],
      ),
    );
  }

  String _virtualMicLabel(List<MixerDevice> virtuals, String id) {
    final d = virtuals.where((d) => d.id == id).firstOrNull;
    return d == null ? 'CABLE Output' : virtualMicName(d.name);
  }

  Future<void> _setTarget(String? id) async {
    if (id == null) return;
    _sb.update((x) => x.output = id);
    await MixerService.instance.setVirtualMic(
      id == SoundboardSettings.micOutput ? null : id,
    );
  }

  Future<void> _setupVirtualMic() async {
    final d = await VirtualMicService.instance.install();
    if (d == null || !mounted) return;
    await _setTarget(d.id);
    _info(
      'Virtual mic ready: pick "${virtualMicName(d.name)}" as your '
      'microphone in Discord, games or OBS.',
    );
  }

  Widget _switchRow(String label, bool value, ValueChanged<bool> onChanged) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
            ToggleSwitch(checked: value, onChanged: onChanged),
          ],
        ),
      );

  void _info(
    String title, {
    String? content,
    InfoBarSeverity severity = InfoBarSeverity.info,
  }) {
    displayInfoBar(
      context,
      builder: (ctx, close) => InfoBar(
        title: Text(title),
        content: content == null ? null : Text(content),
        severity: severity,
        action: IconButton(
          icon: const Icon(FluentIcons.clear),
          onPressed: close,
        ),
      ),
    );
  }

  // ------------------------------------------------------------ playback

  Widget _playbackCard() {
    final s = _sb.settings;
    final stop = _hk.bindings[HotkeyAction.soundboardStop]!;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title('Playback'),
          const SizedBox(height: 8),
          Checkbox(
            checked: s.safeVolume,
            onChanged: (v) => _sb.update((x) => x.safeVolume = v ?? true),
            content: const Text(
              'Always play at safe volume',
              style: TextStyle(fontSize: 13),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 2, bottom: 6),
            child: _note(
              "Loud files are turned down to a normal level and can't peak. "
              'Quiet ones are raised a little.',
            ),
          ),
          LabeledSlider(
            label: 'Master volume',
            value: s.masterVolume * 100,
            min: 0,
            max: 100,
            unit: '%',
            valueFormatter: (v) => '${v.round()}%',
            onChanged: (v) => _sb.update((x) => x.masterVolume = v / 100),
          ),
          _switchRow(
            'Play into the mic (everyone in the call hears it)',
            s.playToMic,
            (v) => _sb.update((x) => x.playToMic = v),
          ),
          if (s.playToMic) _micTarget(),
          _switchRow(
            'Hear it myself (on your default speakers or headphones)',
            s.hearIt,
            (v) => _sb.update((x) => x.hearIt = v),
          ),
          if (s.hearIt)
            LabeledSlider(
              label: 'My volume',
              value: s.hearVolume * 100,
              min: 0,
              max: 100,
              unit: '%',
              valueFormatter: (v) => '${v.round()}%',
              onChanged: (v) => _sb.update((x) => x.hearVolume = v / 100),
            ),
          if (!s.playToMic && !s.hearIt)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _note(
                'Both are off: sounds play nowhere. Turn one of them on.',
                color: _orange,
              ),
            ),
          _switchRow(
            'Let sounds overlap (off: a new sound stops the others)',
            s.overlap,
            (v) => _sb.update((x) => x.overlap = v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Pressing a playing sound',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                ComboBox<RepressAction>(
                  value: s.repress,
                  items: const [
                    ComboBoxItem(
                      value: RepressAction.restart,
                      child: Text('Restarts it'),
                    ),
                    ComboBoxItem(
                      value: RepressAction.stop,
                      child: Text('Stops it'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) _sb.update((x) => x.repress = v);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Button(
                onPressed: _sb.stopAll,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(FluentIcons.stop, size: 12),
                    SizedBox(width: 6),
                    Text('Stop all'),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: _note(
                  stop.enabled
                      ? 'Shortcut: ${stop.text}'
                      : 'Set a shortcut on the Shortcuts & Backups page.',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expander(
            header: const Text('Default effect for sounds'),
            trailing: ToggleSwitch(
              checked: s.defaultFx.on,
              onChanged: (v) => _sb.update((x) => x.defaultFx.on = v),
            ),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _note(
                  'The voice changer for sounds: every sound set to "Board '
                  'default" plays with it. Sounds can also have their own.',
                ),
                const SizedBox(height: 10),
                VoiceFxEditor(
                  value: s.defaultFx,
                  onChanged: (f) => _sb.update((x) => x.defaultFx = f),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- sounds

  Future<void> _addFiles() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Add sounds to the soundboard',
      type: FileType.custom,
      allowedExtensions: [for (final e in soundExtensions) e.substring(1)],
    );
    final paths = [
      for (final f in files)
        if (f.path != null) f.path!,
    ];
    if (paths.isEmpty || !mounted) return;
    setState(() {
      _adding = paths.length;
      _added = 0;
      _addErrors.clear();
    });
    var shortened = 0;
    for (final p in paths) {
      try {
        final s = await _sb.importFile(File(p));
        if (s.shortened) shortened++;
      } catch (e) {
        _addErrors.add('${soundStem(p)}: $e');
      }
      if (!mounted) return;
      setState(() => _added = _added! + 1);
    }
    setState(() {
      _added = null;
      _adding = 0;
    });
    if (shortened > 0) {
      _info(
        shortened == 1
            ? 'Sounds can be up to 2 minutes; this one was shortened.'
            : 'Sounds can be up to 2 minutes; $shortened were shortened.',
        content: "Change where it starts and ends in the sound's settings.",
        severity: InfoBarSeverity.warning,
      );
    }
  }

  void _openFolder() {
    try {
      Directory(_sb.soundsDir).createSync(recursive: true);
      Process.run('explorer.exe', [_sb.soundsDir]);
    } catch (_) {}
  }

  Future<void> _play(Sound s) async {
    final st = _sb.settings;
    if (st.playToMic &&
        st.output == SoundboardSettings.micOutput &&
        !_sb.micReady()) {
      _info(
        st.hearIt
            ? "Only you hear it: the ViPER mic isn't set up."
            : 'Set up the mic first.',
        severity: InfoBarSeverity.warning,
      );
    }
    await _sb.play(s.id);
  }

  Widget _soundsCard() {
    final q = _filter.text.trim().toLowerCase();
    final shown = [
      for (final s in _sb.sounds)
        if (q.isEmpty || s.name.toLowerCase().contains(q)) s,
    ];
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title('Sounds'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                onPressed: _adding > 0 ? null : _addFiles,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(FluentIcons.add, size: 12),
                    SizedBox(width: 6),
                    Text('Add from file'),
                  ],
                ),
              ),
              SizedBox(
                width: 200,
                child: TextBox(
                  controller: _filter,
                  placeholder: 'Filter',
                  prefix: const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: Icon(FluentIcons.filter, size: 12),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              Button(onPressed: _openFolder, child: const Text('Open folder')),
            ],
          ),
          if (_added != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: ProgressRing(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                _note('Adding ${_added! + 1} of $_adding...'),
              ],
            ),
          ],
          for (final e in _addErrors) ...[
            const SizedBox(height: 6),
            _note('Could not add $e', color: _red),
          ],
          if (_sb.lastError != null) ...[
            const SizedBox(height: 6),
            _note(_sb.lastError!, color: _red),
          ],
          const SizedBox(height: 12),
          if (_sb.sounds.isEmpty)
            _note(
              'No sounds yet. Add a file, or find one online below. Then '
              'give it a shortcut (…) to play it from any game or app.',
            )
          else if (shown.isEmpty)
            _note('No sound matches "${_filter.text.trim()}".')
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in shown)
                  _SoundTile(
                    key: ValueKey(s.id),
                    sound: s,
                    left: _sb.playing[s.id],
                    refused: _hk.soundConflictText(s.id),
                    safe: _sb.settings.safeVolume,
                    fxOn: _sb.effectiveFx(s) != null,
                    onPlay: () => _play(s),
                    onStop: () => _sb.stop(s.id),
                    onEdit: () => _edit(s),
                    onPreview: () => _sb.previewSound(s.id),
                    onSetShortcut: () => _setShortcut(s),
                    onClearShortcut: () =>
                        _sb.updateSound(s.id, (x) => x.hotkey = null),
                    onRemove: () => _remove(s),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// Asks for a new shortcut for [s]; returns an error to show, or null.
  Future<String?> _setShortcut(Sound s, {bool infoBar = true}) async {
    final b = await showHotkeyCaptureDialog(
      context,
      title: 'Shortcut for "${s.name}"',
      allowPlainKeys: true,
    );
    if (b == null) return null;
    final who = _hk.whoUses(b.mods, b.vk, ignoreSoundId: s.id);
    String? err;
    if (who != null) {
      err = 'Already used by $who';
    } else {
      await _sb.updateSound(s.id, (x) => x.hotkey = b);
      err = _hk.soundConflictText(s.id);
    }
    if (err != null && infoBar && mounted) {
      _info(err, severity: InfoBarSeverity.error);
    }
    return err;
  }

  Future<bool> _remove(Sound s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Remove sound?'),
        content: Text(
          "Remove '${s.name}'? Its copy in the soundboard folder is deleted "
          'too.',
        ),
        actions: [
          Button(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          FilledButton(
            child: const Text('Remove'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok != true) return false;
    await _sb.removeSound(s.id);
    return true;
  }

  Future<void> _edit(Sound s) => showDialog<void>(
    context: context,
    builder: (ctx) => _EditSoundDialog(
      id: s.id,
      onSetShortcut: (x) => _setShortcut(x, infoBar: false),
      onRemove: _remove,
    ),
  );

  // -------------------------------------------------------------- online

  Widget _onlineCard() => _card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title('Find sounds online'),
        const SizedBox(height: 8),
        _online(),
      ],
    ),
  );

  /// myinstants.com search: preview on your speakers, add to the board.
  Widget _online() => MyInstantsBrowser(
    // The client creates the folder on the first download.
    downloadDir: Directory(_sb.previewDir),
    onPreview: (f, _) => _sb.previewFile(f),
    onStopPreview: _sb.stopPreview,
    onAdd: (f, it) async {
      try {
        await _sb.importFile(
          f,
          name: it.title,
          sourceUrl: '${it.soundUrl}',
          sourcePage: '${it.pageUrl}',
        );
        return null;
      } catch (e) {
        return 'Could not add the sound: $e';
      }
    },
    onSave: (f, it) async {
      try {
        final ext = soundExtension(f.path);
        final path = await FilePicker.saveFile(
          dialogTitle: 'Save the sound',
          fileName: sanitizeSoundFileName(it.title, ext),
          bytes: await f.readAsBytes(),
          type: FileType.custom,
          allowedExtensions: [ext.substring(1)],
        );
        if (path != null && mounted) _info('Sound saved.');
        return null;
      } catch (e) {
        return "Couldn't save the sound.";
      }
    },
    isAdded: (it) => _sb.isFromSource('${it.soundUrl}'),
    previewPlaying: _sb.previewPlaying,
  );
}

/// One sound: click to play, "…" for its settings, right-click for more.
class _SoundTile extends StatefulWidget {
  const _SoundTile({
    super.key,
    required this.sound,
    required this.left,
    required this.refused,
    required this.safe,
    required this.fxOn,
    required this.onPlay,
    required this.onStop,
    required this.onEdit,
    required this.onPreview,
    required this.onSetShortcut,
    required this.onClearShortcut,
    required this.onRemove,
  });

  final Sound sound;
  final double? left; // seconds left while playing
  final String? refused; // why its shortcut doesn't work
  final bool safe;
  final bool fxOn;
  final VoidCallback onPlay;
  final VoidCallback onStop;
  final VoidCallback onEdit;
  final VoidCallback onPreview;
  final VoidCallback onSetShortcut;
  final VoidCallback onClearShortcut;
  final VoidCallback onRemove;

  @override
  State<_SoundTile> createState() => _SoundTileState();
}

class _SoundTileState extends State<_SoundTile> {
  final _menu = FlyoutController();
  bool _hover = false;

  @override
  void dispose() {
    _menu.dispose();
    super.dispose();
  }

  void _showMenu(Offset at) {
    final s = widget.sound;
    _menu.showFlyout(
      position: at,
      builder: (ctx) => MenuFlyout(
        items: [
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.play),
            text: const Text('Play'),
            onPressed: s.missing ? null : widget.onPlay,
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.headset),
            text: const Text('Preview on my speakers'),
            onPressed: s.missing ? null : widget.onPreview,
          ),
          const MenuFlyoutSeparator(),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.keyboard_classic),
            text: Text(s.hotkey == null ? 'Set shortcut…' : 'Change shortcut…'),
            onPressed: widget.onSetShortcut,
          ),
          if (s.hotkey != null)
            MenuFlyoutItem(
              leading: const Icon(FluentIcons.clear),
              text: const Text('Clear shortcut'),
              onPressed: widget.onClearShortcut,
            ),
          const MenuFlyoutSeparator(),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.edit),
            text: const Text('Settings…'),
            onPressed: widget.onEdit,
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.delete),
            text: const Text('Remove…'),
            onPressed: widget.onRemove,
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, Color color, {String? tip}) {
    final b = Container(
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
    return tip == null ? b : Tooltip(message: tip, child: b);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sound;
    final a = s.analysis;
    final playing = widget.left != null;
    final total = a?.duration ?? 0;
    final loud = a != null && isLoud(a);
    String loudTip() {
      final at = widget.safe
          ? '; plays at ${(a!.lufs + safeGainDb(a)).toStringAsFixed(0)} '
                'LUFS with safe volume'
          : '; "Always play at safe volume" turns it down';
      return 'Measured ${a!.lufs.toStringAsFixed(1)} LUFS$at';
    }

    final hotkey = s.hotkey;
    return FlyoutTarget(
      controller: _menu,
      child: MouseRegion(
        cursor: s.missing ? MouseCursor.defer : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          // Like its shortcut: "Pressing a playing sound" decides.
          onTap: s.missing ? null : widget.onPlay,
          onSecondaryTapUp: (d) => _showMenu(d.globalPosition),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 220,
            height: 84,
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            decoration: BoxDecoration(
              color: _hover ? const Color(0xFF16284A) : _chipBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: playing ? AppColors.accent : AppColors.cardBorder,
                width: playing ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: s.missing
                              ? AppColors.disabledText
                              : AppColors.enabledText,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: playing ? 'Stop' : 'Play',
                      child: IconButton(
                        icon: Icon(
                          playing ? FluentIcons.stop : FluentIcons.play,
                          size: 12,
                        ),
                        onPressed: s.missing
                            ? null
                            : (playing ? widget.onStop : widget.onPlay),
                      ),
                    ),
                    Tooltip(
                      message: 'Settings',
                      child: IconButton(
                        icon: const Icon(FluentIcons.more, size: 12),
                        onPressed: widget.onEdit,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    if (hotkey != null)
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1A1A2E),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: AppColors.cardBorder),
                          ),
                          child: Text(
                            hotkey.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              fontFamily: 'Consolas',
                              color: hotkey.enabled
                                  ? AppColors.enabledText
                                  : AppColors.disabledText,
                            ),
                          ),
                        ),
                      ),
                    if (widget.refused != null && (hotkey?.enabled ?? false))
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message: widget.refused!,
                          child: Icon(
                            FluentIcons.warning,
                            size: 12,
                            color: _orange,
                          ),
                        ),
                      ),
                    if (loud) _badge('Loud', _orange, tip: loudTip()),
                    if (widget.fxOn) _badge('FX', AppColors.accent),
                    if (s.loop) _badge('Loop', const Color(0xFF4FC3F7)),
                  ],
                ),
                const Spacer(),
                if (s.missing)
                  const Text(
                    'File missing',
                    style: TextStyle(fontSize: 11, color: _orange),
                  )
                else if (playing && total > 0)
                  ProgressBar(
                    value: (100 * (1 - widget.left! / total)).clamp(0.0, 100.0),
                  )
                else
                  Text(
                    total > 0 ? _duration(total) : '',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.subtitleText,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _duration(double s) =>
      s < 10 ? '${s.toStringAsFixed(1)} s' : '${s.round()} s';
}

/// A sound's settings. Changes apply right away (like the other pages).
class _EditSoundDialog extends StatefulWidget {
  const _EditSoundDialog({
    required this.id,
    required this.onSetShortcut,
    required this.onRemove,
  });

  final String id;
  final Future<String?> Function(Sound s) onSetShortcut;
  final Future<bool> Function(Sound s) onRemove;

  @override
  State<_EditSoundDialog> createState() => _EditSoundDialogState();
}

class _EditSoundDialogState extends State<_EditSoundDialog> {
  final _sb = SoundboardService.instance;
  final _hk = HotkeyService.instance;
  late final _name = TextEditingController(text: _sb.byId(widget.id)?.name);
  String? _shortcutError;
  bool _closing = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _set(void Function(Sound s) fn) => _sb.updateSound(widget.id, fn);

  Widget _label(String t) => SizedBox(
    width: 100,
    child: Text(
      t,
      style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_sb, _hk]),
      builder: (context, _) {
        final s = _sb.byId(widget.id);
        if (s == null) {
          // Removed: close.
          if (!_closing) {
            _closing = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.pop(this.context);
            });
          }
          return const SizedBox.shrink();
        }
        final safe = _sb.settings.safeVolume;
        final def = _sb.settings.defaultFx;
        final defName = !def.on
            ? 'off'
            : def.preset.isEmpty
            ? 'custom'
            : def.preset;
        final refused = _hk.soundConflictText(s.id);
        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 720),
          title: const Text('Sound settings'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _label('Name'),
                    Expanded(
                      child: TextBox(
                        controller: _name,
                        maxLength: SoundboardService.maxNameLength,
                        onChanged: (v) {
                          final n = v.trim();
                          if (n.isNotEmpty) _set((x) => x.name = n);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Tooltip(
                  message: safe
                      ? 'With safe volume, more than 100% plays at 100%.'
                      : 'Up to 200%. Safe volume is off: loud files can '
                            'peak.',
                  child: LabeledSlider(
                    label: 'Volume',
                    value: s.volume * 100,
                    min: 0,
                    max: 200,
                    unit: '%',
                    valueFormatter: (v) => '${v.round()}%',
                    onChanged: (v) => _set((x) => x.volume = v / 100),
                  ),
                ),
                if (safe && s.volume > 1)
                  const Padding(
                    padding: EdgeInsets.only(left: 100, bottom: 4),
                    child: Text(
                      'Safe volume is on: this plays at 100%.',
                      style: TextStyle(fontSize: 11, color: _orange),
                    ),
                  ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    _label('Shortcut'),
                    Container(
                      constraints: const BoxConstraints(minWidth: 120),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _chipBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: Text(
                        s.hotkey?.text ?? 'None',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          fontFamily: 'Consolas',
                        ),
                      ),
                    ),
                    if (refused != null && s.hotkey != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Tooltip(
                          message: refused,
                          child: Icon(
                            FluentIcons.warning,
                            size: 14,
                            color: _orange,
                          ),
                        ),
                      ),
                    const SizedBox(width: 8),
                    Button(
                      child: const Text('Set…'),
                      onPressed: () async {
                        final err = await widget.onSetShortcut(s);
                        if (mounted) setState(() => _shortcutError = err);
                      },
                    ),
                    const SizedBox(width: 6),
                    Button(
                      onPressed: s.hotkey == null
                          ? null
                          : () {
                              setState(() => _shortcutError = null);
                              _set((x) => x.hotkey = null);
                            },
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                if (_shortcutError != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 100, top: 4),
                    child: Text(
                      _shortcutError!,
                      style: const TextStyle(fontSize: 12, color: _red),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _label('Effect'),
                    ComboBox<SoundFxMode>(
                      value: s.fxMode,
                      items: [
                        ComboBoxItem(
                          value: SoundFxMode.boardDefault,
                          child: Text('Board default ($defName)'),
                        ),
                        const ComboBoxItem(
                          value: SoundFxMode.none,
                          child: Text('None'),
                        ),
                        const ComboBoxItem(
                          value: SoundFxMode.custom,
                          child: Text('Custom'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) _set((x) => x.fxMode = v);
                      },
                    ),
                  ],
                ),
                if (s.fxMode == SoundFxMode.custom) ...[
                  const SizedBox(height: 8),
                  VoiceFxEditor(
                    compact: true,
                    value: s.fxCustom,
                    onChanged: (f) => _set((x) => x.fxCustom = f),
                  ),
                ],
                const SizedBox(height: 10),
                Checkbox(
                  checked: s.loop,
                  onChanged: (v) => _set((x) => x.loop = v ?? false),
                  content: const Text(
                    'Loop (plays until you press it again)',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _label('Start (s)'),
                    SizedBox(
                      width: 110,
                      child: NumberBox<double>(
                        value: s.trimStart,
                        min: 0,
                        max: Sound.maxTrim,
                        smallChange: 0.1,
                        precision: 2,
                        clearButton: false,
                        mode: SpinButtonPlacementMode.none,
                        onChanged: (v) => _set((x) => x.trimStart = v ?? 0),
                      ),
                    ),
                    const SizedBox(width: 16),
                    const Text('End (s)', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 110,
                      child: NumberBox<double>(
                        value: s.trimEnd,
                        min: 0,
                        max: Sound.maxTrim,
                        smallChange: 0.1,
                        precision: 2,
                        clearButton: false,
                        mode: SpinButtonPlacementMode.none,
                        onChanged: (v) => _set((x) => x.trimEnd = v ?? 0),
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 100, top: 4),
                  child: Text(
                    'End 0 = to the end. Sounds play at most 2 minutes.',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.subtitleText,
                    ),
                  ),
                ),
                if (s.sourcePage != null) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'From myinstants.com',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.subtitleText,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            Button(
              onPressed: s.missing ? null : () => _sb.previewSound(s.id),
              child: const Text('Preview'),
            ),
            Button(
              child: const Text('Remove…'),
              onPressed: () => widget.onRemove(s),
            ),
            FilledButton(
              child: const Text('Done'),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        );
      },
    );
  }
}
