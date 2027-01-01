// The keyboard under the Zaagify editor's timeline: pick what to play, play
// and record it, and let Zaagify build a part or the whole song from it (see
// services/zaag/zaag_piano.dart). Three numbered steps, top to bottom, so it
// can be used without knowing anything about music.

import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/pages/zaag_melody_lane.dart';
import 'package:viper4windows/pages/zaag_icons.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart' show HighTone;
import 'package:viper4windows/services/zaag/zaag_melody.dart' show RemixSound;
import 'package:viper4windows/services/zaag/zaag_piano.dart';
import 'package:viper4windows/theme/app_colors.dart';

const _kicks = Color(0xFF00E676);
const _melody = AppColors.accent;
const _long = Color(0xFFFFD54F);
const _rec = Color(0xFFFF5252);
const _clear = Color(0x00000000);

Color pianoColor(TakeKind k) => k == TakeKind.kicks ? _kicks : _melody;

const _dim = TextStyle(fontSize: 12, color: AppColors.subtitleText);
const _strong = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);

/// The closed keyboard: one wide button that opens it.
class PianoOpener extends StatelessWidget {
  const PianoOpener({super.key, required this.piano});
  final ZaagPiano piano;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Open the keyboard (P)',
    child: Button(
      key: const ValueKey('piano-open'),
      style: const ButtonStyle(
        padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      ),
      onPressed: piano.toggleOpen,
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _kicks.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(FluentIcons.music_note, size: 16, color: _kicks),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Play your own notes', style: _strong),
                SizedBox(height: 2),
                Text(
                  'Tap short zaags, hold long ones, or play a melody. Then '
                  'one button rebuilds the part or the whole song from it.',
                  style: _dim,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(FluentIcons.chevron_down, size: 12),
        ],
      ),
    ),
  );
}

class PianoPanel extends StatefulWidget {
  const PianoPanel({
    super.key,
    required this.piano,
    required this.playhead,
    required this.onRecord,
    required this.onRecreate,
    required this.onHear,
    this.enabled = true,
    this.heardLater,
  });

  final ZaagPiano piano;
  final ValueNotifier<double> playhead;

  /// Starts a recording, or ends the one that is on.
  final VoidCallback onRecord;

  /// "Re-create this part" (false) or "the whole song" (true).
  final void Function(bool song) onRecreate;

  /// Plays the edit around a take.
  final void Function(Take) onHear;
  final bool enabled;

  /// Why what is recorded is only heard after a Remake (null: at once).
  final String? heardLater;

  @override
  State<PianoPanel> createState() => _PianoPanelState();
}

class _PianoPanelState extends State<PianoPanel> {
  final _options = FlyoutController();

  ZaagPiano get p => widget.piano;
  ZaagEditorController get c => p.c;
  PianoPrefs get prefs => p.prefs;
  Color get color => pianoColor(prefs.kind);

  @override
  void dispose() {
    _options.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- pieces

  Widget _step(int n, String title, Widget child, {String? help}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 22,
        height: 22,
        margin: const EdgeInsets.only(top: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: 0.18),
          border: Border.all(color: color.withValues(alpha: 0.7)),
        ),
        child: Text(
          '$n',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 8),
              child: Text.rich(
                TextSpan(
                  text: title,
                  style: _strong,
                  children: [
                    if (help != null) TextSpan(text: '   $help', style: _dim),
                  ],
                ),
              ),
            ),
            child,
          ],
        ),
      ),
    ],
  );

  /// Two or three choices side by side, one of them on.
  Widget _choice<T>(
    String name,
    T now,
    List<(T, String, String)> of,
    void Function(T)? set,
  ) => Wrap(
    children: [
      for (final (i, (v, label, tip)) in of.indexed)
        Tooltip(
          message: tip,
          child: ToggleButton(
            key: ValueKey('piano-$name-$i'),
            checked: v == now,
            onChanged: set == null ? null : (_) => set(v),
            child: Text(label),
          ),
        ),
    ],
  );

  Widget _kindButton(TakeKind k, IconData icon, String title, String text) {
    final on = prefs.kind == k, tint = pianoColor(k);
    return Button(
      key: ValueKey('piano-kind-${k.name}'),
      style: ButtonStyle(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        ),
        backgroundColor: on
            ? WidgetStatePropertyAll(tint.withValues(alpha: 0.18))
            : null,
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            side: BorderSide(
              color: on ? tint : const Color(0x22FFFFFF),
              width: on ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      onPressed: p.busy || !widget.enabled ? null : () => p.setKind(k),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ButtonIcon(icon, size: 16, color: on ? tint : null),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: _strong),
              Text(text, style: _dim.copyWith(fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _fit() => Tooltip(
    message:
        'On: only notes that sound right in this song, so you can\'t play a '
        'wrong one. Off: all twelve notes, as on a piano.',
    child: ToggleSwitch(
      key: const ValueKey('piano-fit'),
      checked: prefs.fit,
      onChanged: p.busy || !widget.enabled
          ? null
          : (v) => p.set((x) => x.fit = v),
      content: const Text('Only notes that fit'),
    ),
  );

  Widget _longSound() {
    final now = prefs.high;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Long zaags', style: TextStyle(fontSize: 12)),
        const SizedBox(width: 6),
        Tooltip(
          message: 'What your long kicks sound like while you hold them.',
          child: ComboBox<int>(
            key: const ValueKey('piano-high'),
            value: now?.index ?? -1,
            items: [
              const ComboBoxItem(value: -1, child: Text('Like the song\'s')),
              for (final h in HighTone.values)
                ComboBoxItem(
                  value: h.index,
                  child: Text(h == HighTone.none ? 'Low' : h.label),
                ),
            ],
            onChanged: p.busy || !widget.enabled
                ? null
                : (i) => p.set(
                    (x) =>
                        x.high = i == null || i < 0 ? null : HighTone.values[i],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _melodySound() {
    final now = prefs.sound;
    MenuFlyoutItem item(RemixSound? s, String label) => MenuFlyoutItem(
      leading: Icon(
        FluentIcons.check_mark,
        size: 12,
        color: s == now ? null : _clear,
      ),
      trailing: s == null
          ? null
          : Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: melodySoundColor(s),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
      text: Text(label),
      onPressed: () => p.set((x) => x.sound = s),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Instrument', style: TextStyle(fontSize: 12)),
        const SizedBox(width: 6),
        DropDownButton(
          key: const ValueKey('piano-sound'),
          disabled: p.busy || !widget.enabled,
          title: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              now == null ? 'Like the song\'s' : now.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          items: [
            item(null, 'Like the song\'s'),
            const MenuFlyoutSeparator(),
            for (final g in RemixSound.groups)
              MenuFlyoutSubItem(
                leading: Icon(
                  FluentIcons.check_mark,
                  size: 12,
                  color: now != null && now.group == g ? null : _clear,
                ),
                text: Text(g),
                items: (context) => [
                  for (final s in RemixSound.inGroup(g)) item(s, s.label),
                ],
              ),
          ],
        ),
        const SizedBox(width: 8),
        for (final d in const [-1, 1])
          Tooltip(
            message: d < 0
                ? 'Lower notes on the keys (Z)'
                : 'Higher notes on the keys (X)',
            child: IconButton(
              key: ValueKey('piano-octave-${d < 0 ? 'down' : 'up'}'),
              icon: Icon(
                d < 0 ? FluentIcons.chevron_down : FluentIcons.chevron_up,
                size: 12,
              ),
              onPressed:
                  p.busy || !widget.enabled || (prefs.octave + d).abs() > 1
                  ? null
                  : () => p.set((x) => x.octave += d),
            ),
          ),
      ],
    );
  }

  // ----------------------------------------------------------- recording

  Widget _recordRow() {
    final steps = prefs.steps;
    final on = p.state == PianoState.recording || p.state == PianoState.steps;
    final label = switch (p.state) {
      PianoState.idle => 'Record',
      PianoState.waiting => 'Getting ready…',
      PianoState.count => 'Get ready…',
      PianoState.recording => 'Stop',
      PianoState.steps => 'Done',
    };
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message: p.busy
              ? 'Ends the recording and puts it in the song (M)'
              : c.selection != null
              ? 'Records from the start of ${c.selectionTitle} to its end (M)'
              : 'Records from where the white line is (M). Click a part in '
                    'the top row first to record just that part.',
          child: Button(
            key: const ValueKey('piano-record'),
            style: ButtonStyle(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              backgroundColor: WidgetStatePropertyAll(
                !widget.enabled
                    ? _rec.withValues(alpha: 0.15)
                    : _rec.withValues(alpha: p.busy ? 0.9 : 0.75),
              ),
              foregroundColor: const WidgetStatePropertyAll(Color(0xFFFFFFFF)),
            ),
            onPressed: widget.enabled ? widget.onRecord : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  on ? FluentIcons.stop_solid : FluentIcons.circle_fill,
                  size: 12,
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (p.state == PianoState.steps) ...[
          Tooltip(
            message: 'Leave a gap (right arrow)',
            child: Button(
              key: const ValueKey('piano-rest'),
              onPressed: p.rest,
              child: const Text('Skip a step'),
            ),
          ),
          Tooltip(
            message: 'Take the last one away (Backspace)',
            child: Button(
              key: const ValueKey('piano-back'),
              onPressed: p.back,
              child: const Text('Go back one'),
            ),
          ),
        ],
        if (p.busy)
          Tooltip(
            message: 'Stop, and forget what you played (Esc)',
            child: Button(
              key: const ValueKey('piano-throw'),
              onPressed: () => p.stop(keep: false),
              child: const Text('Throw away'),
            ),
          )
        else ...[
          _choice<bool>('how', steps, const [
            (false, 'With the song', 'The song plays and you play along'),
            (
              true,
              'One note at a time',
              'No hurry: every key you press goes after the last one',
            ),
          ], widget.enabled ? (v) => p.set((x) => x.steps = v) : null),
          _choice<bool>('add', prefs.replace, const [
            (
              false,
              'Add a recording',
              'Every recording is kept: record as many as you like',
            ),
            (
              true,
              'Record over it',
              'The new recording replaces what you recorded in the same bars',
            ),
          ], widget.enabled ? (v) => p.set((x) => x.replace = v) : null),
          FlyoutTarget(
            controller: _options,
            child: Button(
              key: const ValueKey('piano-options'),
              onPressed: _showOptions,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(FluentIcons.settings, size: 12),
                  SizedBox(width: 6),
                  Text('Options'),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _showOptions() => _options.showFlyout(
    builder: (_) => FlyoutContent(
      child: SizedBox(
        width: 380,
        child: ListenableBuilder(
          listenable: p,
          builder: (_, _) {
            final kicks = prefs.kind == TakeKind.kicks;
            Widget row(String title, String help, Widget child) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: _strong),
                  const SizedBox(height: 2),
                  Text(help, style: _dim),
                  const SizedBox(height: 6),
                  child,
                ],
              ),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                row(
                  'My timing',
                  'Not every note on the beat? This moves them there. You '
                      'can still change it after recording.',
                  _choice<TakeTidy>('tidy', prefs.tidy, [
                    for (final t in TakeTidy.values.reversed)
                      (t, t.label, t.help),
                  ], (v) => p.set((x) => x.tidy = v)),
                ),
                row(
                  kicks
                      ? 'The kicks that are there'
                      : 'The melody that is there',
                  kicks
                      ? 'In the bars you record.'
                      : 'In the bars you record (the song itself always '
                            'stays).',
                  _choice<bool>('alone', prefs.alone, [
                    (true, kicks ? 'Only my kicks' : 'Only my melody', ''),
                    (false, 'Both together', ''),
                  ], (v) => p.set((x) => x.alone = v)),
                ),
                if (!prefs.steps)
                  row(
                    'Before and while recording',
                    '4-3-2-1 before it starts, and a tick on every beat.',
                    Wrap(
                      spacing: 14,
                      children: [
                        ToggleSwitch(
                          key: const ValueKey('piano-count'),
                          checked: prefs.countIn,
                          onChanged: (v) => p.set((x) => x.countIn = v),
                          content: const Text('Count me in'),
                        ),
                        ToggleSwitch(
                          key: const ValueKey('piano-click'),
                          checked: prefs.click,
                          onChanged: (v) => p.set((x) => x.click = v),
                          content: const Text('Ticks'),
                        ),
                      ],
                    ),
                  )
                else
                  row(
                    'How far a tap goes',
                    'Hold a key for a longer note.',
                    _choice<double>('step', prefs.step, const [
                      (0.25, 'Quarter beat', ''),
                      (0.5, 'Half beat', ''),
                      (1, '1 beat', ''),
                      (2, '2 beats', ''),
                    ], (v) => p.set((x) => x.step = v)),
                  ),
                row(
                  'My notes land too late',
                  'Wireless headphones are late. Move this until your notes '
                      'land where you hear them: ${prefs.late} ms.',
                  Slider(
                    key: const ValueKey('piano-late'),
                    value: prefs.late.toDouble(),
                    min: -150,
                    max: 300,
                    onChanged: (v) => p.set((x) => x.late = v.round()),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  // --------------------------------------------------------------- takes

  Widget _takeChip(Take t) {
    final tint = pianoColor(t.kind);
    final kicks = t.kind == TakeKind.kicks;
    final n = t.notes.length;
    MenuFlyoutItem item(
      String label,
      VoidCallback f, {
      IconData? icon,
      bool? on,
    }) => MenuFlyoutItem(
      leading: Icon(
        icon ?? FluentIcons.check_mark,
        size: 12,
        color: on == false ? _clear : null,
      ),
      text: Text(label),
      onPressed: f,
    );
    return DropDownButton(
      key: ValueKey('piano-take-${t.id}'),
      disabled: p.busy || !widget.enabled,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.muted ? const Color(0xFF8A8A8A) : tint,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            'Take ${t.id}: $n '
            '${kicks ? 'kick' : 'note'}${n == 1 ? '' : 's'}'
            '${t.muted ? ' (off)' : ''}',
          ),
        ],
      ),
      items: [
        item('Hear it in the song', () {
          widget.onHear(t);
        }, icon: FluentIcons.play),
        item(
          t.muted ? 'Switch it on again' : 'Switch it off',
          () => c.changeTake(t.id, (x) => x.copyWith(muted: !x.muted)),
          icon: t.muted ? FluentIcons.volume3 : FluentIcons.volume_disabled,
        ),
        const MenuFlyoutSeparator(),
        for (final v in TakeTidy.values.reversed)
          item(
            'Timing: ${v.label.toLowerCase()}',
            () => c.changeTake(t.id, (x) => x.copyWith(tidy: v)),
            on: t.tidy == v,
          ),
        const MenuFlyoutSeparator(),
        item(
          'Only notes that fit the song',
          () => c.changeTake(t.id, (x) => x.copyWith(inKey: !x.inKey)),
          on: t.inKey,
        ),
        item(
          kicks ? 'Only my kicks in its bars' : 'Only my melody in its bars',
          () => c.changeTake(t.id, (x) => x.copyWith(alone: !x.alone)),
          on: t.alone,
        ),
        const MenuFlyoutSeparator(),
        item(
          'Throw this take away',
          () => c.removeTake(t.id),
          icon: FluentIcons.delete,
        ),
      ],
    );
  }

  Widget _takes() {
    final jam = p.jammed;
    final list = c.ready ? c.takes : const <Take>[];
    if (jam < 2 && list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (list.isNotEmpty) const Text('Recorded:', style: _dim),
          for (final t in list) _takeChip(t),
          if (jam >= 2)
            Tooltip(
              message:
                  'You played along without recording. This keeps it anyway.',
              child: FilledButton(
                key: const ValueKey('piano-keep'),
                onPressed: widget.enabled ? p.keepJam : null,
                child: Text('Keep what I just played ($jam)'),
              ),
            ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- build it

  Widget _build() {
    final can = widget.enabled && !p.busy && c.hasPlayed;
    return ValueListenableBuilder<double>(
      valueListenable: widget.playhead,
      builder: (_, t, _) {
        final title = c.recreateTitle(fallback: blockAt(c.starts, t));
        Widget go(String key, String text, bool song, String tip) => Tooltip(
          message: can ? tip : 'Record some notes first (step 2)',
          child: FilledButton(
            key: ValueKey(key),
            style: const ButtonStyle(
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              ),
            ),
            onPressed: can ? () => widget.onRecreate(song) : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(FluentIcons.auto_enhance_on, size: 14),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
        return Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _choice<RecreateHow>('like', prefs.how, [
              for (final h in RecreateHow.values) (h, h.label, h.help),
            ], widget.enabled ? (v) => p.set((x) => x.how = v) : null),
            go(
              'piano-recreate-part',
              'Re-create this part ($title)',
              false,
              'Rebuilds $title from what you played. What you played stays.',
            ),
            go(
              'piano-recreate-song',
              'Re-create the whole song',
              true,
              'Rebuilds every part from what you played. What you played '
                  'stays.',
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([p, c]),
    builder: (context, _) {
      final why = c.whyNoTakes;
      final kicks = prefs.kind == TakeKind.kicks;
      return Container(
        key: const ValueKey('piano'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
        decoration: BoxDecoration(
          color: const Color(0x10FFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Play your own notes', style: _strong),
                ),
                Tooltip(
                  message: 'Close the keyboard (P)',
                  child: IconButton(
                    key: const ValueKey('piano-close'),
                    icon: const Icon(FluentIcons.chevron_up, size: 12),
                    onPressed: p.toggleOpen,
                  ),
                ),
              ],
            ),
            if (why != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(why, style: _dim),
              )
            else ...[
              _step(
                1,
                'What do you want to play?',
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _kindButton(
                      TakeKind.kicks,
                      FluentIcons.volume3,
                      'Zaag kicks',
                      'tap: short, hold: long',
                    ),
                    _kindButton(
                      TakeKind.melody,
                      FluentIcons.music_note,
                      'Melody',
                      'notes over the song',
                    ),
                    if (kicks) _longSound() else _melodySound(),
                    _fit(),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              _step(
                2,
                'Play and record',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Keyboard(p: p, enabled: widget.enabled),
                    const SizedBox(height: 10),
                    _recordRow(),
                    _takes(),
                    if (c.whyNot(prefs.kind) case final String why)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          why,
                          key: const ValueKey('piano-why'),
                          style: _dim.copyWith(color: _long),
                        ),
                      ),
                    if (widget.heardLater case final String s)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(s, style: _dim),
                      ),
                  ],
                ),
                help: p.state == PianoState.steps
                    ? 'Press a key for the next ${kicks ? 'kick' : 'note'}. '
                          '${p.recorded} so far.'
                    : 'Click the keys, or press the letter in the little box '
                          'on your computer\'s keyboard.',
              ),
              const SizedBox(height: 10),
              _step(
                3,
                'Build it from my notes',
                _build(),
                help: 'Press again for another idea; Undo goes back.',
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// The melody notes of a recording that is going on, over the melody row.
class MelodyGhosts extends CustomPainter {
  MelodyGhosts(this.p, this.c, this.pxPerSec) : super(repaint: p.ghosts);
  final ZaagPiano p;
  final ZaagEditorController c;
  final double pxPerSec;

  @override
  void paint(Canvas canvas, Size size) {
    final r = p.ghosts.value;
    if (r == null || r.kind != TakeKind.melody) return;
    final range = MelodyRange.of(c.melody, MelodyLane.rollHeight);
    for (final n in r.notes) {
      final h = math.max(5.0, range.row);
      final y = (range.y(n.midi) + (range.row - h) / 2).clamp(
        0.0,
        MelodyLane.rollHeight - h,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(n.t * pxPerSec, y, math.max(5.0, n.len * pxPerSec), h),
          const Radius.circular(2),
        ),
        Paint()..color = const Color(0xE6FFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(MelodyGhosts old) =>
      old.pxPerSec != pxPerSec || !identical(old.p, p);
}

// ---------------------------------------------------------------- the keys

class _Keyboard extends StatefulWidget {
  const _Keyboard({required this.p, required this.enabled});
  final ZaagPiano p;
  final bool enabled;

  @override
  State<_Keyboard> createState() => _KeyboardState();
}

class _KeyboardState extends State<_Keyboard> {
  static const height = 104.0;
  Size _size = Size.zero;
  PianoKey? _over;

  ZaagPiano get p => widget.p;

  void _down(PointerDownEvent e) {
    if (!widget.enabled) return;
    final k = keyAt(p.keys, _size, e.localPosition);
    if (k != null) p.press(e.pointer, _over = k);
  }

  void _move(PointerMoveEvent e) {
    if (_over == null) return;
    // (Sliding over the keys plays them.)
    final k = keyAt(p.keys, _size, e.localPosition);
    if (k == null || identical(k, _over)) return;
    p.release(e.pointer);
    p.press(e.pointer, _over = k);
  }

  void _up(PointerEvent e) {
    _over = null;
    p.release(e.pointer);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: LayoutBuilder(
      builder: (_, box) {
        _size = Size(box.maxWidth, height);
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _up,
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('piano-keys'),
                size: _size,
                painter: _KeysPainter(p, dimmed: !widget.enabled),
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Where each of [keys] is in a keyboard of [size].
List<Rect> keyRects(List<PianoKey> keys, Size size) {
  // The key of the song's note is a pad of its own, a bit wider.
  final song = keys.where((k) => k.song).length;
  final whites = keys.where((k) => !k.black && !k.song).length;
  final unit = size.width / (whites + 1.5 * song);
  final out = <Rect>[];
  var x = 0.0;
  for (final k in keys) {
    if (k.black) {
      final w = 0.62 * unit;
      out.add(Rect.fromLTWH(x - w / 2, 0, w, 0.6 * size.height));
      continue;
    }
    final w = k.song ? 1.5 * unit : unit;
    out.add(Rect.fromLTWH(x + 1.5, 0, math.max(4, w - 3), size.height));
    x += w;
  }
  return out;
}

/// The key at [at] (a black one over the white ones).
PianoKey? keyAt(List<PianoKey> keys, Size size, Offset at) {
  if (size.isEmpty) return null;
  final r = keyRects(keys, size);
  PianoKey? hit;
  for (var i = 0; i < keys.length; i++) {
    if (!r[i].inflate(1.5).contains(at)) continue;
    if (keys[i].black) return keys[i];
    hit ??= keys[i];
  }
  return hit;
}

class _KeysPainter extends CustomPainter {
  _KeysPainter(this.p, {required this.dimmed})
    : keys = p.keys,
      kind = p.prefs.kind,
      super(repaint: Listenable.merge([p.lit, p.count, p.sound]));
  final ZaagPiano p;
  final List<PianoKey> keys;
  final TakeKind kind;
  final bool dimmed;

  @override
  void paint(Canvas canvas, Size size) {
    final rects = keyRects(keys, size);
    final lit = p.lit.value;
    // The black ones on top.
    for (final black in const [false, true]) {
      for (var i = 0; i < keys.length; i++) {
        if (keys[i].black == black) _key(canvas, keys[i], rects[i], lit);
      }
    }
    final n = p.count.value;
    if (n > 0) {
      final box = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: 96,
        height: size.height - 8,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(12)),
        Paint()..color = const Color(0xE6101018),
      );
      _text(canvas, '$n', box.center, 56, _rec, bold: true);
    }
  }

  void _key(
    Canvas canvas,
    PianoKey k,
    Rect r,
    ({Set<int> down, Set<int> long}) lit,
  ) {
    final down = lit.down.contains(k.midi), long = lit.long.contains(k.midi);
    final tint = pianoColor(kind);
    final ready = k.song || p.sound.ready(k.midi);
    final base = k.song
        ? Color.lerp(const Color(0xFF20242E), tint, 0.28)!
        : k.black
        ? const Color(0xFF12141B)
        : k.home
        ? Color.lerp(const Color(0xFFE9EAF0), tint, 0.32)!
        : const Color(0xFFE9EAF0);
    final fill = long
        ? _long
        : down
        ? tint
        : base;
    final a = dimmed
        ? 0.35
        : ready
        ? (k.fits ? 1.0 : 0.72)
        : 0.5;
    final rr = RRect.fromRectAndCorners(
      r,
      topLeft: const Radius.circular(4),
      topRight: const Radius.circular(4),
      bottomLeft: const Radius.circular(8),
      bottomRight: const Radius.circular(8),
    );
    if (down) {
      canvas.drawRRect(
        rr.inflate(3),
        Paint()
          ..color = (long ? _long : tint).withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawRRect(rr, Paint()..color = fill.withValues(alpha: a));
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = k.black || k.song
            ? const Color(0x44FFFFFF)
            : const Color(0x33000000),
    );
    final dark = down || long || !(k.black || k.song);
    final ink = dark ? const Color(0xFF14161D) : const Color(0xFFF2F2F7);
    final x = r.center.dx;
    final piano = keys.any((k) => k.black);
    // The letter as a little key cap at the bottom, the note over it. (Only
    // the notes that fit: just the letter, a note's name looks like one.)
    final cap0 = k.letter.isNotEmpty && r.width >= 15;
    final big = !piano && r.width >= 34;
    if (cap0) {
      final cap = Rect.fromCenter(
        center: Offset(
          x,
          r.bottom -
              (k.black
                  ? 14
                  : big
                  ? 24
                  : 18),
        ),
        width: k.black
            ? 16
            : big
            ? 30
            : 22,
        height: k.black
            ? 17
            : big
            ? 30
            : 21,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(cap, const Radius.circular(4)),
        Paint()..color = ink.withValues(alpha: 0.14),
      );
      _text(
        canvas,
        k.letter,
        cap.center,
        k.black
            ? 11
            : big
            ? 18
            : 13,
        ink.withValues(alpha: dimmed ? 0.5 : 1),
        bold: true,
      );
    }
    if (k.song) {
      _text(canvas, 'Song\'s note', Offset(x, r.top + 24), 13, ink, bold: true);
      _text(canvas, 'always fits', Offset(x, r.top + 40), 11, ink);
    } else if (!k.black && (piano || !cap0)) {
      _text(
        canvas,
        k.name,
        Offset(x, r.top + (piano ? 70 : 28)),
        k.home ? 14 : 12,
        ink.withValues(alpha: 0.85),
        bold: k.home,
      );
    }
    if (kind == TakeKind.kicks && down && !k.black) {
      _text(
        canvas,
        long ? 'LONG' : 'SHORT',
        Offset(x, r.top + 54),
        10,
        ink,
        bold: true,
      );
    }
  }

  void _text(
    Canvas canvas,
    String s,
    Offset at,
    double size,
    Color color, {
    bool bold = false,
  }) {
    final t = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: size,
          height: 1,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    t.paint(canvas, at - Offset(t.width / 2, t.height / 2));
    t.dispose();
  }

  @override
  bool shouldRepaint(_KeysPainter old) =>
      !identical(old.keys, keys) || old.kind != kind || old.dimmed != dimmed;
}
