import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/apo_registration_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

class _Check {
  final String title;
  final bool ok;
  final String detail;
  final String? fixLabel;
  final Future<void> Function()? fix;
  final bool info; // neutral (not a problem by itself)

  const _Check(
    this.title,
    this.ok,
    this.detail, {
    this.fixLabel,
    this.fix,
    this.info = false,
  });
}

/// "Why is there no sound / no effect?": checks the usual causes and offers
/// a one-click fix for each.
class SoundCheckCard extends StatefulWidget {
  const SoundCheckCard({super.key});

  @override
  State<SoundCheckCard> createState() => _SoundCheckCardState();
}

class _SoundCheckCardState extends State<SoundCheckCard> {
  final _reg = ApoRegistrationService();
  List<_Check>? _results;
  bool _busy = false;

  static String _bare(String id) {
    final m = RegExp(r'\{?([0-9a-fA-F-]{36})\}?$').firstMatch(id);
    return (m?.group(1) ?? id).toLowerCase();
  }

  /// Listens to the meters for ~2 s: is any sound reaching ViPER?
  Future<double> _listen(ViperState s) async {
    var peak = 0.0;
    for (var i = 0; i < 20; i++) {
      final m = s.readMeters();
      if (m.fresh && m.inPeak > peak) peak = m.inPeak;
      await Future.delayed(const Duration(milliseconds: 100));
    }
    return peak;
  }

  Future<void> _run() async {
    final s = context.read<ViperState>();
    setState(() => _busy = true);
    final out = <_Check>[];

    // 1. Effects switch
    out.add(
      _Check(
        'Effects are switched on',
        s.masterEnabled,
        s.masterEnabled
            ? 'The master switch is on.'
            : 'The master switch (top right) is off, so ViPER passes the sound '
                  'through unchanged.',
        fixLabel: 'Turn on',
        fix: () async => s.masterEnabled = true,
      ),
    );

    // 2. Driver installed + readable (antivirus)
    final dll = ViperState.apoDllPath();
    var readable = false;
    if (dll.isNotEmpty) {
      try {
        File(dll).openSync().closeSync();
        readable = true;
      } catch (_) {}
    }
    out.add(
      _Check(
        'Audio driver is installed',
        dll.isNotEmpty && readable,
        dll.isEmpty
            ? 'The ViPER audio driver is not registered. Reinstall '
                  'ViPER4Windows.'
            : readable
            ? 'Found: ${dll.split('\\').last}'
            : 'Windows can\'t open the driver file. An antivirus may be '
                  'blocking it: allow ViPER4Windows in your antivirus, then '
                  'reinstall.',
      ),
    );

    // 3./4. Current output set up, enhancements on
    final eps = await _reg.listRenderEndpoints();
    final cur = _bare(s.currentDeviceId);
    ApoEndpointInfo? ep;
    for (final e in eps) {
      if (_bare(e.id) == cur) ep = e;
    }
    final devName = s.currentDeviceName.isEmpty
        ? 'your output'
        : s.currentDeviceName;
    Future<void> repair() async {
      if (ep != null) await _reg.repairEndpoint(ep.id);
    }

    out.add(
      _Check(
        'ViPER is set up on $devName',
        ep != null && ep.registered,
        ep == null
            ? 'Could not find this output in Windows.'
            : ep.registered
            ? 'ViPER is attached to this output.'
            : 'ViPER is not attached to this output (e.g. a new device, or '
                  'a Windows/driver update removed it).',
        fixLabel: 'Repair this output',
        fix: ep == null ? null : repair,
      ),
    );
    if (ep != null) {
      out.add(
        _Check(
          'Windows audio enhancements are on',
          !ep.enhancementsOff,
          ep.enhancementsOff
              ? '"Audio enhancements" is set to Off for this output in '
                    'Windows sound settings, which turns ViPER off too.'
              : 'Enhancements are allowed for this output.',
          fixLabel: 'Repair this output',
          fix: repair,
        ),
      );
    }

    // 5. Driver loaded by Windows Audio, same version as the app
    final loaded = s.apoVersion.isNotEmpty;
    final sameVersion = s.apoVersion.startsWith(kAppVersion);
    out.add(
      _Check(
        'Windows Audio has loaded the driver',
        loaded && sameVersion,
        !loaded
            ? 'The driver has not started yet. Restarting Windows Audio '
                  'usually fixes this.'
            : sameVersion
            ? 'Running version ${s.apoVersion}.'
            : 'An older driver (${s.apoVersion}) is still running. Restart '
                  'Windows Audio to load $kAppVersion.',
        fixLabel: 'Restart audio',
        fix: repair,
      ),
    );

    // 6. Sound reaching ViPER
    setState(() => _results = List.of(out));
    final peak = await _listen(s);
    out.add(
      _Check(
        'Sound is reaching ViPER',
        peak > 0.0003,
        peak > 0.0003
            ? 'ViPER is receiving audio on this output.'
            : 'No sound arrived in the last 2 seconds. Play something and '
                  'check again. If it still says this while you hear sound: '
                  'the app may play to another output, or use "exclusive '
                  'mode" (turn it off in Windows sound settings > device > '
                  'Advanced).',
        info: true,
      ),
    );

    // 7. Volume
    final vol = s.active.out.volume;
    out.add(
      _Check(
        'Output volume is reasonable',
        vol >= 20,
        vol >= 20
            ? 'ViPER output volume: $vol%.'
            : 'ViPER\'s output volume is very low ($vol%).',
        fixLabel: 'Set to 100%',
        fix: () async => s.update((m) => m.out.volume = 100),
      ),
    );

    if (!mounted) return;
    setState(() {
      _results = out;
      _busy = false;
    });
  }

  Widget _row(_Check c) {
    final color = c.ok
        ? const Color(0xFF00E676)
        : c.info
        ? const Color(0xFF64B5F6)
        : const Color(0xFFFFAB40);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            c.ok
                ? FluentIcons.completed_solid
                : c.info
                ? FluentIcons.info_solid
                : FluentIcons.warning,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.title, style: const TextStyle(fontSize: 13)),
                Text(
                  c.detail,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.subtitleText,
                  ),
                ),
              ],
            ),
          ),
          if (!c.ok && c.fix != null)
            Button(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      await c.fix!();
                      await Future.delayed(const Duration(seconds: 3));
                      if (mounted) await _run();
                    },
              child: Text(c.fixLabel ?? 'Fix'),
            ),
        ],
      ),
    );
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
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Why is there no sound / no effect?',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.enabledText,
                  ),
                ),
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: ProgressRing(strokeWidth: 2),
                  ),
                ),
              FilledButton(
                onPressed: _busy ? null : _run,
                child: Text(_results == null ? 'Run check' : 'Check again'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Checks the usual causes and offers a fix for each. Play some '
            'audio while it runs.',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          if (_results != null) ...[
            const SizedBox(height: 8),
            for (final c in _results!) _row(c),
          ],
        ],
      ),
    );
  }
}
