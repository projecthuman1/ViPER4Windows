import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/mixer_service.dart';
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
                    color: _mixer.enabled ? AppColors.accent : AppColors.disabledText,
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
            if (_mixer.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _mixer.lastError!,
                  style: const TextStyle(fontSize: 11, color: Color(0xFFCF6679)),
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
                  border: Border(
                    top: BorderSide(color: style.color, width: 3),
                  ),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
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
                    if (ch != null)
                      IconButton(
                        icon: Icon(
                          ch.muted ? FluentIcons.volume_disabled : FluentIcons.volume3,
                          size: 14,
                          color: ch.muted ? const Color(0xFFCF6679) : AppColors.subtitleText,
                        ),
                        onPressed: () => _mixer.setChannelMuted(ch.id, !ch.muted),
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
                          style: TextStyle(fontSize: 11, color: AppColors.disabledText),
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
                                child: Text('System default', style: TextStyle(fontSize: 12)),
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
                                  !_mixer.devices.any((d) => d.id == ch.deviceId))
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
                              Expanded(
                                child: Slider(
                                  value: ch.volume * 100,
                                  max: 100,
                                  onChanged: (v) => _mixer.setChannelVolume(ch.id, v / 100),
                                ),
                              ),
                              SizedBox(
                                width: 34,
                                child: Text(
                                  '${(ch.volume * 100).round()}%',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
                                ),
                              ),
                            ],
                          ),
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
                            color: hovering ? style.color : AppColors.disabledText,
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.all(8),
                        children: [for (final a in apps) _appChip(a, style.color)],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _appIcon(MixerApp app) {
    final img = _mixer.icons[app.exe];
    if (img == null) {
      return const Icon(FluentIcons.app_icon_default, size: 18, color: AppColors.subtitleText);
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
                  style: const TextStyle(fontSize: 12, color: AppColors.enabledText),
                ),
              ),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: app.active ? const Color(0xFF00E676) : AppColors.disabledText,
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
      feedback: Opacity(opacity: 0.9, child: _chipBody(app, color, dragging: true)),
      childWhenDragging: Opacity(opacity: 0.35, child: _chipBody(app, color)),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Tooltip(message: app.path, child: _chipBody(app, color)),
      ),
    );
  }
}
