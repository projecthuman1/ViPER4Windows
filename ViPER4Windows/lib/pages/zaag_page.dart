import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/pages/zaag_sfx_card.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// Zaagify: turns any song into an uptempo edit with the user's own zaag
/// kicks (beat, key and drop detection, tuned kicks, rolls, sidechain,
/// mastering). The work happens in ZaagService.
class ZaagPage extends StatefulWidget {
  const ZaagPage({super.key});

  @override
  State<ZaagPage> createState() => _ZaagPageState();
}

/// The style summary's words for the arrangement options ('a new structure
/// each take', 'kick tease intro', 'long roll builds', 'short drops', …);
/// nothing for the defaults of Randomize off and auto. Nothing at all with
/// Structure off (the take then has no script: the options do nothing),
/// no build kind without builds and no stops without pauses or where every
/// part plays the Latin chops ([latinChopsOnly], with the styles [mix]
/// mixes in and the editor's [edited] parts). Drop and break lengths are
/// said as they come out (Tight's Auto is short), once.
List<String> arrangementSummary(
  ZaagOptions o, [
  List<String> mix = const [],
  Iterable<BlockEdit> edited = const [],
]) {
  if (o.structure == Structure.off) return const [];
  final tight = o.structure == Structure.tight;
  String? size(bool short, bool long) => short
      ? 'short'
      : long
      ? 'long'
      : null;
  final drops = size(
    o.dropLen == DropLength.short || tight && o.dropLen == DropLength.auto,
    o.dropLen == DropLength.long,
  );
  final breaks = size(
    o.breakLen == BreakLength.short || tight && o.breakLen == BreakLength.auto,
    o.breakLen == BreakLength.long,
  );
  final stops = o.pauses != Pauses.off && !latinChopsOnly(o, mix, edited);
  return [
    if (o.randomize == Randomize.some) 'a new structure each take',
    if (o.randomize == Randomize.lots) 'bold new structures each take',
    if (o.intro == IntroStyle.clean) 'clean intro',
    if (o.intro == IntroStyle.kicks) 'kick tease intro',
    if (o.intro == IntroStyle.openEarly) 'early-opening intro',
    if (o.opener != DropOpen.auto)
      'first drop: ${switch (o.opener) {
        DropOpen.mutedBass => 'bass muted first',
        DropOpen.filtered => 'filtered start',
        DropOpen.kickSolo => 'kicks alone first',
        DropOpen.halfTime => 'half-time start',
        _ => 'straight in',
      }}',
    // The labels say "build" or "(2 bars)" themselves: short words here.
    if (o.builds && o.buildStyle != BuildStyle.auto)
      '${switch (o.buildStyle) {
        BuildStyle.short => 'short roll',
        BuildStyle.long => 'long roll',
        BuildStyle.climb => 'climbing',
        BuildStyle.halfTime => 'half-time',
        BuildStyle.dive => 'dive',
        BuildStyle.beatRoll => '1-beat roll',
        BuildStyle.bassCut => 'bass-cut',
        BuildStyle.rollCut => 'roll and bass-cut',
        _ => 'roll',
      }} builds',
    if (drops != null && drops == breaks)
      '$drops drops and breaks'
    else ...[
      if (drops != null) '$drops drops',
      if (breaks != null) '$breaks breaks',
    ],
    if (stops && o.stopAmount == StopAmount.fewer) 'fewer stops',
    if (stops && o.stopAmount == StopAmount.more) 'more stops',
    if (o.longKicks == LongKicks.off && o.randomize != Randomize.off)
      'no long kicks',
  ];
}

/// Whether every kick part plays the Latin chops program: the main style,
/// each style [mix] mixes in (Switch-up off: its own parts play fills) and
/// each part the editor gives other fills or another style ([edited]: the
/// editor's blocks; a style it can't tell counts as one with stops).
/// Those parts chop every 4th bar themselves and take no stops, so Stops
/// and chops has nothing to change.
bool latinChopsOnly(
  ZaagOptions o, [
  List<String> mix = const [],
  Iterable<BlockEdit> edited = const [],
]) {
  bool phrase(String name, {required bool unknown}) {
    if (name == o.style) return o.fills == Fills.phrase;
    final p = presetNamed(name);
    if (p == null) return unknown;
    final x = ZaagOptions();
    p.apply(x);
    return x.fills == Fills.phrase;
  }

  return o.fills == Fills.phrase &&
      !o.switchUp &&
      mix.every((n) => phrase(n, unknown: true)) &&
      edited.every(
        (b) => b.fills != null
            ? b.fills == Fills.phrase
            : b.style == null || phrase(b.style!, unknown: false),
      );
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
      'Switch-up': 'swap',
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
  /// Which tuning tab shows.
  bool _advanced = false;
  final _random = math.Random();

  final _z = ZaagService.instance;
  final _editorKey = GlobalKey();
  final _scroll = ScrollController();

  /// The editor's changed blocks (a remake plays the settings with them).
  Iterable<BlockEdit> get _editedParts =>
      _z.edits?.parts.values ?? const <BlockEdit>[];
  bool _wasBusy = false;

  @override
  void initState() {
    super.initState();
    _z.load();
    _z.addListener(_changed);
  }

  @override
  void dispose() {
    _z.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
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
    final ctx = _editorKey.currentContext;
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
        CardTitle('Edit this zaag', icon: 'pencil'),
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
                if (_z.error != null) ...[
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
                  ZaagEditor(key: _editorKey, service: _z)
                else
                  _editorClosed(),
                if (_z.result != null && !_z.busy) ...[
                  PopIn(child: _result(_z.result!)),
                  const SizedBox(height: 12),
                ],
                _styleCard(o),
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
        'Each style plays its own kind of kick (Kick type in Advanced fine '
        'tuning): '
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
            child: Text('Reset to ${s.base}'),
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
                    'off under the settings to use the styles picked here.'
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
      const SizedBox(height: 14),
      ..._melodyRows(o, busy),
      const SizedBox(height: 14),
      _tuningTabs(),
      const SizedBox(height: 10),
      if (!_advanced) _simpleTuning(o, busy),
      if (_advanced) ...[_advancedTuning(o, busy)],
      const SizedBox(height: 14),
      ..._percRows(o, busy),
      if (_advanced) ...[
        const SizedBox(height: 10),
        Text(
          _summary(o),
          style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
      ],
    ]);
  }

  /// Which tune the kicks play, next to the styles: it is the first thing
  /// heard after the style itself, and a style change keeps it.
  List<Widget> _melodyRows(ZaagOptions o, bool busy) => [
    const CardTitle('What tune do the kicks play?', icon: 'note', size: 26),
    const SizedBox(height: 6),
    _choices(
      [for (final m in KickMelody.values) (m.label, m.help)],
      o.melody.index,
      busy ? null : (i) => _z.update((o) => o.melody = KickMelody.values[i]),
    ),
    if (o.melody == KickMelody.remix) ...[
      const SizedBox(height: 10),
      Text(
        'Remix flavour',
        style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
      const SizedBox(height: 4),
      _choices(
        [for (final f in RemixFlavor.values) (f.label, f.help)],
        o.remixFlavor.index,
        busy
            ? null
            : (i) => _z.update((o) => o.remixFlavor = RemixFlavor.values[i]),
      ),
    ],
    const SizedBox(height: 8),
    _check(
      o.djMode,
      busy ? null : (v) => _z.update((o) => o.djMode = v),
      'DJ mode',
    ),
    Padding(
      padding: const EdgeInsets.only(left: 28, top: 2),
      child: Text(
        'Mixes the edit the way a DJ would: every part lands on the '
        'song\'s 8-bar phrases, drops last 16 or 32 bars, and breaks sit '
        'between them. Works with every kick tune and Remix parts.',
        style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
      ),
    ),
    if (o.djMode) ...[
      const SizedBox(height: 6),
      Padding(
        padding: const EdgeInsets.only(left: 28),
        child: _check(
          o.djIntro,
          busy ? null : (v) => _z.update((o) => o.djIntro = v),
          'Mixable intro and outro',
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 56, top: 2),
        child: Text(
          'Adds 16 or 32 bars of kicks at the start and end, so the edit '
          'mixes into a DJ set.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
    ],
    const SizedBox(height: 8),
    _check(
      o.remixParts,
      busy ? null : (v) => _z.update((o) => o.remixParts = v),
      'Remix parts',
    ),
    Padding(
      padding: const EdgeInsets.only(left: 28, top: 2),
      child: Text(
        'Adds chops of the song\'s own voice or melody and new synth parts '
        'in its key, like a real remix.',
        style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
      ),
    ),
    if (o.remixParts) ...[
      const SizedBox(height: 10),
      Text(
        'Melody sound',
        style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
      const SizedBox(height: 4),
      ComboBox<RemixSound>(
        key: const ValueKey('zaag-remix-sound'),
        value: o.remixSound,
        items: [
          for (final s in RemixSound.values)
            ComboBoxItem(
              value: s,
              child: Text(
                s == RemixSound.auto ? s.label : '${s.group}: ${s.label}',
              ),
            ),
        ],
        onChanged: busy
            ? null
            : (v) => _z.update((o) => o.remixSound = v ?? RemixSound.auto),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          '${o.remixSound.help} '
          'The synth that plays the added melody notes. In the editor you '
          'can change it per part or per note, and move, add or remove '
          'the notes.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      const SizedBox(height: 10),
      Text(
        'Melody notes',
        style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
      const SizedBox(height: 4),
      KeyedSubtree(
        key: const ValueKey('zaag-melody-writing'),
        child: _choices(
          [for (final w in MelodyWriting.values) (w.label, w.help)],
          o.melodyWriting.index,
          busy
              ? null
              : (i) =>
                    _z.update((o) => o.melodyWriting = MelodyWriting.values[i]),
        ),
      ),
      const SizedBox(height: 10),
      Text(
        'Synth sound',
        style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
      const SizedBox(height: 4),
      KeyedSubtree(
        key: const ValueKey('zaag-synth-tone'),
        child: _choices(
          [for (final t in SynthTone.values) (t.label, t.help)],
          o.synthTone.index,
          busy
              ? null
              : (i) => _z.update((o) => o.synthTone = SynthTone.values[i]),
        ),
      ),
    ],
  ];

  /// Answers side by side, the picked one filled, its meaning under them.
  Widget _choices(
    List<(String, String)> items,
    int selected,
    void Function(int)? onPick, {
    bool Function(int)? works,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < items.length; i++)
            Tooltip(
              message: items[i].$2,
              child: ToggleButton(
                checked: i == selected,
                onChanged: onPick == null || !(works?.call(i) ?? true)
                    ? null
                    : (_) => onPick(i),
                child: Text(items[i].$1),
              ),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        items[selected].$2,
        style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
      ),
    ],
  );

  /// Simple or advanced: two tabs over the same settings.
  Widget _tuningTabs() {
    Widget tab(String text, bool advanced) {
      final on = _advanced == advanced;
      return Semantics(
        selected: on,
        button: true,
        child: HoverButton(
          onPressed: () => setState(() => _advanced = advanced),
          builder: (context, states) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: on ? AppColors.accent : AppColors.cardBorder,
                  width: 2,
                ),
              ),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                color: on || states.isHovered
                    ? AppColors.enabledText
                    : AppColors.subtitleText,
              ),
            ),
          ),
        ),
      );
    }

    return Wrap(
      children: [
        tab('Simple tuning', false),
        tab('Advanced fine tuning', true),
      ],
    );
  }

  /// The plain questions (see [simpleQuestions]).
  Widget _simpleTuning(ZaagOptions o, bool busy) {
    final base = _z.styleBase;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            GradientButton(
              label: 'Surprise me',
              icon: 'dice',
              onPressed: busy
                  ? null
                  : () => _z.update((o) => surpriseMe(o, base, _random)),
            ),
            const Text(
              'Picks a tune and everything below at random. You can\'t break anything.',
              style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final q in simpleQuestions) ...[
          CardTitle(q.title, icon: q.icon, size: 26),
          const SizedBox(height: 6),
          _choices(
            [for (final c in q.choices) (c.label, c.help)],
            q.selected(o, base),
            busy ? null : (i) => _z.update((o) => q.choices[i].apply(o, base)),
            works: (i) => q.choices[i].works?.call(base) ?? true,
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  /// Every option there is.
  Widget _advancedTuning(ZaagOptions o, bool busy) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _sliderRow(
        'Kick tempo',
        '${o.targetBpm.round()} BPM',
        Slider(
          min: 90,
          max: 240,
          divisions: 30,
          value: o.targetBpm,
          onChanged: busy
              ? null
              // A tempo set by hand replaces the style's range: the
              // kicks stay within 6 % of it.
              : (v) => _z.update((o) => o.setKickTempo(v)),
        ),
      ),
      _comboRow<TempoFeel>(
        'Song tempo',
        o.feel,
        TempoFeel.values,
        (f) => f.label,
        busy ? null : (v) => _z.update((o) => o.feel = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.feel.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<TempoRatio>(
        'Kick ratio',
        o.ratio,
        TempoRatio.values,
        (r) => r.label,
        busy ? null : (v) => _z.update((o) => o.ratio = v),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          '3:2 plays three kicks on every two song beats: it can spare '
          'the song a time-stretch and gives a triplet feel. Best on '
          'songs with light drums or a swing.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _check(
          o.pitchWithSpeed,
          busy || o.feel == TempoFeel.keep
              ? null
              : (v) => _z.update((o) => o.pitchWithSpeed = v),
          'Sped up: the pitch rises with the speed (nightcore style)',
        ),
      ),
      _comboRow<KickAmount>(
        'Kicks in',
        o.amount,
        KickAmount.values,
        (a) => switch (a) {
          KickAmount.drops => 'Drops only (the biggest parts)',
          KickAmount.auto => 'Auto (drops and loud parts)',
          KickAmount.whole => 'Whole song',
        },
        busy ? null : (v) => _z.update((o) => o.amount = v),
      ),
      _comboRow<Structure>(
        'Structure',
        o.structure,
        Structure.values,
        (s) => s.label,
        busy ? null : (v) => _z.update((o) => o.structure = v),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'The start stays quiet and filtered and builds into the first '
          'drop; long kick parts get kickless breaks (the song\'s own '
          'quiet parts first).',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      ..._arrangementRows(o, busy),
      _comboRow<KickSource>(
        'Kicks from',
        o.kickSource,
        KickSource.values,
        (s) => s.label,
        busy ? null : (v) => _z.update((o) => o.kickSource = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.growls && o.kickSource != KickSource.synth
              ? 'The growl picked under Latin kick is always synthesized; the '
                    'recorded kicks are left out while it is picked.'
              : o.kickSource.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      if (o.kickSource == KickSource.synth) ...[
        _comboRow<KickEngine>(
          'Kick engine',
          o.kickEngine,
          KickEngine.values,
          (s) => s.label,
          busy ? null : (v) => _z.update((o) => o.kickEngine = v),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 112, bottom: 8),
          child: Text(
            o.kickEngine.help,
            style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
        ),
        if (o.kickEngine.third) ...[
          _comboRow<KickSound3>(
            'Kick sound',
            o.kickSound,
            KickSound3.values,
            (s) => s.label,
            busy ? null : (v) => _z.update((o) => o.kickSound = v),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 112, bottom: 8),
            child: Text(
              o.kickSound.help,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.subtitleText,
              ),
            ),
          ),
          _comboRow<KickFinish>(
            'Kick finish',
            o.kickFinish,
            KickFinish.values,
            (s) => s.label,
            busy ? null : (v) => _z.update((o) => o.kickFinish = v),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 112, bottom: 8),
            child: Text(
              o.kickFinish.help,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.subtitleText,
              ),
            ),
          ),
          if (o.kickFinish == KickFinish.studio) ...[
            _comboRow<KickVowel>(
              'Kick vowel',
              o.kickVowel,
              KickVowel.values,
              (s) => s.label,
              busy ? null : (v) => _z.update((o) => o.kickVowel = v),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 112, bottom: 8),
              child: Text(
                o.kickVowel.help,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.subtitleText,
                ),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(left: 112, bottom: 8),
            // (The words beside the switch, so they wrap in a narrow window.)
            child: Row(
              children: [
                ToggleSwitch(
                  checked: o.screech,
                  onChanged: busy
                      ? null
                      : (v) => _z.update((o) => o.screech = v),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Screech layer (the note four octaves up, over every kick)',
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
      if (arrangeStyle(o.style) == kLatinStyle) ...[
        _comboRow<LatinVoice>(
          'Latin kick',
          o.latinVoice,
          const [
            LatinVoice.original,
            LatinVoice.long,
            LatinVoice.longHard,
            LatinVoice.motor,
            LatinVoice.swing,
            LatinVoice.snarl,
            LatinVoice.rotate,
          ],
          (s) => s.label,
          busy ? null : (v) => _z.update((o) => o.latinVoice = v),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 112, bottom: 8),
          child: Text(
            o.latinVoice.help,
            style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
        ),
        if (o.growls) ...[
          _comboRow<GrowlEngine>(
            'Growl',
            o.growlEngine,
            GrowlEngine.values,
            (s) => s.label,
            busy ? null : (v) => _z.update((o) => o.growlEngine = v),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 112, bottom: 8),
            child: Text(
              o.growlEngine.help,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.subtitleText,
              ),
            ),
          ),
          if (o.growlEngine == GrowlEngine.v2) ...[
            _comboRow<GrowlBass>(
              'Growl bass',
              o.growlBass,
              GrowlBass.values,
              (s) => s.label,
              busy ? null : (v) => _z.update((o) => o.growlBass = v),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 112, bottom: 8),
              child: Text(
                o.growlBass.help,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.subtitleText,
                ),
              ),
            ),
          ],
        ],
      ],
      _comboRow<KickKind>(
        'Kick type',
        o.kicks,
        KickKind.values,
        (k) => k.label,
        busy ? null : (v) => _z.update((o) => o.kicks = v),
      ),
      _comboRow<KickPattern>(
        'Kick pattern',
        o.pattern,
        KickPattern.values,
        (p) => p.label,
        busy ? null : (v) => _z.update((o) => o.pattern = v),
      ),
      _comboRow<Groove>(
        'Groove',
        o.groove,
        Groove.values,
        (g) => g.label,
        busy ? null : (v) => _z.update((o) => o.groove = v),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'How strictly the kicks follow the beat. Every groove keeps '
          'the 1 of each phrase, plays phrase ends and a drop\'s last '
          'bar plain, so drops, stops and builds still line up. '
          'Off-beat grooves work on Straight, Double kick and Rolling '
          'patterns.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<LongKicks>(
        'Long kicks',
        o.longKicks,
        LongKicks.values,
        (l) => l != LongKicks.auto
            ? l.label
            : 'Auto (${AutoLong.of(o, _z.styleMix).label})',
        busy ? null : (v) => _z.update((o) => o.longKicks = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'Kicks that hold one long note: two bars of the style\'s kicks, '
          'then two held, through a drop (Long zaag holds nearly all of '
          'it). ${AutoLong.help(o, _z.styleMix)} In the editor any kick can '
          'be made longer.',
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<LongSound>(
        'Long kick sound',
        o.longSound,
        LongSound.values,
        (s) => s.label,
        busy ? null : (v) => _z.update((o) => o.longSound = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          '${o.longSound.help} The four synthesized sounds are made for '
          'each kick\'s own note, length and tempo: one punch at the '
          'start, then a growl that opens on every kick beat.'
          '${o.style == kHighStyle
              ? ' $kHighStyle\'s long kicks that sing have a sound of '
                    'their own: this is for its others.'
              : o.highZaag == HighZaag.lots && o.tone != KickTone.muffled
              ? ' With High notes on A lot nearly every long kick has the '
                    'high zaag\'s sound: pick Sometimes or Off there to hear '
                    'this one.'
              : o.highZaag != HighZaag.off && o.tone != KickTone.muffled
              ? ' Long kicks that sing high (see High notes) have a sound '
                    'of their own.'
              : ''}',
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<HoldMix>(
        'Long kick mix',
        o.holdMix,
        HoldMix.values,
        (m) => m.label,
        busy ? null : (v) => _z.update((o) => o.holdMix = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.holdMix.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<HighZaag>(
        'High notes',
        o.highZaag,
        HighZaag.values,
        (h) => h.label,
        busy ? null : (v) => _z.update((o) => o.highZaag = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.style == kHighStyle
              ? '$kHighStyle always holds its long kicks high. This is for '
                    'the other styles, and for the ones you mix in.'
              : o.highZaag != HighZaag.off && o.tone == KickTone.muffled
              ? 'Muffled kicks hold no high notes.'
              : o.highZaag.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<KickChops>(
        'Kick chops',
        o.kickChops,
        KickChops.values,
        (h) => h.label,
        busy ? null : (v) => _z.update((o) => o.kickChops = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.kickChops.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<KickTone>(
        'Kick tone',
        o.tone,
        KickTone.values,
        (t) => t.label,
        busy ? null : (v) => _z.update((o) => o.tone = v),
      ),
      _comboRow<Ending>(
        'Ending',
        o.ending,
        Ending.values,
        (e) => e.label,
        busy ? null : (v) => _z.update((o) => o.ending = v),
      ),
      _comboRow<ShortKicks>(
        'Short kicks',
        o.shortKicks,
        ShortKicks.values,
        (l) => l.label,
        busy ? null : (v) => _z.update((o) => o.shortKicks = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.shortKicks.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<Landing>(
        'Landing',
        o.landing,
        Landing.values,
        (l) => l.label,
        busy ? null : (v) => _z.update((o) => o.landing = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.landing.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<KickVariety>(
        'Kick variety',
        o.variety,
        KickVariety.values,
        (v) => v.label,
        busy ? null : (v) => _z.update((o) => o.variety = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          _z.kickChoice == 'auto'
              ? 'With Auto, up to 3 kicks that suit the song\'s key '
                    'take turns.'
              : 'Choose Auto as the kick to switch between kicks.',
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<Variation>(
        'Variation',
        o.variation,
        Variation.values,
        (v) => v.label,
        busy ? null : (v) => _z.update((o) => o.variation = v),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'Riffs (the kick jumps to the fifth and octave), groove '
          'switches every 8 bars, more fill types and a filter build '
          'into every drop.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<Fills>(
        'Fills',
        o.fills,
        Fills.values,
        (f) => f.label,
        busy ? null : (v) => _z.update((o) => o.fills = v),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'Cuts, pickups, double-time rolls and off-beat pushes at the '
          'end of a phrase, so the kick line breathes. Latin chops: a '
          'chop bar every 4th bar, beat-4 rolls and gated stutters '
          'between.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<DropMoves>(
        'Drop moves',
        o.dropMoves,
        DropMoves.values,
        (m) => m.label,
        busy ? null : (v) => _z.update((o) => o.dropMoves = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          o.dropMoves.help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<StepUp>(
        'Step-up',
        o.stepUp,
        StepUp.values,
        (m) => m.label,
        busy ? null : (v) => _z.update((o) => o.stepUp = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          '${o.stepUp.help} From drop to drop the synthesized kick also '
          'gets louder in the mids and brighter.',
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<Pauses>(
        'Pauses',
        o.pauses,
        Pauses.values,
        (p) => p.label,
        busy ? null : (v) => _z.update((o) => o.pauses = v),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'The kicks stop for a beat or two at phrase ends and at the '
          'end of each drop while the song plays on. With a Structure '
          'the song goes silent only in the gap before each drop '
          '(longer before the last).',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _check(
          o.followChords,
          busy || o.melody != KickMelody.song
              ? null
              : (v) => _z.update((o) => o.followChords = v),
          'Kick follows the chords (re-pitched to each bar\'s bass note)',
        ),
      ),
      _sliderRow(
        'Vocals',
        o.vocalDb == 0 ? 'off' : '+${o.vocalDb.round()} dB',
        Slider(
          min: 0,
          max: 9,
          divisions: 9,
          value: o.vocalDb.clamp(0, 9),
          onChanged: busy ? null : (v) => _z.update((o) => o.vocalDb = v),
        ),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'Brings the voice forward under the kicks: lifts the song\'s '
          'vocal range, keeps it out of the ducking and makes room for '
          'it in the kick.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<KickPower>(
        'Kick power',
        o.power,
        KickPower.values,
        (p) => p.label,
        busy ? null : (v) => _z.update((o) => o.power = v),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'How much of the stage the kicks take: their level, how far '
          'the song steps back while a long kick growls, and how much '
          'of the growl gives way to the voice.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _sliderRow(
        'Kick level',
        o.kickDb == 0
            ? 'balanced'
            : '${o.kickDb > 0 ? '+' : ''}${o.kickDb.round()} dB',
        Slider(
          min: -9,
          max: 6,
          divisions: 15,
          value: o.kickDb.clamp(-9, 6),
          onChanged: busy ? null : (v) => _z.update((o) => o.kickDb = v),
        ),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'Kick against the song: below 0 the song stays on top, above 0 '
          'the kick leads.',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _sliderRow(
        'Ducking',
        '${(o.sidechain * 100).round()}%',
        Slider(
          min: 0,
          max: 1,
          value: o.sidechain,
          onChanged: busy ? null : (v) => _z.update((o) => o.sidechain = v),
        ),
      ),
      const Padding(
        padding: EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          'How far the song dips under each kick (sidechain pumping).',
          style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      _comboRow<Pump>(
        'Duck shape',
        o.pump,
        Pump.values,
        (p) => p.label,
        busy ? null : (v) => _z.update((o) => o.pump = v),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _check(
          o.kickSub,
          busy ? null : (v) => _z.update((o) => o.kickSub = v),
          'Sine sub under the kick (full low end from the hit on, '
          'for slow kicks)',
        ),
      ),
      _check(
        o.builds,
        busy ? null : (v) => _z.update((o) => o.builds = v),
        'Kick roll before each drop',
      ),
      const SizedBox(height: 8),
      _check(
        o.dropStops,
        busy ? null : (v) => _z.update((o) => o.dropStops = v),
        'Stop right before each drop',
      ),
      const SizedBox(height: 8),
      _check(
        o.switchUp,
        busy ? null : (v) => _z.update((o) => o.switchUp = v),
        'Switch up: each drop a different kick style (rolls, muffled, '
        'heavy), shuffled each take',
      ),
    ],
  );

  /// Advanced fine tuning's "Arrangement" group: how much each take changes and the
  /// structure choices a style leaves to the take.
  List<Widget> _arrangementRows(ZaagOptions o, bool busy) {
    // Follow the song plans no structure for the take (no script), so
    // these rows would do nothing: they are off and say why.
    final free = o.structure == Structure.off;
    final off = busy || free;
    // With Randomize on, Auto is not one fixed choice: say so.
    final auto = o.randomize == Randomize.off || free
        ? 'Auto'
        : 'Auto (varies each take)';
    Widget help(String s) => Padding(
      padding: const EdgeInsets.only(left: 112, bottom: 8),
      child: Text(
        s,
        style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
      ),
    );
    return [
      const Padding(
        padding: EdgeInsets.only(top: 4, bottom: 8),
        child: Text(
          'Arrangement',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
      if (free) help('These need a Structure other than Follow the song.'),
      _comboRow<Randomize>(
        'Randomize',
        o.randomize,
        Randomize.values,
        (r) => r.label,
        off ? null : (v) => _z.update((o) => o.randomize = v),
      ),
      help(
        'How much each take changes the structure: how the intro and each '
        'drop start, the builds, where and how often the kicks stop or '
        'chop, fills and switches. Off keeps the same structure every take '
        '(Redo still brings new riffs, fills and kicks).',
      ),
      _comboRow<IntroStyle>(
        'Intro',
        o.intro,
        IntroStyle.values,
        (i) => i == IntroStyle.auto ? auto : i.label,
        off ? null : (v) => _z.update((o) => o.intro = v),
      ),
      _comboRow<DropOpen>(
        'First drop',
        o.opener,
        DropOpen.values,
        (d) => d == DropOpen.auto ? auto : d.label,
        off ? null : (v) => _z.update((o) => o.opener = v),
      ),
      _comboRow<BuildStyle>(
        'Build kind',
        o.buildStyle,
        // "No build" is the Kick roll switch's.
        [
          for (final b in BuildStyle.values)
            if (b != BuildStyle.none) b,
        ],
        (b) => b == BuildStyle.auto ? auto : b.label,
        off || !o.builds ? null : (v) => _z.update((o) => o.buildStyle = v),
      ),
      help(
        'The build into every drop. The editor can still pick one per drop.',
      ),
      _comboRow<DropLength>(
        'Drop length',
        o.dropLen,
        DropLength.values,
        (d) => d.label,
        off ? null : (v) => _z.update((o) => o.dropLen = v),
      ),
      _comboRow<BreakLength>(
        'Break length',
        o.breakLen,
        BreakLength.values,
        (b) => b.label,
        off ? null : (v) => _z.update((o) => o.breakLen = v),
      ),
      _comboRow<StopAmount>(
        'Stops and chops',
        o.stopAmount,
        StopAmount.values,
        (s) => s == StopAmount.auto ? auto : s.label,
        off ||
                o.pauses == Pauses.off ||
                latinChopsOnly(o, _z.styleMix, _editedParts)
            ? null
            : (v) => _z.update((o) => o.stopAmount = v),
      ),
      help(
        'How often the kicks stop or chop inside a drop. Auto lets each '
        'take decide. Latin chops chop every 4th bar by themselves and '
        'take no stops.',
      ),
    ];
  }

  String _summary(ZaagOptions o) {
    final amount = switch (o.amount) {
      KickAmount.drops => 'kicks in the drops',
      KickAmount.auto => 'kicks in the drops and loud parts',
      KickAmount.whole when o.structure != Structure.off =>
        'kicks through most of the song',
      KickAmount.whole => 'kicks through the whole song',
    };
    final speed = switch (o.feel) {
      TempoFeel.keep => 'song keeps its speed',
      _ when o.pitchWithSpeed => 'song sped up (pitch rises)',
      TempoFeel.half => 'song at half-time',
      TempoFeel.full => 'song sped up to kick tempo',
      TempoFeel.auto => 'song at full or half speed',
    };
    final extras = [
      // Tight's short drops and breaks are in the arrangement's words.
      if (o.structure != Structure.off)
        o.structure == Structure.tight
            ? 'quiet intro'
            : 'quiet intro and breaks',
      ...arrangementSummary(o, _z.styleMix, _editedParts),
      if (o.longKicks == LongKicks.always ||
          o.longKicks == LongKicks.auto &&
              AutoLong.of(o, _z.styleMix) == AutoLong.drops)
        'long kicks in every drop',
      if (o.switchUp) 'a new kick style each drop',
      if (o.pauses != Pauses.off)
        switch (o.pauses) {
          Pauses.lots => 'lots of stops',
          Pauses.chops => 'chops, dives and pickups',
          _ => 'stops',
        },
      if (o.tone != KickTone.open)
        o.tone == KickTone.dark ? 'dark kicks' : 'muffled kicks',
      if (o.pattern != KickPattern.straight)
        switch (o.pattern) {
          KickPattern.halfTime => 'half-time kicks',
          KickPattern.dembow => 'dembow kicks',
          KickPattern.gallop => 'double kicks',
          KickPattern.roll => 'rolling 16th kicks',
          _ => 'bouncing kicks',
        },
      if (o.groove != Groove.onBeat)
        switch (o.groove) {
          Groove.syncopated => 'syncopated kicks',
          Groove.broken => 'broken kicks',
          _ => '3-over-4 kicks',
        },
      if (o.percKit != Percussion.off)
        switch (o.percKit) {
          Percussion.full => 'latin percussion between the kicks',
          Percussion.dembow => 'dembow snare between the kicks',
          Percussion.frenchcore => 'snares and hats',
          Percussion.uptempo => 'claps and ride',
          Percussion.studio => 'recorded snare, hats and toms',
          Percussion.metal => 'recorded rimshots and ride',
          _ => 'claps and hats',
        },
      if (o.ratio != TempoRatio.classic)
        o.ratio == TempoRatio.related
            ? 'kicks at 3:2 when it fits'
            : 'kicks at 3:2',
      ?switch (o.melody) {
        KickMelody.song => o.followChords ? 'kick follows the chords' : null,
        KickMelody.own => 'kicks play their own melody',
        KickMelody.low => 'kicks stay on one note and move now and then',
        KickMelody.remix => 'kicks play the song\'s bass line, remixed',
      },
      ?switch (o.power) {
        KickPower.soft => 'soft kicks',
        KickPower.balanced => null,
        KickPower.front => 'loud kicks',
        KickPower.max => 'kicks at full power',
      },
      if (o.variety != KickVariety.one) 'kick switching',
      if (o.fills != Fills.off)
        o.fills == Fills.phrase ? 'latin chops every 4th bar' : 'fills',
      if (o.builds) 'rolls',
      if (o.dropStops) 'drop stops',
      if (o.ending != Ending.natural)
        switch (o.ending) {
          Ending.fade => 'fade-out ending',
          Ending.lastKick => 'ends on one last kick',
          _ => 'tape-stop ending',
        },
    ];
    return '${styleDisplay(_z.styleState)}: '
        '${o.targetBpm.round()} BPM, $speed, $amount'
        '${extras.isEmpty ? '' : ', ${extras.join(', ')}'}.';
  }

  // ---------------------------------------------------------------- song

  /// The song and the Zaagify! button, side by side and always in sight:
  /// choose a song, set it up below, then press the button.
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
        : _z.pickedIsMade
        ? 'Done! Change anything below and press the button for a new version.'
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
                GradientButton(
                  label: _z.pickedIsMade ? 'Zaagify again!' : 'Zaagify!',
                  icon: 'bolt',
                  big: true,
                  colors: AppColors.goGradient,
                  onPressed: song == null || noKicks ? null : _z.zaagifyPicked,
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
    final lines = [
      if (r.style.isNotEmpty) 'Style: ${r.style}',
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
      'Kick${r.kickName.contains(' / ') ? 's' : ''}: ${r.kickName}, $st'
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

  Widget _sliderRow(String label, String value, Widget slider) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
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

  /// The percussion menu on the Style card (picking a style sets its kit),
  /// its help, and its level while it plays.
  List<Widget> _percRows(ZaagOptions o, bool busy) {
    final kit = o.percKit;
    final name = switch (kit) {
      Percussion.dembow => 'dembow',
      Percussion.full => 'dembow full',
      _ => kit.label.split(':').first,
    };
    final help = kit == Percussion.off
        ? 'No percussion. The style kit adds drums that fit the style and '
              'play with the kicks.'
        : [
            if (o.perc == Percussion.style) 'This style plays the $name kit.',
            kit.latin
                ? 'A latin layer between the kicks: a reggaeton snare on the '
                      '16ths around the beats, coming up where the kicks stop.'
                : 'Drums that play with the kicks and stop with them, a '
                      'crash where a drop comes in and a snare roll up each '
                      'build.',
            'Quieter over a song that already has them. Perc level also '
                'sets it for a drop the editor gives percussion.',
          ].join(' ');
    return [
      _comboRow<Percussion>(
        'Percussion',
        o.perc,
        Percussion.menu,
        (p) => p.label,
        busy ? null : (v) => _z.update((o) => o.perc = v),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 112, bottom: 8),
        child: Text(
          help,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ),
      if (o.perc != Percussion.off)
        _sliderRow(
          'Perc level',
          o.percDb == 0
              ? 'balanced'
              : '${o.percDb > 0 ? '+' : ''}${o.percDb.round()} dB',
          Slider(
            min: -12,
            max: 6,
            divisions: 18,
            value: o.percDb.clamp(-12, 6),
            onChanged: busy ? null : (v) => _z.update((o) => o.percDb = v),
          ),
        ),
    ];
  }

  Widget _comboRow<T>(
    String label,
    T value,
    List<T> values,
    String Function(T) text,
    void Function(T)? onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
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
