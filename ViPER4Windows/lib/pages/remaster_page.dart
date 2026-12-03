import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/theme/app_colors.dart';

final _log = AppLogger('Remaster');

/// Offline processing of an audio file with the current ViPER settings.
/// Runs v4w-render.exe (ViPER DSP + bundled ffmpeg) next to the app.
class RemasterPage extends StatefulWidget {
  const RemasterPage({super.key});

  @override
  State<RemasterPage> createState() => _RemasterPageState();
}

class _Format {
  final String id;
  final String label;
  const _Format(this.id, this.label);
}

const _formats = [
  _Format('wav', 'WAV (24-bit, lossless)'),
  _Format('mp3', 'MP3'),
  _Format('ogg', 'OGG Vorbis'),
];
const _mp3Bitrates = ['128k', '192k', '256k', '320k'];
const _oggQualities = {
  '5': '~160 kbps',
  '6': '~192 kbps',
  '8': '~256 kbps',
  '10': '~500 kbps',
};

class _RemasterPageState extends State<RemasterPage> {
  String? _input;
  String _format = 'wav';
  String _bitrate = '320k';
  String _quality = '8';
  final _outController = TextEditingController();

  Process? _proc;
  double _progress = 0;
  String? _message;
  bool _error = false;
  String? _lastOutput;

  String get _appDir => File(Platform.resolvedExecutable).parent.path;
  String get _renderExe => '$_appDir\\v4w-render.exe';

  @override
  void dispose() {
    _proc?.kill();
    _outController.dispose();
    super.dispose();
  }

  void _updateOutPath() {
    final input = _input;
    if (input == null) return;
    final dot = input.lastIndexOf('.');
    final slash = input.lastIndexOf('\\');
    final base = dot > slash ? input.substring(0, dot) : input;
    _outController.text = '$base (ViPER).$_format';
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Choose an audio file',
      type: FileType.custom,
      allowedExtensions: const [
        'wav',
        'mp3',
        'flac',
        'ogg',
        'opus',
        'm4a',
        'aac',
        'wma',
        'aiff',
        'aif',
        'alac',
        'ape',
        'wv',
        'mka',
        'mp4',
        'mkv',
        'webm',
      ],
    );
    final path = files.isNotEmpty ? files.first.path : null;
    if (path == null) return;
    setState(() {
      _input = path;
      _message = null;
      _lastOutput = null;
      _updateOutPath();
    });
  }

  Future<void> _start() async {
    final input = _input;
    var output = _outController.text.trim();
    if (input == null || output.isEmpty) return;
    if (!output.toLowerCase().endsWith('.$_format')) {
      output = '$output.$_format';
      _outController.text = output;
    }
    if (output.toLowerCase() == input.toLowerCase()) {
      setState(() {
        _error = true;
        _message = 'The output file must be different from the input file.';
      });
      return;
    }
    if (!File(_renderExe).existsSync()) {
      setState(() {
        _error = true;
        _message =
            'v4w-render.exe is missing from $_appDir. Reinstall ViPER4Windows.';
      });
      return;
    }

    setState(() {
      _progress = 0;
      _error = false;
      _message = 'Processing…';
      _lastOutput = null;
    });

    final args = [
      '--in',
      input,
      '--out',
      output,
      '--format',
      _format,
      '--bitrate',
      _bitrate,
      '--quality',
      _quality,
    ];
    _log.info('Render: $args');
    try {
      final p = await Process.start(
        _renderExe,
        args,
        workingDirectory: _appDir,
      );
      _proc = p;
      String? errorLine;
      String? warning;
      p.stderr.transform(utf8.decoder).listen((s) => _log.warning(s.trim()));
      await p.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach((line) {
            if (line.startsWith('progress ')) {
              final v = double.tryParse(line.substring(9));
              if (v != null && mounted) setState(() => _progress = v);
            } else if (line.startsWith('error ')) {
              errorLine = line.substring(6);
            } else if (line.startsWith('warning ')) {
              warning = line.substring(8);
            }
          });
      final code = await p.exitCode;
      _proc = null;
      if (!mounted) return;
      setState(() {
        if (code == 0) {
          _error = false;
          _progress = 1;
          _lastOutput = output;
          _message =
              'Saved ${output.split('\\').last}'
              '${warning != null ? ' ($warning)' : ''}';
        } else {
          _error = true;
          _message = errorLine ?? 'Processing stopped (exit code $code).';
        }
      });
    } catch (e) {
      _proc = null;
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = 'Could not start the renderer: $e';
      });
    }
  }

  void _cancel() {
    _proc?.kill();
    _proc = null;
    setState(() {
      _error = true;
      _message = 'Cancelled.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final busy = _proc != null;
    return ScaffoldPage.scrollable(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Remaster File',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppColors.accent,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Runs an audio file through your current ViPER settings (EQ, bass, '
          'clarity, surround, DDC, convolver, limiter…) and saves the result. '
          'Output is 48 kHz stereo.',
          style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
        const SizedBox(height: 16),
        _card([
          _label('Input file'),
          Row(
            children: [
              Expanded(
                child: Text(
                  _input ?? 'No file selected',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: _input == null
                        ? AppColors.disabledText
                        : AppColors.enabledText,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Button(
                onPressed: busy ? null : _pick,
                child: const Text('Browse…'),
              ),
            ],
          ),
        ]),
        _card([
          _label('Output format'),
          Row(
            children: [
              SizedBox(
                width: 220,
                child: ComboBox<String>(
                  isExpanded: true,
                  value: _format,
                  items: [
                    for (final f in _formats)
                      ComboBoxItem(value: f.id, child: Text(f.label)),
                  ],
                  onChanged: busy
                      ? null
                      : (v) => setState(() {
                          _format = v ?? 'wav';
                          _updateOutPath();
                        }),
                ),
              ),
              const SizedBox(width: 12),
              if (_format == 'mp3')
                SizedBox(
                  width: 140,
                  child: ComboBox<String>(
                    isExpanded: true,
                    value: _bitrate,
                    items: [
                      for (final b in _mp3Bitrates)
                        ComboBoxItem(
                          value: b,
                          child: Text('${b.replaceAll('k', '')} kbps'),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (v) => setState(() => _bitrate = v ?? '320k'),
                  ),
                ),
              if (_format == 'ogg')
                SizedBox(
                  width: 180,
                  child: ComboBox<String>(
                    isExpanded: true,
                    value: _quality,
                    items: [
                      for (final e in _oggQualities.entries)
                        ComboBoxItem(
                          value: e.key,
                          child: Text('Quality ${e.key} (${e.value})'),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (v) => setState(() => _quality = v ?? '8'),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _label('Save as'),
          TextBox(
            controller: _outController,
            enabled: !busy,
            placeholder: 'Choose an input file first',
          ),
        ]),
        const SizedBox(height: 4),
        Row(
          children: [
            if (!busy)
              FilledButton(
                onPressed: _input == null ? null : _start,
                child: const Text('Remaster'),
              )
            else
              Button(onPressed: _cancel, child: const Text('Cancel')),
            const SizedBox(width: 16),
            if (busy || _progress > 0)
              Expanded(child: ProgressBar(value: _progress * 100)),
            if (busy || _progress > 0) const SizedBox(width: 10),
            if (busy || _progress > 0)
              Text(
                '${(_progress * 100).round()}%',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.subtitleText,
                ),
              ),
          ],
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Icon(
                  _error ? FluentIcons.error_badge : FluentIcons.completed,
                  size: 14,
                  color: _error
                      ? const Color(0xFFCF6679)
                      : const Color(0xFF00E676),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _message!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.enabledText,
                    ),
                  ),
                ),
                if (_lastOutput != null)
                  HyperlinkButton(
                    onPressed: () =>
                        Process.run('explorer.exe', ['/select,', _lastOutput!]),
                    child: const Text('Show in folder'),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _label(String s) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      s,
      style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
    ),
  );

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.cardBackground,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
}
