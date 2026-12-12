import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:viper4windows/services/file_logger.dart';

final _log = AppLogger('Mixer');

/// An output device reported by Windows.
class MixerDevice {
  final String id;
  final String name;
  final bool isDefault;
  MixerDevice(this.id, this.name, this.isDefault);
}

/// All audio sessions of one executable (e.g. every chrome.exe process).
class MixerApp {
  final String exe; // lower-case key
  final String name;
  final String path;
  final List<int> pids;
  final bool active;
  final double volume;
  final bool muted;
  final List<String> devices;
  final Uint8List? iconBgra;

  MixerApp({
    required this.exe,
    required this.name,
    required this.path,
    required this.pids,
    required this.active,
    required this.volume,
    required this.muted,
    required this.devices,
    required this.iconBgra,
  });
}

/// A virtual channel (Game / Chat / Media / Aux): an output device plus a
/// volume and mute that apply to every app dragged into it.
class MixerChannel {
  final String id;
  final String name;
  String? deviceId; // null = system default output
  double volume;
  bool muted;

  /// Send this channel to the stream (OBS) mix.
  bool stream;
  double streamVolume;

  /// null = the global stream mix device; otherwise a dedicated (virtual)
  /// output just for this channel, e.g. its own OBS audio track.
  String? streamDeviceId;

  /// Mix this channel into your microphone (Mic Mix).
  bool mic;
  double micVolume;

  MixerChannel(
    this.id,
    this.name, {
    this.deviceId,
    this.volume = 1.0,
    this.muted = false,
    this.stream = false,
    this.streamVolume = 1.0,
    this.streamDeviceId,
    this.mic = false,
    this.micVolume = 0.5,
  });

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'volume': volume,
    'muted': muted,
    'stream': stream,
    'streamVolume': streamVolume,
    'streamDeviceId': streamDeviceId,
    'mic': mic,
    'micVolume': micVolume,
  };
}

/// The Microphone input channel: a capture device (your mic) that can be
/// sent LIVE to the stream mix or to its own output, e.g. a VB-CABLE that
/// Discord / OBS use as their microphone.
class MicInputChannel {
  String? deviceId; // capture endpoint id; null = Windows default microphone
  double volume;
  bool muted;
  bool stream;
  String? streamDeviceId; // null = the stream mix output

  MicInputChannel({
    this.deviceId,
    this.volume = 1.0,
    this.muted = false,
    this.stream = false,
    this.streamDeviceId,
  });

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'volume': volume,
    'muted': muted,
    'stream': stream,
    'streamDeviceId': streamDeviceId,
  };

  void load(Map v) {
    deviceId = v['deviceId'] as String?;
    volume = (v['volume'] as num?)?.toDouble() ?? 1.0;
    muted = v['muted'] as bool? ?? false;
    stream = v['stream'] as bool? ?? false;
    streamDeviceId = v['streamDeviceId'] as String?;
  }
}

/// Engine-side status of one stream output.
class StreamOutputStatus {
  final String deviceId;
  final bool ok;
  final String error;
  final int sources;
  final int failedSources;
  final String sourceError;
  final bool micApoActive;
  final int micApoRate;
  StreamOutputStatus(
    this.deviceId,
    this.ok,
    this.error,
    this.sources,
    this.failedSources,
    this.sourceError, {
    this.micApoActive = false,
    this.micApoRate = 0,
  });
}

class MixerService extends ChangeNotifier {
  MixerService._();
  static final MixerService instance = MixerService._();

  static const _channel = MethodChannel('v4w/mixer');
  static const _streamChannel = MethodChannel('v4w/stream');

  /// Master switch for all stream mixes.
  bool streamEnabled = false;

  /// Default stream mix output (normally a virtual cable OBS captures).
  String? streamDeviceId;

  List<StreamOutputStatus> streamStatus = [];
  String _lastStreamConfig = '';

  // ---- Mic Mix (apps mixed into your microphone) ----
  static const _registryChannel = MethodChannel('v4w/apo_registry');
  static const micSinkId = 'mic:';

  final MicInputChannel micInput = MicInputChannel();

  bool micMixEnabled = false;

  /// Microphone (capture endpoint id) that has the Mic Mix APO.
  String? micDeviceId;

  /// Level of your own voice in the mic mix (1.0 = unchanged).
  double voiceGain = 1.0;

  /// Auto-level app audio going into the mic to about voice loudness, so
  /// voice chat apps don't gate quiet music out.
  bool micLevel = true;

  /// Your own voice is silenced in the mic mix and the virtual mic: only
  /// what is sent into them (soundboard, text to speech, apps) goes out.
  bool voiceMuted = false;

  /// Virtual mic (Soundboard): the playback side of a virtual cable (e.g.
  /// "CABLE Input"); apps record its other side ("CABLE Output").
  String? virtualMicId;

  /// The real microphone whose voice is passed into the virtual mic
  /// (null = the Windows default microphone).
  String? virtualMicVoiceId;

  /// Pass your voice into the virtual mic.
  bool virtualMicVoice = true;

  List<MixerDevice> captureDevices = [];
  bool micInstalled = false;
  bool micBusy = false;

  /// The mic currently selected in the UI (falls back to the Windows
  /// communications / default microphone).
  MixerDevice? get selectedMic {
    if (captureDevices.isEmpty) return null;
    return captureDevices.where((d) => d.id == micDeviceId).firstOrNull ??
        captureDevices.where((d) => d.isDefault).firstOrNull ??
        captureDevices.first;
  }

  static final _virtualHint = RegExp(
    r'cable|virtual|vb-audio|voicemeeter|vac|obs|stream|loopback|sonar',
    caseSensitive: false,
  );

  /// Devices that look like virtual cables (shown first in stream pickers).
  List<MixerDevice> get virtualDevices =>
      devices.where((d) => _virtualHint.hasMatch(d.name)).toList();
  static const channelIds = ['game', 'chat', 'media', 'aux'];

  final Map<String, MixerChannel> channels = {
    'game': MixerChannel('game', 'Game'),
    'chat': MixerChannel('chat', 'Chat'),
    'media': MixerChannel('media', 'Media'),
    'aux': MixerChannel('aux', 'Aux'),
  };

  /// exe (lower-case) -> channel id
  final Map<String, String> assignments = {};

  /// exe (lower-case) -> per-app volume inside its channel (0..1)
  final Map<String, double> appVolumes = {};

  bool _enabled = false;
  bool get enabled => _enabled;

  List<MixerDevice> devices = [];
  List<MixerApp> apps = [];
  final Map<String, ui.Image> icons = {};
  String? lastError;

  Timer? _timer;
  bool _refreshing = false;

  // What we last applied per pid, so we only touch sessions on change and
  // don't fight the user's Windows volume mixer every tick.
  final Map<int, String> _routedPid = {};
  final Map<int, String> _volumePid = {};

  File get _configFile {
    final appData = Platform.environment['APPDATA'] ?? '.';
    return File('$appData\\ViPER4Windows\\mixer.json');
  }

  Future<void> start() async {
    _load();
    // Native channel is registered right after the engine starts; give it a
    // moment so the first call isn't a MissingPluginException.
    await Future.delayed(const Duration(seconds: 1));
    await refresh();
    _timer ??= Timer.periodic(const Duration(seconds: 2), (_) => refresh());
  }

  void _load() {
    try {
      if (!_configFile.existsSync()) return;
      final j =
          jsonDecode(_configFile.readAsStringSync()) as Map<String, dynamic>;
      _enabled = j['enabled'] as bool? ?? false;
      final ch = j['channels'] as Map<String, dynamic>? ?? {};
      ch.forEach((id, v) {
        final c = channels[id];
        if (c == null || v is! Map) return;
        c.deviceId = v['deviceId'] as String?;
        c.volume = (v['volume'] as num?)?.toDouble() ?? 1.0;
        c.muted = v['muted'] as bool? ?? false;
        c.stream = v['stream'] as bool? ?? false;
        c.streamVolume = (v['streamVolume'] as num?)?.toDouble() ?? 1.0;
        c.streamDeviceId = v['streamDeviceId'] as String?;
        c.mic = v['mic'] as bool? ?? false;
        c.micVolume = (v['micVolume'] as num?)?.toDouble() ?? 0.5;
      });
      streamEnabled = j['streamEnabled'] as bool? ?? false;
      final mi = j['micInput'];
      if (mi is Map) micInput.load(mi);
      micMixEnabled = j['micMixEnabled'] as bool? ?? false;
      micDeviceId = j['micDeviceId'] as String?;
      voiceGain = (j['voiceGain'] as num?)?.toDouble() ?? 1.0;
      micLevel = j['micLevel'] as bool? ?? true;
      voiceMuted = j['voiceMuted'] is bool ? j['voiceMuted'] as bool : false;
      virtualMicId = j['virtualMicId'] is String ? j['virtualMicId'] : null;
      virtualMicVoiceId = j['virtualMicVoiceId'] is String
          ? j['virtualMicVoiceId']
          : null;
      virtualMicVoice = j['virtualMicVoice'] is bool
          ? j['virtualMicVoice'] as bool
          : true;
      streamDeviceId = j['streamDeviceId'] as String?;
      (j['assignments'] as Map<String, dynamic>? ?? {}).forEach((k, v) {
        if (v is String && channels.containsKey(v)) assignments[k] = v;
      });
      (j['appVolumes'] as Map<String, dynamic>? ?? {}).forEach((k, v) {
        if (v is num) appVolumes[k] = v.toDouble();
      });
    } catch (e) {
      _log.error('load mixer.json failed: $e');
    }
  }

  void _save() {
    try {
      _configFile.parent.createSync(recursive: true);
      _configFile.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'enabled': _enabled,
          'channels': channels.map((k, v) => MapEntry(k, v.toJson())),
          'assignments': assignments,
          'appVolumes': appVolumes,
          'streamEnabled': streamEnabled,
          'streamDeviceId': streamDeviceId,
          'micInput': micInput.toJson(),
          'micMixEnabled': micMixEnabled,
          'micDeviceId': micDeviceId,
          'voiceGain': voiceGain,
          'micLevel': micLevel,
          'voiceMuted': voiceMuted,
          'virtualMicId': virtualMicId,
          'virtualMicVoiceId': virtualMicVoiceId,
          'virtualMicVoice': virtualMicVoice,
        }),
      );
    } catch (e) {
      _log.error('save mixer.json failed: $e');
    }
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final caps =
          await _channel.invokeListMethod<dynamic>('listCaptureDevices') ?? [];
      captureDevices = caps.map((d) {
        final m = Map<String, dynamic>.from(d as Map);
        return MixerDevice(
          m['id'] as String,
          m['name'] as String,
          m['isDefault'] as bool? ?? false,
        );
      }).toList();
      final mic = selectedMic;
      micInstalled =
          mic != null &&
          (await _registryChannel.invokeMethod<bool>('micMixInstalled', {
                'endpoint_id': mic.id,
              }) ??
              false);

      final devs =
          await _channel.invokeListMethod<dynamic>('listDevices') ?? [];
      devices = devs.map((d) {
        final m = Map<String, dynamic>.from(d as Map);
        return MixerDevice(
          m['id'] as String,
          m['name'] as String,
          m['isDefault'] as bool? ?? false,
        );
      }).toList();

      final raw =
          await _channel.invokeListMethod<dynamic>('listSessions') ?? [];
      final grouped = <String, List<Map<String, dynamic>>>{};
      for (final s in raw) {
        final m = Map<String, dynamic>.from(s as Map);
        final exe = (m['exe'] as String).toLowerCase();
        if (exe == '__system__' || exe == 'viper4windows.exe') continue;
        grouped.putIfAbsent(exe, () => []).add(m);
      }
      final list = <MixerApp>[];
      grouped.forEach((exe, sessions) {
        final first = sessions.first;
        final active = sessions.any((s) => s['active'] == true);
        list.add(
          MixerApp(
            exe: exe,
            name: first['name'] as String,
            path: first['path'] as String,
            pids: sessions.map((s) => s['pid'] as int).toList(),
            active: active,
            volume: (first['volume'] as num).toDouble(),
            muted: first['muted'] as bool,
            devices: {
              for (final s in sessions)
                ...(s['devices'] as List).cast<String>(),
            }.toList(),
            iconBgra: first['icon'] as Uint8List?,
          ),
        );
        _ensureIcon(exe, first['icon'] as Uint8List?);
      });
      list.sort((a, b) {
        if (a.active != b.active) return a.active ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      apps = list;

      // Forget pids that no longer exist.
      final live = {for (final a in apps) ...a.pids};
      _routedPid.removeWhere((pid, _) => !live.contains(pid));
      _volumePid.removeWhere((pid, _) => !live.contains(pid));

      await _enforce();
      await _syncStream();
      lastError = null;
    } on PlatformException catch (e) {
      lastError = e.message;
      _log.error('mixer refresh failed: ${e.code} ${e.message}');
    } catch (e) {
      lastError = '$e';
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  void _ensureIcon(String exe, Uint8List? bgra) {
    if (bgra == null || bgra.length != 32 * 32 * 4 || icons.containsKey(exe)) {
      return;
    }
    ui.decodeImageFromPixels(bgra, 32, 32, ui.PixelFormat.bgra8888, (img) {
      icons[exe] = img;
      notifyListeners();
    });
  }

  String _targetDevice(String exe) {
    final ch = channels[assignments[exe]];
    return ch?.deviceId ?? '';
  }

  /// Quietest level used instead of a real mute while a channel is LIVE:
  /// -80 dB is inaudible for you, but the stream engine can still capture it
  /// (it is boosted back by the inverse gain, in float, without loss).
  static const _liveMuteFloor = 0.0001;

  // Ducking (VoiceService): channels in [_duckChannels] play at [_duckGain].
  double _duckGain = 1.0;
  Set<String> _duckChannels = const {};

  /// Lowers the given channels (for you, and for the stream copy) to [gain].
  Future<void> setDuck(double gain, Set<String> channelIds) async {
    if ((gain - _duckGain).abs() < 0.001 &&
        channelIds.length == _duckChannels.length &&
        channelIds.containsAll(_duckChannels)) {
      return;
    }
    _duckGain = gain;
    _duckChannels = Set.of(channelIds);
    await _enforce();
  }

  /// Loudest current peak (0..1) of the apps placed in [channelId].
  Future<double> channelPeak(String channelId) async {
    final pids = [
      for (final a in apps)
        if (assignments[a.exe] == channelId) ...a.pids,
    ];
    if (pids.isEmpty) return 0;
    try {
      return await _channel.invokeMethod<double>('peak', {'pids': pids}) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Channel is being captured (stream and/or mic), so "mute for me" must not
  /// be a real mute.
  bool _isLive(MixerChannel ch) =>
      (streamEnabled && ch.stream) || (micMixEnabled && ch.mic);

  /// What the app should play at for *you* (the session volume).
  /// [ducked]: include ducking. The stream gain uses the un-ducked volume,
  /// so the stream copy is ducked exactly like what you hear.
  (double, bool) _targetVolume(String exe, {bool ducked = true}) {
    final ch = channels[assignments[exe]];
    final appVol = appVolumes[exe] ?? 1.0;
    if (ch == null) return (appVol, false);
    final duck = ducked && _duckChannels.contains(ch.id) ? _duckGain : 1.0;
    var vol = ch.volume * appVol * duck;
    if (ch.muted || vol < _liveMuteFloor) {
      // A real mute would also silence the stream copy.
      if (_isLive(ch)) return (_liveMuteFloor, false);
      return (vol, true);
    }
    return (vol, false);
  }

  /// Gain the stream engine applies to an app so the stream level only
  /// depends on the channel's Stream slider, not on what you hear.
  /// Slider position (0..1) to gain for the Stream and In-mic sends. Hearing
  /// is logarithmic, so a linear slider was loud from about 20% up and only
  /// changed near the bottom. Cubic: 50% = -18 dB, 25% = -36 dB.
  static double sendTaper(double v) {
    final c = v.clamp(0.0, 1.0);
    return c * c * c;
  }

  double _streamGain(String exe, {bool forMic = false, bool leveled = false}) {
    final ch = channels[assignments[exe]];
    if (ch == null) return 0;
    final appVol = appVolumes[exe] ?? 1.0;
    final (sessionVol, muted) = _targetVolume(exe, ducked: false);
    if (muted) return 0;
    final level = sendTaper(forMic ? ch.micVolume : ch.streamVolume);
    // Captured audio already includes your "You" volume; undo it so the send
    // does not change with it. Auto level (mic) evens the input out itself.
    final g = leveled
        ? level * appVol
        : level * appVol / sessionVol.clamp(_liveMuteFloor, 1.0);
    return g.clamp(0.0, 1.0 / _liveMuteFloor);
  }

  /// Routing (moving apps between devices) only while "Routing" is on;
  /// channel / app volumes always apply to apps placed in a channel.
  Future<void> _enforce({bool force = false}) async {
    for (final app in apps) {
      final assigned = assignments.containsKey(app.exe);
      if (!assigned && !appVolumes.containsKey(app.exe) && !force) continue;

      if (_enabled) {
        final dev = _targetDevice(app.exe);
        final toRoute = app.pids
            .where((p) => force || _routedPid[p] != dev)
            .toList();
        if (toRoute.isNotEmpty && (assigned || force)) {
          try {
            await _channel.invokeMethod('route', {
              'pids': toRoute,
              'deviceId': dev,
            });
            for (final p in toRoute) {
              _routedPid[p] = dev;
            }
          } on PlatformException catch (e) {
            lastError = 'Routing ${app.name} failed: ${e.message}';
            _log.error(lastError!);
          }
        }
      }

      final (vol, muted) = _targetVolume(app.exe);
      final key = '${vol.toStringAsFixed(5)}|$muted';
      // Re-apply when our target changed, or when the session drifted (e.g.
      // changed in the Windows volume mixer) – the stream gain relies on it.
      final drifted = (app.volume - vol).abs() > 0.005 || app.muted != muted;
      final toVol = app.pids
          .where((p) => force || _volumePid[p] != key || drifted)
          .toList();
      if (toVol.isNotEmpty) {
        await _channel.invokeMethod('setVolume', {
          'pids': toVol,
          'volume': vol,
          'muted': muted,
        });
        for (final p in toVol) {
          _volumePid[p] = key;
        }
      }
    }
  }

  Future<void> _restoreApp(MixerApp app) async {
    try {
      await _channel.invokeMethod('setVolume', {
        'pids': app.pids,
        'volume': appVolumes[app.exe] ?? 1.0,
        'muted': false,
      });
    } catch (_) {}
    for (final p in app.pids) {
      _volumePid.remove(p);
    }
  }

  Future<void> setEnabled(bool v) async {
    _enabled = v;
    _save();
    if (v) {
      _routedPid.clear();
      await _enforce();
    } else {
      // Hand devices back to the Windows default (volumes stay per channel).
      for (final app in apps) {
        if (!assignments.containsKey(app.exe)) continue;
        try {
          await _channel.invokeMethod('route', {
            'pids': app.pids,
            'deviceId': '',
          });
        } catch (_) {}
      }
      _routedPid.clear();
    }
    notifyListeners();
  }

  /// Drag & drop: [channelId] null = back to "System default".
  Future<void> assign(String exe, String? channelId) async {
    if (channelId == null) {
      assignments.remove(exe);
    } else {
      assignments[exe] = channelId;
    }
    _save();
    final app = apps.where((a) => a.exe == exe).firstOrNull;
    if (app != null) {
      for (final p in app.pids) {
        _routedPid.remove(p);
        _volumePid.remove(p);
      }
      if (channelId == null) {
        if (_enabled) {
          await _channel.invokeMethod('route', {
            'pids': app.pids,
            'deviceId': '',
          });
          for (final p in app.pids) {
            _routedPid[p] = '';
          }
        }
        await _restoreApp(app);
      }
      await _enforce();
    }
    await _syncStream();
    notifyListeners();
  }

  Future<void> setChannelDevice(String channelId, String? deviceId) async {
    channels[channelId]!.deviceId = deviceId;
    _save();
    if (_enabled) await _enforce();
    notifyListeners();
  }

  /// "You" slider: what you hear. The stream level is compensated.
  Future<void> setChannelVolume(String channelId, double v) async {
    channels[channelId]!.volume = v;
    _save();
    await _enforce();
    await _syncStream();
    notifyListeners();
  }

  /// Mute for you only; LIVE channels keep streaming.
  Future<void> setChannelMuted(String channelId, bool m) async {
    channels[channelId]!.muted = m;
    _save();
    await _enforce();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setAppVolume(String exe, double v) async {
    appVolumes[exe] = v;
    _save();
    await _enforce();
    await _syncStream();
    notifyListeners();
  }

  // ---------------------------------------------------------------- stream

  /// Builds the stream-mix config (device -> captured processes + gain) and
  /// sends it to the native engine when it changed.
  Future<void> _syncStream({bool force = false}) async {
    final outputs = <String, List<Map<String, dynamic>>>{};
    if (streamEnabled) {
      for (final id in channelIds) {
        final ch = channels[id]!;
        if (!ch.stream) continue;
        final dev = ch.streamDeviceId ?? streamDeviceId;
        if (dev == null || dev.isEmpty) continue;
        // Straight into the microphone (no cable): needs the Mic Mix driver.
        if (dev == micSinkId && !micInstalled) continue;
        final list = outputs.putIfAbsent(dev, () => []);
        for (final app in apps.where((a) => assignments[a.exe] == id)) {
          final gain = _streamGain(
            app.exe,
            leveled: dev == micSinkId && micLevel,
          );
          for (final pid in app.pids) {
            list.add({
              'pid': pid,
              'gain': double.parse(gain.toStringAsFixed(4)),
            });
          }
        }
      }
    }
    // Microphone input channel.
    final micDev = micInputDevice;
    if (streamEnabled && micInput.stream && micDev != null) {
      final dev = micInput.streamDeviceId ?? streamDeviceId;
      // Your voice is already in the mic: sending it there again would echo.
      if (dev != null &&
          dev.isEmpty == false &&
          dev != micSinkId &&
          !micInputLoops) {
        outputs.putIfAbsent(dev, () => []).add({
          'captureDeviceId': micDev.id,
          'gain': micInput.muted
              ? 0.0
              : double.parse(micInput.volume.toStringAsFixed(3)),
        });
      }
    }
    if (micMixEnabled && micInstalled) {
      final list = outputs.putIfAbsent(micSinkId, () => []);
      // Apps already sent LIVE straight into the mic are not added twice.
      final live = {for (final s in list) s['pid']};
      for (final id in channelIds) {
        final ch = channels[id]!;
        if (!ch.mic) continue;
        for (final app in apps.where((a) => assignments[a.exe] == id)) {
          final gain = _streamGain(app.exe, forMic: true, leveled: micLevel);
          for (final pid in app.pids) {
            if (live.contains(pid)) continue;
            list.add({
              'pid': pid,
              'gain': double.parse(gain.toStringAsFixed(4)),
            });
          }
        }
      }
    }
    // "Mute my voice": the mic mix stays open (an idle mic mix lets the
    // voice through), with the voice at 0.
    if (voiceMuted && micInstalled) outputs.putIfAbsent(micSinkId, () => []);
    // Virtual mic: your voice from the real mic, unless muted.
    final vm = virtualMicId;
    final voiceMic = virtualMicVoiceMic;
    if (vm != null &&
        vm.isNotEmpty &&
        virtualMicVoice &&
        !voiceMuted &&
        voiceMic != null &&
        !virtualMicLoops) {
      final list = outputs.putIfAbsent(vm, () => []);
      // Not twice when the Microphone channel already streams it there.
      if (!list.any((s) => s['captureDeviceId'] == voiceMic.id)) {
        list.add({'captureDeviceId': voiceMic.id, 'gain': 1.0});
      }
    }
    final cfg = {
      'micVoiceGain': voiceMuted
          ? 0.0
          : double.parse(voiceGain.toStringAsFixed(3)),
      'micLevel': micLevel,
      'outputs': [
        for (final e in outputs.entries)
          {'deviceId': e.key, 'sources': e.value},
      ],
    };
    final key = jsonEncode(cfg);
    try {
      if (force || key != _lastStreamConfig) {
        await _streamChannel.invokeMethod('setConfig', cfg);
        _lastStreamConfig = key;
      }
      final st = await _streamChannel.invokeListMethod<dynamic>('status') ?? [];
      streamStatus = st.map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return StreamOutputStatus(
          m['deviceId'] as String,
          m['ok'] as bool? ?? false,
          m['error'] as String? ?? '',
          m['sources'] as int? ?? 0,
          m['failedSources'] as int? ?? 0,
          m['sourceError'] as String? ?? '',
          micApoActive: m['micApoActive'] as bool? ?? false,
          micApoRate: m['micApoRate'] as int? ?? 0,
        );
      }).toList();
    } on PlatformException catch (e) {
      lastError = 'Stream engine: ${e.message}';
    }
  }

  StreamOutputStatus? statusFor(String? deviceId) =>
      streamStatus.where((s) => s.deviceId == deviceId).firstOrNull;

  /// True when a channel would play into the same device it streams to
  /// (you'd hear it twice / OBS would get it twice).
  bool streamLoops(String channelId) {
    final ch = channels[channelId]!;
    final dev = ch.streamDeviceId ?? streamDeviceId;
    return ch.stream && dev != null && _enabled && ch.deviceId == dev;
  }

  // ------------------------------------------------------- microphone input

  /// The microphone the Microphone channel captures (selected or default).
  MixerDevice? get micInputDevice {
    if (captureDevices.isEmpty) return null;
    return captureDevices.where((d) => d.id == micInput.deviceId).firstOrNull ??
        captureDevices.where((d) => d.isDefault).firstOrNull ??
        captureDevices.first;
  }

  static String? _cableName(String name) {
    final m = RegExp(r'\(([^)]*)\)\s*$').firstMatch(name);
    final inner = m?.group(1);
    if (inner == null) return null;
    return RegExp(
          r'cable|virtual|voicemeeter',
          caseSensitive: false,
        ).hasMatch(inner)
        ? inner.toLowerCase()
        : null;
  }

  /// True when the Microphone channel would capture a cable's output and play
  /// it back into the same cable (endless feedback loop) — e.g. the Windows
  /// default mic was set to "CABLE Output".
  bool get micInputLoops {
    final mic = micInputDevice;
    if (mic == null) return false;
    final target = micInput.streamDeviceId ?? streamDeviceId;
    final out = devices.where((d) => d.id == target).firstOrNull;
    if (out == null) return false;
    final a = _cableName(mic.name);
    return a != null && a == _cableName(out.name);
  }

  Future<void> _micInputChanged() async {
    _save();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setMicInputDevice(String? id) async {
    micInput.deviceId = (id == null || id.isEmpty) ? null : id;
    await _micInputChanged();
  }

  Future<void> setMicInputVolume(double v) async {
    micInput.volume = v;
    await _micInputChanged();
  }

  Future<void> setMicInputMuted(bool m) async {
    micInput.muted = m;
    await _micInputChanged();
  }

  Future<void> setMicInputStream(bool v) async {
    micInput.stream = v;
    await _micInputChanged();
  }

  Future<void> setMicInputStreamDevice(String? id) async {
    micInput.streamDeviceId = (id == null || id.isEmpty) ? null : id;
    await _micInputChanged();
  }

  // ---------------------------------------------------------------- mic mix

  Future<void> setMicMixEnabled(bool v) async {
    micMixEnabled = v;
    _save();
    await _enforce();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setMicDevice(String? id) async {
    micDeviceId = (id == null || id.isEmpty) ? null : id;
    _save();
    await refresh();
  }

  Future<void> setMicLevel(bool v) async {
    micLevel = v;
    _save();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setVoiceMuted(bool v) async {
    voiceMuted = v;
    _save();
    await _syncStream();
    notifyListeners();
  }

  /// The real mic passed into the virtual mic (selected or default; never
  /// a virtual cable's own output).
  MixerDevice? get virtualMicVoiceMic {
    final real = captureDevices.where((d) => _cableName(d.name) == null);
    return real.where((d) => d.id == virtualMicVoiceId).firstOrNull ??
        real.where((d) => d.isDefault).firstOrNull ??
        real.firstOrNull;
  }

  /// True when the voice mic is the same cable as the virtual mic (it would
  /// play into itself).
  bool get virtualMicLoops {
    final mic = virtualMicVoiceMic;
    final out = devices.where((d) => d.id == virtualMicId).firstOrNull;
    if (mic == null || out == null) return false;
    final a = _cableName(mic.name);
    return a != null && a == _cableName(out.name);
  }

  /// Routes the virtual mic: [id] is the cable's playback side (null = off).
  Future<void> setVirtualMic(
    String? id, {
    String? voiceMicId,
    bool? voice,
  }) async {
    virtualMicId = (id == null || id.isEmpty) ? null : id;
    if (voiceMicId != null) {
      virtualMicVoiceId = voiceMicId.isEmpty ? null : voiceMicId;
    }
    if (voice != null) virtualMicVoice = voice;
    _save();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setVoiceGain(double v) async {
    voiceGain = v;
    _save();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setChannelMic(String channelId, bool v) async {
    channels[channelId]!.mic = v;
    _save();
    await _enforce();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setChannelMicVolume(String channelId, double v) async {
    channels[channelId]!.micVolume = v;
    _save();
    await _syncStream();
    notifyListeners();
  }

  /// Installs (or removes) the Mic Mix APO on the selected microphone and
  /// restarts Windows audio. Returns an error message, or null on success.
  Future<String?> installMicMix({bool remove = false}) async {
    final mic = selectedMic;
    if (mic == null) return 'No microphone found';
    micBusy = true;
    notifyListeners();
    try {
      await _registryChannel.invokeMethod<bool>(
        remove ? 'uninstallMicMix' : 'installMicMix',
        {'endpoint_id': mic.id},
      );
      micDeviceId = mic.id;
      if (!remove) micMixEnabled = true;
      _save();
      await Process.run('sc.exe', ['stop', 'Audiosrv']);
      await Future.delayed(const Duration(seconds: 2));
      await Process.run('sc.exe', ['start', 'Audiosrv']);
      await Future.delayed(const Duration(seconds: 1));
      _lastStreamConfig = '';
      await refresh();
      return null;
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    } finally {
      micBusy = false;
      notifyListeners();
    }
  }

  Future<void> setStreamEnabled(bool v) async {
    streamEnabled = v;
    _save();
    await _enforce();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setStreamDevice(String? id) async {
    streamDeviceId = (id == null || id.isEmpty) ? null : id;
    _save();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setChannelStream(String channelId, bool v) async {
    channels[channelId]!.stream = v;
    _save();
    await _enforce();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setChannelStreamVolume(String channelId, double v) async {
    channels[channelId]!.streamVolume = v;
    _save();
    await _syncStream();
    notifyListeners();
  }

  Future<void> setChannelStreamDevice(String channelId, String? id) async {
    channels[channelId]!.streamDeviceId = (id == null || id.isEmpty)
        ? null
        : id;
    _save();
    await _syncStream();
    notifyListeners();
  }

  String deviceName(String? id) {
    if (id == null || id.isEmpty) return 'System default';
    if (id == micSinkId) return 'Microphone (no cable)';
    return devices.where((d) => d.id == id).firstOrNull?.name ??
        'Disconnected device';
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
