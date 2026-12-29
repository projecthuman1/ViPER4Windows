// The melody of the remix parts in the Zaagify editor: a row under the
// timeline that shows its notes (click: select and hear, drag up or down:
// another note, double-click an empty spot: a new note), and the bar of
// buttons that change them (see zaag_remix_notes.dart).

import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// A colour per melody sound.
const _soundColors = [
  Color(0xFFB0BEC5), // the style's own
  Color(0xFFFFB74D),
  Color(0xFF4DD0E1),
  Color(0xFFAED581),
  Color(0xFFFFF176),
  Color(0xFFF06292),
  Color(0xFF9575CD),
  Color(0xFFE57373),
  Color(0xFF64B5F6),
  Color(0xFFA1887F),
  Color(0xFFFF8A65),
  Color(0xFF80CBC4),
];

Color melodySoundColor(RemixSound s) =>
    _soundColors[s.index % _soundColors.length];

/// A colour per kind of chop (the parts cut from the song itself).
Color melodyChopColor(RemixKind k) => switch (k) {
  RemixKind.chop => const Color(0xFFFFD54F),
  RemixKind.roll => const Color(0xFFFF8A65),
  RemixKind.deep => const Color(0xFF7986CB),
  RemixKind.high => const Color(0xFF4FC3F7),
  RemixKind.swell => const Color(0xFFBA68C8),
  RemixKind.echo => const Color(0xFF81C784),
  _ => const Color(0xFFB0BEC5),
};

/// Where [n] is drawn in the row: a note on its pitch, a chop in the strip
/// along the bottom.
Rect melodyNoteRect(MelodyNote n, MelodyRange r, double pxPerSec) {
  final x = n.hit.t * pxPerSec;
  final w = math.max(5.0, n.hit.len * pxPerSec);
  if (!n.hit.kind.tune) {
    return Rect.fromLTWH(x, MelodyLane.height - 12, w, 9);
  }
  final h = math.max(4.0, r.row);
  return Rect.fromLTWH(x, r.y(n.hit.midi) + (r.row - h) / 2, w, h);
}

const _noteNames = [
  'C',
  'C#',
  'D',
  'D#',
  'E',
  'F',
  'F#',
  'G',
  'G#',
  'A',
  'A#',
  'B',
];

/// "A4" for MIDI note 69.
String melodyNoteName(int midi) => '${_noteNames[midi % 12]}${midi ~/ 12 - 1}';

/// Where the notes sit in the row: [lo]..[hi] (MIDI notes) over [height].
class MelodyRange {
  final int lo, hi;
  final double height;
  const MelodyRange(this.lo, this.hi, this.height);

  /// The range that shows every note of [notes] with room around them.
  factory MelodyRange.of(List<MelodyNote> notes, double height) {
    notes = [
      for (final n in notes)
        if (n.hit.kind.tune) n,
    ];
    if (notes.isEmpty) return MelodyRange(55, 79, height);
    var lo = 200, hi = 0;
    for (final n in notes) {
      lo = math.min(lo, n.hit.midi);
      hi = math.max(hi, n.hit.midi);
    }
    lo -= 3;
    hi += 3;
    while (hi - lo < 16) {
      lo--;
      hi++;
    }
    return MelodyRange(lo, hi, height);
  }

  double get row => (height - 4) / (hi - lo + 1);

  /// The top of the row of [midi].
  double y(int midi) =>
      (height - 2 - (midi - lo + 1) * row).clamp(0.0, height - 3);

  /// The note of the row at [y].
  int midiAt(double y) =>
      (lo + ((height - 2 - y) / row).floor()).clamp(lo, hi).clamp(24, 108);
}

/// The row of notes.
class MelodyLane extends StatefulWidget {
  const MelodyLane({
    super.key,
    required this.c,
    required this.pxPerSec,
    required this.playhead,
    required this.onHear,
    this.enabled = true,
  });
  final ZaagEditorController c;
  final double pxPerSec;
  final ValueNotifier<double> playhead;

  /// Plays a note on its own.
  final void Function(MelodyNote) onHear;
  final bool enabled;

  static const height = 96.0;

  /// The part of it the notes sit in (the chops' strip is under it).
  static const rollHeight = 80.0;

  @override
  State<MelodyLane> createState() => _MelodyLaneState();
}

class _MelodyLaneState extends State<MelodyLane> {
  ZaagEditorController get c => widget.c;

  // A drag keeps the range it started with (the rows stay put under the
  // pointer while the notes move).
  MelodyRange? _held;
  double _dragY = 0;
  int _dragDone = 0;

  // Sideways: moved (or, from a note's right end, stretched) by so many
  // seconds so far; [_start]: the edit when the drag began (it is one Undo step).
  double _slid = 0;
  bool _atEnd = false;
  DragStart? _start;
  bool _dragging = false;

  // The last click on an empty spot (a second one there adds a note).
  DateTime _emptyAt = DateTime.fromMillisecondsSinceEpoch(0);
  Offset _emptyPos = Offset.zero;

  MelodyRange get _range =>
      _held ?? MelodyRange.of(c.melody, MelodyLane.rollHeight);

  Rect _rect(MelodyNote n, MelodyRange r) =>
      melodyNoteRect(n, r, widget.pxPerSec);

  MelodyNote? _at(Offset p) {
    final r = _range;
    MelodyNote? best;
    for (final n in c.melody) {
      if (_rect(n, r).inflate(2).contains(p)) {
        // (A selected one first, then the one that plays.)
        if (best == null || c.noteSel.contains(n.key) || (best.off && !n.off)) {
          best = n;
        }
      }
    }
    return best;
  }

  void _tap(Offset p) {
    if (!widget.enabled) return;
    final n = _at(p);
    if (n != null) {
      c.selectNote(n.key, add: HardwareKeyboard.instance.isControlPressed);
      if (!n.off) widget.onHear(n);
      return;
    }
    final now = DateTime.now();
    if (now.difference(_emptyAt).inMilliseconds < 450 &&
        (p - _emptyPos).distance < 8 &&
        p.dy < MelodyLane.rollHeight) {
      _emptyAt = DateTime.fromMillisecondsSinceEpoch(0);
      final key = c.addNote(p.dx / widget.pxPerSec, _range.midiAt(p.dy));
      final added = key == null ? null : c.noteOf(key);
      if (added != null) widget.onHear(added);
      return;
    }
    _emptyAt = now;
    _emptyPos = p;
    c.clearAllSelection();
  }

  // The button went down on a note ([_downKey]) or on an empty spot (a
  // box to select with, from [_boxFrom] to [_boxTo]).
  String? _downKey;
  Offset _downAt = Offset.zero;
  Offset? _boxFrom, _boxTo;
  bool _boxAdd = false;

  Rect? get _box {
    final a = _boxFrom, b = _boxTo;
    return a == null || b == null ? null : Rect.fromPoints(a, b);
  }

  void _down(PointerDownEvent e) {
    _downKey = null;
    _boxFrom = _boxTo = null;
    _dragging = false;
    if (!widget.enabled || e.buttons != kPrimaryButton) return;
    final p = e.localPosition;
    _downAt = p;
    final n = _at(p);
    if (n != null) {
      _downKey = n.key;
      final r = _rect(n, _range);
      _atEnd = r.width >= 12 && p.dx > r.right - 6;
    } else {
      _boxFrom = p;
      final kb = HardwareKeyboard.instance;
      _boxAdd = kb.isControlPressed || kb.isShiftPressed;
    }
  }

  void _move(PointerMoveEvent e) {
    final p = e.localPosition;
    if (_boxFrom != null) {
      // (A few pixels are still a click.)
      if (_boxTo == null && (p - _boxFrom!).distance < 4) return;
      setState(() => _boxTo = p);
      return;
    }
    final key = _downKey;
    if (key == null) return;
    if (!_dragging) {
      if ((p - _downAt).distance < 3) return;
      // The drag starts where the button went down: on the note.
      if (!c.noteSel.contains(key)) c.selectNote(key);
      _held = MelodyRange.of(c.melody, MelodyLane.rollHeight);
      _dragY = _downAt.dy;
      _dragDone = 0;
      _slid = 0;
      _start = c.dragStart;
      _dragging = true;
    }
    _dragUpdate(p);
  }

  void _up() {
    final box = _box;
    if (box != null) {
      final r = _range;
      c.selectNotes([
        for (final n in c.melody)
          if (_rect(n, r).overlaps(box)) n.key,
      ], add: _boxAdd);
    }
    _downKey = null;
    final had = _boxTo != null;
    _boxFrom = _boxTo = null;
    if (had) setState(() {});
    _dragEnd();
  }

  void _dragUpdate(Offset p) {
    final r = _held;
    if (!_dragging || r == null) return;
    // Sideways on a 16th grid (Alt: anywhere).
    final grid = HardwareKeyboard.instance.isAltPressed
        ? 0.01
        : c.a.beatSec / 4;
    final by = ((p.dx - _downAt.dx) / widget.pxPerSec / grid).round() * grid;
    final up = _atEnd ? 0 : ((_dragY - p.dy) / r.row).round();
    if ((by - _slid).abs() < 1e-6 && up == _dragDone) return;
    // (All of it from where the notes were at first: past a limit and back,
    // they are where they began.)
    c.dragFrom(_start!, () {
      if (by != 0) _atEnd ? c.stretchNotes(by) : c.moveNotes(by);
      if (up != 0) c.nudgeNotes(up);
    });
    _slid = by;
    if (up == _dragDone) return;
    _dragDone = up;
    final first = c.selectedNotes.where((n) => !n.off).firstOrNull;
    if (first != null) widget.onHear(first);
  }

  void _dragEnd() {
    _dragging = false;
    _start = null;
    if (_held != null) setState(() => _held = null);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
    child: Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: (_) => _up(),
      onPointerCancel: (_) => _up(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _tap(d.localPosition),
        child: RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('zaag-melody-lane'),
            painter: MelodyPainter(c, widget.pxPerSec, _range, box: _box),
            foregroundPainter: _HeadPainter(widget.playhead, widget.pxPerSec),
          ),
        ),
      ),
    ),
  );
}

class MelodyPainter extends CustomPainter {
  MelodyPainter(this.c, this.pxPerSec, this.range, {this.box})
    : revision = c.revision,
      sel = c.noteSel;
  final ZaagEditorController c;
  final double pxPerSec;
  final MelodyRange range;
  final int revision;
  final Set<String> sel;

  /// The box being dragged to select notes with.
  final Rect? box;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      Paint()..color = const Color(0x12FFFFFF),
    );
    // Every C, and the block starts.
    final line = Paint()..strokeWidth = 1;
    for (var m = range.lo; m <= range.hi; m++) {
      if (m % 12 != 0) continue;
      final y = range.y(m) + range.row;
      line.color = const Color(0x14FFFFFF);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    for (var i = 0; i < c.starts.length; i++) {
      final x = c.starts[i] * pxPerSec;
      line.color = Color(i % 4 == 0 ? 0x33FFFFFF : 0x18FFFFFF);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
    }
    final fill = Paint();
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final picked = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFFFFFFFF);
    // The chops' strip.
    canvas.drawRect(
      Rect.fromLTWH(0, MelodyLane.rollHeight, size.width, 1),
      Paint()..color = const Color(0x22FFFFFF),
    );
    for (final n in c.melody) {
      final r = RRect.fromRectAndRadius(
        melodyNoteRect(n, range, pxPerSec),
        const Radius.circular(2),
      );
      final col = n.hit.kind.tune
          ? melodySoundColor(n.hit.sound)
          : melodyChopColor(n.hit.kind);
      if (n.off) {
        // Taken out: an outline only.
        edge.color = col.withValues(alpha: 0.45);
        canvas.drawRRect(r, edge);
      } else {
        fill.color = col.withValues(alpha: n.added ? 1.0 : 0.85);
        canvas.drawRRect(r, fill);
      }
      if (sel.contains(n.key)) canvas.drawRRect(r.inflate(1), picked);
    }
    final b = box;
    if (b != null) {
      canvas.drawRect(b, Paint()..color = const Color(0x22FFFFFF));
      canvas.drawRect(
        b,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0xAAFFFFFF),
      );
    }
    if (c.melody.isEmpty) {
      final tp = TextPainter(
        text: const TextSpan(
          text:
              'The remix added nothing here: the tune you hear is the '
              'kicks\' (the row above). Double-click to add notes of your '
              'own.',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 11,
            color: Color(0x99FFFFFF),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(0, size.width - 16));
      tp.paint(canvas, Offset(8, (size.height - tp.height) / 2));
    }
  }

  @override
  bool shouldRepaint(MelodyPainter old) =>
      old.revision != revision ||
      old.pxPerSec != pxPerSec ||
      old.range.lo != range.lo ||
      old.range.hi != range.hi ||
      old.box != box ||
      !identical(old.sel, sel) ||
      !identical(old.c, c);
}

class _HeadPainter extends CustomPainter {
  _HeadPainter(this.playhead, this.pxPerSec) : super(repaint: playhead);
  final ValueNotifier<double> playhead;
  final double pxPerSec;

  @override
  void paint(Canvas canvas, Size size) {
    final x = playhead.value * pxPerSec;
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = const Color(0xCCFFFFFF)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_HeadPainter old) => old.pxPerSec != pxPerSec;
}

/// The buttons that change the melody.
class MelodyBar extends StatelessWidget {
  const MelodyBar({
    super.key,
    required this.c,
    required this.onHear,
    this.busy = false,
  });
  final ZaagEditorController c;
  final void Function(MelodyNote) onHear;
  final bool busy;

  void _hearFirst() {
    final n = c.selectedNotes.where((n) => !n.off).firstOrNull;
    if (n != null) onHear(n);
  }

  Widget _btn(
    String key,
    IconData icon,
    String label,
    String tip,
    VoidCallback? onPressed,
  ) => Tooltip(
    message: tip,
    child: Button(
      key: ValueKey(key),
      onPressed: busy ? null : onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(icon, size: 12), const SizedBox(width: 6), Text(label)],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final notes = c.selectedNotes;
    final has = notes.isNotEmpty;
    final part = c.selection != null;
    final shown = c.shownMelodySound;
    final db = c.edits.melody.db;
    const clear = Color(0x00000000);

    MenuFlyoutItem item(
      RemixSound? s,
      String label,
      void Function(RemixSound?) pick, {
      bool on = false,
    }) => MenuFlyoutItem(
      leading: Icon(FluentIcons.check_mark, size: 12, color: on ? null : clear),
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
      onPressed: () {
        pick(s);
        _hearFirst();
      },
    );
    List<MenuFlyoutItemBase> sounds(
      void Function(RemixSound?) pick,
      String ownLabel, {
      RemixSound? now,
    }) => [
      item(null, ownLabel, pick),
      const MenuFlyoutSeparator(),
      // (A hundred sounds: a menu per kind.)
      for (final g in RemixSound.groups)
        MenuFlyoutSubItem(
          leading: Icon(
            FluentIcons.check_mark,
            size: 12,
            color: now != null && now.group == g ? null : clear,
          ),
          text: Text(g),
          items: (context) => [
            for (final s in RemixSound.inGroup(g))
              item(s, s.label, pick, on: now == s),
          ],
        ),
    ];

    final kinds = c.melodyKinds;
    final off = c.edits.melody.kindsOff;
    final String target = has
        ? (notes.length == 1
              ? (notes.first.hit.kind.tune
                    ? 'note ${melodyNoteName(notes.first.hit.midi)}'
                    : notes.first.hit.kind.label.toLowerCase())
              : '${notes.length} notes')
        : part
        ? 'picked part'
        : 'whole song';
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message:
              'Everything the remix parts added: the synth melody, the '
              'bass, the pad, and along the bottom the chops cut from '
              'the song (vocal chops, rolls, echoes, swells). Click one '
              'to hear it '
              '(Ctrl+click picks several), drag it up or down for another '
              'note, double-click an empty spot to add one. Hold the '
              'button on an empty spot and drag a box to pick every note '
              'in it (with Ctrl or Shift: on top of the picked ones). '
              'Delete takes the picked notes out, the up and down arrows '
              'move them (with Shift: an octave). '
              '${c.melodyGain == null ? 'Changes are heard after Save song.' : 'Changes are heard live; Save song writes them to the file.'}',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                FluentIcons.music_note,
                size: 12,
                color: AppColors.subtitleText,
              ),
              const SizedBox(width: 6),
              Text(
                'Melody ($target)',
                style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
              ),
            ],
          ),
        ),
        Tooltip(
          message:
              'Which synth plays the melody: for the picked notes, the '
              'picked part, or the whole song.',
          child: DropDownButton(
            key: const ValueKey('zaag-melody-sound'),
            disabled: busy,
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(FluentIcons.equalizer, size: 12),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    shown == null ? 'Sound: mixed' : 'Sound: ${shown.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            items: [
              if (has)
                ...sounds(c.setNoteSound, 'As its part', now: shown)
              else if (part) ...[
                ...sounds(c.setMelodySound, 'As the whole song', now: shown),
                const MenuFlyoutSeparator(),
                MenuFlyoutSubItem(
                  text: const Text('Whole song'),
                  items: (context) => sounds(
                    (s) => c.setMelodySound(s, song: true),
                    'As in the settings',
                    now: c.edits.melody.sound,
                  ),
                ),
              ] else
                ...sounds(
                  (s) => c.setMelodySound(s, song: true),
                  'As in the settings',
                  now: c.edits.melody.sound,
                ),
            ],
          ),
        ),
        Tooltip(
          message:
              'Everything the remix added, by kind. Untick a kind to '
              'switch all of it off (tick it to bring it back). The notes '
              'sit on their pitch; the chops cut from the song are the '
              'strip along the bottom.',
          child: DropDownButton(
            key: const ValueKey('zaag-melody-kinds'),
            disabled: busy || kinds.isEmpty,
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(FluentIcons.view_list, size: 12),
                const SizedBox(width: 6),
                Text(off.isEmpty ? 'Parts' : 'Parts (${off.length} off)'),
              ],
            ),
            items: [
              if (kinds.isEmpty)
                MenuFlyoutItem(text: const Text('None'), onPressed: null),
              for (final e in kinds.entries)
                MenuFlyoutItem(
                  leading: Icon(
                    FluentIcons.check_mark,
                    size: 12,
                    color: off.contains(e.key) ? clear : null,
                  ),
                  trailing: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: e.key.tune
                          ? const Color(0xFFB0BEC5)
                          : melodyChopColor(e.key),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  text: Text('${e.key.label} (${e.value})'),
                  onPressed: () => c.toggleKind(e.key),
                ),
            ],
          ),
        ),
        _btn(
          'zaag-melody-up',
          FluentIcons.chevron_up,
          'Note up',
          'The picked notes a semitone up.',
          has
              ? () {
                  c.nudgeNotes(1);
                  _hearFirst();
                }
              : null,
        ),
        _btn(
          'zaag-melody-down',
          FluentIcons.chevron_down,
          'Note down',
          'The picked notes a semitone down.',
          has
              ? () {
                  c.nudgeNotes(-1);
                  _hearFirst();
                }
              : null,
        ),
        _btn(
          'zaag-melody-octave-up',
          FluentIcons.double_chevron_up,
          'Octave up',
          'The picked notes an octave up.',
          has
              ? () {
                  c.nudgeNotes(12);
                  _hearFirst();
                }
              : null,
        ),
        _btn(
          'zaag-melody-octave-down',
          FluentIcons.double_chevron_down,
          'Octave down',
          'The picked notes an octave down.',
          has
              ? () {
                  c.nudgeNotes(-12);
                  _hearFirst();
                }
              : null,
        ),
        _btn(
          'zaag-melody-shorter',
          FluentIcons.remove,
          'Shorter',
          'The picked notes a quarter shorter.',
          has
              ? () {
                  c.scaleNotes(0.75);
                  _hearFirst();
                }
              : null,
        ),
        _btn(
          'zaag-melody-longer',
          FluentIcons.add,
          'Longer',
          'The picked notes a third longer.',
          has
              ? () {
                  c.scaleNotes(4 / 3);
                  _hearFirst();
                }
              : null,
        ),
        if (c.selectedNotesOff)
          _btn(
            'zaag-melody-restore',
            FluentIcons.undo,
            'Put back',
            'The picked notes play again.',
            c.restoreNotes,
          )
        else
          _btn(
            'zaag-melody-delete',
            FluentIcons.delete,
            'Take out',
            'The picked notes do not play (a note the remix made can be '
                'put back).',
            has ? c.deleteNotes : null,
          ),
        _btn(
          'zaag-melody-quieter',
          FluentIcons.volume1,
          'Quieter',
          'The whole melody 1 dB quieter.',
          db > MelodyEdits.minDb ? () => c.nudgeMelodyDb(-1) : null,
        ),
        _btn(
          'zaag-melody-louder',
          FluentIcons.volume3,
          db == 0 ? 'Louder' : 'Louder (${db > 0 ? '+' : ''}$db dB)',
          'The whole melody 1 dB louder.',
          db < MelodyEdits.maxDb ? () => c.nudgeMelodyDb(1) : null,
        ),
        _btn(
          'zaag-melody-reset',
          FluentIcons.reset,
          'Reset melody',
          'The melody as the remix made it (Undo brings your changes back).',
          c.edits.melody.isEmpty ? null : c.resetMelody,
        ),
      ],
    );
  }
}
