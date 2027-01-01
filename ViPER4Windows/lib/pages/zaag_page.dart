import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/pages/kick_designer_link.dart';
import 'package:viper4windows/pages/zaag_editor_window.dart';
import 'package:viper4windows/pages/zaag_my_kicks.dart';
import 'package:viper4windows/pages/zaag_sfx_card.dart';
import 'package:viper4windows/pages/zaag_tuning.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_doctor.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_taster.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

export 'zaag_tuning.dart' show arrangementSummary, latinChopsOnly;

/// Zaagify: turns any song into an uptempo edit with the user's own zaag
/// kicks (beat, key and drop detection, tuned kicks, rolls, sidechain,
/// mastering). The work happens in ZaagService.
class ZaagPage extends StatefulWidget {
  const ZaagPage({super.key});

  @override
  State<ZaagPage> createState() => _ZaagPageState();
}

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

/// The 3D icon of a style; the user's own styles get a heart.
String styleIcon(String name) =>
    const {
      'Uptempo': 'bolt',
      'Zaagphoric': 'sparkles',
      'Hard': 'hammer',
      'Raw uptempo': 'flame',
      'Long zaag': 'saw',
      'High zaag': 'wave',
      'Frenchcore': 'rocket',
      'Hardstyle': 'megaphone',
      'Rawstyle': 'bomb',
      'Euphoric hardstyle': 'star',
      'Hardtekk': 'gear',
      'Tekk bounce': 'spring',
      'Oldschool hardcore': 'vinyl',
      'Terror': 'skull',
      'Industrial': 'anvil',
      'Switch-up': 'swap',
      'Mix up': 'layers',
      'KRACH': 'krach',
      'Slowtempo': 'moon',
      'Zaagahton': 'sun',
      'Zaag bounce': 'drum',
      'Latin zaag': 'maracas',
      'Latin Growl': 'maracas',
      'Downtempo': 'drop',
      'Sped up': 'forward',
      'Happy hardcore': 'smile',
      'Drops only': 'target',
    }[name] ??
    'heart';

class _ZaagPageState extends State<ZaagPage> {
  final _z = ZaagService.instance;
  final _scroll = ScrollController();

  /// The one beat of the page: "Hear it", and the tiles that can be heard.
  final _solo = SoloTaste(Taster());

  /// The editor's changed blocks (a remake plays the settings with them).
  Iterable<BlockEdit> get _editedParts =>
      _z.edits?.parts.values ?? const <BlockEdit>[];
  bool _wasBusy = false;

  @override
  void initState() {
    super.initState();
    _z.load();
    _z.addListener(_changed);
    _z.hasEdits.addListener(_editsChanged);
    KickDesignerLink.placing.addListener(_placing);
  }

  @override
  void dispose() {
    _z.removeListener(_changed);
    _z.hasEdits.removeListener(_editsChanged);
    KickDesignerLink.placing.removeListener(_placing);
    _scroll.dispose();
    _solo.taster.dispose();
    super.dispose();
  }

  void _editsChanged() {
    if (mounted) setState(() {});
  }

  /// A kick of the user's waits for a click in the editor.
  void _placing() {
    if (!mounted || KickDesignerLink.placing.value == null) return;
    setState(() {}); // (It may have been folded away.)
    WidgetsBinding.instance.addPostFrameCallback((_) => _showEditor());
  }

  void _changed() {
    if (!mounted) return;
    // A fresh edit is done: bring it (Play, Edit) into view.
    final done =
        _wasBusy &&
        !_z.busy &&
        !_z.remaking &&
        _z.result != null &&
        _z.step != 'Cancelled';
    _wasBusy = _z.busy;
    setState(() {});
    if (done) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  void _showEditor() {
    if (ZaagEditorWindow.window.isOpen) {
      ZaagEditorWindow.open(); // (It comes to the front.)
      return;
    }
    final ctx = ZaagEditorWindow.editor.currentContext;
    if (ctx == null || !mounted) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 300),
      alignment: 0.05,
    );
  }

  String? _added; // "Added 3 sounds." after an add

  Future<void> _addSounds() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Add kicks or other sounds to your library',
      type: FileType.custom,
      allowedExtensions: const ['wav', 'flac', 'mp3', 'aif', 'aiff', 'ogg'],
      allowMultiple: true,
    );
    final paths = [
      for (final f in files)
        if (f.path != null) f.path!,
    ];
    if (paths.isEmpty) return;
    final n = _z.addSounds(paths);
    setState(() => _added = 'Added $n sound${n == 1 ? '' : 's'}.');
  }

  Future<void> _confirmRemove() async {
    final path = _z.kickChoice;
    final name = path.split(r'\').last;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Remove this sound?'),
        content: Text(
          '"$name" will be deleted from your library folder (Music\\Zaagify '
          'Kicks). If you added it with Add sounds…, your original file is '
          'not touched.',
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
    if (ok == true) _z.removeKick(path);
  }

  Future<void> _addFolder() async {
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Add every sound in a folder to your library',
    );
    if (dir == null) return;
    final n = _z.addFolder(dir);
    setState(
      () => _added = n == 0
          ? 'No audio files in that folder.'
          : 'Added $n sound${n == 1 ? '' : 's'}.',
    );
  }

  Future<void> _chooseSong() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Choose a song',
      type: FileType.custom,
      allowedExtensions: _songExtensions,
    );
    final path = files.isNotEmpty ? files.first.path : null;
    if (path != null) _z.pickSong(path);
  }

  Future<void> _chooseSecond() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Choose the second song',
      type: FileType.custom,
      allowedExtensions: _songExtensions,
    );
    final path = files.isNotEmpty ? files.first.path : null;
    if (path != null) _z.pickSecond(path);
  }

  /// A two-song remix's row: song B, Swap, and how much of each plays.
  Widget _secondRow() {
    final b = _z.secondPicked;
    final busy = _z.busy;
    String name(String? p) => p?.split(RegExp(r'[\\/]')).last ?? '';
    if (b == null) {
      return Tooltip(
        message:
            'Remix two songs into one edit (back to back, mashup or a double '
            'drop), on one kick tempo and key',
        child: Button(
          key: const ValueKey('zaag-second-add'),
          onPressed: busy ? null : _chooseSecond,
          child: const Text('Add a second song'),
        ),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Text(
            'Song A: ${name(_z.picked)}\nSong B: ${name(b)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.enabledText),
          ),
        ),
        Tooltip(
          message: 'Song A leads: its key and first drop come first',
          child: Button(
            key: const ValueKey('zaag-second-swap'),
            onPressed: busy ? null : _z.swapSongs,
            child: const Text('Swap'),
          ),
        ),
        Tooltip(
          message:
              'Back to back: A\'s drop, a kick bridge, then B\'s drop. '
              'Mashup: A\'s voice over B\'s music (keys within 2 semitones). '
              'Double drop finale: back to back, and the last drop plays '
              'both hooks at once (matching keys and hooks)',
          child: ComboBox<TwoSongJoin>(
            key: const ValueKey('zaag-second-join'),
            value: _z.twoJoin,
            items: [
              for (final j in TwoSongJoin.values)
                ComboBoxItem(value: j, child: Text(j.label)),
            ],
            onChanged: busy ? null : (v) => _z.setTwoJoin(v ?? _z.twoJoin),
          ),
        ),
        ComboBox<bool>(
          key: const ValueKey('zaag-second-length'),
          value: _z.twoFull,
          items: const [
            ComboBoxItem(value: false, child: Text('Short: one drop each')),
            ComboBoxItem(value: true, child: Text('Full: two drops each')),
          ],
          onChanged: busy ? null : (v) => _z.setTwoFull(v ?? false),
        ),
        Button(
          key: const ValueKey('zaag-second-remove'),
          onPressed: busy ? null : _z.clearSecond,
          child: const Text('Remove song B'),
        ),
      ],
    );
  }

  /// The editor's place while there is nothing to edit yet.
  Widget _editorClosed() => Container(
    key: const ValueKey('zaag-editor-closed'),
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      gradient: AppColors.cardGradient,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: const Row(
      children: [
        CardTitle('Zaagify editor', icon: 'pencil'),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            'Opens here once a song is zaagified: change the kicks and '
            'hear it right away.',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ),
        Icon(FluentIcons.chevron_down, size: 12, color: AppColors.subtitleText),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final o = _z.options;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
          child: _songBar(),
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // (An open editor says it itself.)
                if (_z.error != null &&
                    (_z.result?.analysis == null || _z.editorCollapsed)) ...[
                  InfoBar(
                    title: const Text('That did not work'),
                    content: Text(_z.error!),
                    severity: InfoBarSeverity.error,
                    isLong: true,
                  ),
                  const SizedBox(height: 12),
                ],
                // The editor first: folded away until there is an edit.
                if (_z.result?.analysis != null)
                  ZaagEditorPlace(service: _z)
                else
                  _editorClosed(),
                if (_z.result != null && !_z.busy) ...[
                  PopIn(child: _result(_z.result!)),
                  const SizedBox(height: 12),
                ],
                MyKicksCard(
                  service: _z,
                  store: DesignStore.instance,
                  solo: _solo,
                ),
                _styleCard(o),
                ZaagTuningCard(service: _z, edited: _editedParts, solo: _solo),
                ZaagSfxCard(service: _z),
                _kicksCard(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- kicks

  Widget _kicksCard() {
    final busy = _z.busy;
    final builtIn = _z.builtInKicks;
    final mine = _z.myKicks;
    final selectedMine = mine.any((k) => k.path == _z.kickChoice);
    const small = TextStyle(fontSize: 12, color: AppColors.subtitleText);
    return _card([
      const CardTitle('Your own kick sounds (optional)', icon: 'drum'),
      const SizedBox(height: 8),
      Text(
        '${builtIn.length} built-in kick${builtIn.length == 1 ? '' : 's'}'
        '${mine.isEmpty ? '' : ' + ${mine.length} of yours'}. '
        'Add your own sounds to the library any time (WAV, FLAC, MP3…); a '
        'note in the name (e.g. "My Kick F#") tunes it exactly, otherwise '
        'it is tuned by ear.',
        style: small,
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Button(
            onPressed: busy ? null : _addSounds,
            child: const Text('Add sounds…'),
          ),
          Button(
            onPressed: busy ? null : _addFolder,
            child: const Text('Add folder…'),
          ),
          Button(
            onPressed: _z.openLibrary,
            child: const Text('Open library folder'),
          ),
          if (_added != null) Text(_added!, style: small),
        ],
      ),
      const SizedBox(height: 10),
      _check(
        _z.useBuiltIn,
        busy ? null : _z.setUseBuiltIn,
        'Auto uses the built-in kicks too (off: only your own sounds)',
      ),
      Text(
        'Each style plays its own kind of kick (Kick type under Make it '
        'yours, Advanced): '
        'zaag, slow (styles under 140 BPM), hardstyle, hardtekk or oldschool. '
        'Your own kicks count as one kind when the name or a library folder '
        'says "Slow", "Hardstyle", "Tekk" or "Oldschool"; others are zaag.',
        style: small,
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          const Text('Kick', style: TextStyle(fontSize: 12)),
          const SizedBox(width: 12),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ComboBox<String>(
                isExpanded: true,
                value: _z.kickChoice,
                items: [
                  const ComboBoxItem(
                    value: 'auto',
                    child: Text('Auto: kicks that suit the song\'s key'),
                  ),
                  for (final k in _z.kicks)
                    ComboBoxItem(
                      value: k.path,
                      child: Text(
                        '${k.name}'
                        '${k.keyPc == null ? '' : '  (${k.keyLabel})'}'
                        '${k.builtIn ? '' : '  · yours'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: busy ? null : (v) => _z.setKick(v ?? 'auto'),
              ),
            ),
          ),
          if (selectedMine) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: 'Delete this sound from your library',
              child: Button(
                onPressed: busy ? null : _confirmRemove,
                child: const Text('Remove'),
              ),
            ),
          ],
        ],
      ),
    ]);
  }

  // ---------------------------------------------------------------- style

  /// A style's button: filled with a check while the settings are that
  /// style, outlined in the accent colour once they were changed from it.
  Widget _styleButton(
    String name, {
    required bool active,
    required bool modified,
    VoidCallback? onPressed,
    String? label,
  }) {
    if (active && !modified) {
      return FilledButton(
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon3D(styleIcon(name), size: 22),
            const SizedBox(width: 7),
            Text(label ?? name),
          ],
        ),
      );
    }
    return Button(
      onPressed: onPressed,
      style: active
          ? ButtonStyle(
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: AppColors.accent, width: 2),
                ),
              ),
            )
          : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon3D(styleIcon(name), size: 22),
          const SizedBox(width: 7),
          Text(label ?? name),
        ],
      ),
    );
  }

  /// "Style: Terror (modified): Fills off, …  Reset to Terror".
  Widget _styleStatus(StyleState s) {
    final changes = _z.changesFromStyle;
    final shown = changes.take(3).join(', ');
    final more = changes.length > 3 ? ' +${changes.length - 3} more' : '';
    final name = styleDisplay((
      base: s.base,
      modified: s.modified,
      mix: const [],
      user: s.user,
    ));
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(
          'Style: $name${changes.isEmpty ? '' : ': $shown$more'}',
          style: const TextStyle(fontSize: 12),
        ),
        if (s.modified)
          HyperlinkButton(
            onPressed: _z.busy ? null : _z.resetStyle,
            child: Text('Reset to ${styleTitle(s.base)}'),
          ),
      ],
    );
  }

  /// The user's saved styles, each with Rename / Delete, and a button to
  /// save the current settings as one.
  Widget _myStyles(StyleState s) {
    final busy = _z.busy;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'My styles',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        for (final u in _z.userStyles)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _styleButton(
                u.name,
                active: s.user && s.base == u.name,
                modified: s.modified,
                onPressed: busy ? null : () => _z.applyUserStyle(u),
              ),
              const SizedBox(width: 2),
              DropDownButton(
                title: const Icon(FluentIcons.more, size: 12),
                trailing: null,
                disabled: busy,
                items: [
                  MenuFlyoutItem(
                    text: const Text('Rename…'),
                    onPressed: () => _nameStyle(renaming: u.name),
                  ),
                  MenuFlyoutItem(
                    text: const Text('Delete…'),
                    onPressed: () => _confirmDeleteStyle(u.name),
                  ),
                ],
              ),
            ],
          ),
        Tooltip(
          message:
              'Saves every setting and the style mix under a name, to pick '
              'again with one click',
          child: Button(
            onPressed: busy ? null : () => _nameStyle(),
            child: const Text('Save as my style…'),
          ),
        ),
      ],
    );
  }

  /// Asks for a name and saves the settings as a style ([renaming]: a
  /// saved style to rename instead).
  Future<void> _nameStyle({String? renaming}) async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _StyleNameDialog(
        service: _z,
        renaming: renaming,
        initial: renaming ?? (_z.styleState.user ? _z.userStyle : ''),
      ),
    );
    if (name == null || !mounted) return;
    if (renaming != null) {
      _z.renameUserStyle(renaming, name);
    } else {
      _z.saveUserStyle(name);
    }
  }

  Future<void> _confirmDeleteStyle(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: Text('Delete "$name"?'),
        content: const Text(
          'This only removes the saved style from My styles. Your current '
          'settings and your edits stay as they are.',
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) _z.deleteUserStyle(name);
  }

  Widget _styleCard(ZaagOptions o) {
    final busy = _z.busy;
    final s = _z.styleState;
    // The style the settings come from takes part 1; mixing it in again
    // would only repeat it.
    final main = presetNamed(o.style)?.name ?? (s.user ? '' : s.base);
    return _card([
      Row(
        children: [
          const Expanded(child: CardTitle('Pick a style', icon: 'star')),
          Tooltip(
            message:
                'On: pick more than one style and the kick parts take turns. '
                'Off: one style for the whole song.',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Mix styles', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                ToggleSwitch(
                  checked: _z.mixOn,
                  onChanged: busy ? null : _z.setMixOn,
                ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          Tooltip(
            message:
                'The app puts a few effects, sounds and claps in where they '
                'fit, other ones every time. You can move them or take them '
                'out in the editor.',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon3D('wand', size: 20),
                const SizedBox(width: 6),
                const Text('Effects', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                ToggleSwitch(
                  key: const ValueKey('zaag-auto-fx'),
                  checked: _z.options.autoFx,
                  onChanged: busy
                      ? null
                      : (v) => _z.update((o) => o.autoFx = v),
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final p in zaagPresets)
            Tooltip(
              message: !_z.mixOn
                  ? p.help
                  : p.name == main
                  ? 'Your main style (part 1). Turn Mix styles off to change it.'
                  : _z.styleMix.contains(p.name)
                  ? 'Click to take it out of the mix'
                  : 'Click to add it to the mix',
              child: _styleButton(
                p.name,
                label: !_z.mixOn
                    ? null
                    : p.name == main
                    ? '1. ${p.name}'
                    : _z.styleMix.contains(p.name)
                    ? '${_z.styleMix.indexOf(p.name) + 2}. ${p.name}'
                    : null,
                active:
                    (!s.user && s.base == p.name) ||
                    (_z.mixOn && _z.styleMix.contains(p.name)),
                modified:
                    s.modified && !(_z.mixOn && _z.styleMix.contains(p.name)),
                onPressed: busy
                    ? null
                    : !_z.mixOn
                    ? () => _z.applyPreset(p)
                    : p.name == main
                    ? () {}
                    : () => _z.toggleMix(p.name),
              ),
            ),
        ],
      ),
      if (_z.mixOn) ...[
        const SizedBox(height: 4),
        Text(
          o.switchUp
              ? 'Switch-up is on: its own parts take turns (deep kicks, terror '
                    'rolls, muffled, heavy) in a new order each take. Turn it '
                    'off under Make it yours to use the styles picked here.'
              : _z.styleMix.isEmpty
              ? 'Click more styles and the kick parts take turns: part 1 in your '
                    'main style, part 2 in the next style you click, and so '
                    'on. The song keeps one speed; each style brings its own '
                    'kick tempo, pattern, fills and level.'
              : 'Kick parts take turns: 1. your style → '
                    '${[for (var i = 0; i < _z.styleMix.length; i++) '${i + 2}. ${_z.styleMix[i]}'].join(' → ')}'
                    ' → again from 1.',
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ],
      const SizedBox(height: 10),
      _myStyles(s),
      const SizedBox(height: 8),
      _styleStatus(s),
    ]);
  }

  // ---------------------------------------------------------------- song

  /// The song and the Zaagify! button, side by side and always in sight:
  /// choose a song, set it up below, then press the button.
  /// Up to where the button has glowed (see [KickDesignerLink.came]).
  static int _glowed = 0;

  /// [button], which glows once after something came from the kick designer.
  Widget _glowing(Widget button) {
    final came = KickDesignerLink.came.value;
    return TweenAnimationBuilder<double>(
      key: ValueKey('glow $came'),
      tween: Tween(begin: 0, end: came > _glowed ? 1 : 0),
      duration: const Duration(milliseconds: 2400),
      onEnd: () => _glowed = came,
      builder: (_, v, child) {
        final on = math.sin(v * math.pi * 3).abs() * (v < 1 ? 1 : 0);
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: on < .01
                ? null
                : [
                    BoxShadow(
                      color: const Color(0xFFFFE27A).withValues(alpha: .8 * on),
                      blurRadius: 30 * on,
                      spreadRadius: 5 * on,
                    ),
                  ],
          ),
          child: child,
        );
      },
      child: button,
    );
  }

  /// The kick or collection of the user's that the next edit gets.
  Widget _next(DesignUse u) {
    final pack = u.pack(u.ref);
    final first = pack?.kicks.nonNulls.firstOrNull;
    final kick = u.kick(first ?? u.ref) ?? u.defs.firstOrNull;
    final name = pack?.name ?? kick?.name ?? '';
    return Container(
      key: const ValueKey('zaag-next'),
      padding: const EdgeInsets.fromLTRB(6, 5, 2, 5),
      decoration: BoxDecoration(
        color: const Color(0x55140A38),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x66FFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kick != null) ...[
            SizedBox(width: 60, height: 32, child: KickPicture(kick)),
            const SizedBox(width: 9),
          ],
          Flexible(
            child: Text(
              'Next: $name, ${switch (u.mode) {
                DesignMode.join => 'in turn with your styles',
                DesignMode.gallop => 'only its gallop',
                _ => 'every kick',
              }}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.enabledText,
              ),
            ),
          ),
          Tooltip(
            message: 'Stop using it',
            child: IconButton(
              key: const ValueKey('zaag-next-no'),
              icon: const Icon(FluentIcons.chrome_close, size: 10),
              onPressed: _z.stopKick,
            ),
          ),
        ],
      ),
    );
  }

  Widget _songBar() {
    final busy = _z.busy;
    final song = _z.picked;
    final noKicks =
        _z.kicks.isEmpty && _z.options.kickSourceUsed != KickSource.synth;
    final name = song?.split(RegExp(r'[\\/]')).last;
    final hint = busy
        ? '${_z.step}…'
        : noKicks
        ? 'Add kicks first (Add sounds…) or turn on the built-in kicks.'
        : _z.step == 'Cancelled' && _z.error == null
        ? 'Cancelled: nothing was saved.'
        : song == null
        ? 'Choose a song, pick a style, then press Zaagify!'
        : _z.error != null
        ? 'That did not work: nothing was saved.'
        : _z.pickedIsMade
        ? 'Done! Every press makes a new version from scratch.'
        : 'Good. Pick a style below, then press Zaagify!';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          colors: song == null && !busy
              ? const [Color(0xE63B2480), Color(0xE6241556)]
              : const [Color(0xE68A2BD6), Color(0xE6B8246E)],
        ),
        border: Border.all(color: const Color(0x55FFFFFF)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 10,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Spinning(
                  on: busy,
                  child: Icon3D(
                    busy || song == null ? 'saw' : 'note',
                    size: 54,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name ?? 'Zaagify',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hint,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.enabledText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!busy && _z.kickUsed != null) _next(_z.kickUsed!),
          if (busy)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 190,
                  child: ProgressBar(
                    value: _z.progress * 100,
                    strokeWidth: 10,
                    activeColor: const Color(0xFFFFD84A),
                    backgroundColor: const Color(0x44FFFFFF),
                  ),
                ),
                const SizedBox(width: 12),
                Tooltip(
                  message:
                      'Stops making this edit; nothing is saved (a remake '
                      'keeps the earlier file as it was)',
                  child: Button(
                    onPressed: _z.canCancel ? _z.cancel : null,
                    child: const Text('Cancel'),
                  ),
                ),
              ],
            )
          else
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                GradientButton(
                  label: song == null ? 'Choose a song' : 'Other song',
                  icon: 'folder',
                  big: song == null,
                  colors: const [Color(0xFF2E7BFF), Color(0xFF6A3DFF)],
                  onPressed: _chooseSong,
                ),
                Tooltip(
                  message:
                      'Makes a new version from scratch, with the settings '
                      'below and without your changes from the editor',
                  child: _glowing(
                    GradientButton(
                      label: _z.pickedIsMade ? 'Zaagify again!' : 'Zaagify!',
                      icon: 'bolt',
                      big: true,
                      colors: AppColors.goGradient,
                      onPressed: song == null || noKicks
                          ? null
                          : _z.zaagifyPicked,
                    ),
                  ),
                ),
                // (Only once something was changed in the editor.)
                if (_z.canKeepChanges)
                  Tooltip(
                    message:
                        'Makes a new version too, but keeps what you changed '
                        'in the editor',
                    child: GradientButton(
                      key: const ValueKey('zaag-with-changes'),
                      label: 'With my changes',
                      icon: 'bolt',
                      colors: const [Color(0xFF7A3DFF), Color(0xFF5226C9)],
                      onPressed: noKicks ? null : _z.zaagifyWithChanges,
                    ),
                  ),
                if (song != null) _secondRow(),
              ],
            ),
        ],
      ),
    );
  }

  Widget _result(ZaagResult r) {
    final name = r.output.split(RegExp(r'[\\/]')).last;
    final speed = r.speed == 1
        ? 'kept its speed'
        : '${r.speed.toStringAsFixed(2)}× ${r.speed > 1 ? 'faster' : 'slower'}';
    // A big speed-up may raise the song a semitone or two (it needs less
    // time-stretching that way); say so, the key changes with it.
    final up = r.songSemitones;
    final pitch = up.abs() < 0.05
        ? ''
        : ', ${up.abs().toStringAsFixed(up == up.roundToDouble() ? 0 : 1)} '
              'semitone${up.abs() == 1 ? '' : 's'} ${up > 0 ? 'higher' : 'lower'}';
    final st = kickTuneLabel(r);
    final kicks = kickNames(r).join(' / ');
    final lines = [
      if (r.style.isNotEmpty) 'Style: ${r.style}',
      // Which of the style's kicks it plays, and who picked it.
      ?kickFlavorLine(r),
      // What this take did with the structure (read from its plan).
      if (r.notes.isNotEmpty) 'This take: ${r.notes.join(' \u00b7 ')}',
      'Song: ${r.songBpm.toStringAsFixed(1)} BPM in ${r.key}'
          '${r.steadyTempo ? '' : ' (live tempo, kicks follow it)'}, $speed$pitch.',
      'Kicks: ${r.kickBpm.round()} BPM'
          '${r.perBar == 6
              ? ' (three kicks per two song beats)'
              : r.kicksPerBeat == 2
              ? ' (two per song beat, half-time feel)'
              : ''}, '
          '${r.kickTimes.length} hits in ${r.sections} '
          'part${r.sections == 1 ? '' : 's'}'
          '${r.drops > 0 ? ', ${r.drops} drop${r.drops == 1 ? '' : 's'} with a roll' : ''}.',
      'Kick sound${kicks.contains(' / ') ? 's' : ''}: $kicks, $st'
          '${r.kickNotes > 1 ? ', playing ${r.kickNotes} notes with the chords' : ''}.',
    ];
    final warnings = analysisWarnings(r);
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
                  'Saved $name',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final l in lines)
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
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () => Process.run('explorer.exe', [r.output]),
                child: const Text('Play'),
              ),
              Button(
                onPressed: () =>
                    Process.run('explorer.exe', ['/select,', r.output]),
                child: const Text('Show in folder'),
              ),
              if (r.analysis != null)
                Button(
                  onPressed: () {
                    setState(() => _z.editorCollapsed = false);
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _showEditor(),
                    );
                  },
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.edit, size: 12),
                      SizedBox(width: 6),
                      Text('Edit'),
                    ],
                  ),
                ),
            ],
          ),
          // The likeliest problem in plain sight; all of them in the panel.
          if (warnings.isNotEmpty) ...[
            const SizedBox(height: 10),
            _warning(warnings.first),
          ],
          const SizedBox(height: 10),
          _heard(r, warnings),
        ],
      ),
    );
  }

  Widget _warning(String text) => InfoBar(
    title: const Text('Check this'),
    content: Text(text),
    severity: InfoBarSeverity.warning,
    isLong: true,
  );

  /// "What Zaagify heard": the tempo, key, bass, speed and kicks it found
  /// and chose, why, what may be off, and a fix for a wrong tempo.
  Widget _heard(ZaagResult r, List<String> warnings) {
    final a = r.analysis == null ? null : Analysis.fromJson(r.analysis!);
    // The fix this result was made with (one that is saved but not yet
    // used still offers "Clear tempo fix").
    final hint = r.bpmHint;
    final anyFix = hint ?? _z.bpmHints[r.input];
    final lock = r.beatLock > 0
        ? ', the beat sits on the song\'s hits ${(r.beatLock * 100).round()}% '
              'of the time'
        : '';
    final fix = a?.beatFix ?? BeatFix.none;
    final keyText = r.songKey.isEmpty || r.songKey == r.key
        ? r.key
        : '${r.songKey} (the song) → ${r.key} (played)';
    final bass = a == null || a.bassHz <= 0
        ? 'no clear bass found'
        : '${a.bassHz.round()} Hz, '
              '${a.bassClarity >= looseBassThreshold ? 'a clear bassline' : 'muddy or busy'}';
    final rows = [
      (
        'Tempo',
        '${r.songBpm.toStringAsFixed(1)} BPM'
            '${hint != null ? ' (your tempo fix)' : ''}'
            '${r.steadyTempo ? '' : ', drifting (live)'}$lock',
      ),
      if (fix != BeatFix.none) ('Beat', fix.help),
      (
        'Key',
        // "A minor · A=431 Hz · 81%" for the song (older results: the key
        // and "(unsure)").
        a != null && a.keySure > 0
            ? '${r.songKey.isEmpty || r.songKey == r.key ? a.keyName : '${r.songKey} (the song) → ${a.keyName} (played)'}'
                  ' · ${a.keyDetails}${a.keyUnsure ? ' (unsure)' : ''}'
            : '$keyText${a != null && a.key.confidence < 0.5 ? ' (unsure)' : ''}',
      ),
      ('Bass', bass),
      (
        'Speed',
        '${r.speed.toStringAsFixed(2)}×'
            '${needsAtempo(r.atempo) ? ', time-stretch ${r.atempo.toStringAsFixed(2)}×' : ''}'
            '${r.songSemitones.abs() >= 0.05 ? ', ${r.songSemitones > 0 ? '+' : ''}${r.songSemitones.toStringAsFixed(1)} semitones' : ''}',
      ),
      ('Kicks', '${r.kickBpm.round()} BPM, ${r.ratioLabel}'),
    ];
    const small = TextStyle(fontSize: 12, color: AppColors.subtitleText);
    const fixTip =
        'Finds the beat again near this tempo and makes the edit again '
        '(your changes in the editor are reset)';
    final busy = _z.busy;
    final half = r.songBpm / 2, twice = r.songBpm * 2;
    return Expander(
      header: const Text('What Zaagify heard'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 60,
                    child: Text(label, style: const TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(value, style: small)),
                ],
              ),
            ),
          const SizedBox(height: 6),
          for (final l in explainTempo(r))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(l, style: small),
            ),
          for (final w in warnings)
            Padding(padding: const EdgeInsets.only(top: 6), child: _warning(w)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Wrong tempo?', style: TextStyle(fontSize: 12)),
              if (half >= 40)
                Tooltip(
                  message: fixTip,
                  child: Button(
                    onPressed: busy ? null : () => _z.retempo(r.input, half),
                    child: Text('Half (${half.round()})'),
                  ),
                ),
              if (twice <= 300)
                Tooltip(
                  message: fixTip,
                  child: Button(
                    onPressed: busy ? null : () => _z.retempo(r.input, twice),
                    child: Text('Double (${twice.round()})'),
                  ),
                ),
              Tooltip(
                message: fixTip,
                child: Button(
                  onPressed: busy ? null : () => _setTempo(r),
                  child: const Text('Set…'),
                ),
              ),
              if (anyFix != null)
                Tooltip(
                  message:
                      'Lets the beat finder choose the tempo again and makes '
                      'the edit again (your changes in the editor are reset)',
                  child: HyperlinkButton(
                    onPressed: busy ? null : () => _z.retempo(r.input, null),
                    child: const Text('Clear tempo fix'),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Asks for the song's real tempo (60-220 BPM) and makes it again.
  Future<void> _setTempo(ZaagResult r) async {
    var bpm = r.songBpm.round().clamp(60, 220);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('The song\'s tempo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Beats per minute, 60 to 220. The beat is found again near this '
              'tempo and the edit is made again; your changes in the editor '
              'are reset.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            NumberBox<int>(
              value: bpm,
              min: 60,
              max: 220,
              mode: SpinButtonPlacementMode.inline,
              onChanged: (v) {
                if (v != null) bpm = v;
              },
            ),
          ],
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Make it again'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await _z.retempo(r.input, bpm.clamp(60, 220).toDouble());
    }
  }

  // ---------------------------------------------------------------- bits

  /// A checkbox whose label wraps (Fluent's own label can't).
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

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      gradient: AppColors.cardGradient,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
}

/// The kicks of [r] by name. (The tones of a flavor count as one: its name
/// says it all.)
List<String> kickNames(ZaagResult r) => {
  for (final n in r.kickName.split(' / '))
    switch (SynthBank.named(n)?.flavor) {
      final f? => f.label,
      null => n,
    },
}.toList();

/// Which kick [r] plays in its styles that have several, and whether the app
/// picked it; null where no style has.
String? kickFlavorLine(ZaagResult r) {
  final json = r.options;
  if (json == null) return null;
  final o = ZaagOptions.fromJson(json);
  // (Only the styles the edit was made with, and only where they play their
  // own kick: a result knows what the others would play too.)
  final styles = {
    for (final s in [o, for (final m in r.mix) ZaagOptions.fromJson(m)])
      ?o.ownKickOf(s)?.voice,
  };
  final leads = [
    for (final s in styles)
      if (flavorLabel(s, r.picks[s]?.id) case final label?)
        (style: s, label: label),
  ];
  if (leads.isEmpty) return null;
  final own = ownKicks[leads.first.style]!;
  final what = own.plans.isEmpty ? 'Kick flavor' : 'Kick order';
  final mine = leads.first.style == o.style && own.has(o.kickFlavor);
  if (leads.length > 1) {
    return 'Kick flavors: '
        '${[for (final x in leads) '${x.label} (${x.style})'].join(', ')}.';
  }
  final lead = leads.single.label;
  final others = {
    if (own.plans.isEmpty)
      for (final n in r.kickName.split(' / '))
        if (SynthBank.named(n) case SynthBank(
          :final flavor?,
          :final voice,
        ) when voice.name == own.voice && flavor.label != lead)
          flavor.label,
  }.toList();
  final also = others.isEmpty
      ? ''
      : ' Other parts play '
            '${others.length == 1 ? others.single : '${others.take(others.length - 1).join(', ')} and ${others.last}'}.';
  return '$what: $lead, ${mine ? 'picked by you' : 'picked by Auto'}.$also';
}

/// Asks for a saved style's name (new, or [renaming] one); pops with the
/// name, or nothing on Cancel. The name is checked as it is typed.
class _StyleNameDialog extends StatefulWidget {
  final ZaagService service;
  final String? renaming;
  final String initial;
  const _StyleNameDialog({
    required this.service,
    required this.renaming,
    required this.initial,
  });

  @override
  State<_StyleNameDialog> createState() => _StyleNameDialogState();
}

class _StyleNameDialogState extends State<_StyleNameDialog> {
  // Owned here, so it lives as long as the dialog (its closing animation
  // included).
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final z = widget.service;
    final renaming = widget.renaming;
    final name = _text.text.trim();
    final error = z.userStyleNameError(name, renaming: renaming);
    final replaces =
        renaming == null &&
        error == null &&
        z.userStyles.any((u) => u.name.toLowerCase() == name.toLowerCase());
    void done() {
      if (error == null) Navigator.pop(context, name);
    }

    return ContentDialog(
      title: Text(renaming == null ? 'Save as my style' : 'Rename'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextBox(
            controller: _text,
            autofocus: true,
            maxLength: 40,
            placeholder: 'Name (1 to 40 characters)',
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => done(),
          ),
          const SizedBox(height: 6),
          Text(
            name.isEmpty
                ? ' '
                : error ??
                      (replaces ? 'Replaces your style of that name.' : ' '),
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: error == null ? done : null,
          child: Text(renaming == null ? 'Save' : 'Rename'),
        ),
      ],
    );
  }
}
