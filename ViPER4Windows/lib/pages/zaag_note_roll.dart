// The big notes of the Zaagify editor's Studio: the kicks or the melody of
// one part, a row per note, changed with the tool that is picked. Everything
// goes through the editor's controller, like a change on the timeline.

import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:viper4windows/pages/zaag_melody_lane.dart'
    show melodyNoteName, melodySoundColor;
import 'package:viper4windows/services/zaag/zaag_edits.dart' show KickMark;
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// What a click or a drag does in the notes.
enum EditTool {
  pick('Pick', FluentIcons.touch_pointer, 'Click a note to pick it, drag it'),
  draw('Draw', FluentIcons.edit, 'Click an empty spot: a new note'),
  cut(
    'Cut',
    FluentIcons.cut,
    'Click a long kick or a song part: two from there',
  ),
  stretch('Stretch', FluentIcons.scale_volume, 'Drag a note: longer, shorter'),
  erase('Erase', FluentIcons.erase_tool, 'Click or drag over notes: gone'),
  hear(
    'Listen',
    FluentIcons.headset,
    'Click a note or a song part: only hear it',
  );

  final String label, help;
  final IconData icon;
  const EditTool(this.label, this.icon, this.help);
}

/// One note as the roll draws it.
class RollNote {
  final Object id; // a kick's tick, a melody note's key
  final double beat, len; // from the first downbeat, in beats
  final int note; // kicks: from the song's root; melody: MIDI
  final Color color;
  final bool picked, off;
  final KickMark? mark;
  const RollNote(
    this.id,
    this.beat,
    this.len,
    this.note,
    this.color, {
    this.picked = false,
    this.off = false,
    this.mark,
  });
}

/// The kicks or the melody of the blocks [from]..[to).
class NoteRoll extends StatefulWidget {
  const NoteRoll({
    super.key,
    required this.c,
    required this.melody,
    required this.from,
    required this.to,
    required this.tool,
    required this.snap,
    required this.playhead,
    required this.onHearKick,
    required this.onHearNote,
    required this.onSeek,
    this.enabled = true,
  });

  final ZaagEditorController c;

  /// The melody's notes instead of the kicks.
  final bool melody;
  final int from, to;
  final EditTool tool;

  /// Beats that notes snap to; 0: none.
  final double snap;
  final ValueNotifier<double> playhead;
  final void Function(PlanKick) onHearKick;
  final void Function(MelodyNote) onHearNote;
  final void Function(double t) onSeek;
  final bool enabled;

  /// Room for the names of the notes on the left.
  static const names = 42.0;

  @override
  State<NoteRoll> createState() => _NoteRollState();
}

enum _Drag { none, move, stretch, box, erase, off }

class _NoteRollState extends State<NoteRoll> {
  final _focus = FocusNode(debugLabel: 'notes');
  Offset? _down, _now;
  _Drag _drag = _Drag.none;
  RollNote? _held;
  final _gone = <Object>{};
  Size _size = Size.zero;

  /// The rows while a drag is on: they stay where they are.
  (int, int)? _rows;

  ZaagEditorController get c => widget.c;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  double get _t0 => c.blockStart(widget.from);
  double get _t1 => c.blockEnd(widget.to - 1);
  double get _b0 => (_t0 - c.a.beats[c.a.downbeat]) / c.a.beatSec;
  double get _beats => math.max(1, (_t1 - _t0) / c.a.beatSec);

  List<RollNote> get _notes {
    if (widget.melody) {
      final first = c.a.beats[c.a.downbeat];
      return [
        for (final n in c.melody)
          if (n.hit.kind.tune && n.hit.t < _t1 && n.hit.t + n.hit.len > _t0)
            RollNote(
              n.key,
              (n.hit.t - first) / c.a.beatSec,
              n.hit.len / c.a.beatSec,
              n.hit.midi,
              melodySoundColor(n.hit.sound),
              picked: c.noteSel.contains(n.key),
              off: n.off,
            ),
      ];
    }
    return [
      for (final k in c.kicks)
        if (k.block >= widget.from && k.block < widget.to)
          RollNote(
            k.tick,
            k.pos,
            c.lengthOf(k),
            k.at,
            const Color(0xFF00E676),
            picked: c.hitSel.contains(k.tick),
            mark: c.editAt(k.tick)?.mark,
          ),
    ];
  }

  (int, int) _range(List<RollNote> notes) {
    final held = _rows;
    if (held != null) return held;
    var lo = widget.melody ? 60 : 0, hi = widget.melody ? 72 : 7;
    if (notes.isNotEmpty) {
      lo = notes.map((n) => n.note).reduce(math.min);
      hi = notes.map((n) => n.note).reduce(math.max);
    }
    lo -= 2;
    hi += 3;
    while (hi - lo < 13) {
      hi++;
      if (hi - lo < 13) lo--;
    }
    return (lo, hi);
  }

  _RollSpace _space(List<RollNote> notes) {
    final (lo, hi) = _range(notes);
    return _RollSpace(_size, _b0, _beats, lo, hi);
  }

  RollNote? _at(Offset p, List<RollNote> notes, _RollSpace s) {
    RollNote? near;
    for (final n in notes) {
      if (s.rect(n).inflate(3).contains(p)) near = n;
    }
    return near;
  }

  void _pick(RollNote n, {bool add = false}) => widget.melody
      ? c.selectNote(n.id as String, add: add)
      : c.selectKick(n.id as int, toggle: add);

  void _hear(RollNote n) {
    if (widget.melody) {
      final x = c.noteOf(n.id as String);
      if (x != null && !x.off) widget.onHearNote(x);
    } else {
      final k = c.kickAt(n.id as int);
      if (k != null) widget.onHearKick(k);
    }
  }

  double _snapped(double beats) {
    final by = HardwareKeyboard.instance.isAltPressed ? 0.0 : widget.snap;
    return by <= 0 ? beats : (beats / by).round() * by;
  }

  void _onDown(PointerDownEvent e) {
    if (!widget.enabled || e.buttons != kPrimaryButton) return;
    final notes = _notes, s = _space(notes), p = e.localPosition;
    if (p.dx < NoteRoll.names) return;
    _rows = _range(notes);
    _down = _now = p;
    final n = _held = _at(p, notes, s);
    final kb = HardwareKeyboard.instance;
    final add = kb.isControlPressed || kb.isShiftPressed;
    switch (widget.tool) {
      case EditTool.erase:
        _drag = _Drag.erase;
        _gone.clear();
        if (n != null) _gone.add(n.id);
      case EditTool.hear:
        _drag = _Drag.off;
        if (n != null) _hear(n);
      case EditTool.cut:
        _drag = _Drag.off;
        if (n != null) {
          if (widget.melody) {
            _pick(n);
          } else {
            c.splitKickAt(n.id as int, s.beatAt(p.dx), snap: widget.snap);
          }
        }
      case EditTool.pick || EditTool.stretch || EditTool.draw:
        if (n == null) {
          if (widget.tool == EditTool.draw) {
            _drag = _Drag.off;
            _add(s, p);
          } else {
            _drag = _Drag.box;
          }
        } else {
          if (!n.picked || add) _pick(n, add: add);
          _hear(n);
          final r = s.rect(n);
          final edge = p.dx > r.right - math.min(8, r.width / 3);
          _drag = widget.tool == EditTool.stretch || edge
              ? _Drag.stretch
              : _Drag.move;
        }
    }
    setState(() {});
  }

  /// A new note where it was clicked.
  void _add(_RollSpace s, Offset p) {
    final by = widget.snap <= 0 ? 0.0 : widget.snap;
    final raw = s.beatAt(p.dx);
    final beat = by <= 0 ? raw : (raw / by).floor() * by;
    final note = s.noteAt(p.dy);
    final t = c.a.beats[c.a.downbeat] + beat * c.a.beatSec;
    if (widget.melody) {
      final key = c.addNote(t, note);
      final n = key == null ? null : c.noteOf(key);
      if (n != null) widget.onHearNote(n);
      return;
    }
    if (!c.addKickAt(t, free: true)) return;
    var k = c.selectedKicks.firstOrNull;
    if (k == null) return;
    // (One that keeps its pitch does so wherever it was clicked.)
    final d = k.keeps ? 0 : note - k.at;
    if (d != 0) c.nudgeKickNoteBy(c.snapSemi(k, d));
    k = c.selectedKicks.firstOrNull;
    if (k != null) widget.onHearKick(k);
  }

  void _onMove(PointerMoveEvent e) {
    if (_down == null) return;
    _now = e.localPosition;
    if (_drag == _Drag.erase) {
      final notes = _notes, n = _at(_now!, notes, _space(notes));
      if (n != null) _gone.add(n.id);
    }
    setState(() {});
  }

  /// How far the picked notes are dragged: beats and notes.
  (double, int) _by(_RollSpace s) {
    final a = _down, b = _now;
    if (a == null || b == null || (b - a).distance < 4) return (0, 0);
    return (
      _snapped((b.dx - a.dx) / s.perBeat),
      _drag == _Drag.move ? ((a.dy - b.dy) / s.row).round() : 0,
    );
  }

  void _onUp(PointerUpEvent e) {
    final a = _down, b = _now, drag = _drag, held = _held;
    if (a == null || b == null) return;
    final notes = _notes, s = _space(notes);
    final (beats, by) = _by(s);
    _reset();
    switch (drag) {
      case _Drag.move:
        if (beats == 0 && by == 0) break;
        if (widget.melody) {
          c.shiftNotes(beats, by);
        } else {
          c.moveKicks(beats, by);
        }
        _hearPicked();
      case _Drag.stretch:
        if (beats == 0 || held == null) break;
        if (widget.melody) {
          final to = math.max(0.125, held.len + beats);
          c.scaleNotes(to / math.max(0.05, held.len));
        } else {
          c.resizeKicks(beats);
        }
        _hearPicked();
      case _Drag.box:
        if ((b - a).distance < 4) {
          c.clearAllSelection();
          widget.onSeek(_t0 + (s.beatAt(a.dx) - _b0) * c.a.beatSec);
          break;
        }
        final box = Rect.fromPoints(a, b);
        final ids = [
          for (final n in notes)
            if (s.rect(n).overlaps(box)) n.id,
        ];
        final add = HardwareKeyboard.instance.isControlPressed;
        if (widget.melody) {
          c.selectNotes(ids.cast<String>(), add: add);
        } else {
          c.selectKicks(ids.cast<int>(), add: add);
        }
      case _Drag.erase:
        if (_gone.isEmpty) break;
        if (widget.melody) {
          c.selectNotes(_gone.cast<String>().toList());
          c.deleteNotes();
        } else {
          c.selectKicks(_gone.cast<int>().toList());
          c.deleteKicks();
        }
        _gone.clear();
      case _Drag.none || _Drag.off:
        break;
    }
    if (mounted) setState(() {});
  }

  void _hearPicked() {
    if (widget.melody) {
      final n = c.selectedNotes.where((n) => !n.off).firstOrNull;
      if (n != null) widget.onHearNote(n);
    } else {
      final k = c.selectedKicks.firstOrNull;
      if (k != null) widget.onHearKick(k);
    }
  }

  void _reset() {
    _down = _now = null;
    _held = null;
    _drag = _Drag.none;
    _rows = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _size = box.biggest;
      final notes = _notes, s = _space(notes);
      final (beats, by) = _by(s);
      final a = _down, b = _now;
      return MouseRegion(
        cursor: switch (widget.tool) {
          EditTool.draw => SystemMouseCursors.precise,
          EditTool.stretch => SystemMouseCursors.resizeColumn,
          EditTool.cut || EditTool.erase => SystemMouseCursors.click,
          _ => MouseCursor.defer,
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: (_) => setState(_reset),
          // (Its drags are its own: they never scroll the page.)
          child: GestureDetector(
            onVerticalDragStart: (_) {},
            onHorizontalDragStart: (_) {},
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CustomPaint(
                key: ValueKey(
                  'zaag-roll-${widget.melody ? 'melody' : 'kicks'}',
                ),
                size: Size.infinite,
                painter: _RollPainter(
                  c,
                  notes,
                  s,
                  melody: widget.melody,
                  move: _drag == _Drag.move ? (beats, by) : null,
                  stretch: _drag == _Drag.stretch ? beats : null,
                  gone: _gone,
                  box: _drag == _Drag.box && a != null && b != null
                      ? Rect.fromPoints(a, b)
                      : null,
                ),
                foregroundPainter: _RollHead(widget.playhead, _t0, _t1),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Between beats and notes and the pixels of the roll.
class _RollSpace {
  final Size size;
  final double from, beats;
  final int lo, hi;
  const _RollSpace(this.size, this.from, this.beats, this.lo, this.hi);

  double get perBeat => math.max(1, size.width - NoteRoll.names) / beats;
  double get row => math.max(1, size.height) / (hi - lo + 1);
  double x(double beat) => NoteRoll.names + (beat - from) * perBeat;
  double y(int note) => (hi - note) * row;
  double beatAt(double x) =>
      from + ((x - NoteRoll.names) / perBeat).clamp(0.0, beats);
  int noteAt(double y) => (hi - (y / row).floor()).clamp(lo, hi);
  Rect rect(RollNote n, {double by = 0, double longer = 0, int up = 0}) =>
      Rect.fromLTWH(
        x(n.beat + by),
        y(n.note + up) + 1,
        math.max(4, (math.max(0.1, n.len + longer)) * perBeat - 1.5),
        math.max(3, row - 2),
      );
}

class _RollPainter extends CustomPainter {
  final ZaagEditorController c;
  final List<RollNote> notes;
  final _RollSpace s;
  final bool melody;
  final (double, int)? move;
  final double? stretch;
  final Set<Object> gone;
  final Rect? box;
  final int revision;
  _RollPainter(
    this.c,
    this.notes,
    this.s, {
    required this.melody,
    this.move,
    this.stretch,
    this.gone = const {},
    this.box,
  }) : revision = c.revision;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0x880C0824),
    );
    final key = c.a.keyAt(
      (s.from / 4).floor().clamp(0, math.max(0, c.a.bars - 1)),
    );
    final scale = scaleOf(key.root, key.minor);
    int pitch(int n) => ((melody ? n : c.a.key.root + n) % 12 + 12) % 12;
    for (var n = s.lo; n <= s.hi; n++) {
      final r = Rect.fromLTWH(0, s.y(n), size.width, s.row);
      final fits = scale.contains(pitch(n)), root = pitch(n) == key.root;
      if (fits) {
        canvas.drawRect(
          r.deflate(0.5),
          Paint()..color = Color(root ? 0x26D29BFF : 0x12FFFFFF),
        );
      }
      if (s.row >= 9 && (fits || s.row >= 14)) {
        final name = melodyNoteName(melody ? n : 36 + c.a.key.root + n);
        final t = TextPainter(
          text: TextSpan(
            text: melody ? name : name.replaceAll(RegExp(r'-?\d'), ''),
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: math.min(11, s.row - 1),
              color: root ? AppColors.accent : AppColors.disabledText,
              fontWeight: root ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        t.paint(canvas, Offset(8, r.center.dy - t.height / 2));
      }
    }
    // The beats, and the bars with their numbers.
    for (var b = s.from.ceil(); b <= s.from + s.beats; b++) {
      final bar = b % 4 == 0;
      if (!bar && s.perBeat < 6) continue;
      final x = s.x(b.toDouble());
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = Color(bar ? 0x55FFFFFF : 0x1CFFFFFF)
          ..strokeWidth = 1,
      );
      if (bar && s.perBeat * 4 > 26) {
        (TextPainter(
          text: TextSpan(
            text: '${b ~/ 4 + 1}',
            style: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 9,
              color: AppColors.disabledText,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout()).paint(canvas, Offset(x + 3, 1));
      }
    }
    for (final n in notes) {
      final (by, up) = n.picked ? move ?? (0.0, 0) : (0.0, 0);
      final r = s.rect(n, by: by, up: up, longer: n.picked ? stretch ?? 0 : 0);
      final rr = RRect.fromRectAndRadius(r, const Radius.circular(3));
      final faint = n.off || gone.contains(n.id);
      final color = switch (n.mark) {
        KickMark.bad => const Color(0xFFFF5C7A),
        _ => n.color,
      };
      canvas.drawRRect(
        rr,
        Paint()..color = color.withValues(alpha: faint ? 0.25 : 0.92),
      );
      if (n.mark == KickMark.keep && r.width > 7) {
        canvas.drawRect(
          Rect.fromLTWH(r.left, r.top, 3, r.height),
          Paint()..color = const Color(0xFFFFFFFF),
        );
      }
      if (n.picked) {
        canvas.drawRRect(
          rr.inflate(1),
          Paint()
            ..color = const Color(0xFFFFFFFF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    }
    if (box case final b?) {
      canvas.drawRect(b, Paint()..color = const Color(0x22FFFFFF));
      canvas.drawRect(
        b,
        Paint()
          ..color = const Color(0x99FFFFFF)
          ..style = PaintingStyle.stroke,
      );
    }
    if (notes.isEmpty) {
      final t = TextPainter(
        text: TextSpan(
          text: melody
              ? 'No melody notes in this part. Draw adds one.'
              : 'No kicks in this part.',
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            color: AppColors.subtitleText,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, size.center(Offset(-t.width / 2, -t.height / 2)));
    }
  }

  @override
  bool shouldRepaint(_RollPainter old) => true;
}

class _RollHead extends CustomPainter {
  final ValueNotifier<double> at;
  final double t0, t1;
  _RollHead(this.at, this.t0, this.t1) : super(repaint: at);

  @override
  void paint(Canvas canvas, Size size) {
    final t = at.value;
    if (t < t0 || t > t1 || t1 <= t0) return;
    final x =
        NoteRoll.names + (t - t0) / (t1 - t0) * (size.width - NoteRoll.names);
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_RollHead old) => old.t0 != t0 || old.t1 != t1;
}
