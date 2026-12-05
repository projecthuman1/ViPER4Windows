import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/autoeq_service.dart';
import 'package:viper4windows/services/peq_import.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/effect_card.dart';
import 'package:viper4windows/widgets/labeled_slider.dart';

/// Parametric EQ: free filters (frequency / gain / Q), Equalizer APO import
/// and export, and the exact AutoEq correction.
class ParametricEqCard extends StatelessWidget {
  const ParametricEqCard({super.key});

  void _info(
    BuildContext context,
    String title, {
    String? content,
    InfoBarSeverity severity = InfoBarSeverity.success,
  }) {
    displayInfoBar(
      context,
      duration: const Duration(seconds: 8),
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

  /// Applies an Equalizer APO config (file or pasted text).
  void _applyImport(BuildContext context, String text, String from) {
    final state = context.read<ViperState>();
    final r = parseEqualizerApo(text);
    if (r.bands.isEmpty && r.graphicEq == null) {
      _info(
        context,
        'Nothing to import',
        content:
            'No "Filter:" or "GraphicEQ:" lines were found. Paste the '
            'contents of an Equalizer APO config.txt or an AutoEq '
            'ParametricEQ.txt.',
        severity: InfoBarSeverity.warning,
      );
      return;
    }
    final notes = <String>[...r.notes];
    if (r.bands.isNotEmpty) {
      state.update((s) {
        s.parametricEq.enable = true;
        s.parametricEq.preamp = r.preamp;
        s.parametricEq.bands = r.bands;
        s.parametricEq.source = from;
      });
    }
    if (r.graphicEq != null) {
      final pts = AutoEqService.parseGraphicEq(r.graphicEq!);
      if (pts.length >= 2) {
        final bands = AutoEqService.toBands31(pts);
        state.setEQBandCount(31);
        state.update((s) {
          s.eq.enable = true;
          s.eq.bands = List<double>.from(bands);
          s.eq.bandsMap[31] = List<double>.from(bands);
        });
        notes.add('The GraphicEQ curve went into the 31-band equalizer.');
      }
    }
    _info(
      context,
      r.bands.isNotEmpty
          ? 'Imported ${r.bands.length} filters'
                '${r.preamp != 0 ? ' and ${r.preamp.toStringAsFixed(1)} dB preamp' : ''}.'
          : 'Imported the graphic EQ curve.',
      content: notes.isEmpty ? null : notes.join('\n'),
    );
  }

  Future<void> _importFile(BuildContext context) async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Import Equalizer APO config',
      type: FileType.custom,
      allowedExtensions: ['txt'],
    );
    if (files.isEmpty || files.first.path == null || !context.mounted) return;
    final f = File(files.first.path!);
    try {
      final bytes = await f.readAsBytes();
      // Equalizer APO configs are UTF-8 or ANSI; be lenient.
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!context.mounted) return;
      _applyImport(context, text, f.uri.pathSegments.last);
    } catch (e) {
      if (context.mounted) {
        _info(
          context,
          'Could not read the file',
          content: '$e',
          severity: InfoBarSeverity.error,
        );
      }
    }
  }

  Future<void> _paste(BuildContext context) async {
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 560),
        title: const Text('Paste Equalizer APO config'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste "Preamp:" and "Filter:" lines, e.g. from Equalizer '
              'APO\'s config.txt, Peace, or AutoEq\'s ParametricEQ.txt.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextBox(
              controller: ctl,
              maxLines: 12,
              minLines: 8,
              placeholder:
                  'Preamp: -6 dB\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 1.0',
            ),
          ],
        ),
        actions: [
          Button(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          FilledButton(
            child: const Text('Import'),
            onPressed: () => Navigator.pop(ctx, ctl.text),
          ),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty || !context.mounted) return;
    _applyImport(context, text, 'Pasted config');
  }

  Future<void> _export(BuildContext context, ParametricEqState p) async {
    final text = toEqualizerApo(p.preamp, p.bands);
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Export as Equalizer APO config',
      fileName: 'ViPER Parametric EQ.txt',
      bytes: utf8.encode(text),
      type: FileType.custom,
      allowedExtensions: ['txt'],
    );
    if (uri != null && context.mounted) _info(context, 'Exported.');
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ViperState>();
    final p = state.active.parametricEq;
    final peak = _peakDb(p);

    void edit(void Function(ParametricEqState p) fn) =>
        state.update((s) => fn(s.parametricEq));

    return EffectCard(
      title: 'Parametric EQ',
      description:
          'Filters you can place at any frequency, with any width. Ideal for '
          'headphone corrections (AutoEq "Load" puts the exact one here) and '
          'for importing Equalizer APO configs.',
      masterEnabled: state.masterEnabled,
      enabled: p.enable,
      onToggle: (v) => edit((p) => p.enable = v),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          if (p.source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                p.source,
                style: const TextStyle(fontSize: 12, color: Color(0xFF00E676)),
              ),
            ),
          SizedBox(
            height: 150,
            width: double.infinity,
            child: CustomPaint(painter: _CurvePainter(p.bands, p.preamp)),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: LabeledSlider(
                  label: 'Preamp',
                  value: p.preamp.clamp(-30, 10).toDouble(),
                  min: -30,
                  max: 10,
                  decimals: 1,
                  unit: ' dB',
                  onChanged: (v) => edit((p) => p.preamp = v),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message:
                    'Set the preamp so the loudest point of the curve is '
                    '0 dB (no clipping).',
                child: Button(
                  onPressed: p.bands.isEmpty
                      ? null
                      : () => edit(
                          (x) => x.preamp = double.parse(
                            (x.preamp - peak).toStringAsFixed(1),
                          ),
                        ),
                  child: const Text('Auto'),
                ),
              ),
            ],
          ),
          if (peak > 0.05)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'The curve goes up to +${peak.toStringAsFixed(1)} dB: loud '
                'music may clip. Lower the preamp (or press Auto).',
                style: const TextStyle(fontSize: 12, color: Color(0xFFFFAB40)),
              ),
            ),
          const SizedBox(height: 4),
          if (p.bands.isNotEmpty) _header(),
          for (var i = 0; i < p.bands.length; i++)
            _BandRow(
              key: ValueKey('peq-$i-${p.bands.length}'),
              index: i,
              band: p.bands[i],
              onChanged: (b) => edit((p) {
                p.bands[i] = b;
                p.source = p.source.isEmpty || p.source.endsWith('(edited)')
                    ? p.source
                    : '${p.source} (edited)';
              }),
              onDelete: () => edit((p) => p.bands.removeAt(i)),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Button(
                onPressed: p.bands.length >= ParametricEqState.capacity
                    ? null
                    : () => edit((p) => p.bands.add(PeqBand())),
                child: const Text('Add filter'),
              ),
              Button(
                onPressed: () => _importFile(context),
                child: const Text('Import Equalizer APO file...'),
              ),
              Button(
                onPressed: () => _paste(context),
                child: const Text('Paste config...'),
              ),
              Button(
                onPressed: p.bands.isEmpty ? null : () => _export(context, p),
                child: const Text('Export...'),
              ),
              Button(
                onPressed: p.bands.isEmpty && p.preamp == 0
                    ? null
                    : () => edit((p) {
                        p.bands = [];
                        p.preamp = 0;
                        p.source = '';
                      }),
                child: const Text('Clear'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static double _peakDb(ParametricEqState p) {
    if (p.bands.isEmpty) return p.preamp;
    var m = -999.0;
    for (var i = 0; i <= 200; i++) {
      final f = 20 * math.pow(1000, i / 200).toDouble();
      m = math.max(m, peqResponseDb(p.bands, p.preamp, f));
    }
    return m;
  }

  Widget _header() {
    const s = TextStyle(fontSize: 11, color: AppColors.subtitleText);
    return const Padding(
      padding: EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          SizedBox(width: 24, child: Text('#', style: s)),
          SizedBox(width: 120, child: Text('Type', style: s)),
          SizedBox(width: 8),
          Expanded(child: Text('Frequency (Hz)', style: s)),
          SizedBox(width: 8),
          Expanded(child: Text('Gain (dB)', style: s)),
          SizedBox(width: 8),
          Expanded(child: Text('Q', style: s)),
          SizedBox(width: 36),
        ],
      ),
    );
  }
}

class _BandRow extends StatelessWidget {
  final int index;
  final PeqBand band;
  final ValueChanged<PeqBand> onChanged;
  final VoidCallback onDelete;

  const _BandRow({
    super.key,
    required this.index,
    required this.band,
    required this.onChanged,
    required this.onDelete,
  });

  Widget _num(
    double value,
    double min,
    double max,
    int decimals,
    bool enabled,
    ValueChanged<double> set,
  ) {
    return NumberBox<double>(
      value: double.parse(value.toStringAsFixed(decimals)),
      min: min,
      max: max,
      smallChange: decimals == 0 ? 1 : 0.1,
      largeChange: decimals == 0 ? 10 : 1,
      precision: decimals,
      mode: SpinButtonPlacementMode.none,
      clearButton: false,
      onChanged: enabled
          ? (v) {
              if (v != null) set(v.clamp(min, max).toDouble());
            }
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasGain = PeqType.hasGain(band.type);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Text(
              '${index + 1}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.subtitleText,
              ),
            ),
          ),
          SizedBox(
            width: 120,
            child: ComboBox<int>(
              isExpanded: true,
              value: band.type,
              items: [
                for (final e in PeqType.names.entries)
                  ComboBoxItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (t) {
                if (t != null) onChanged(band.copy()..type = t);
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _num(
              band.freq,
              10,
              24000,
              0,
              true,
              (v) => onChanged(band.copy()..freq = v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _num(
              band.gain,
              -30,
              30,
              1,
              hasGain,
              (v) => onChanged(band.copy()..gain = v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _num(
              band.q,
              0.05,
              50,
              2,
              true,
              (v) => onChanged(band.copy()..q = v),
            ),
          ),
          SizedBox(
            width: 36,
            child: IconButton(
              icon: const Icon(FluentIcons.delete, size: 14),
              onPressed: onDelete,
            ),
          ),
        ],
      ),
    );
  }
}

/// Frequency response, 20 Hz - 20 kHz (log) by -15..+15 dB.
class _CurvePainter extends CustomPainter {
  final List<PeqBand> bands;
  final double preamp;

  _CurvePainter(List<PeqBand> b, this.preamp)
    : bands = [for (final x in b) x.copy()];

  @override
  void paint(Canvas canvas, Size size) {
    const range = 15.0;
    double y(double db) =>
        size.height / 2 - (db.clamp(-range, range) / range) * size.height / 2;
    double x(double f) => size.width * math.log(f / 20) / math.log(1000);

    final grid = Paint()
      ..color = AppColors.cardBorder
      ..strokeWidth = 1;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0x22000000),
    );
    for (final db in [-12.0, -6.0, 0.0, 6.0, 12.0]) {
      canvas.drawLine(
        Offset(0, y(db)),
        Offset(size.width, y(db)),
        grid..color = db == 0 ? const Color(0x66FFFFFF) : AppColors.cardBorder,
      );
    }
    final labelStyle = TextStyle(fontSize: 9, color: AppColors.subtitleText);
    for (final f in [
      50.0,
      100.0,
      200.0,
      500.0,
      1000.0,
      2000.0,
      5000.0,
      10000.0,
    ]) {
      final px = x(f);
      canvas.drawLine(
        Offset(px, 0),
        Offset(px, size.height),
        grid..color = AppColors.cardBorder,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: f >= 1000 ? '${(f / 1000).round()}k' : '${f.round()}',
          style: labelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(px + 2, size.height - tp.height - 1));
    }

    final path = Path();
    const n = 240;
    for (var i = 0; i <= n; i++) {
      final f = 20 * math.pow(1000, i / n).toDouble();
      final pt = Offset(x(f), y(peqResponseDb(bands, preamp, f)));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.preamp != preamp ||
      old.bands.length != bands.length ||
      [
        for (var i = 0; i < bands.length; i++)
          old.bands[i].type != bands[i].type ||
              old.bands[i].freq != bands[i].freq ||
              old.bands[i].gain != bands[i].gain ||
              old.bands[i].q != bands[i].q,
      ].any((c) => c);
}
