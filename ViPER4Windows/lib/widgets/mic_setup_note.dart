import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// "The ViPER Mic driver is not set up" with a button that sets it up
/// right here, and one that opens the Voice page. Shown by the pages that
/// play into the microphone (text to speech, soundboard).
class MicSetupNote extends StatefulWidget {
  const MicSetupNote({
    super.key,
    this.what = 'the speech',
    this.doneMessage = 'Text to speech now goes into your microphone.',
  });

  /// What others won't hear until it is set up ("the speech").
  final String what;

  /// The first sentence of the "Mic is set up" message.
  final String doneMessage;

  @override
  State<MicSetupNote> createState() => _MicSetupNoteState();
}

class _MicSetupNoteState extends State<MicSetupNote> {
  final _mixer = MixerService.instance;
  String? _setupError;

  Future<void> _setUpMic() async {
    setState(() => _setupError = null);
    final err = await _mixer.installMicMix();
    if (!mounted) return;
    setState(() => _setupError = err);
    if (err == null) {
      displayInfoBar(
        context,
        builder: (ctx, close) => InfoBar(
          title: const Text('Mic is set up'),
          content: Text(
            '${widget.doneMessage} Apps that already had the mic open '
            '(Discord...) may need to rejoin the call.',
          ),
          severity: InfoBarSeverity.success,
          action: IconButton(
            icon: const Icon(FluentIcons.clear),
            onPressed: close,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _mixer,
      builder: (context, _) {
        final mic = _mixer.selectedMic;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: AppColors.cardGradient,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(FluentIcons.warning, color: Color(0xFFFFAB40)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      mic == null
                          ? 'No microphone found. Plug one in so others '
                                'hear ${widget.what}.'
                          : 'The ViPER Mic driver is not set up on '
                                '"${mic.name}" yet, so others will not hear '
                                '${widget.what}. Set it up once (takes a few '
                                'seconds, no restart).',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_mixer.micBusy)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: ProgressRing(strokeWidth: 2.5),
                    )
                  else
                    FilledButton(
                      onPressed: mic == null ? null : _setUpMic,
                      child: const Text('Set up mic'),
                    ),
                  const SizedBox(width: 8),
                  Button(
                    onPressed: () => openPageHook?.call(PageIndex.voice),
                    child: const Text('Open Voice'),
                  ),
                ],
              ),
              if (_setupError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 30),
                  child: Text(
                    'Setup failed: $_setupError',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFFF5252),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
