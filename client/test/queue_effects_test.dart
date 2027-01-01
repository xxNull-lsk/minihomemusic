import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/services/audio_engine.dart';

import 'support/fakes.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  String description = 'condition',
  int maxFrames = 200,
}) async {
  for (var frame = 0; frame < maxFrames; frame++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
    if (predicate()) {
      await tester.pump();
      return;
    }
  }
  fail('Timed out waiting for $description');
}

void main() {
  testWidgets('wave effect animates smoothly while audio spectrum updates', (
    WidgetTester tester,
  ) async {
    final harness = (await tester.runAsync(() => TestHarness.create()))!;
    addTearDown(harness.disposeSync);
    tester.view.physicalSize = const Size(860, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
    );
    await tester.pump();

    await tester.runAsync(
      () => harness.controller.playTrack(harness.controller.tracks, 1),
    );
    await _pumpUntil(
      tester,
      () =>
          harness.controller.player.playing &&
          !harness.controller.isPreparingCurrent &&
          harness.engine.resumeCalls >= 1,
      description: 'playback started',
    );

    final nowPlaying = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('正在播放'),
    );
    expect(nowPlaying, findsOneWidget);
    await tester.tap(nowPlaying);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('封面'), findsOneWidget);
    await tester.tap(find.text('特效'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byIcon(Icons.waves_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.waves_rounded));
    await tester.pump();

    for (var frame = 0; frame < 40; frame++) {
      final t = frame / 12.0;
      final fft = Float32List(256);
      final wave = Float32List(256);
      for (var i = 0; i < 256; i++) {
        fft[i] = (0.35 + 0.35 * (i % 17) / 17).clamp(0.0, 1.0);
        wave[i] = 0.6 * (i % 23 - 11) / 11 * (0.5 + 0.5 * ((frame % 20) / 20));
      }
      harness.engine.emitSpectrum(AudioSpectrum(fft: fft, wave: wave));
      harness.engine.emitPosition(t);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.takeException(), isNull);

    await harness.controller.playPause();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    harness.disposeSync();
  });
}
