import 'dart:io';

/// Audio files the soundboard takes (lowercase, with the dot).
const soundExtensions = [
  '.mp3',
  '.wav',
  '.ogg',
  '.opus',
  '.flac',
  '.m4a',
  '.aac',
  '.wma',
  '.aif',
  '.aiff',
];

/// Longest file name stem, in UTF-16 units.
const _maxStem = 80;

const _reserved = {
  'CON', 'PRN', 'AUX', 'NUL', //
  'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
};

/// The lowercase extension of [name] with its dot ('' when there is none).
String soundExtension(String name) {
  final base = name.split(RegExp(r'[\\/]')).last;
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? '' : base.substring(dot).toLowerCase();
}

/// [name] without folder and extension.
String soundStem(String name) {
  final base = name.split(RegExp(r'[\\/]')).last;
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? base : base.substring(0, dot);
}

/// A safe Windows file name for a sound called [stem]: no characters
/// Windows forbids, no "..", no reserved device names, at most 80 UTF-16
/// units before the extension. Emoji and accents are kept. Throws an
/// [ArgumentError] when [ext] is not a sound extension.
String sanitizeSoundFileName(String stem, String ext) {
  final e = ext.toLowerCase();
  if (!soundExtensions.contains(e)) {
    throw ArgumentError.value(ext, 'ext', 'not a sound file extension');
  }
  var s = stem
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'\.{2,}'), '.')
      .trim();
  s = _trimEnd(s);
  if (s.length > _maxStem) {
    var cut = _maxStem;
    // Don't split an emoji (a surrogate pair).
    final last = s.codeUnitAt(cut - 1);
    if (last >= 0xD800 && last <= 0xDBFF) cut--;
    s = _trimEnd(s.substring(0, cut));
  }
  if (s.isEmpty) s = 'sound';
  if (_reserved.contains(s.toUpperCase())) s = '_$s';
  return '$s$e';
}

/// Without trailing dots and spaces (Windows drops them).
String _trimEnd(String s) => s.replaceFirst(RegExp(r'[. ]+$'), '');

/// [fileName] in [dir], or "name (2).ext", "name (3).ext"... when taken.
File uniqueTarget(Directory dir, String fileName) {
  final ext = soundExtension(fileName);
  final stem = fileName.substring(0, fileName.length - ext.length);
  var f = File('${dir.path}\\$fileName');
  for (var n = 2; f.existsSync(); n++) {
    f = File('${dir.path}\\$stem ($n)$ext');
  }
  return f;
}

/// Whether [file] is a plain file name (not a path) that may be opened in
/// the soundboard folder.
bool isPlainSoundFileName(String file) =>
    file.isNotEmpty &&
    !file.contains(RegExp(r'[\\/:]')) &&
    !file.contains('..');
