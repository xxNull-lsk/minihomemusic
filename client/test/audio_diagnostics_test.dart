import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/services/audio_diagnostics.dart';

Uint8List _ascii(String text, {int pad = 0}) {
  return Uint8List.fromList(<int>[
    ...text.codeUnits,
    ...List<int>.filled(pad, 0),
  ]);
}

void main() {
  test('detects common audio containers from file headers', () {
    expect(
      detectAudioContainer(_ascii('ID3', pad: 32)).kind,
      AudioContainerKind.mp3,
    );
    expect(
      detectAudioContainer(_ascii('fLaC', pad: 32)).kind,
      AudioContainerKind.flac,
    );
    expect(
      detectAudioContainer(_ascii('OggS', pad: 32)).kind,
      AudioContainerKind.oggVorbis,
    );
    expect(
      detectAudioContainer(_ascii('OggS\u0000\u0002OpusHead')).kind,
      AudioContainerKind.oggOpus,
    );
    expect(looksLikeOggOpus(_ascii('OggS\u0000\u0002OpusHead')), isTrue);
    expect(looksLikeOggOpus(_ascii('OggS', pad: 32)), isFalse);
    expect(
      detectAudioContainer(_ascii('RIFF\u0000\u0000\u0000\u0000WAVE')).kind,
      AudioContainerKind.wav,
    );
    expect(
      detectAudioContainer(_ascii('\u0000\u0000\u0000 ftypM4A ')).kind,
      AudioContainerKind.mp4,
    );
    expect(detectAudioContainer(Uint8List(0)).kind, AudioContainerKind.empty);
  });

  test('detects text error responses', () {
    expect(
      detectAudioContainer(_ascii('  {"error":"bad"}')).kind,
      AudioContainerKind.textOrError,
    );
    expect(
      detectAudioContainer(
        Uint8List.fromList(<int>[
          0xEF,
          0xBB,
          0xBF,
          ...'<html>'.codeUnits,
        ]),
      ).kind,
      AudioContainerKind.textOrError,
    );
    expect(looksLikeTextResponse(_ascii('ID3', pad: 32)), isFalse);
  });

  test('inspects real files and reports format summary', () async {
    final dir = await Directory.systemTemp.createTemp('mhm_diag_test_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/sample.m4a');
    await file.writeAsBytes(_ascii('\u0000\u0000\u0000 ftypM4A '));
    final diagnostics = await AudioFileDiagnostics.inspect(file.path);
    expect(diagnostics.container.kind, AudioContainerKind.mp4);
    expect(diagnostics.extension, 'm4a');
    expect(diagnostics.sizeBytes, 12);
    expect(diagnostics.summary, contains('MP4/M4A'));
    expect(diagnostics.toLogFields()['detected'], contains('MP4/M4A'));
  });
}
