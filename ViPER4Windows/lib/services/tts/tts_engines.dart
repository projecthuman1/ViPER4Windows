import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Text-to-speech engines (2.10). Each turns text into 48 kHz stereo float
/// audio, decoded with the bundled ffmpeg.
enum TtsEngine {
  windows('Windows'),
  tiktok('TikTok'),
  piper('Piper (HQ, offline)');

  const TtsEngine(this.label);
  final String label;
}

class TtsVoice {
  final TtsEngine engine;
  final String id;
  final String name;
  final String language; // e.g. "en-US" or "English"
  const TtsVoice(this.engine, this.id, this.name, this.language);

  /// Saved / looked up as `engine:id`.
  String get key => '${engine.name}:$id';
}

String get appDir => File(Platform.resolvedExecutable).parent.path;

/// Decodes [input] (anything ffmpeg reads; [inputArgs] describe raw input)
/// to 48 kHz stereo float, peak-normalized to -3 dBFS so engines match.
Future<Float32List> decodeAudio(
  Uint8List input, {
  List<String> inputArgs = const [],
  String? filter,
}) async {
  final ffmpeg = '$appDir\\ffmpeg\\ffmpeg.exe';
  if (!File(ffmpeg).existsSync()) {
    throw StateError('ffmpeg is missing (reinstall ViPER4Windows)');
  }
  final p = await Process.start(ffmpeg, [
    '-hide_banner',
    '-loglevel',
    'error',
    ...inputArgs,
    '-i',
    'pipe:0',
    if (filter != null) ...['-af', filter],
    '-f',
    'f32le',
    '-ac',
    '2',
    '-ar',
    '48000',
    'pipe:1',
  ]);
  final out = BytesBuilder(copy: false);
  final err = StringBuffer();
  final done = Future.wait([
    p.stdout.forEach(out.add),
    p.stderr.transform(utf8.decoder).forEach(err.write),
  ]);
  p.stdin.add(input);
  await p.stdin.close();
  await done;
  final code = await p.exitCode;
  if (code != 0) throw StateError('ffmpeg failed: ${err.toString().trim()}');
  final bytes = out.takeBytes();
  final pcm = Float32List.view(
    bytes.buffer,
    bytes.offsetInBytes,
    bytes.lengthInBytes ~/ 4,
  );
  var peak = 0.0;
  for (final v in pcm) {
    final a = v.abs();
    if (a > peak) peak = a;
  }
  if (peak > 1e-4) {
    final g = 0.707 / peak;
    for (var i = 0; i < pcm.length; ++i) {
      pcm[i] *= g;
    }
  }
  return pcm;
}

/// The ffmpeg filter that shifts pitch by [semitones] and changes speed by
/// [tempo] (1 = same), or null when both are neutral. Resampling moves the
/// pitch (and speed); atempo then puts the speed back where it should be.
String? pitchTempoFilter(double semitones, double tempo) {
  final ratio = math.pow(2, semitones / 12).toDouble();
  if ((ratio - 1).abs() < 1e-3 && (tempo - 1).abs() < 1e-3) return null;
  final at = (tempo / ratio).clamp(0.5, 2.0);
  return 'asetrate=${(48000 * ratio).round()},aresample=48000,'
      'atempo=${at.toStringAsFixed(4)}';
}

/// Applies [pitchTempoFilter] to finished 48 kHz stereo audio.
Future<Float32List> pitchTempo(
  Float32List pcm,
  double semitones,
  double tempo,
) async {
  final f = pitchTempoFilter(semitones, tempo);
  if (f == null) return pcm;
  return decodeAudio(
    pcm.buffer.asUint8List(pcm.offsetInBytes, pcm.lengthInBytes),
    inputArgs: ['-f', 'f32le', '-ar', '48000', '-ac', '2'],
    filter: f,
  );
}

/// Splits text into pieces of at most [max] characters, at sentence ends
/// when possible, else at spaces.
List<String> splitText(String text, int max) {
  final parts = <String>[];
  var rest = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  while (rest.length > max) {
    var cut = -1;
    for (final sep in ['. ', '! ', '? ', '; ', ', ', ' ']) {
      final i = rest.lastIndexOf(sep, max - 1);
      if (i > max ~/ 3) {
        cut = i + sep.length;
        break;
      }
    }
    if (cut <= 0) cut = max;
    parts.add(rest.substring(0, cut).trim());
    rest = rest.substring(cut).trim();
  }
  if (rest.isNotEmpty) parts.add(rest);
  return parts;
}

Float32List concat(List<Float32List> parts) {
  final out = Float32List(parts.fold(0, (n, p) => n + p.length));
  var at = 0;
  for (final p in parts) {
    out.setAll(at, p);
    at += p.length;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Windows voices (v4w-tts.exe, SAPI + OneCore voices)
// ---------------------------------------------------------------------------
class WindowsTts {
  static String get _exe => '$appDir\\v4w-tts.exe';

  static Future<List<TtsVoice>> voices() async {
    if (!File(_exe).existsSync()) return const [];
    final r = await Process.run(_exe, [
      'voices',
    ], stdoutEncoding: utf8).timeout(const Duration(seconds: 20));
    final list = <TtsVoice>[];
    for (final line in (r.stdout as String).split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final j = jsonDecode(line) as Map<String, dynamic>;
        list.add(
          TtsVoice(
            TtsEngine.windows,
            j['id'] as String,
            (j['name'] as String).replaceFirst('Microsoft ', ''),
            j['lang'] as String? ?? '',
          ),
        );
      } catch (_) {}
    }
    // "Zira Desktop" is the older copy of "Zira": hide it when both exist.
    final names = list.map((v) => v.name).toSet();
    return list
        .where(
          (v) =>
              !(v.name.endsWith(' Desktop') &&
                  names.contains(v.name.replaceFirst(' Desktop', ''))),
        )
        .toList();
  }

  /// [rate]: -10..10.
  static Future<Float32List> synthesize(
    String text,
    String id,
    int rate,
  ) async {
    final tmp = await Directory.systemTemp.createTemp('v4w-tts');
    try {
      final out = '${tmp.path}\\say.raw';
      final p = await Process.start(_exe, ['say', id, '$rate', out]);
      p.stdin.add(utf8.encode(text));
      await p.stdin.close();
      final err = await p.stderr.transform(utf8.decoder).join();
      await p.stdout.drain<void>();
      final code = await p.exitCode.timeout(const Duration(seconds: 60));
      if (code != 0) throw StateError('Windows voice failed: ${err.trim()}');
      return await decodeAudio(
        await File(out).readAsBytes(),
        inputArgs: ['-f', 's16le', '-ar', '48000', '-ac', '1'],
      );
    } finally {
      tmp.delete(recursive: true).ignore();
    }
  }
}

// ---------------------------------------------------------------------------
// TikTok voices, through Weilbyte's free public relay (github.com/Weilbyte/
// tiktok-tts), the same one TTS Voice Wizard uses. Unofficial: needs
// internet, and the text is sent to the relay and TikTok.
// ---------------------------------------------------------------------------
class TikTokTts {
  static const _url = 'https://tiktok-tts.weilnet.workers.dev/api/generation';
  static const maxChars = 200; // the service refuses ~300+

  static const voices = <(String, String, String)>[
    // (id, name, language)
    ('en_us_002', 'Jessie', 'English'),
    ('en_us_006', 'Joey', 'English'),
    ('en_us_007', 'Professor', 'English'),
    ('en_us_009', 'Scientist', 'English'),
    ('en_us_010', 'Confidence', 'English'),
    ('en_au_001', 'Metro (Eddie)', 'English'),
    ('en_au_002', 'Smooth (Alex)', 'English'),
    ('en_uk_001', 'Narrator (Chris)', 'English'),
    ('en_uk_003', 'UK Male 2', 'English'),
    ('en_female_emotional', 'Peaceful', 'English'),
    ('en_female_samc', 'Empathetic', 'English'),
    ('en_male_cody', 'Serious', 'English'),
    ('en_male_narration', 'Story Teller', 'English'),
    ('en_male_funny', 'Wacky', 'English'),
    ('en_male_jarvis', 'Alfred', 'English'),
    ('en_male_santa_narration', 'Author', 'English'),
    ('en_female_betty', 'Bae', 'English'),
    ('en_female_makeup', 'Beauty Guru', 'English'),
    ('en_female_richgirl', 'Bestie', 'English'),
    ('en_male_cupid', 'Cupid', 'English'),
    ('en_female_shenna', 'Debutante', 'English'),
    ('en_male_ghosthost', 'Ghost Host', 'English'),
    ('en_female_grandma', 'Grandma', 'English'),
    ('en_male_ukneighbor', 'Lord Cringe', 'English'),
    ('en_male_wizard', 'Magician', 'English'),
    ('en_male_trevor', 'Marty', 'English'),
    ('en_male_deadpool', 'Mr. GoodGuy', 'English'),
    ('en_male_ukbutler', 'Mr. Meticulous', 'English'),
    ('en_male_pirate', 'Pirate', 'English'),
    ('en_male_santa', 'Santa', 'English'),
    ('en_male_santa_effect', 'Santa (with effect)', 'English'),
    ('en_female_pansino', 'Varsity', 'English'),
    ('en_male_grinch', 'Trickster', 'English'),
    ('en_us_ghostface', 'Ghostface', 'English'),
    ('en_us_chewbacca', 'Chewbacca', 'English'),
    ('en_us_c3po', 'C-3PO', 'English'),
    ('en_us_stormtrooper', 'Stormtrooper', 'English'),
    ('en_us_stitch', 'Stitch', 'English'),
    ('en_us_rocket', 'Rocket', 'English'),
    ('en_female_madam_leota', 'Madame Leota', 'English'),
    ('en_male_sing_deep_jingle', 'Song: Caroler', 'English'),
    ('en_male_m03_classical', 'Song: Classic Electric', 'English'),
    ('en_female_f08_salut_damour', 'Song: Cottagecore', 'English'),
    ('en_male_m2_xhxs_m03_christmas', 'Song: Cozy', 'English'),
    ('en_female_f08_warmy_breeze', 'Song: Open Mic', 'English'),
    ('en_female_ht_f08_halloween', 'Song: Opera', 'English'),
    ('en_female_ht_f08_glorious', 'Song: Euphoric', 'English'),
    ('en_male_sing_funny_it_goes_up', 'Song: Hypetrain', 'English'),
    ('en_male_m03_lobby', 'Song: Jingle', 'English'),
    ('en_female_ht_f08_wonderful_world', 'Song: Melodrama', 'English'),
    ('en_male_m03_sunshine_soon', 'Song: Toon Beat', 'English'),
    ('en_female_f08_twinkle', 'Song: Pop Lullaby', 'English'),
    ('en_male_m2_xhxs_m03_silly', 'Song: Quirky Time', 'English'),
    ('fr_001', 'French Male 1', 'French'),
    ('fr_002', 'French Male 2', 'French'),
    ('de_001', 'German Female', 'German'),
    ('de_002', 'German Male', 'German'),
    ('es_002', 'Spanish Male', 'Spanish'),
    ('es_male_m3', 'Julio', 'Spanish'),
    ('es_female_f6', 'Alejandra', 'Spanish'),
    ('es_female_fp1', 'Mariana', 'Spanish'),
    ('es_mx_002', 'Álex (Mexico)', 'Spanish'),
    ('es_mx_female_supermom', 'Super Mamá (Mexico)', 'Spanish'),
    ('it_male_m18', 'Italian Male', 'Italian'),
    ('br_003', 'Júlia', 'Portuguese'),
    ('br_004', 'Ana', 'Portuguese'),
    ('br_005', 'Lucas', 'Portuguese'),
    ('id_female_icha', 'Icha', 'Indonesian'),
    ('id_male_darma', 'Darma', 'Indonesian'),
    ('jp_001', 'Miho', 'Japanese'),
    ('jp_003', 'Keiko', 'Japanese'),
    ('jp_005', 'Sakura', 'Japanese'),
    ('jp_006', 'Naoki', 'Japanese'),
    ('kr_002', 'Korean Male 1', 'Korean'),
    ('kr_004', 'Korean Male 2', 'Korean'),
    ('kr_003', 'Korean Female', 'Korean'),
  ];

  static List<TtsVoice> get voiceList => [
    for (final v in voices) TtsVoice(TtsEngine.tiktok, v.$1, v.$2, v.$3),
  ];

  static Future<Float32List> synthesize(String text, String voice) async {
    final parts = <Float32List>[];
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      for (final piece in splitText(text, maxChars)) {
        final payload = utf8.encode(
          jsonEncode({'text': piece, 'voice': voice}),
        );
        var uri = Uri.parse(_url);
        HttpClientResponse res;
        // The relay moves (307 to its current host); Dart only follows
        // redirects for GET, so re-send the POST ourselves (https only).
        for (var hops = 0; ; ++hops) {
          final req = await c.postUrl(uri);
          req.followRedirects = false;
          req.headers.contentType = ContentType.json;
          req.add(payload);
          res = await req.close().timeout(const Duration(seconds: 30));
          final loc = res.headers.value(HttpHeaders.locationHeader);
          const redirects = {301, 302, 303, 307, 308};
          if (!redirects.contains(res.statusCode) || loc == null || hops >= 3) {
            break;
          }
          await res.drain<void>();
          final next = uri.resolve(loc);
          if (next.scheme != 'https') break;
          uri = next;
        }
        final body = await res.transform(utf8.decoder).join();
        Map<String, dynamic> j;
        try {
          j = jsonDecode(body) as Map<String, dynamic>;
        } catch (_) {
          throw StateError('TikTok voice: HTTP ${res.statusCode}');
        }
        final data = j['data'] as String?;
        if (j['success'] != true || data == null || data.isEmpty) {
          throw StateError(
            'TikTok voice failed: ${j['error'] ?? 'HTTP ${res.statusCode}'}',
          );
        }
        parts.add(await decodeAudio(base64Decode(data)));
      }
    } finally {
      c.close(force: true);
    }
    return concat(parts);
  }
}

// ---------------------------------------------------------------------------
// Piper: open-source neural voices that run on this PC (github.com/rhasspy/
// piper, MIT). The engine and each voice are downloaded on request from the
// official Piper project into %LOCALAPPDATA%\ViPER4Windows\piper.
// ---------------------------------------------------------------------------
class PiperVoiceInfo {
  final String key; // e.g. en_US-lessac-high
  final String name;
  final String quality;
  final String language; // "English (United States)"
  final String langCode; // en_US
  final String onnxPath;
  final String jsonPath;
  final int bytes;
  final String onnxMd5;
  const PiperVoiceInfo({
    required this.key,
    required this.name,
    required this.quality,
    required this.language,
    required this.langCode,
    required this.onnxPath,
    required this.jsonPath,
    required this.bytes,
    required this.onnxMd5,
  });
}

class PiperTts {
  static const _engineUrl =
      'https://github.com/rhasspy/piper/releases/download/2023.11.14-2/'
      'piper_windows_amd64.zip';
  static const _voicesBase =
      'https://huggingface.co/rhasspy/piper-voices/resolve/v1.0.0/';

  static String get root =>
      '${Platform.environment['LOCALAPPDATA']}\\ViPER4Windows\\piper';
  static String get _exe => '$root\\piper\\piper.exe';
  static String get _voiceDir => '$root\\voices';

  static bool get engineInstalled => File(_exe).existsSync();

  static Future<void> _download(
    String url,
    String path, {
    void Function(double)? progress,
  }) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await c.getUrl(Uri.parse(url));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('download failed: HTTP ${res.statusCode}');
      }
      final total = res.contentLength;
      final tmp = File('$path.part');
      await tmp.parent.create(recursive: true);
      final sink = tmp.openWrite();
      var got = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) progress?.call(got / total);
      }
      await sink.close();
      if (total > 0 && got != total) {
        await tmp.delete();
        throw const HttpException('download was cut off');
      }
      await tmp.rename(path);
    } finally {
      c.close(force: true);
    }
  }

  /// Downloads and unpacks the Piper engine (~22 MB).
  static Future<void> installEngine({void Function(double)? progress}) async {
    final zip = '$root\\piper_windows_amd64.zip';
    await _download(_engineUrl, zip, progress: progress);
    // Windows' own tar.exe unpacks zip files.
    final r = await Process.run(
      '${Platform.environment['SystemRoot']}'
      '\\System32\\tar.exe',
      ['-xf', zip, '-C', root],
    );
    await File(zip).delete();
    if (r.exitCode != 0 || !engineInstalled) {
      throw StateError('could not unpack Piper: ${r.stderr}');
    }
  }

  /// The catalog of all Piper voices (from the official voice list).
  static Future<List<PiperVoiceInfo>> catalog() async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await c.getUrl(Uri.parse('${_voicesBase}voices.json'));
      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw HttpException('voice list: HTTP ${res.statusCode}');
      }
      final j = jsonDecode(body) as Map<String, dynamic>;
      final out = <PiperVoiceInfo>[];
      for (final e in j.entries) {
        final v = e.value as Map<String, dynamic>;
        final files = (v['files'] as Map<String, dynamic>);
        final onnx = files.keys.firstWhere(
          (f) => f.endsWith('.onnx'),
          orElse: () => '',
        );
        final cfg = files.keys.firstWhere(
          (f) => f.endsWith('.onnx.json'),
          orElse: () => '',
        );
        if (onnx.isEmpty || cfg.isEmpty) continue;
        final lang = v['language'] as Map<String, dynamic>;
        out.add(
          PiperVoiceInfo(
            key: e.key,
            name: v['name'] as String,
            quality: v['quality'] as String,
            language: '${lang['name_english']} (${lang['country_english']})',
            langCode: lang['code'] as String,
            onnxPath: onnx,
            jsonPath: cfg,
            bytes: (files[onnx]['size_bytes'] as num).toInt(),
            onnxMd5: files[onnx]['md5_digest'] as String? ?? '',
          ),
        );
      }
      out.sort((a, b) {
        final l = a.language.compareTo(b.language);
        return l != 0 ? l : a.key.compareTo(b.key);
      });
      return out;
    } finally {
      c.close(force: true);
    }
  }

  static Future<void> installVoice(
    PiperVoiceInfo v, {
    void Function(double)? progress,
  }) async {
    final onnx = '$_voiceDir\\${v.key}.onnx';
    await _download('$_voicesBase${v.jsonPath}', '$onnx.json');
    await _download('$_voicesBase${v.onnxPath}', onnx, progress: progress);
    if (v.onnxMd5.isNotEmpty) {
      final sum = md5.convert(await File(onnx).readAsBytes()).toString();
      if (sum != v.onnxMd5) {
        await File(onnx).delete();
        throw StateError('voice download is damaged (checksum), try again');
      }
    }
  }

  static Future<void> removeVoice(String key) async {
    for (final f in ['$_voiceDir\\$key.onnx', '$_voiceDir\\$key.onnx.json']) {
      final file = File(f);
      if (file.existsSync()) await file.delete();
    }
  }

  /// Voices downloaded to this PC.
  static List<TtsVoice> installed() {
    final d = Directory(_voiceDir);
    if (!d.existsSync()) return const [];
    final list = <TtsVoice>[];
    for (final f in d.listSync().whereType<File>()) {
      final p = f.path;
      if (!p.endsWith('.onnx') || !File('$p.json').existsSync()) continue;
      final key = p.substring(p.lastIndexOf('\\') + 1, p.length - 5);
      final parts = key.split('-'); // en_US-lessac-high
      final name = parts.length >= 3
          ? '${parts[1][0].toUpperCase()}${parts[1].substring(1)} '
                '(${parts[2]})'
          : key;
      list.add(
        TtsVoice(TtsEngine.piper, key, name, parts.first.replaceAll('_', '-')),
      );
    }
    list.sort((a, b) => a.key.compareTo(b.key));
    return list;
  }

  /// [speed]: 0.5..2 (1 = normal).
  static Future<Float32List> synthesize(
    String text,
    String key,
    double speed,
  ) async {
    if (!engineInstalled) throw StateError('Piper is not installed');
    final model = '$_voiceDir\\$key.onnx';
    final cfg = jsonDecode(await File('$model.json').readAsString()) as Map;
    final rate =
        ((cfg['audio'] as Map?)?['sample_rate'] as num?)?.toInt() ?? 22050;
    final p = await Process.start(_exe, [
      '--model',
      model,
      '--output_raw',
      '--length_scale',
      (1 / speed.clamp(0.5, 2.0)).toStringAsFixed(3),
      '--quiet',
    ], workingDirectory: '$root\\piper');
    final out = BytesBuilder(copy: false);
    final err = StringBuffer();
    final done = Future.wait([
      p.stdout.forEach(out.add),
      p.stderr.transform(utf8.decoder).forEach(err.write),
    ]);
    p.stdin.add(utf8.encode('${text.replaceAll(RegExp(r'\s+'), ' ')}\n'));
    await p.stdin.close();
    await done;
    final code = await p.exitCode.timeout(const Duration(seconds: 120));
    final raw = out.takeBytes();
    if (code != 0 || raw.isEmpty) {
      throw StateError('Piper failed: ${err.toString().trim()}');
    }
    return decodeAudio(
      raw,
      inputArgs: ['-f', 's16le', '-ar', '$rate', '-ac', '1'],
    );
  }
}
