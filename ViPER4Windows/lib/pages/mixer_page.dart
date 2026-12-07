import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/update_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// Sonar-style mixer: drag apps that are playing sound into a channel; each
/// channel sends its apps to an output device with its own volume.
class MixerPage extends StatefulWidget {
  const MixerPage({super.key});

  @override
  State<MixerPage> createState() => _MixerPageState();
}

class _ChannelStyle {
  final IconData icon;
  final Color color;
  const _ChannelStyle(this.icon, this.color);
}

const _styles = {
  'game': _ChannelStyle(FluentIcons.game, Color(0xFF00E676)),
  'chat': _ChannelStyle(FluentIcons.chat, Color(0xFF40C4FF)),
  'media': _ChannelStyle(FluentIcons.music_note, Color(0xFFFFAB40)),
  'aux': _ChannelStyle(FluentIcons.plug_connected, Color(0xFFBB86FC)),
};
const _defaultStyle = _ChannelStyle(FluentIcons.speakers, Color(0xFF9E9E9E));

class _MixerPageState extends State<MixerPage> {
  final _mixer = MixerService.instance;

  @override
  void initState() {
    super.initState();
    _mixer.addListener(_onChange);
    _mixer.refresh();
  }

  @override
  void dispose() {
    _mixer.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final columns = <Widget>[
      _column(null),
      for (final id in MixerService.channelIds) _column(id),
      _micColumn(),
    ];
    return ScaffoldPage(
      padding: const EdgeInsets.all(20),
      content: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Mixer',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppColors.accent,
                  ),
                ),
                const Spacer(),
                Text(
                  _mixer.enabled ? 'Routing on' : 'Routing off',
                  style: TextStyle(
                    fontSize: 12,
                    color: _mixer.enabled
                        ? AppColors.accent
                        : AppColors.disabledText,
                  ),
                ),
                const SizedBox(width: 8),
                ToggleSwitch(
                  checked: _mixer.enabled,
                  onChanged: (v) => _mixer.setEnabled(v),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Drag an app that is playing sound into a channel. Each channel sends its '
              'apps to the chosen output device with its own volume. ViPER effects apply '
              'on every device where ViPER is registered.',
              style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
            ),
            const SizedBox(height: 10),
            _streamBar(),
            const SizedBox(height: 8),
            _micBar(),
            if (_mixer.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _mixer.lastError!,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFFCF6679),
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < columns.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(child: columns[i]),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _column(String? channelId) {
    final ch = channelId == null ? null : _mixer.channels[channelId]!;
    final style = channelId == null ? _defaultStyle : _styles[channelId]!;
    final apps = _mixer.apps
        .where((a) => _mixer.assignments[a.exe] == channelId)
        .toList();

    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => _mixer.assignments[d.data] != channelId,
      onAcceptWithDetails: (d) => _mixer.assign(d.data, channelId),
      builder: (context, candidate, rejected) {
        final hovering = candidate.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: hovering
                ? style.color.withValues(alpha: 0.12)
                : AppColors.cardBackground,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hovering ? style.color : AppColors.cardBorder,
              width: hovering ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: style.color, width: 3)),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(10),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(style.icon, size: 16, color: style.color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        ch?.name ?? 'Default',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.enabledText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: ch == null
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Apps here use the Windows default output.',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.disabledText,
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ComboBox<String>(
                            isExpanded: true,
                            value: ch.deviceId ?? '',
                            items: [
                              const ComboBoxItem(
                                value: '',
                                child: Text(
                                  'System default',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              for (final d in _mixer.devices)
                                ComboBoxItem(
                                  value: d.id,
                                  child: Text(
                                    d.name,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              if (ch.deviceId != null &&
                                  !_mixer.devices.any(
                                    (d) => d.id == ch.deviceId,
                                  ))
                                ComboBoxItem(
                                  value: ch.deviceId!,
                                  child: const Text(
                                    'Disconnected device',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                            onChanged: (v) => _mixer.setChannelDevice(
                              ch.id,
                              (v == null || v.isEmpty) ? null : v,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Tooltip(
                                message: ch.muted
                                    ? 'Unmute for me'
                                    : 'Mute for me (the stream keeps playing when LIVE)',
                                child: IconButton(
                                  icon: Icon(
                                    ch.muted
                                        ? FluentIcons.volume_disabled
                                        : FluentIcons.headset,
                                    size: 13,
                                    color: ch.muted
                                        ? const Color(0xFFCF6679)
                                        : AppColors.subtitleText,
                                  ),
                                  onPressed: () =>
                                      _mixer.setChannelMuted(ch.id, !ch.muted),
                                ),
                              ),
                              const SizedBox(
                                width: 44,
                                child: Text(
                                  'You',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.subtitleText,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Slider(
                                  value: ch.volume * 100,
                                  max: 100,
                                  label: 'You ${(ch.volume * 100).round()}%',
                                  onChanged: (v) =>
                                      _mixer.setChannelVolume(ch.id, v / 100),
                                ),
                              ),
                              SizedBox(
                                width: 34,
                                child: Text(
                                  ch.muted
                                      ? 'Off'
                                      : '${(ch.volume * 100).round()}%',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.subtitleText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          _streamControls(ch),
                        ],
                      ),
              ),
              const Divider(),
              Expanded(
                child: apps.isEmpty
                    ? Center(
                        child: Text(
                          hovering ? 'Drop here' : 'Drag apps here',
                          style: TextStyle(
                            fontSize: 11,
                            color: hovering
                                ? style.color
                                : AppColors.disabledText,
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.all(8),
                        children: [
                          for (final a in apps) _appChip(a, style.color),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  static const _liveColor = Color(0xFFFF5252);

  List<ComboBoxItem<String>> _deviceItems(String noneLabel, String? current) {
    final virt = _mixer.virtualDevices;
    final others = _mixer.devices.where((d) => !virt.contains(d)).toList();
    return [
      ComboBoxItem(
        value: '',
        child: Text(noneLabel, style: const TextStyle(fontSize: 12)),
      ),
      for (final d in [...virt, ...others])
        ComboBoxItem(
          value: d.id,
          child: Text(
            virt.contains(d) ? '${d.name}  (virtual)' : d.name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      if (current != null && !_mixer.devices.any((d) => d.id == current))
        ComboBoxItem(
          value: current,
          child: const Text(
            'Disconnected device',
            style: TextStyle(fontSize: 12),
          ),
        ),
    ];
  }

  /// Global "stream to OBS" bar: master switch + stream mix output device.
  Widget _streamBar() {
    final st = _mixer.statusFor(_mixer.streamDeviceId);
    final noVirtual = _mixer.virtualDevices.isEmpty;
    String status;
    Color statusColor = AppColors.subtitleText;
    if (!_mixer.streamEnabled) {
      status = 'Off';
    } else if (_mixer.streamDeviceId == null) {
      status = 'Choose a stream output';
      statusColor = const Color(0xFFFFAB40);
    } else if (st == null) {
      status = 'No channel is set to LIVE';
    } else if (!st.ok) {
      status = st.error;
      statusColor = const Color(0xFFCF6679);
    } else if (st.failedSources > 0) {
      status =
          '${st.sources} app(s) live, ${st.failedSources} failed: ${st.sourceError}';
      statusColor = const Color(0xFFFFAB40);
    } else {
      status = '${st.sources} app stream(s) live';
      statusColor = const Color(0xFF00E676);
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _mixer.streamEnabled
              ? _liveColor.withValues(alpha: 0.6)
              : AppColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                FluentIcons.streaming,
                size: 16,
                color: _mixer.streamEnabled
                    ? _liveColor
                    : AppColors.subtitleText,
              ),
              const SizedBox(width: 8),
              const Text(
                'Stream mix',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.enabledText,
                ),
              ),
              const SizedBox(width: 10),
              ToggleSwitch(
                checked: _mixer.streamEnabled,
                onChanged: (v) => _mixer.setStreamEnabled(v),
              ),
              const SizedBox(width: 16),
              const Text(
                'Output:',
                style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 280,
                child: ComboBox<String>(
                  isExpanded: true,
                  value: _mixer.streamDeviceId ?? '',
                  items: _deviceItems('None', _mixer.streamDeviceId),
                  onChanged: (v) => _mixer.setStreamDevice(v),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  status,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: statusColor),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message:
                    'Opens vb-audio.com/Cable in your browser. VB-CABLE is a free '
                    '(donationware) virtual cable by VB-Audio, installed separately.',
                child: noVirtual
                    ? FilledButton(
                        onPressed: () => openUrl(kVbCableUrl),
                        child: const Text('Get VB-CABLE'),
                      )
                    : Button(
                        onPressed: () => openUrl(kVbCableUrl),
                        child: const Text('Get VB-CABLE'),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            noVirtual
                ? 'No virtual audio device found. Install a virtual cable (e.g. VB-CABLE), '
                      'pick "CABLE Input" here, then in OBS add Audio Input Capture → '
                      '"CABLE Output". Set channels to LIVE to send them to the stream.'
                : 'Channels set to LIVE are copied into this output; in OBS capture its '
                      'matching input (e.g. "CABLE Output"). You still hear everything on '
                      'each channel\'s own device.',
            style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
        ],
      ),
    );
  }

  static const _micColor = Color(0xFF40C4FF);

  /// Microphone input channel: your mic as a source you can send (LIVE) to the
  /// stream mix or straight into a cable that Discord / OBS use.
  Widget _micColumn() {
    final mi = _mixer.micInput;
    final pt = mi.passThrough;
    // Pass-through works on the Mic mix microphone; cable mode captures its own.
    final mic = pt ? _mixer.selectedMic : _mixer.micInputDevice;
    final live = !pt && mi.stream && _mixer.streamEnabled;
    final active = pt ? _mixer.micInstalled && _mixer.micMixEnabled : live;
    final level = pt ? _mixer.voiceGain : mi.volume;
    final target = mi.streamDeviceId ?? _mixer.streamDeviceId;
    final st = _mixer.statusFor(target);
    String? warn;
    if (pt) {
      if (mic != null && !_mixer.micInstalled) {
        warn = 'Press "Set up on this mic" below (one time, no cable needed).';
      } else if (mic != null && !_mixer.micMixEnabled) {
        warn = 'Turn on "Mic mix" below for pass-through.';
      }
    } else if (_mixer.micInputLoops) {
      warn =
          'Loop: this mic is the output of the same cable. Pick your real '
          'microphone here (not "CABLE Output").';
    } else if (mi.stream && !_mixer.streamEnabled) {
      warn = 'Turn on "Stream mix" above to send the mic.';
    } else if (mi.stream && target == null) {
      warn = 'Choose an output below or in the Stream mix bar.';
    } else if (live && st != null && st.failedSources > 0) {
      warn = st.sourceError;
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: active
              ? (pt ? _micColor : _liveColor).withValues(alpha: 0.6)
              : AppColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: _micColor, width: 3)),
              borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
            ),
            child: const Row(
              children: [
                Icon(FluentIcons.microphone, size: 16, color: _micColor),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Microphone',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.enabledText,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Tooltip(
                        message:
                            'Your mic stays the microphone in Discord, games '
                            'and OBS. No virtual cable needed.',
                        child: ToggleButton(
                          checked: pt,
                          onChanged: (_) => _mixer.setMicInputPassThrough(true),
                          child: const Text(
                            'Pass-through',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Tooltip(
                        message:
                            'Send the mic to a virtual cable (e.g. VB-CABLE) '
                            'or the Stream mix output.',
                        child: ToggleButton(
                          checked: !pt,
                          onChanged: (_) =>
                              _mixer.setMicInputPassThrough(false),
                          child: const Text(
                            'Cable',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ComboBox<String>(
                  isExpanded: true,
                  value: mic?.id,
                  placeholder: const Text(
                    'No microphone',
                    style: TextStyle(fontSize: 12),
                  ),
                  items: [
                    for (final d in _mixer.captureDevices)
                      ComboBoxItem(
                        value: d.id,
                        child: Text(
                          d.isDefault ? '${d.name}  (default)' : d.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                  onChanged: !pt
                      ? (v) => _mixer.setMicInputDevice(v)
                      : _mixer.micBusy
                      ? null
                      : (v) => _mixer.setMicDevice(v),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Tooltip(
                      message: mi.muted
                          ? 'Unmute microphone'
                          : pt
                          ? 'Mute microphone (everyone stops hearing you; '
                                'MIC channels keep playing)'
                          : 'Mute microphone (in the mix)',
                      child: IconButton(
                        icon: Icon(
                          mi.muted
                              ? FluentIcons.mic_off
                              : FluentIcons.microphone,
                          size: 13,
                          color: mi.muted
                              ? const Color(0xFFCF6679)
                              : AppColors.subtitleText,
                        ),
                        onPressed: () => _mixer.setMicInputMuted(!mi.muted),
                      ),
                    ),
                    const SizedBox(
                      width: 44,
                      child: Text(
                        'Level',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.subtitleText,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: level * 100,
                        max: 200,
                        label: 'Mic ${(level * 100).round()}%',
                        onChanged: (v) => pt
                            ? _mixer.setVoiceGain(v / 100)
                            : _mixer.setMicInputVolume(v / 100),
                      ),
                    ),
                    SizedBox(
                      width: 34,
                      child: Text(
                        mi.muted ? 'Off' : '${(level * 100).round()}%',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.subtitleText,
                        ),
                      ),
                    ),
                  ],
                ),
                if (pt)
                  _passThroughStatus()
                else
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                    decoration: BoxDecoration(
                      color: live
                          ? _liveColor.withValues(alpha: 0.10)
                          : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: live
                            ? _liveColor.withValues(alpha: 0.6)
                            : AppColors.cardBorder,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            ToggleButton(
                              checked: mi.stream,
                              onChanged: (v) => _mixer.setMicInputStream(v),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    FluentIcons.streaming,
                                    size: 11,
                                    color: mi.stream
                                        ? _liveColor
                                        : AppColors.subtitleText,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    mi.stream ? 'LIVE' : 'Send off',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: mi.stream
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ComboBox<String>(
                          isExpanded: true,
                          value: mi.streamDeviceId ?? '',
                          items: _deviceItems(
                            '→ Stream mix',
                            mi.streamDeviceId,
                          ),
                          onChanged: (v) => _mixer.setMicInputStreamDevice(v),
                        ),
                      ],
                    ),
                  ),
                if (warn != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      warn,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFFFFAB40),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                pt
                    ? 'Voice chat with music, no cable: keep your real mic '
                          'selected in Discord and set Media to MIC. Your voice '
                          'and the music go out together; mute here to talk '
                          'off-mic while the music keeps playing.'
                    : 'Voice chat with music: set this to LIVE and Media to LIVE, '
                          'send both to "CABLE Input", then choose "CABLE Output" '
                          'as the microphone in Discord. Keep your real mic '
                          'selected here.',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.subtitleText,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Pass-through box in the Microphone channel: what the mic is doing, and
  /// the one button needed to make it work.
  Widget _passThroughStatus() {
    final mic = _mixer.selectedMic;
    final st = _mixer.statusFor(MixerService.micSinkId);
    final on = _mixer.micInstalled && _mixer.micMixEnabled;
    String text;
    Color color = AppColors.subtitleText;
    Widget? action;
    if (mic == null) {
      text = 'No microphone found';
      color = const Color(0xFFCF6679);
    } else if (!_mixer.micInstalled) {
      text = 'Not set up on this mic yet';
      color = const Color(0xFFFFAB40);
      action = _mixer.micBusy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: ProgressRing(strokeWidth: 2.5),
            )
          : FilledButton(
              onPressed: () => _installMic(remove: false),
              child: const Text(
                'Set up on this mic',
                style: TextStyle(fontSize: 11),
              ),
            );
    } else if (!_mixer.micMixEnabled) {
      text = 'Off';
      action = FilledButton(
        onPressed: () => _mixer.setMicMixEnabled(true),
        child: const Text('Turn on', style: TextStyle(fontSize: 11)),
      );
    } else if (_mixer.micInput.muted) {
      text = 'Muted: nobody hears your voice';
      color = const Color(0xFFCF6679);
    } else if (st != null && st.ok && st.micApoActive) {
      text = 'Passing through to apps now';
      color = const Color(0xFF00E676);
    } else {
      text = 'Ready: works when an app uses the mic';
    }
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: on ? _micColor.withValues(alpha: 0.10) : const Color(0x00000000),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: on ? _micColor.withValues(alpha: 0.6) : AppColors.cardBorder,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: color),
            ),
          ),
          if (action != null) ...[const SizedBox(width: 6), action],
        ],
      ),
    );
  }

  /// Mic mix bar: mix channels set to MIC into your real microphone.
  Widget _micBar() {
    final mic = _mixer.selectedMic;
    final st = _mixer.statusFor(MixerService.micSinkId);
    String status;
    Color statusColor = AppColors.subtitleText;
    if (mic == null) {
      status = 'No microphone found';
      statusColor = const Color(0xFFCF6679);
    } else if (!_mixer.micInstalled) {
      status = 'Not set up on this microphone yet';
      statusColor = const Color(0xFFFFAB40);
    } else if (!_mixer.micMixEnabled) {
      status = 'Off';
    } else if (st == null || !st.ok) {
      status = st?.error.isNotEmpty == true ? st!.error : 'Starting…';
      statusColor = st == null
          ? AppColors.subtitleText
          : const Color(0xFFCF6679);
    } else if (!st.micApoActive) {
      status = 'Ready: starts when an app (Discord, game…) uses the mic';
    } else {
      status = 'Mixing into the mic now (${st.sources} app stream(s))';
      statusColor = const Color(0xFF00E676);
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _mixer.micMixEnabled && _mixer.micInstalled
              ? _micColor.withValues(alpha: 0.6)
              : AppColors.cardBorder,
        ),
      ),
      child: Row(
        children: [
          Icon(
            FluentIcons.microphone,
            size: 16,
            color: _mixer.micMixEnabled ? _micColor : AppColors.subtitleText,
          ),
          const SizedBox(width: 8),
          const Text(
            'Mic mix',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.enabledText,
            ),
          ),
          const SizedBox(width: 10),
          ToggleSwitch(
            checked: _mixer.micMixEnabled,
            onChanged: _mixer.micInstalled
                ? (v) => _mixer.setMicMixEnabled(v)
                : null,
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: 230,
            child: ComboBox<String>(
              isExpanded: true,
              value: mic?.id,
              placeholder: const Text(
                'Microphone',
                style: TextStyle(fontSize: 12),
              ),
              items: [
                for (final d in _mixer.captureDevices)
                  ComboBoxItem(
                    value: d.id,
                    child: Text(
                      d.isDefault ? '${d.name}  (default)' : d.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
              onChanged: _mixer.micBusy ? null : (v) => _mixer.setMicDevice(v),
            ),
          ),
          const SizedBox(width: 8),
          if (_mixer.micBusy)
            const SizedBox(
              width: 18,
              height: 18,
              child: ProgressRing(strokeWidth: 2.5),
            )
          else
            Button(
              onPressed: mic == null
                  ? null
                  : () => _installMic(remove: _mixer.micInstalled),
              child: Text(
                _mixer.micInstalled ? 'Remove from mic' : 'Set up on this mic',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(width: 14),
          const Text(
            'Voice',
            style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
          SizedBox(
            width: 120,
            child: Slider(
              value: _mixer.voiceGain * 100,
              max: 200,
              label: 'Your voice ${(_mixer.voiceGain * 100).round()}%',
              onChanged: (v) => _mixer.setVoiceGain(v / 100),
            ),
          ),
          SizedBox(
            width: 38,
            child: Text(
              '${(_mixer.voiceGain * 100).round()}%',
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.subtitleText,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: status,
              child: Text(
                status,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: statusColor),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _installMic({required bool remove}) async {
    final err = await _mixer.installMicMix(remove: remove);
    if (!mounted) return;
    displayInfoBar(
      context,
      builder: (ctx, close) => InfoBar(
        title: Text(
          err == null
              ? (remove
                    ? 'Mic mix removed from the microphone'
                    : 'Mic mix is set up')
              : 'Mic mix setup failed',
        ),
        content: Text(
          err ??
              (remove
                  ? 'The microphone is back to its original settings.'
                  : 'Set channels to MIC to mix them into your microphone. '
                        'Apps that already have the mic open may need to reconnect.'),
        ),
        severity: err == null ? InfoBarSeverity.success : InfoBarSeverity.error,
        action: IconButton(
          icon: const Icon(FluentIcons.clear),
          onPressed: close,
        ),
      ),
    );
  }

  /// Per-channel LIVE toggle, stream volume and optional dedicated output.
  Widget _streamControls(MixerChannel ch) {
    final live = ch.stream && _mixer.streamEnabled;
    final dedicated = ch.streamDeviceId;
    final st = _mixer.statusFor(dedicated ?? _mixer.streamDeviceId);
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: live
            ? _liveColor.withValues(alpha: 0.10)
            : const Color(0x00000000),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: live
              ? _liveColor.withValues(alpha: 0.6)
              : AppColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ToggleButton(
                checked: ch.stream,
                onChanged: (v) => _mixer.setChannelStream(ch.id, v),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      FluentIcons.streaming,
                      size: 11,
                      color: ch.stream ? _liveColor : AppColors.subtitleText,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      ch.stream ? 'LIVE' : 'Stream off',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: ch.stream
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              const SizedBox(width: 4),
              Icon(
                FluentIcons.streaming,
                size: 12,
                color: ch.stream ? _liveColor : AppColors.subtitleText,
              ),
              const SizedBox(width: 8),
              const SizedBox(
                width: 44,
                child: Text(
                  'Stream',
                  style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
                ),
              ),
              Expanded(
                child: Slider(
                  value: ch.streamVolume * 100,
                  max: 100,
                  label: 'Stream ${(ch.streamVolume * 100).round()}%',
                  onChanged: (v) =>
                      _mixer.setChannelStreamVolume(ch.id, v / 100),
                ),
              ),
              SizedBox(
                width: 34,
                child: Text(
                  '${(ch.streamVolume * 100).round()}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.subtitleText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              ToggleButton(
                checked: ch.mic,
                onChanged: (v) => _mixer.setChannelMic(ch.id, v),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      FluentIcons.microphone,
                      size: 11,
                      color: ch.mic ? _micColor : AppColors.subtitleText,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      ch.mic ? 'MIC' : 'Mic off',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: ch.mic ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Slider(
                  value: ch.micVolume * 100,
                  max: 100,
                  label: 'In mic ${(ch.micVolume * 100).round()}%',
                  onChanged: (v) => _mixer.setChannelMicVolume(ch.id, v / 100),
                ),
              ),
              SizedBox(
                width: 34,
                child: Text(
                  '${(ch.micVolume * 100).round()}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.subtitleText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ComboBox<String>(
            isExpanded: true,
            value: dedicated ?? '',
            items: _deviceItems('→ Stream mix', dedicated),
            onChanged: (v) => _mixer.setChannelStreamDevice(ch.id, v),
          ),
          if (_mixer.streamLoops(ch.id))
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'This channel already plays on that device, so the stream gets it twice.',
                style: TextStyle(fontSize: 10, color: Color(0xFFFFAB40)),
              ),
            )
          else if (live && dedicated != null && st != null && !st.ok)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                st.error,
                style: const TextStyle(fontSize: 10, color: Color(0xFFCF6679)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _appIcon(MixerApp app) {
    final img = _mixer.icons[app.exe];
    if (img == null) {
      return const Icon(
        FluentIcons.app_icon_default,
        size: 18,
        color: AppColors.subtitleText,
      );
    }
    return RawImage(image: img, width: 20, height: 20);
  }

  Widget _chipBody(MixerApp app, Color color, {bool dragging = false}) {
    final vol = _mixer.appVolumes[app.exe] ?? 1.0;
    return Container(
      width: dragging ? 200 : null,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2A4A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: dragging ? color : AppColors.cardBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _appIcon(app),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  app.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.enabledText,
                  ),
                ),
              ),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: app.active
                      ? const Color(0xFF00E676)
                      : AppColors.disabledText,
                ),
              ),
            ],
          ),
          if (!dragging)
            SizedBox(
              height: 26,
              child: Slider(
                value: vol * 100,
                max: 100,
                label: '${(vol * 100).round()}%',
                onChanged: (v) => _mixer.setAppVolume(app.exe, v / 100),
              ),
            ),
        ],
      ),
    );
  }

  Widget _appChip(MixerApp app, Color color) {
    return Draggable<String>(
      data: app.exe,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Opacity(
        opacity: 0.9,
        child: _chipBody(app, color, dragging: true),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: _chipBody(app, color)),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Tooltip(message: app.path, child: _chipBody(app, color)),
      ),
    );
  }
}
