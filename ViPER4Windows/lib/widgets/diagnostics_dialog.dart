import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/diagnostics_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// Builds the diagnostics report, shows it in full, and only then lets the
/// user copy or save it.
Future<void> showDiagnosticsDialog(BuildContext context) async {
  final state = context.read<ViperState>();
  final report = await DiagnosticsService().build(state);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => _DiagnosticsDialog(report: report),
  );
}

class _DiagnosticsDialog extends StatefulWidget {
  const _DiagnosticsDialog({required this.report});
  final String report;

  @override
  State<_DiagnosticsDialog> createState() => _DiagnosticsDialogState();
}

class _DiagnosticsDialogState extends State<_DiagnosticsDialog> {
  late final _ctl = TextEditingController(text: widget.report);
  String _status = '';

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  String get _fileName {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'ViPER4Windows-diagnostics-${n.year}${two(n.month)}${two(n.day)}'
        '-${two(n.hour)}${two(n.minute)}.txt';
  }

  Future<void> _save() async {
    final path = await FilePicker.saveFile(
      dialogTitle: 'Save diagnostics report',
      fileName: _fileName,
      bytes: utf8.encode(widget.report),
      type: FileType.custom,
      allowedExtensions: ['txt'],
    );
    if (path != null && mounted) setState(() => _status = 'Saved.');
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.report));
    if (mounted) setState(() => _status = 'Copied to the clipboard.');
  }

  @override
  Widget build(BuildContext context) {
    return ContentDialog(
      constraints: const BoxConstraints(maxWidth: 900, maxHeight: 700),
      title: const Text('Diagnostics report'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This is everything the report contains. Your Windows user '
            'name, PC name and e-mail addresses were replaced with <user>, '
            '<pc> and <email>. Nothing is sent anywhere: save it and attach '
            'it to a GitHub issue yourself.',
            style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 440,
            child: TextBox(
              controller: _ctl,
              readOnly: true,
              maxLines: null,
              expands: true,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 11),
            ),
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(_status, style: const TextStyle(color: Color(0xFF00E676))),
          ],
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        Button(onPressed: _copy, child: const Text('Copy')),
        FilledButton(onPressed: _save, child: const Text('Save...')),
      ],
    );
  }
}
