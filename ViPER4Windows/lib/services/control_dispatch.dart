import 'dart:io';

import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/tts/tts_service.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/models/viper_state.dart';

class ControlDispatch {
  final ViperState state;

  ControlDispatch(this.state);

  List<String> dispatch(List<String> tokens) {
    if (tokens.isEmpty) return const ['ERR empty command'];
    switch (tokens.first) {
      case 'preset':
        return _preset(tokens.sublist(1));
      case 'master':
        return _master(tokens.sublist(1));
      case 'device':
        return _device(tokens.sublist(1));
      case 'status':
        return _status();
      case 'mixer':
        return _mixer(tokens.sublist(1));
      case 'say':
        return _say(tokens.sublist(1));
      case 'zaagify':
        return _zaagify(tokens.sublist(1));
      case 'quit':
        // Reply first, then save and exit (used by the installer).
        Future.delayed(const Duration(milliseconds: 200), quitApp);
        return const ['quitting'];
      default:
        return ['ERR unknown command: ${tokens.first}'];
    }
  }

  /// 2.10: text to speech into the microphone.
  List<String> _say(List<String> a) {
    final tts = TtsService.instance;
    if (a.isEmpty) {
      return const ['ERR usage: say <text> | say --stop | say --repeat'];
    }
    if (a.length == 1 && a.first == '--stop') {
      tts.stop();
      return const ['stopped'];
    }
    if (a.length == 1 && a.first == '--repeat') {
      if (tts.settings.recent.isEmpty) return const ['ERR nothing said yet'];
      tts.repeatLast();
      return ['saying: ${tts.settings.recent.first}'];
    }
    final v = tts.voice;
    if (v == null) return const ['ERR pick a voice on the Text to speech page'];
    final text = a.join(' ');
    tts.speak(text);
    return ['saying with ${v.engine.label} ${v.name}: $text'];
  }

  /// Zaagify a song with the settings and kicks chosen on the Zaagify page.
  /// Runs in the background; `zaagify status` reports progress and result.
  List<String> _zaagify(List<String> a) {
    final z = ZaagService.instance..load();
    if (a.isEmpty) return const ['ERR usage: zaagify <song file> | status'];
    if (a.length == 1 && a.first == 'status') {
      final r = z.result;
      return [
        if (z.busy) 'busy: ${z.step} ${(z.progress * 100).round()}%',
        if (!z.busy && z.error != null) 'error: ${z.error}',
        if (!z.busy && r != null) ...[
          'saved: ${r.output}',
          'song ${r.songBpm.toStringAsFixed(2)} BPM, key ${r.key}, '
              '${r.steadyTempo ? 'steady' : 'drifting'} tempo',
          'kicks ${r.kickBpm.toStringAsFixed(1)} BPM, speed '
              '${r.speed.toStringAsFixed(3)}, x${r.kicksPerBeat}, '
              '${r.kickTimes.length} hits, ${r.sections} sections, '
              '${r.drops} drops',
          'kick ${r.kickName} ${r.kickSemitones.toStringAsFixed(1)} st, '
              '${r.kickNotes} notes, kick ${(7 + z.options.kickDb).toStringAsFixed(0)} dB over the song '
              '(first version: ${r.stats.oldKickVsSongDb.toStringAsFixed(0)} dB), '
              'peak ${r.stats.outPeak.toStringAsFixed(3)}, '
              '${r.seconds.toStringAsFixed(1)} s',
        ],
        if (!z.busy && z.error == null && r == null) 'idle',
      ];
    }
    final path = a.join(' ');
    if (!File(path).existsSync()) return ['ERR no such file: $path'];
    if (z.busy) return const ['ERR already zaagifying a song'];
    if (z.kicks.isEmpty) {
      return const ['ERR choose a kick folder on the Zaagify page first'];
    }
    z.zaagify(path);
    return ['zaagifying: $path'];
  }

  static const _mixerUsage =
      'ERR usage: mixer <status|assign <exe> <channel|default>|'
      'live <channel> on|off|mic <channel> on|off|micvol <channel> <0-100>|'
      'streamvol <channel> <0-100>|you <channel> <0-100>|voice <0-200>|'
      'stream on|off|stream out <name|mic>|micin live|mute on|off|micin level <0-200>|'
      'micin device <name>|micin out <name|mix>|micmix on|off|install|remove>';

  List<String> _mixer(List<String> a) {
    final m = MixerService.instance;
    if (a.isEmpty) return [_mixerUsage];
    String? ch(String s) => MixerService.channelIds.contains(s.toLowerCase())
        ? s.toLowerCase()
        : null;
    double? pct(String s, {double max = 100}) {
      final v = double.tryParse(s);
      return v == null || v < 0 || v > max ? null : v / 100;
    }

    switch (a.first) {
      case 'status':
        final mic = m.selectedMic;
        final micSt = m.statusFor(MixerService.micSinkId);
        return [
          'OK',
          'routing: ${m.enabled ? "on" : "off"}',
          'stream mix: ${m.streamEnabled ? "on" : "off"} -> ${m.deviceName(m.streamDeviceId)}',
          'mic input: ${m.micInputDevice?.name ?? "(none)"} '
              'level=${(m.micInput.volume * 100).round()}%${m.micInput.muted ? " (muted)" : ""} '
              'live=${m.micInput.stream ? "on" : "off"} -> '
              '${m.micInput.streamDeviceId == null ? "stream mix" : m.deviceName(m.micInput.streamDeviceId)}'
              '${m.micInputLoops ? " (LOOP - blocked)" : ""}',
          'mic mix: ${m.micMixEnabled ? "on" : "off"}, mic=${mic?.name ?? "(none)"}, '
              'installed=${m.micInstalled ? "yes" : "no"}, voice=${(m.voiceGain * 100).round()}%, '
              'apo=${micSt?.micApoActive == true ? "active (${micSt!.micApoRate} Hz)" : "idle"}, '
              'sources=${micSt?.sources ?? 0}',
          for (final id in MixerService.channelIds)
            '$id: you=${(m.channels[id]!.volume * 100).round()}%'
                '${m.channels[id]!.muted ? " (muted)" : ""} '
                'live=${m.channels[id]!.stream ? "on" : "off"} '
                'stream=${(m.channels[id]!.streamVolume * 100).round()}% '
                'mic=${m.channels[id]!.mic ? "on" : "off"} '
                'micvol=${(m.channels[id]!.micVolume * 100).round()}% '
                'apps=${m.assignments.entries.where((e) => e.value == id).map((e) => e.key).join(",")}',
        ];
      case 'assign':
        if (a.length < 3) return [_mixerUsage];
        final target = a[2].toLowerCase() == 'default' ? null : ch(a[2]);
        if (target == null && a[2].toLowerCase() != 'default')
          return ['ERR unknown channel ${a[2]}'];
        m.assign(a[1].toLowerCase(), target);
        return ['OK ${a[1]} -> ${target ?? "default"}'];
      case 'live':
      case 'mic':
        if (a.length < 3 || ch(a[1]) == null) return [_mixerUsage];
        final on = a[2] == 'on';
        if (a.first == 'live') {
          m.setChannelStream(ch(a[1])!, on);
        } else {
          m.setChannelMic(ch(a[1])!, on);
        }
        return ['OK ${a.first} ${a[1]}=${on ? "on" : "off"}'];
      case 'micvol':
      case 'streamvol':
      case 'you':
        if (a.length < 3 || ch(a[1]) == null || pct(a[2]) == null)
          return [_mixerUsage];
        final c = ch(a[1])!;
        final v = pct(a[2])!;
        if (a.first == 'micvol') m.setChannelMicVolume(c, v);
        if (a.first == 'streamvol') m.setChannelStreamVolume(c, v);
        if (a.first == 'you') m.setChannelVolume(c, v);
        return ['OK ${a.first} $c=${a[2]}%'];
      case 'stream':
        // mixer stream on|off | mixer stream out <device name part>
        if (a.length < 2) return [_mixerUsage];
        if (a[1] == 'on' || a[1] == 'off') {
          m.setStreamEnabled(a[1] == 'on');
          return ['OK stream mix=${a[1]}'];
        }
        if (a[1] == 'out' && a.length >= 3) {
          final q = a.sublist(2).join(' ').toLowerCase();
          if (q == 'mic') {
            // Straight into the microphone, no virtual cable.
            m.setStreamDevice(MixerService.micSinkId);
            return ['OK stream mix output=Microphone (no cable)'];
          }
          final d = m.devices
              .where((d) => d.name.toLowerCase().contains(q))
              .firstOrNull;
          if (d == null) return ['ERR no output device matching "$q"'];
          m.setStreamDevice(d.id);
          return ['OK stream mix output=${d.name}'];
        }
        return [_mixerUsage];
      case 'micin':
        // Microphone input channel.
        if (a.length < 2) return [_mixerUsage];
        switch (a[1]) {
          case 'live':
            if (a.length < 3) return [_mixerUsage];
            m.setMicInputStream(a[2] == 'on');
            return ['OK micin live=${a[2]}'];
          case 'mute':
            if (a.length < 3) return [_mixerUsage];
            m.setMicInputMuted(a[2] == 'on');
            return ['OK micin mute=${a[2]}'];
          case 'level':
            if (a.length < 3 || pct(a[2], max: 200) == null)
              return [_mixerUsage];
            m.setMicInputVolume(pct(a[2], max: 200)!);
            return ['OK micin level=${a[2]}%'];
          case 'device':
          case 'out':
            if (a.length < 3) return [_mixerUsage];
            final q = a.sublist(2).join(' ').toLowerCase();
            if (a[1] == 'out' && q == 'mix') {
              m.setMicInputStreamDevice(null);
              return ['OK micin out=stream mix'];
            }
            final list = a[1] == 'device' ? m.captureDevices : m.devices;
            final d = list
                .where((d) => d.name.toLowerCase().contains(q))
                .firstOrNull;
            if (d == null) return ['ERR no device matching "$q"'];
            if (a[1] == 'device') {
              m.setMicInputDevice(d.id);
            } else {
              m.setMicInputStreamDevice(d.id);
            }
            return ['OK micin ${a[1]}=${d.name}'];
        }
        return [_mixerUsage];
      case 'voice':
        if (a.length < 2 || pct(a[1], max: 200) == null) return [_mixerUsage];
        m.setVoiceGain(pct(a[1], max: 200)!);
        return ['OK voice=${a[1]}%'];
      case 'micmix':
        if (a.length < 2) return [_mixerUsage];
        switch (a[1]) {
          case 'on':
          case 'off':
            m.setMicMixEnabled(a[1] == 'on');
            return ['OK micmix=${a[1]}'];
          case 'install':
          case 'remove':
            // Restarts Windows audio; runs in the background.
            m.installMicMix(remove: a[1] == 'remove');
            return [
              'OK ${a[1]} started (check "mixer status" in a few seconds)',
            ];
        }
        return [_mixerUsage];
      default:
        return [_mixerUsage];
    }
  }

  List<String> _preset(List<String> a) {
    if (a.isEmpty) {
      return const ['ERR usage: preset <list|load|save|delete|rename|import>'];
    }
    switch (a.first) {
      case 'list':
        state.refreshFileLists();
        final files = state.presetFiles;
        if (files.isEmpty) return const ['OK', '(no presets)'];
        return ['OK', ...files];
      case 'load':
        if (a.length < 2) return const ['ERR usage: preset load <name>'];
        final rc = state.loadPreset(a[1]);
        return rc == 0
            ? ['OK loaded preset ${a[1]}']
            : ['ERR preset not found or invalid: ${a[1]}'];
      case 'save':
        if (a.length < 2) return const ['ERR usage: preset save <name>'];
        state.savePreset(a[1]);
        return ['OK saved preset ${a[1]}'];
      case 'delete':
        if (a.length < 2) return const ['ERR usage: preset delete <name>'];
        if (!state.presetFiles.contains(a[1])) {
          return ['ERR preset not found: ${a[1]}'];
        }
        state.deletePreset(a[1]);
        return ['OK deleted preset ${a[1]}'];
      case 'rename':
        if (a.length < 3) return const ['ERR usage: preset rename <old> <new>'];
        if (!state.presetFiles.contains(a[1])) {
          return ['ERR preset not found: ${a[1]}'];
        }
        state.renamePreset(a[1], a[2]);
        return ['OK renamed preset ${a[1]} -> ${a[2]}'];
      case 'import':
        if (a.length < 2) return const ['ERR usage: preset import <path>'];
        final name = state.importPreset(a[1]);
        return name == null
            ? ['ERR import failed: ${a[1]}']
            : ['OK imported preset $name'];
      default:
        return ['ERR unknown preset command: ${a.first}'];
    }
  }

  List<String> _master(List<String> a) {
    if (a.isEmpty) return ['OK', state.masterEnabled ? 'on' : 'off'];
    switch (a.first) {
      case 'on':
        state.masterEnabled = true;
        return const ['OK master=on'];
      case 'off':
        state.masterEnabled = false;
        return const ['OK master=off'];
      case 'toggle':
        state.masterEnabled = !state.masterEnabled;
        return ['OK master=${state.masterEnabled ? "on" : "off"}'];
      default:
        return ['ERR usage: master [on|off|toggle]'];
    }
  }

  List<String> _device(List<String> a) {
    if (a.isEmpty) {
      return const ['ERR usage: device <current|list|show|delete>'];
    }
    switch (a.first) {
      case 'current':
        return [
          'OK',
          'id=${state.currentDeviceId}',
          'name=${state.currentDeviceName}',
          'type=${state.isCurrentDeviceHeadphone ? "headphone" : "speaker"}',
        ];
      case 'list':
        final devices = state.deviceList;
        if (devices.isEmpty) return const ['OK', '(no devices)'];
        return [
          'OK',
          for (final d in devices)
            '${d['id']}  ${d['name']}  '
                '(${(d['isHeadphone'] as bool? ?? false) ? "headphone" : "speaker"})',
        ];
      case 'show':
        final id = a.length >= 2 ? a[1] : state.currentDeviceId;
        return _deviceShow(id);
      case 'delete':
        if (a.length < 2) return const ['ERR usage: device delete <id>'];
        final data = state.deviceSettings(a[1]);
        if (data == null) return ['ERR device not found: ${a[1]}'];
        state.deleteDeviceSettings(a[1]);
        return ['OK deleted device ${a[1]}'];
      default:
        return ['ERR unknown device command: ${a.first}'];
    }
  }

  List<String> _deviceShow(String id) {
    final data = state.deviceSettings(id);
    if (data == null) return ['ERR device not found: $id'];
    return [
      'OK',
      'id=${data['deviceId']}',
      'name=${data['deviceName']}',
      'type=${(data['isHeadphone'] as bool? ?? false) ? "headphone" : "speaker"}',
    ];
  }

  List<String> _status() {
    return [
      'OK',
      'master: ${state.masterEnabled ? "on" : "off"}',
      'driver installed: ${state.apoConnected ? "yes" : "no"}',
      'sample rate: ${state.apoSampleRate} Hz',
      'APO version: ${state.apoVersion.isEmpty ? "(unknown)" : state.apoVersion}',
      'APO arch: ${state.apoArch.isEmpty ? "(unknown)" : state.apoArch}',
      'device: ${state.currentDeviceName.isEmpty ? "(unknown)" : state.currentDeviceName} '
          '(${state.isCurrentDeviceHeadphone ? "headphone" : "speaker"})',
    ];
  }
}
