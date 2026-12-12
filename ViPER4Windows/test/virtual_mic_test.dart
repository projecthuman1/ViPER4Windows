import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/virtual_mic_service.dart';
import 'package:viper4windows/services/zip_extract.dart';

/// A ZIP with [files], the first stored and the rest deflated.
Uint8List _zip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var i = 0;
  for (final e in files.entries) {
    final name = e.key.codeUnits;
    final deflate = i++ > 0;
    final data = deflate ? ZLibEncoder(raw: true).convert(e.value) : e.value;
    final off = out.length;
    final h = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(8, deflate ? 8 : 0, Endian.little)
      ..setUint32(18, data.length, Endian.little)
      ..setUint32(22, e.value.length, Endian.little)
      ..setUint16(26, name.length, Endian.little);
    out
      ..add(h.buffer.asUint8List())
      ..add(name)
      ..add(data);
    final c = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(10, deflate ? 8 : 0, Endian.little)
      ..setUint32(20, data.length, Endian.little)
      ..setUint32(24, e.value.length, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint32(42, off, Endian.little);
    central
      ..add(c.buffer.asUint8List())
      ..add(name);
  }
  final cd = central.takeBytes();
  final start = out.length;
  out.add(cd);
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, files.length, Endian.little)
    ..setUint16(10, files.length, Endian.little)
    ..setUint32(12, cd.length, Endian.little)
    ..setUint32(16, start, Endian.little);
  out.add(end.buffer.asUint8List());
  return out.takeBytes();
}

void main() {
  test('reads stored and deflated ZIP entries', () {
    final big = List.generate(5000, (i) => i % 7);
    final z = _zip({
      'VBCABLE_Setup_x64.exe': [1, 2, 3],
      'x64/vbaudio_cable64_win10.sys': big,
      'folder/': [],
    });
    final entries = readZip(z);
    expect(entries.map((e) => e.name), [
      'VBCABLE_Setup_x64.exe',
      'x64/vbaudio_cable64_win10.sys',
    ]);
    expect(entries[0].data, [1, 2, 3]);
    expect(entries[1].data, big);
    expect(() => readZip(Uint8List.fromList([1, 2, 3])), throwsFormatException);
    final cut = Uint8List.sublistView(z, 0, z.length - 30);
    expect(() => readZip(cut), throwsFormatException);
  });

  test('ZIP paths stay inside the folder', () {
    expect(safeZipPath('a/b.inf'), 'a\\b.inf');
    expect(safeZipPath('setup.exe'), 'setup.exe');
    expect(safeZipPath('../evil.exe'), isNull);
    expect(safeZipPath('a/../../evil.exe'), isNull);
    expect(safeZipPath('C:/Windows/evil.exe'), isNull);
    expect(safeZipPath('/abs.exe'), isNull);
    expect(safeZipPath('a\\..\\b'), isNull);
  });

  test('only the newest VB-CABLE package on vb-audio.com is used', () {
    const html =
        '<a href="https://download.vb-audio.com/Download_CABLE/'
        'VBCABLE_Driver_Pack43.zip">old</a> <a href="https://download.'
        'vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack45.zip">new</a> '
        '<a href="https://evil.example/Download_CABLE/'
        'VBCABLE_Driver_Pack99.zip">x</a>';
    final u = pickCablePackage(html)!;
    expect(u.path, '/Download_CABLE/VBCABLE_Driver_Pack45.zip');
    expect(isSafeCableUrl(u), isTrue);
    expect(pickCablePackage('nothing here'), isNull);
    for (final bad in [
      'http://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack45.zip',
      'https://download.vb-audio.com.evil.com/Download_CABLE/VBCABLE_Driver_Pack45.zip',
      'https://download.vb-audio.com:8443/Download_CABLE/VBCABLE_Driver_Pack45.zip',
      'https://download.vb-audio.com/Download_CABLE/other.zip',
    ]) {
      expect(isSafeCableUrl(Uri.parse(bad)), isFalse, reason: bad);
    }
    expect(isSafeCableUrl(VirtualMicService.fallbackPackage), isTrue);
  });

  test('VB-CABLE devices are recognised and named for apps', () {
    expect(isVbCableInput('CABLE Input (VB-Audio Virtual Cable)'), isTrue);
    expect(isVbCableInput('CABLE-A Input (VB-Audio Cable A)'), isTrue);
    expect(isVbCableInput('Speakers (Realtek(R) Audio)'), isFalse);
    expect(isVbCableInput('CABLE Output (VB-Audio Virtual Cable)'), isFalse);
    expect(
      virtualMicName('CABLE Input (VB-Audio Virtual Cable)'),
      'CABLE Output (VB-Audio Virtual Cable)',
    );
  });

  test('the signature check refuses an unsigned file', () {
    final d = Directory.systemTemp.createTempSync('v4w_vm_');
    addTearDown(() => d.deleteSync(recursive: true));
    final f = File('${d.path}\\fake.exe')..writeAsBytesSync([0x4d, 0x5a, 0]);
    expect(verifySignature(f.path), isFalse);
    expect(verifySignature('${d.path}\\missing.exe'), isFalse);
    // A file Windows ships with an embedded signature, when present.
    const signed =
        r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe';
    if (File(signed).existsSync()) expect(verifySignature(signed), isTrue);
  });

  test('soundboard output and mic settings are saved and checked', () {
    final s = SoundboardSettings()..output = 'cable-in';
    expect((SoundboardSettings()..load(s.toJson())).output, 'cable-in');
    expect(
      (SoundboardSettings()..load({})).output,
      SoundboardSettings.micOutput,
    );
    expect(
      (SoundboardSettings()..load({'output': 5})).output,
      SoundboardSettings.micOutput,
    );
    expect(
      (SoundboardSettings()..load({'output': ''})).output,
      SoundboardSettings.micOutput,
    );
  });

  test('the voice mic for the virtual mic is never a cable', () {
    final m = MixerService.instance;
    m.captureDevices = [
      MixerDevice('cab', 'CABLE Output (VB-Audio Virtual Cable)', true),
      MixerDevice('real', 'Microphone (USB Mic)', false),
    ];
    m.devices = [
      MixerDevice('cin', 'CABLE Input (VB-Audio Virtual Cable)', false),
    ];
    m.virtualMicId = 'cin';
    m.virtualMicVoiceId = null;
    expect(m.virtualMicVoiceMic!.id, 'real');
    expect(m.virtualMicLoops, isFalse);
    m.virtualMicVoiceId = 'cab'; // a cable can't be picked as the voice
    expect(m.virtualMicVoiceMic!.id, 'real');
  });
}
