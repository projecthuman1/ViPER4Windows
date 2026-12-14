// Audizer Punchy mix of Big Rusty Drums by Karoryfer Samples (CC0 1.0).
// https://audizer.com/free-drum-kits/big-rusty/
//
// Installs the recordings the studio and metal kits play (see kLiveDrums
// in lib/services/zaag/zaag_perc.dart): each drum's medium and hard layer,
// cut to the first kLiveMaxSec seconds (the most a hit plays), with the
// format left as it is. The same pack gives the same files, byte for byte.
import 'dart:io';
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_perc.dart';

/// [wav] (stereo 48 kHz PCM24) cut to its first [maxFrames] frames: the
/// RIFF header, its fmt chunk as it is and the data chunk, nothing else.
Uint8List trimWav(Uint8List wav, int maxFrames, String name) {
  final b = ByteData.sublistView(wav);
  int u16(int i) => b.getUint16(i, Endian.little);
  int u32(int i) => b.getUint32(i, Endian.little);
  Never bad() => throw FormatException('Expected stereo 48 kHz PCM24: $name');
  if (wav.length < 44 || u32(0) != 0x46464952 || u32(8) != 0x45564157) bad();
  Uint8List? fmt;
  int? data, size;
  for (var p = 12; p + 8 <= wav.length;) {
    final n = u32(p + 4), at = p + 8;
    if (at + n > wav.length) bad();
    if (u32(p) == 0x20746d66) {
      final f = u16(at);
      if (n < 16 ||
          !(f == 1 || (f == 65534 && n >= 40 && u16(at + 24) == 1)) ||
          u16(at + 2) != 2 ||
          u32(at + 4) != 48000 ||
          u16(at + 12) != 6 ||
          u16(at + 14) != 24) {
        bad();
      }
      fmt = Uint8List.sublistView(wav, p, at + n + (n & 1));
    } else if (u32(p) == 0x61746164) {
      data = at;
      size = n - n % 6;
    }
    p = at + n + (n & 1);
  }
  if (fmt == null || data == null || size == null) bad();
  final keep = size < maxFrames * 6 ? size : maxFrames * 6;
  final out = BytesBuilder()
    ..add([0x52, 0x49, 0x46, 0x46])
    ..add(_u32(4 + fmt.length + 8 + keep + (keep & 1)))
    ..add([0x57, 0x41, 0x56, 0x45])
    ..add(fmt)
    ..add([0x64, 0x61, 0x74, 0x61])
    ..add(_u32(keep))
    ..add(Uint8List.sublistView(wav, data, data + keep));
  if (keep.isOdd) out.addByte(0);
  return out.toBytes();
}

List<int> _u32(int v) => [v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255];

Future<void> main(List<String> args) async {
  final target = Directory('assets/live_drums');
  if (!File('lib/services/zaag/zaag_perc.dart').existsSync()) {
    throw StateError('Run this from the Flutter project directory.');
  }
  final temp = await Directory.systemTemp.createTemp('zaag-live-');
  try {
    final archive = File('${temp.path}/kit.zip');
    if (args.isEmpty) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 30);
      try {
        final req = await client.getUrl(
          Uri.parse('https://audizer.com/sample-packs/big-rusty-wav.zip'),
        );
        final res = await req.close();
        if (res.statusCode != 200) {
          throw HttpException('Download returned ${res.statusCode}');
        }
        await res.pipe(archive.openWrite());
      } finally {
        client.close(force: true);
      }
    } else {
      await File(args.single).copy(archive.path);
    }
    final hash = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      '(Get-FileHash -LiteralPath kit.zip -Algorithm SHA256).Hash',
    ], workingDirectory: temp.path);
    if (hash.exitCode != 0 ||
        hash.stdout.toString().trim().toLowerCase() !=
            'f27eea5295e25bd9ae0bd5895b71514902cd0ba6294f6066951614380705253d') {
      throw StateError(
        'Big Rusty archive failed SHA-256 verification. No samples installed.',
      );
    }
    final unpack = await Process.run('tar.exe', [
      '-xf',
      'kit.zip',
    ], workingDirectory: temp.path);
    if (unpack.exitCode != 0) throw StateError(unpack.stderr.toString());
    final entries = temp
        .listSync(recursive: true, followLinks: false)
        .whereType<File>();
    final files = <String, File>{};
    for (final drum in kLiveDrums) {
      for (final layer in kLiveLayers) {
        final name = 'big rusty - ${drum.replaceAll('_', ' ')} ($layer).wav';
        files['${drum}_$layer.wav'] = entries.singleWhere(
          (f) => f.uri.pathSegments.last.toLowerCase() == name,
          orElse: () => throw StateError('Missing $name'),
        );
      }
    }
    // The recordings only: no file left from an earlier install.
    target.createSync(recursive: true);
    for (final f in target.listSync().whereType<File>()) {
      if (f.path.toLowerCase().endsWith('.wav')) f.deleteSync();
    }
    final maxFrames = (kLiveMaxSec * 48000).round();
    for (final e in files.entries) {
      File(
        '${target.path}/${e.key}',
      ).writeAsBytesSync(trimWav(e.value.readAsBytesSync(), maxFrames, e.key));
    }
    stdout.writeln(
      'Installed ${files.length} recordings. Run dart tool/check_live_drums.dart before building.',
    );
  } finally {
    await temp.delete(recursive: true);
  }
}
