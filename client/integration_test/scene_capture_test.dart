import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/admin_models.dart';
import 'package:minihomemusic_client/screens/admin/admin_voice_shared_panel.dart';
import 'package:minihomemusic_client/screens/admin/admin_widgets.dart';
import 'package:minihomemusic_client/state/admin_voice_controller.dart';

import '../test/support/fakes.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('capture shared rain scene before and after test', (
    tester,
  ) async {
    const name = '听雨模式';
    const steps = ['关闭客厅窗帘', '关闭客厅灯'];
    const result = '听雨模式已开启，客厅窗帘和客厅灯已关闭';
    final server = FakeServer()
      ..voiceTestResult = const VoicePluginTestResponse(
        matched: true,
        result: result,
      );
    server.sharedVoiceConfig['scenes'] = [
      {
        'name': name,
        'steps': [
          for (final command in steps) {'command': command},
        ],
      },
    ];
    final harness = (await tester.runAsync(
      () => TestHarness.create(
        server: server,
        extraPreferences: {'mhm_ui_theme': 'liquid-glass'},
      ),
    ))!;
    addTearDown(harness.disposeSync);
    final voice = AdminVoiceController(harness.controller);
    addTearDown(voice.dispose);
    await voice.loadShared();
    expect(voice.sharedLoaded, isTrue, reason: voice.sharedError);

    final key = GlobalKey();
    const size = Size(540, 800);
    await tester.pumpWidget(
      FittedBox(
        child: SizedBox.fromSize(
          size: size,
          child: RepaintBoundary(
            key: key,
            child: MediaQuery(
              data: const MediaQueryData(size: size),
              child: MiniHomeMusicApp(
                controller: harness.controller,
                autoInitialize: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: VoiceSharedConfigPanel(controller: voice),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text(name));

    Future<void> capture(String state) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final card = tester.renderObject<RenderBox>(
        find
            .ancestor(
              of: find.text(name),
              matching: find.byType(AdminNestedPanel),
            )
            .first,
      );
      final rect =
          card.localToGlobal(Offset.zero, ancestor: boundary) & card.size;
      expect((Offset.zero & size).contains(rect.bottomRight), isTrue);
      debugPrint('$state card at 4x: ${rect.topLeft * 4 & (rect.size * 4)}');
      for (final step in steps) {
        expect(find.textContaining(step), findsOneWidget);
      }
      if (state == 'result') expect(find.text(result), findsOneWidget);
      final root = Directory.current.path.endsWith('/client') ? '..' : '.';
      final output = File('$root/promo/build/scene-$state.png');
      if (output.existsSync()) return;
      final image = await boundary.toImage(pixelRatio: 4);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await output.create(recursive: true, exclusive: true);
      await output.writeAsBytes(data!.buffer.asUint8List(), flush: true);
    }

    await capture('ready');
    await tester.tap(find.text('触发测试'));
    await capture('result');
    expect(server.voiceTestCalls, 1);
    expect(server.lastVoiceTestQuery, name);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
