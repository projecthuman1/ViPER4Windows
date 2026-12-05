import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/mixer_service.dart';

/// Microphone effects (run by the ViPER Mic driver on your microphone),
/// mic monitoring and ducking.
class VoiceSettings {
  bool enabled = false;
  bool ns = true;
  double nsAmount = 1.0;
  bool gate = false;
  double gateThreshold = -50;
  bool comp = false;
  double compThreshold = -24;
  double compRatio = 3;
  double compMakeup = 6;
  bool eq = false;
  double lowCut = 80;
  double bass = 0;
  double presence = 0;
  double air = 0;
  double outGain = 0;

  bool monitor = false;
  String? monitorDevice; // null = default output
  double monitorVolume = 0.8;

  bool duck = false;
  bool duckOnMyVoice = true;
  bool duckOnChat = false;
  double duckAmount = 12; // dB
  Set<String> duckChannels = {'game', 'media'};

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'ns': ns,
    'nsAmount': nsAmount,
    'gate': gate,
    'gateThreshold': gateThreshold,
    'comp': comp,
    'compThreshold': compThreshold,
    'compRatio': compRatio,
    'compMakeup': compMakeup,
    'eq': eq,
    'lowCut': lowCut,
    'bass': bass,
    'presence': presence,
    'air': air,
    'outGain': outGain,
    'monitor': monitor,
    'monitorDevice': monitorDevice,
    'monitorVolume': monitorVolume,
    'duck': duck,
    'duckOnMyVoice': duckOnMyVoice,
    'duckOnChat': duckOnChat,
    'duckAmount': duckAmount,
    'duckChannels': duckChannels.toList(),
  };

  /// The part the driver needs.
  Map<String, dynamic> driverParams() => {
    'enabled': enabled,
    'ns': ns,
    'nsAmount': nsAmount,
    'gate': gate,
    'gateThreshold': gateThreshold,
    'comp': comp,
    'compThreshold': compThreshold,
    'compRatio': compRatio,
    'compMakeup': compMakeup,
    'eq': eq,
    'lowCut': lowCut,
    'bass': bass,
    'presence': presence,
    'air': air,
    'outGain': outGain,
  };

  static double _d(Object? v, double def, double lo, double hi) =>
      ((v as num?)?.toDouble() ?? def).clamp(lo, hi);

  void load(Map j) {
    enabled = j['enabled'] as bool? ?? enabled;
    ns = j['ns'] as bool? ?? ns;
    nsAmount = _d(j['nsAmount'], nsAmount, 0, 1);
    gate = j['gate'] as bool? ?? gate;
    gateThreshold = _d(j['gateThreshold'], gateThreshold, -80, -10);
    comp = j['comp'] as bool? ?? comp;
    compThreshold = _d(j['compThreshold'], compThreshold, -50, 0);
    compRatio = _d(j['compRatio'], compRatio, 1, 20);
    compMakeup = _d(j['compMakeup'], compMakeup, 0, 24);
    eq = j['eq'] as bool? ?? eq;
    lowCut = _d(j['lowCut'], lowCut, 0, 300);
    bass = _d(j['bass'], bass, -12, 12);
    presence = _d(j['presence'], presence, -12, 12);
    air = _d(j['air'], air, -12, 12);
    outGain = _d(j['outGain'], outGain, -24, 24);
    monitor = j['monitor'] as bool? ?? monitor;
    monitorDevice = j['monitorDevice'] as String?;
    monitorVolume = _d(j['monitorVolume'], monitorVolume, 0, 1);
    duck = j['duck'] as bool? ?? duck;
    duckOnMyVoice = j['duckOnMyVoice'] as bool? ?? duckOnMyVoice;
    duckOnChat = j['duckOnChat'] as bool? ?? duckOnChat;
    duckAmount = _d(j['duckAmount'], duckAmount, 1, 40);
    final ch = j['duckChannels'];
    if (ch is List) duckChannels = ch.whereType<String>().toSet();
  }
}

/// One-click starting points for the voice effects.
class VoicePreset {
  final String name;
  final String description;
  final void Function(VoiceSettings s) apply;
  const VoicePreset(this.name, this.description, this.apply);
}

final voicePresets = <VoicePreset>[
  VoicePreset('Clean', 'Only removes background noise.', (s) {
    s
      ..enabled = true
      ..ns = true
      ..nsAmount = 1
      ..gate = false
      ..comp = false
      ..eq = false
      ..outGain = 0;
  }),
  VoicePreset(
    'Broadcast',
    'Noise removal, gate, warm EQ and compression: '
        'the "streamer mic" sound.',
    (s) {
      s
        ..enabled = true
        ..ns = true
        ..nsAmount = 1
        ..gate = true
        ..gateThreshold = -50
        ..eq = true
        ..lowCut = 90
        ..bass = 2
        ..presence = 3
        ..air = 2
        ..comp = true
        ..compThreshold = -24
        ..compRatio = 3
        ..compMakeup = 6
        ..outGain = 0;
    },
  ),
  VoicePreset('Podcast', 'Natural, even voice with gentle compression.', (s) {
    s
      ..enabled = true
      ..ns = true
      ..nsAmount = 0.9
      ..gate = false
      ..eq = true
      ..lowCut = 80
      ..bass = 0
      ..presence = 2
      ..air = 1
      ..comp = true
      ..compThreshold = -20
      ..compRatio = 2.5
      ..compMakeup = 4
      ..outGain = 0;
  }),
  VoicePreset(
    'Loud room',
    'Strong noise removal and a tight gate for noisy '
        'places (fans, keyboards).',
    (s) {
      s
        ..enabled = true
        ..ns = true
        ..nsAmount = 1
        ..gate = true
        ..gateThreshold = -42
        ..eq = true
        ..lowCut = 120
        ..bass = 0
        ..presence = 2
        ..air = 0
        ..comp = true
        ..compThreshold = -22
        ..compRatio = 3
        ..compMakeup = 5
        ..outGain = 0;
    },
  ),
];

/// What the mic driver reports.
class VoiceStatus {
  final bool apoActive;
  final int rate;
  final int channels;
  final double inPeak;
  final double outPeak;
  final double vad;
  final double gateGain;
  final double compGr;
  final bool nsActive;
  final bool talking;
  final bool monitorRunning;
  final String monitorError;

  const VoiceStatus({
    this.apoActive = false,
    this.rate = 0,
    this.channels = 0,
    this.inPeak = 0,
    this.outPeak = 0,
    this.vad = 0,
    this.gateGain = 1,
    this.compGr = 0,
    this.nsActive = false,
    this.talking = false,
    this.monitorRunning = false,
    this.monitorError = '',
  });

  factory VoiceStatus.fromMap(Map m) {
    double d(String k) => (m[k] as num?)?.toDouble() ?? 0;
    return VoiceStatus(
      apoActive: m['apoActive'] as bool? ?? false,
      rate: (m['rate'] as num?)?.toInt() ?? 0,
      channels: (m['channels'] as num?)?.toInt() ?? 0,
      inPeak: d('inPeak'),
      outPeak: d('outPeak'),
      vad: d('vad'),
      gateGain: m.containsKey('gateGain') ? d('gateGain') : 1,
      compGr: d('compGr'),
      nsActive: m['nsActive'] as bool? ?? false,
      talking: m['talking'] as bool? ?? false,
      monitorRunning: m['monitorRunning'] as bool? ?? false,
      monitorError: m['monitorError'] as String? ?? '',
    );
  }

  /// RNNoise needs a rate that is a multiple of 100 Hz (e.g. not 22050).
  bool get nsSupported => rate == 0 || rate % 100 == 0;
}

/// Ducking: how far to lower the ducked channels, as a smooth envelope.
/// Pure logic (tested): call [tick] every [VoiceService.tickMs].
class DuckEnvelope {
  double _db = 0; // current attenuation (>= 0)
  int _holdTicks = 0;

  double get attenuationDb => _db;
  double get gain => math.pow(10, -_db / 20).toDouble();

  /// [trigger]: someone is talking. Fast attack (~0.2 s), hold 0.5 s, slow
  /// release (~1 s).
  void tick(bool trigger, double amountDb) {
    if (trigger) {
      _holdTicks = 5;
    } else if (_holdTicks > 0) {
      _holdTicks--;
    }
    final target = _holdTicks > 0 ? amountDb : 0.0;
    if (_db < target) {
      _db = math.min(target, _db + amountDb / 2);
    } else if (_db > target) {
      _db = math.max(target, _db - math.max(amountDb, 1) / 10);
    }
  }

  void reset() {
    _db = 0;
    _holdTicks = 0;
  }
}

class VoiceService extends ChangeNotifier {
  VoiceService._();
  static final VoiceService instance = VoiceService._();

  static const tickMs = 100;
  static const _channel = MethodChannel('v4w/voice');
  final _log = AppLogger('Voice');

  final settings = VoiceSettings();
  VoiceStatus status = const VoiceStatus();
  String? error;
  final duck = DuckEnvelope();
  bool chatTalking = false;

  Timer? _timer;
  Timer? _saveTimer;
  int _tick = 0;
  bool _polling = false;

  File get _file =>
      File('${Platform.environment['APPDATA']}\\ViPER4Windows\\voice.json');

  Future<void> start() async {
    try {
      if (_file.existsSync()) {
        settings.load(jsonDecode(_file.readAsStringSync()) as Map);
      }
    } catch (e) {
      _log.error('load voice.json failed: $e');
    }
    await _push();
    await _pushMonitor();
    _timer ??= Timer.periodic(
      const Duration(milliseconds: tickMs),
      (_) => _poll(),
    );
    _log.info(
      'started: effects=${settings.enabled} monitor=${settings.monitor} '
      'duck=${settings.duck}',
    );
  }

  /// Re-reads voice.json (after a backup restore).
  Future<void> reload() async {
    await start();
    notifyListeners();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _push() async {
    try {
      await _channel.invokeMethod('setParams', settings.driverParams());
      error = null;
    } on PlatformException catch (e) {
      error = e.message;
      _log.error('setParams failed: ${e.message}');
    } on MissingPluginException {
      // tests
    }
  }

  String _pushedMicId = '';
  String _micId() => MixerService.instance.selectedMic?.id ?? '';

  Future<void> _pushMonitor() async {
    _pushedMicId = _micId();
    _log.info(
      'monitor ${settings.monitor ? "on" : "off"} '
      'device=${settings.monitorDevice ?? "default"}',
    );
    try {
      await _channel.invokeMethod('setMonitor', {
        'enabled': settings.monitor,
        'deviceId': settings.monitorDevice ?? '',
        // The mic is kept open while monitoring, so the ViPER Mic driver runs
        // even when no other app records.
        'micId': _micId(),
        'volume': settings.monitorVolume,
      });
    } on PlatformException catch (e) {
      _log.error('setMonitor failed: ${e.message}');
    } on MissingPluginException {
      // tests
    }
  }

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () {
      try {
        _file.parent.createSync(recursive: true);
        _file.writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(settings.toJson()),
        );
      } catch (e) {
        _log.error('save voice.json failed: $e');
      }
    });
  }

  /// Change voice effect settings.
  Future<void> update(void Function(VoiceSettings s) fn) async {
    fn(settings);
    _save();
    notifyListeners();
    await _push();
  }

  Future<void> applyPreset(VoicePreset p) => update(p.apply);

  Future<void> updateMonitor(void Function(VoiceSettings s) fn) async {
    fn(settings);
    _save();
    notifyListeners();
    await _pushMonitor();
  }

  /// Ducking settings (no driver call needed).
  Future<void> updateDuck(void Function(VoiceSettings s) fn) async {
    fn(settings);
    _save();
    notifyListeners();
    if (!settings.duck) {
      duck.reset();
      await MixerService.instance.setDuck(1.0, const {});
    }
  }

  Future<void> _poll() async {
    if (_polling) return;
    final ducking = settings.duck;
    if (!hasListeners && !ducking && !settings.monitor) return;
    _polling = true;
    try {
      // The mixer finds the microphone after start-up / when it changes.
      if (settings.monitor && _micId() != _pushedMicId) await _pushMonitor();
      try {
        final m = await _channel.invokeMapMethod<String, dynamic>('status');
        if (m != null) {
          final prev = status;
          status = VoiceStatus.fromMap(m);
          if (prev.monitorRunning != status.monitorRunning ||
              prev.monitorError != status.monitorError) {
            _log.info(
              'monitor running=${status.monitorRunning} '
              'error="${status.monitorError}"',
            );
          }
          if (prev.apoActive != status.apoActive) {
            _log.info(
              'mic driver active=${status.apoActive} '
              '(${status.rate} Hz, ${status.channels} ch)',
            );
          }
        }
      } catch (_) {}

      if (ducking) {
        // Chat peaks enumerate all audio sessions: every 2nd tick is enough.
        if (settings.duckOnChat && _tick % 2 == 0) {
          final p = await MixerService.instance.channelPeak('chat');
          chatTalking = p > 0.03; // ~ -30 dBFS
        } else if (!settings.duckOnChat) {
          chatTalking = false;
        }
        final trigger =
            (settings.duckOnMyVoice && status.apoActive && status.talking) ||
            (settings.duckOnChat && chatTalking);
        duck.tick(trigger, settings.duckAmount);
        await MixerService.instance.setDuck(duck.gain, settings.duckChannels);
      }
      _tick++;
      if (hasListeners) notifyListeners();
    } finally {
      _polling = false;
    }
  }
}
