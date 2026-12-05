import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/peq_import.dart';

/// One headphone measurement in the AutoEq database.
class AutoEqEntry {
  final String name;
  final String source; // e.g. "Rtings on HMS II.3"
  final String path; // relative to results/, URL-encoded as in the index

  const AutoEqEntry(this.name, this.source, this.path);
}

/// Headphone correction from AutoEq (github.com/jaakkopasanen/AutoEq, MIT
/// license, by Jaakko Pasanen): measured EQ curves that make thousands of
/// headphones sound neutral. Only GitHub is contacted, when you search.
class AutoEqService {
  AutoEqService._();
  static final AutoEqService instance = AutoEqService._();

  static const _raw =
      'https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results';

  /// The 31-band EQ centre frequencies used by ViPER.
  static const bandFreqs31 = <double>[
    20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, //
    630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000,
    10000, 12500, 16000, 20000,
  ];

  final _log = AppLogger('AutoEq');
  List<AutoEqEntry>? _index;

  String get _dir => '${Platform.environment['APPDATA']}\\ViPER4Windows';
  File get _indexCache => File('$_dir\\autoeq_index.md');
  File get _appliedFile => File('$_dir\\autoeq.json');

  HttpClient _client() => HttpClient()
    ..userAgent = 'ViPER4Windows/$kAppVersion'
    ..connectionTimeout = const Duration(seconds: 15);

  Future<String> _get(String url) async {
    final c = _client();
    try {
      final req = await c.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw HttpException('GitHub answered ${res.statusCode}');
      }
      return body;
    } finally {
      c.close(force: true);
    }
  }

  static final _line = RegExp(r'^- \[(.+?)\]\(\./(.+?)\) by (.+)$');

  /// Parses AutoEq's results/INDEX.md.
  static List<AutoEqEntry> parseIndex(String md) {
    final out = <AutoEqEntry>[];
    for (final l in const LineSplitter().convert(md)) {
      final m = _line.firstMatch(l.trim());
      if (m != null) {
        out.add(AutoEqEntry(m.group(1)!, m.group(3)!, m.group(2)!));
      }
    }
    return out;
  }

  /// The list of headphones (cached for 7 days).
  Future<List<AutoEqEntry>> index() async {
    if (_index != null) return _index!;
    final cache = _indexCache;
    String? md;
    if (cache.existsSync() &&
        DateTime.now().difference(cache.lastModifiedSync()).inDays < 7) {
      md = cache.readAsStringSync();
    }
    if (md == null) {
      try {
        md = await _get('$_raw/INDEX.md');
        cache.parent.createSync(recursive: true);
        cache.writeAsStringSync(md);
      } catch (e) {
        if (cache.existsSync()) {
          md = cache.readAsStringSync(); // old copy is better than nothing
        } else {
          rethrow;
        }
      }
    }
    _index = parseIndex(md);
    _log.info('index: ${_index!.length} headphones');
    return _index!;
  }

  /// Search by words, e.g. "hyperx cloud 3" (all words must match).
  Future<List<AutoEqEntry>> search(String query) async {
    final words = query
        .toLowerCase()
        .replaceAll(RegExp(r'\biii\b'), '3')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return [];
    final all = await index();
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'\biii\b'), '3');
    return all
        .where((e) {
          final n = norm(e.name);
          return words.every(n.contains);
        })
        .take(60)
        .toList();
  }

  /// Parses "GraphicEQ: 20 -0.2; 21 -0.2; ..." into (Hz, dB) points.
  static List<(double, double)> parseGraphicEq(String text) {
    final i = text.indexOf(':');
    final body = i >= 0 ? text.substring(i + 1) : text;
    final out = <(double, double)>[];
    for (final part in body.split(';')) {
      final p = part.trim().split(RegExp(r'\s+'));
      if (p.length < 2) continue;
      final f = double.tryParse(p[0]), g = double.tryParse(p[1]);
      if (f != null && g != null && f > 0) out.add((f, g));
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return out;
  }

  /// Gain of the curve at [freq] (interpolated on a log-frequency axis).
  static double _at(List<(double, double)> pts, double freq) {
    if (freq <= pts.first.$1) return pts.first.$2;
    if (freq >= pts.last.$1) return pts.last.$2;
    for (var i = 1; i < pts.length; i++) {
      if (pts[i].$1 >= freq) {
        final a = pts[i - 1], b = pts[i];
        final t =
            (math.log(freq) - math.log(a.$1)) /
            (math.log(b.$1) - math.log(a.$1));
        return a.$2 + (b.$2 - a.$2) * t;
      }
    }
    return pts.last.$2;
  }

  /// The curve averaged over 1/3 octave around each of ViPER's 31 bands,
  /// rounded to 0.1 dB and limited to the EQ's ±12 dB.
  static List<double> toBands31(List<(double, double)> pts) {
    if (pts.isEmpty) return List.filled(31, 0.0);
    return [
      for (final fc in bandFreqs31)
        () {
          var sum = 0.0;
          const n = 7;
          for (var k = 0; k < n; k++) {
            final f = fc * math.pow(2, (k - (n - 1) / 2) / (3 * (n - 1)));
            sum += _at(pts, f.toDouble());
          }
          final v = (sum / n).clamp(-12.0, 12.0);
          return (v * 10).round() / 10;
        }(),
    ];
  }

  /// Downloads the correction for [e] and returns 31 band gains (dB).
  Future<List<double>> bandsFor(AutoEqEntry e) async {
    final fileName = Uri.encodeComponent('${e.name} GraphicEQ.txt');
    final text = await _get('$_raw/${e.path}/$fileName');
    final pts = parseGraphicEq(text);
    if (pts.length < 10) throw const FormatException('No EQ data found');
    return toBands31(pts);
  }

  /// Downloads AutoEq's exact parametric correction for [e] (Equalizer APO
  /// syntax: a preamp plus ~10 filters), for the Parametric EQ.
  Future<PeqImport> parametricFor(AutoEqEntry e) async {
    final fileName = Uri.encodeComponent('${e.name} ParametricEQ.txt');
    final text = await _get('$_raw/${e.path}/$fileName');
    final r = parseEqualizerApo(text);
    if (r.bands.isEmpty) throw const FormatException('No EQ data found');
    return r;
  }

  /// Which headphone correction was applied last (shown on the page).
  String applied() {
    try {
      final j = jsonDecode(_appliedFile.readAsStringSync()) as Map;
      return '${j['name']} (${j['source']})';
    } catch (_) {
      return '';
    }
  }

  void rememberApplied(AutoEqEntry e) {
    try {
      _appliedFile.writeAsStringSync(
        jsonEncode({'name': e.name, 'source': e.source}),
      );
    } catch (_) {}
  }
}
