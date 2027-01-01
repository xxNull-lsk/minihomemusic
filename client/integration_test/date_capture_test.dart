import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/admin/ai_theme_dialogs.dart';

import '../test/support/fakes.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('capture existing AI recommendation theme', (tester) async {
    final root = Directory.current.path.endsWith('/client') ? '..' : '.';
    final output = File('$root/promo/build/date-ai.png');
    final server = FakeServer();
    server.settings = server.settings.copyWith(
      aiSelectEnabled: true,
      aiApiKeySet: true,
      aiModel: 'gpt-4o-mini',
      aiRecommendThemes: const [
        AIRecommendTheme(
          id: 'ai-night',
          name: '晚风夜行',
          keywords: '夜晚、晚风、城市民谣、放松',
          directory: '晚风夜行',
          scheduleTime: '20:00',
          scheduleMode: 'daily',
          voiceCommand: '播放晚风夜行',
          count: 6,
          maxSongs: 30,
          scheduleEnabled: true,
          createdAt: '2027-01-01T10:00:00+08:00',
          lastRefreshedAt: '2027-01-01T20:00:00+08:00',
        ),
      ],
    );
    final harness = (await tester.runAsync(
      () => TestHarness.create(
        server: server,
        extraPreferences: {'mhm_ui_theme': 'liquid-glass'},
      ),
    ))!;
    addTearDown(harness.disposeSync);
    final key = GlobalKey();
    // Keep the entire editor visible independently of desktop resolution.
    const size = Size(1080, 1440);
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
    final themes = harness.controller.settings.aiRecommendThemes;
    showAiThemeEditorDialog(
      tester.element(find.byType(Scaffold).first),
      editing: themes.single,
      existingThemes: themes,
      onSave: (_) async {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final dialog = find.byType(Dialog);
    for (final text in [
      '修改 AI 推荐主题',
      themes.single.keywords,
      '20:00',
      '启用定时刷新',
      '每天',
      '保存修改',
    ]) {
      final item = find.descendant(of: dialog, matching: find.text(text));
      expect(
        tester.getRect(dialog).contains(tester.getCenter(item.first)),
        isTrue,
        reason: text,
      );
    }
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    if (!output.existsSync()) {
      await output.create(recursive: true, exclusive: true);
      await output.writeAsBytes(data!.buffer.asUint8List(), flush: true);
    }
  });
}
