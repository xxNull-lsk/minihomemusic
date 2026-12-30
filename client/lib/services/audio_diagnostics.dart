import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Broad container/codec family guessed from an audio file header.
enum AudioContainerKind {
  mp3,
  flac,
  oggVorbis,
  oggOpus,
  wav,
  mp4,
  aac,
  aiff,
  textOrError,
  empty,
  unknown,
}

class AudioContainerInfo {
  const AudioContainerInfo(this.kind, this.label, {this.brand});

  final AudioContainerKind kind;
  final String label;
  final String? brand;
}

/// Lightweight file inspection used to explain native decoder failures.
class AudioFileDiagnostics {
  const AudioFileDiagnostics({
    required this.fileName,
    required this.extension,
    required this.sizeBytes,
    required this.header,
    required this.container,
  });

  final String fileName;
  final String extension;
  final int sizeBytes;
  final Uint8List header;
  final AudioContainerInfo container;

  bool get exists => sizeBytes > 0 || header.isNotEmpty;

  bool get looksLikeText => container.kind == AudioContainerKind.textOrError;

  String get hexHeader {
    if (header.isEmpty) return '';
    final limit = header.length < 16 ? header.length : 16;
    return header
        .sublist(0, limit)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join(' ');
  }

  String get summary {
    if (sizeBytes <= 0 && header.isEmpty) return '文件不存在或为空';
    final ext = extension.isEmpty ? '无扩展名' : '.$extension';
    return '${container.label}（$ext，$sizeBytes 字节）';
  }

  Map<String, Object?> toLogFields() => <String, Object?>{
    'file': fileName,
    'extension': extension,
    'size': sizeBytes,
    'detected': container.label,
    if (container.brand != null) 'brand': container.brand,
    'header_hex': hexHeader,
  };

  static Future<AudioFileDiagnostics> inspect(String path) async {
    final fileName = p.basename(path);
    final extension = p.extension(path).replaceFirst('.', '').toLowerCase();
    var size = 0;
    var header = Uint8List(0);
    try {
      final file = File(path);
      if (await file.exists()) {
        size = await file.length();
        final raf = await file.open();
        try {
          header = await raf.read(64);
        } finally {
          await raf.close();
        }
      }
    } catch (_) {
      // Diagnostics are best effort only; never fail playback because of them.
    }
    final container = detectAudioContainer(header);
    return AudioFileDiagnostics(
      fileName: fileName,
      extension: extension,
      sizeBytes: size,
      header: header,
      container: container,
    );
  }
}

AudioContainerInfo detectAudioContainer(Uint8List header) {
  if (header.isEmpty) {
    return const AudioContainerInfo(AudioContainerKind.empty, '空文件');
  }
  if (looksLikeTextResponse(header)) {
    return const AudioContainerInfo(
      AudioContainerKind.textOrError,
      '文本/HTML/JSON（不是音频）',
    );
  }
  if (_startsWithAscii(header, 0, 'ID3')) {
    return const AudioContainerInfo(AudioContainerKind.mp3, 'MP3 (ID3)');
  }
  if (_startsWithAscii(header, 0, 'fLaC')) {
    return const AudioContainerInfo(AudioContainerKind.flac, 'FLAC');
  }
  if (_startsWithAscii(header, 0, 'OggS')) {
    if (_containsAscii(header, 'OpusHead')) {
      return const AudioContainerInfo(
        AudioContainerKind.oggOpus,
        'Ogg Opus',
      );
    }
    return const AudioContainerInfo(AudioContainerKind.oggVorbis, 'Ogg Vorbis');
  }
  if (_startsWithAscii(header, 0, 'RIFF') &&
      _startsWithAscii(header, 8, 'WAVE')) {
    return const AudioContainerInfo(AudioContainerKind.wav, 'WAV');
  }
  if (_startsWithAscii(header, 0, 'RF64')) {
    return const AudioContainerInfo(AudioContainerKind.wav, 'WAV (RF64)');
  }
  if (_startsWithAscii(header, 0, 'FORM') &&
      _startsWithAscii(header, 8, 'AIFF')) {
    return const AudioContainerInfo(AudioContainerKind.aiff, 'AIFF');
  }
  if (header.length >= 12 && _startsWithAscii(header, 4, 'ftyp')) {
    final brand = _asciiAt(header, 8, 4);
    return AudioContainerInfo(
      AudioContainerKind.mp4,
      _mp4Label(brand),
      brand: brand.trim(),
    );
  }
  if (header.length >= 2 &&
      header[0] == 0xFF &&
      (header[1] & 0xE0) == 0xE0) {
    return const AudioContainerInfo(
      AudioContainerKind.aac,
      'AAC/MP3 (ADTS)',
    );
  }
  return const AudioContainerInfo(AudioContainerKind.unknown, '未知格式');
}

String _mp4Label(String brand) {
  final normalized = brand.trim();
  if (normalized == 'M4A') return 'MP4/M4A';
  if (normalized == 'M4B') return 'MP4/M4B';
  if (normalized == 'qt') return 'QuickTime';
  return 'MP4/M4A';
}

bool looksLikeOggOpus(Uint8List bytes) {
  return _startsWithAscii(bytes, 0, 'OggS') && _containsAscii(bytes, 'OpusHead');
}

bool looksLikeTextResponse(Uint8List bytes) {
  var index = 0;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    index = 3;
  }
  while (index < bytes.length) {
    final byte = bytes[index];
    if (byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) {
      index += 1;
      continue;
    }
    return byte == 0x3C || byte == 0x7B || byte == 0x5B;
  }
  return false;
}

bool _startsWithAscii(Uint8List bytes, int offset, String text) {
  if (offset < 0 || offset + text.length > bytes.length) return false;
  for (var i = 0; i < text.length; i++) {
    if (bytes[offset + i] != text.codeUnitAt(i)) return false;
  }
  return true;
}

bool _containsAscii(Uint8List bytes, String text) {
  if (text.length > bytes.length) return false;
  for (var offset = 0; offset <= bytes.length - text.length; offset++) {
    if (_startsWithAscii(bytes, offset, text)) return true;
  }
  return false;
}

String _asciiAt(Uint8List bytes, int offset, int length) {
  if (offset < 0 || offset + length > bytes.length) return '';
  final buffer = StringBuffer();
  for (var i = 0; i < length; i++) {
    final byte = bytes[offset + i];
    buffer.writeCharCode(
      byte >= 0x20 && byte <= 0x7E ? byte : 0x2E,
    );
  }
  return buffer.toString();
}
