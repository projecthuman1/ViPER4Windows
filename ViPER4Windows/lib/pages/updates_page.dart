import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/services/update_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// Version info, update check / download / install, and useful links.
class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key});

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  final _up = UpdateService.instance;

  @override
  void initState() {
    super.initState();
    _up.addListener(_changed);
  }

  @override
  void dispose() {
    _up.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _card({required Widget child}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      gradient: AppColors.cardGradient,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: child,
  );

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

  Widget _statusLine() {
    final rel = _up.latest;
    switch (_up.phase) {
      case UpdatePhase.idle:
        return const Text(
          'Not checked yet.',
          style: TextStyle(color: AppColors.subtitleText),
        );
      case UpdatePhase.checking:
        return const Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: ProgressRing(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('Checking GitHub…'),
          ],
        );
      case UpdatePhase.upToDate:
        return Text(
          'You have the latest version (newest release: ${rel?.tag ?? '?'}).',
          style: const TextStyle(color: Color(0xFF00E676)),
        );
      case UpdatePhase.available:
        return Text(
          'Version ${rel!.version} is available'
          '${rel.setupSize > 0 ? ' (${_mb(rel.setupSize)})' : ''}.',
          style: const TextStyle(
            color: Color(0xFFFFAB40),
            fontWeight: FontWeight.w600,
          ),
        );
      case UpdatePhase.downloading:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Downloading ${rel?.version ?? ''}… ${(_up.progress * 100).round()}%',
            ),
            const SizedBox(height: 6),
            SizedBox(width: 360, child: ProgressBar(value: _up.progress * 100)),
          ],
        );
      case UpdatePhase.ready:
        return Text(
          'Version ${rel?.version ?? ''} is downloaded and ready to install.',
          style: const TextStyle(color: Color(0xFF00E676)),
        );
      case UpdatePhase.error:
        return Text(
          _up.error,
          style: const TextStyle(color: Color(0xFFCF6679)),
        );
    }
  }

  Future<void> _install() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Install update?'),
        content: const Text(
          'ViPER4Windows saves your settings and closes, then the installer '
          'asks for administrator rights and installs the new version. Sound '
          'stops for a few seconds while Windows Audio restarts; no reboot is '
          'needed. The app opens again when it\'s done. Your settings, presets '
          'and mixer setup are kept.',
        ),
        actions: [
          Button(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          FilledButton(
            child: const Text('Install'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok == true) await _up.install();
  }

  @override
  Widget build(BuildContext context) {
    final rel = _up.latest;
    final busy =
        _up.phase == UpdatePhase.checking ||
        _up.phase == UpdatePhase.downloading;
    return ScaffoldPage.scrollable(
      padding: const EdgeInsets.all(20),
      children: [
        const PageTitle(
          'Updates',
          icon: 'cloud',
          help: 'Get the newest version with one click.',
        ),
        const SizedBox(height: 16),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const CardTitle(
                'ViPER4Windows – Projecthuman1 Edition',
                icon: 'cloud',
              ),
              const SizedBox(height: 4),
              const Text(
                'Installed version: $kAppVersion',
                style: TextStyle(color: AppColors.subtitleText),
              ),
              const SizedBox(height: 14),
              _statusLine(),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Button(
                    onPressed: busy ? null : _up.check,
                    child: const Text('Check for updates'),
                  ),
                  if (_up.phase == UpdatePhase.available)
                    FilledButton(
                      onPressed: _up.download,
                      child: const Text('Download update'),
                    ),
                  if (_up.phase == UpdatePhase.ready)
                    FilledButton(
                      onPressed: _install,
                      child: const Text('Install and restart'),
                    ),
                  if (_up.phase == UpdatePhase.error && rel != null)
                    Button(
                      onPressed: _up.download,
                      child: const Text('Retry download'),
                    ),
                  if (rel != null)
                    Button(
                      onPressed: () => openUrl(rel.pageUrl),
                      child: const Text('Release page'),
                    ),
                  if (_up.phase == UpdatePhase.available &&
                      _up.skippedVersion != rel!.version)
                    Button(
                      onPressed: () => _up.skip(rel.version),
                      child: const Text('Skip this version'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  ToggleSwitch(
                    checked: _up.autoCheck,
                    onChanged: _up.setAutoCheck,
                  ),
                  const SizedBox(width: 10),
                  const Text('Check for updates when the app starts'),
                ],
              ),
            ],
          ),
        ),
        if (rel != null &&
            rel.notes.isNotEmpty &&
            (_up.phase == UpdatePhase.available ||
                _up.phase == UpdatePhase.downloading ||
                _up.phase == UpdatePhase.ready)) ...[
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'What\'s new in ${rel.name}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  rel.notes.replaceAll('**', '').replaceAll('\r', ''),
                  style: const TextStyle(fontSize: 12, height: 1.4),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const CardTitle('Links', icon: 'planet'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Button(
                    onPressed: () => openUrl(kReleasesUrl),
                    child: const Text('All releases'),
                  ),
                  Button(
                    onPressed: () => openUrl(
                      '$kRepoUrl/blob/win11-fix-mixer-remaster/docs/STREAMING.md',
                    ),
                    child: const Text('Streaming / Discord guide'),
                  ),
                  Button(
                    onPressed: () => openUrl(kVbCableUrl),
                    child: const Text('Get VB-CABLE (vb-audio.com)'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
