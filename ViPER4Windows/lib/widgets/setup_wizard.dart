import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/starter_presets.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/apo_registration_service.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/autoeq_card.dart';

final _log = AppLogger('Wizard');

/// Remembers whether the first-start wizard was shown
/// (%APPDATA%\ViPER4Windows\ui.json).
abstract final class FirstRun {
  static File get _file =>
      File('${Platform.environment['APPDATA'] ?? ''}\\ViPER4Windows\\ui.json');

  static Map<String, dynamic> _read() {
    try {
      return jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  static bool get done => _read()['wizardDone'] == true;

  static void markDone() {
    try {
      final j = _read()..['wizardDone'] = true;
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(jsonEncode(j));
    } catch (e) {
      _log.error('Could not save ui.json: $e');
    }
  }
}

/// What the wizard asks the shell to do when it closes.
enum WizardResult { finished, openVoice, openDriver }

/// Shows the wizard. Returns null when it was closed early.
Future<WizardResult?> showSetupWizard(BuildContext context) async {
  final r = await showDialog<WizardResult>(
    context: context,
    builder: (_) => const _SetupWizard(),
  );
  FirstRun.markDone();
  _log.info('Wizard closed: ${r?.name ?? 'skipped'}');
  return r;
}

class _SetupWizard extends StatefulWidget {
  const _SetupWizard();

  @override
  State<_SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends State<_SetupWizard> {
  static const _titles = [
    'Welcome',
    'Starting sound',
    'Headphones',
    'Microphone',
  ];

  final _apo = ApoRegistrationService();
  int _step = 0;
  List<ApoEndpointInfo>? _endpoints;
  bool _busy = false;
  String _message = '';
  String? _preset;

  @override
  void initState() {
    super.initState();
    _loadEndpoints();
  }

  Future<void> _loadEndpoints() async {
    try {
      final e = await _apo.listRenderEndpoints();
      if (mounted) setState(() => _endpoints = e);
    } catch (e) {
      _log.error('Endpoints: $e');
      if (mounted) setState(() => _endpoints = []);
    }
  }

  Future<void> _installAll() async {
    setState(() {
      _busy = true;
      _message = '';
    });
    bool ok;
    try {
      ok = await _apo.registerOnAllEndpoints();
    } catch (e) {
      ok = false;
      _log.error('Install: $e');
    }
    await _loadEndpoints();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = ok
          ? 'Done. ViPER is on all your outputs.'
          : 'That did not work. Try again from the Driver Status page.';
    });
  }

  void _next() {
    if (_step == 1 && _preset != null) {
      context.read<ViperState>().applyNamedPreset(_preset!);
    }
    if (_step < _titles.length - 1) {
      setState(() {
        _step++;
        _message = '';
      });
    } else {
      Navigator.pop(context, WizardResult.finished);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ContentDialog(
      constraints: const BoxConstraints(maxWidth: 760, maxHeight: 640),
      title: Row(
        children: [
          Text('Set up ViPER4Windows · ${_titles[_step]}'),
          const Spacer(),
          Text(
            'Step ${_step + 1} of ${_titles.length}',
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ],
      ),
      content: SizedBox(
        height: 420,
        child: SingleChildScrollView(child: _body()),
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Skip setup'),
        ),
        if (_step > 0)
          Button(
            onPressed: () => setState(() => _step--),
            child: const Text('Back'),
          ),
        FilledButton(
          onPressed: _busy ? null : _next,
          child: Text(_step == _titles.length - 1 ? 'Finish' : 'Next'),
        ),
      ],
    );
  }

  Widget _body() => switch (_step) {
    0 => _welcome(),
    1 => _presets(),
    2 => _headphones(),
    _ => _mic(),
  };

  static const _p = TextStyle(fontSize: 13, height: 1.4);

  Widget _welcome() {
    final eps = _endpoints;
    final missing = eps?.where((e) => !e.registered).toList() ?? [];
    final blocked = eps?.where((e) => e.enhancementsOff).toList() ?? [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'This takes about a minute. Every step can be skipped, and you can '
          'run it again later from Shortcuts & Backups.',
          style: _p,
        ),
        const SizedBox(height: 16),
        const Text(
          'ViPER on your outputs',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        if (eps == null)
          const ProgressBar()
        else ...[
          for (final e in eps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(
                    e.registered ? FluentIcons.check_mark : FluentIcons.warning,
                    size: 12,
                    color: e.registered
                        ? const Color(0xFF00E676)
                        : const Color(0xFFFFAB40),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(e.name, overflow: TextOverflow.ellipsis),
                  ),
                  Text(
                    e.registered ? 'Installed' : 'Not installed',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.subtitleText,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          if (missing.isNotEmpty)
            Row(
              children: [
                FilledButton(
                  onPressed: _busy ? null : _installAll,
                  child: const Text('Install on all outputs'),
                ),
                const SizedBox(width: 10),
                if (_busy)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: ProgressRing(strokeWidth: 2),
                  ),
              ],
            )
          else if (eps.isNotEmpty)
            const Text(
              'ViPER is installed on all your outputs.',
              style: TextStyle(color: Color(0xFF00E676)),
            ),
          if (blocked.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Windows "Audio enhancements" is off for '
              '${blocked.map((e) => e.name).join(', ')}, which blocks ViPER '
              'there. Turn it on in Windows Sound settings for that output.',
              style: const TextStyle(fontSize: 12, color: Color(0xFFFFAB40)),
            ),
          ],
          if (_message.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_message, style: const TextStyle(fontSize: 12)),
          ],
        ],
      ],
    );
  }

  Widget _presets() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Pick a sound to start from. You can change anything later, and '
          'switch presets on the Presets page or with a shortcut.',
          style: _p,
        ),
        const SizedBox(height: 12),
        RadioGroup<String>(
          groupValue: _preset,
          onChanged: (v) => setState(() => _preset = v),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final p in starterPresets)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: RadioButton<String>(
                    value: p.name,
                    content: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          p.description,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.subtitleText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_preset == null)
          const Text(
            'Nothing selected: your current settings stay as they are.',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
      ],
    );
  }

  Widget _headphones() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Using headphones? Find yours and press Load: ViPER then corrects '
          'them to a neutral sound (measurements from AutoEq). Using '
          'speakers, or your model is not listed? Just press Next.',
          style: _p,
        ),
        SizedBox(height: 8),
        AutoEqCard(),
      ],
    );
  }

  Widget _mic() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'ViPER can also clean up your microphone: noise suppression, a '
          'noise gate, a voice EQ and a compressor, for every app that uses '
          'the mic (Discord, games, calls).',
          style: _p,
        ),
        const SizedBox(height: 8),
        const Text(
          'This is optional. It needs a one-time "Set up" on the Voice page, '
          'which asks for administrator rights.',
          style: _p,
        ),
        const SizedBox(height: 16),
        Button(
          onPressed: () => Navigator.pop(context, WizardResult.openVoice),
          child: const Text('Open the Voice page'),
        ),
        const SizedBox(height: 24),
        const Text(
          'Press Finish to start listening.',
          style: TextStyle(color: AppColors.subtitleText),
        ),
      ],
    );
  }
}
