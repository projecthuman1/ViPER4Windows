import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/autoeq_service.dart';
import 'package:viper4windows/services/update_service.dart' show openUrl;
import 'package:viper4windows/theme/app_colors.dart';

/// "Headphone correction": search AutoEq and load a headphone's correction
/// curve into the 31-band equalizer.
class AutoEqCard extends StatefulWidget {
  const AutoEqCard({super.key});

  @override
  State<AutoEqCard> createState() => _AutoEqCardState();
}

class _AutoEqCardState extends State<AutoEqCard> {
  final _svc = AutoEqService.instance;
  final _query = TextEditingController();
  Timer? _debounce;
  List<AutoEqEntry> _results = [];
  bool _busy = false;
  String _error = '';
  String _applied = '';

  @override
  void initState() {
    super.initState();
    _applied = _svc.applied();
    // Suggest the connected headphones' name as a starting search.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final dev = context.read<ViperState>().currentDeviceName;
      final m = RegExp(r'\((.+)\)').firstMatch(dev);
      if (m != null && _query.text.isEmpty) _query.text = m.group(1)!;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final r = await _svc.search(_query.text);
      if (!mounted) return;
      setState(() => _results = r);
      if (r.isEmpty) _error = 'No headphones found. Try fewer words.';
    } catch (e) {
      _error = 'Could not load the headphone list from GitHub: $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Exact correction into the Parametric EQ (default).
  Future<void> _applyParametric(AutoEqEntry e) async {
    final state = context.read<ViperState>();
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final r = await _svc.parametricFor(e);
      state.update((s) {
        s.parametricEq.enable = true;
        s.parametricEq.preamp = r.preamp;
        s.parametricEq.bands = r.bands;
        s.parametricEq.source = 'AutoEq: ${e.name} (${e.source})';
      });
      _svc.rememberApplied(e);
      _applied = '${e.name} (${e.source})';
      final graphicOn = state.active.eq.enable;
      if (mounted) {
        displayInfoBar(
          context,
          duration: const Duration(seconds: 10),
          builder: (ctx, close) => InfoBar(
            title: Text(
              'Correction for ${e.name} loaded into the Parametric EQ.',
            ),
            content: Text(
              graphicOn
                  ? 'The graphic equalizer is also on. If it holds an older '
                        'correction, turn it off so it is not applied twice.'
                  : 'Use the A/B button to compare.',
            ),
            severity: InfoBarSeverity.success,
            action: graphicOn
                ? Button(
                    child: const Text('Turn graphic EQ off'),
                    onPressed: () {
                      state.update((s) => s.eq.enable = false);
                      close();
                    },
                  )
                : IconButton(
                    icon: const Icon(FluentIcons.clear),
                    onPressed: close,
                  ),
          ),
        );
      }
    } catch (err) {
      _error = 'Could not load the correction: $err';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Approximation on the 31-band graphic EQ (the 2.7 behaviour).
  Future<void> _apply(AutoEqEntry e) async {
    final state = context.read<ViperState>();
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final bands = await _svc.bandsFor(e);
      state.setEQBandCount(31);
      state.update((s) {
        s.eq.enable = true;
        s.eq.bands = List<double>.from(bands);
        s.eq.bandsMap[31] = List<double>.from(bands);
      });
      _svc.rememberApplied(e);
      _applied = '${e.name} (${e.source})';
      if (mounted) {
        displayInfoBar(
          context,
          builder: (ctx, close) => InfoBar(
            title: Text('Correction for ${e.name} loaded into the equalizer.'),
            content: const Text('Use the A/B button to compare.'),
            severity: InfoBarSeverity.success,
            action: IconButton(
              icon: const Icon(FluentIcons.clear),
              onPressed: close,
            ),
          ),
        );
      }
    } catch (err) {
      _error = 'Could not load the correction: $err';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Headphone correction (AutoEq)',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.enabledText,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Pick your headphones to load a measured correction that makes '
            'them sound neutral. Load puts the exact correction into the '
            'Parametric EQ below (it lowers the volume slightly so nothing '
            'distorts); 31-band approximates it on the graphic equalizer. '
            'Add bass or other effects on top as you like.',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          if (_applied.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Last loaded: $_applied',
              style: const TextStyle(fontSize: 12, color: Color(0xFF00E676)),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextBox(
                  controller: _query,
                  placeholder: 'Headphone model, e.g. HyperX Cloud III',
                  onSubmitted: (_) => _search(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _busy ? null : _search,
                child: const Text('Search'),
              ),
              if (_busy) ...[
                const SizedBox(width: 10),
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: ProgressRing(strokeWidth: 2),
                ),
              ],
            ],
          ),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_error, style: const TextStyle(color: Color(0xFFFFAB40))),
          ],
          if (_results.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final e in _results)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.name,
                              style: const TextStyle(fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          SizedBox(
                            width: 230,
                            child: Text(
                              e.source,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.subtitleText,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          FilledButton(
                            onPressed: _busy ? null : () => _applyParametric(e),
                            child: const Text('Load'),
                          ),
                          const SizedBox(width: 6),
                          Tooltip(
                            message:
                                'Approximate the correction on the 31-band '
                                'graphic EQ instead (less exact).',
                            child: Button(
                              onPressed: _busy ? null : () => _apply(e),
                              child: const Text('31-band'),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          GestureDetector(
            onTap: () => openUrl('https://github.com/jaakkopasanen/AutoEq'),
            child: const Text(
              'Data: AutoEq by Jaakko Pasanen (MIT license)',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.accent,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
