import 'dart:async';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/viper_state.dart';

/// Small input/output level meters for the title bar. "In" is the sound
/// before ViPER, "Out" after it. The red mark lights up when the output
/// reaches 0 dBFS (clipping risk).
class LevelMeters extends StatefulWidget {
  const LevelMeters({super.key});

  @override
  State<LevelMeters> createState() => _LevelMetersState();
}

class _LevelMetersState extends State<LevelMeters> {
  Timer? _timer;
  double _in = 0, _out = 0; // smoothed peak, 0..1 on a -60..0 dB scale
  double _inHold = 0, _outHold = 0;
  DateTime _clipUntil = DateTime.fromMillisecondsSinceEpoch(0);
  int _silentTicks = 0;
  (int, int, int, int, bool) _shown = (0, 0, 0, 0, false);

  static double _norm(double amp) {
    if (amp <= 0.000001) return 0;
    final db = 20 * math.log(amp) / math.ln10;
    return ((db + 60) / 60).clamp(0.0, 1.0);
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
  }

  void _tick() {
    if (!mounted) return;
    final m = context.read<ViperState>().readMeters();
    _silentTicks = m.fresh ? 0 : _silentTicks + 1;
    final live = _silentTicks < 10;
    final tin = live ? _norm(m.inPeak) : 0.0;
    final tout = live ? _norm(m.outPeak) : 0.0;
    // Fast attack, slow release.
    _in = tin > _in ? tin : _in * 0.85 + tin * 0.15;
    _out = tout > _out ? tout : _out * 0.85 + tout * 0.15;
    _inHold = math.max(_in, _inHold - 0.01);
    _outHold = math.max(_out, _outHold - 0.01);
    if (live && m.outPeak >= 0.999) {
      _clipUntil = DateTime.now().add(const Duration(seconds: 2));
    }
    // Redrawn only when a bar moves by a pixel or more (silence costs
    // nothing).
    int px(double v) => (v * 70).round();
    final now = (
      px(_in),
      px(_out),
      px(_inHold),
      px(_outHold),
      DateTime.now().isBefore(_clipUntil),
    );
    if (now == _shown) return;
    setState(() => _shown = now);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _bar(String label, double v, double hold) {
    Color c;
    if (v > 0.95) {
      c = const Color(0xFFFF5252);
    } else if (v > 0.8) {
      c = const Color(0xFFFFD740);
    } else {
      c = const Color(0xFF00E676);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 24,
          child: Text(
            label,
            style: const TextStyle(fontSize: 9, color: Color(0xFF888888)),
          ),
        ),
        Container(
          width: 70,
          height: 5,
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A4A),
            borderRadius: BorderRadius.circular(2),
          ),
          child: Stack(
            children: [
              FractionallySizedBox(
                widthFactor: v,
                child: Container(
                  decoration: BoxDecoration(
                    color: c,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Align(
                alignment: Alignment(hold * 2 - 1, 0),
                child: Container(width: 2, color: const Color(0xFFE0E0E0)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final clipping = DateTime.now().isBefore(_clipUntil);
    // (Its own layer: the window around it isn't painted again.)
    return RepaintBoundary(
      child: Tooltip(
        message:
            'Level before (In) and after (Out) ViPER. Red dot: the output hit '
            '0 dB and may distort; lower the volume or the bass.',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bar('In', _in, _inHold),
                const SizedBox(height: 3),
                _bar('Out', _out, _outHold),
              ],
            ),
            const SizedBox(width: 4),
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: clipping
                    ? const Color(0xFFFF5252)
                    : const Color(0xFF2A2A4A),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
