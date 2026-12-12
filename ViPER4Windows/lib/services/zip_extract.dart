// A small ZIP reader (stored and deflated entries), so a downloaded package
// can be unpacked without an outside tool.
import 'dart:io';
import 'dart:typed_data';

class ZipEntry {
  final String name;
  final Uint8List data;
  const ZipEntry(this.name, this.data);
}

/// The files in [bytes] (folders skipped). Throws [FormatException] on a
/// damaged or unsupported archive. Entries larger than [maxEntryBytes] are
/// refused.
List<ZipEntry> readZip(Uint8List bytes, {int maxEntryBytes = 64 << 20}) {
  final d = ByteData.sublistView(bytes);
  // End of central directory: 22 bytes plus an optional comment.
  var eocd = -1;
  for (var i = bytes.length - 22; i >= 0 && i >= bytes.length - 65557; i--) {
    if (d.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw const FormatException('Not a ZIP file');
  final count = d.getUint16(eocd + 10, Endian.little);
  var p = d.getUint32(eocd + 16, Endian.little);
  final out = <ZipEntry>[];
  for (var n = 0; n < count; n++) {
    if (p + 46 > bytes.length || d.getUint32(p, Endian.little) != 0x02014b50) {
      throw const FormatException('Damaged ZIP directory');
    }
    final flags = d.getUint16(p + 8, Endian.little);
    final method = d.getUint16(p + 10, Endian.little);
    final csize = d.getUint32(p + 20, Endian.little);
    final usize = d.getUint32(p + 24, Endian.little);
    final nameLen = d.getUint16(p + 28, Endian.little);
    final extraLen = d.getUint16(p + 30, Endian.little);
    final commentLen = d.getUint16(p + 32, Endian.little);
    final local = d.getUint32(p + 42, Endian.little);
    final name = String.fromCharCodes(bytes, p + 46, p + 46 + nameLen);
    p += 46 + nameLen + extraLen + commentLen;
    if (name.endsWith('/')) continue;
    if ((flags & 1) != 0) throw const FormatException('Encrypted ZIP entry');
    if (usize > maxEntryBytes) throw const FormatException('ZIP entry too big');
    if (local + 30 > bytes.length ||
        d.getUint32(local, Endian.little) != 0x04034b50) {
      throw const FormatException('Damaged ZIP entry');
    }
    final start =
        local +
        30 +
        d.getUint16(local + 26, Endian.little) +
        d.getUint16(local + 28, Endian.little);
    if (start + csize > bytes.length) {
      throw const FormatException('Damaged ZIP entry');
    }
    final raw = Uint8List.sublistView(bytes, start, start + csize);
    final Uint8List data;
    if (method == 0) {
      data = Uint8List.fromList(raw);
    } else if (method == 8) {
      data = Uint8List.fromList(ZLibDecoder(raw: true).convert(raw));
    } else {
      throw FormatException('Unsupported ZIP method $method');
    }
    if (data.length != usize) throw const FormatException('Damaged ZIP entry');
    out.add(ZipEntry(name, data));
  }
  return out;
}

/// A ZIP entry name that is safe to write under a folder: a relative path
/// without "..", drive letters or odd characters. Null when unsafe.
String? safeZipPath(String name) {
  final parts = name.replaceAll('\\', '/').split('/');
  if (parts.isEmpty) return null;
  for (final s in parts) {
    if (s.isEmpty || s == '.' || s == '..') return null;
    if (RegExp(r'[<>:"|?*\x00-\x1f]').hasMatch(s)) return null;
  }
  return parts.join('\\');
}
