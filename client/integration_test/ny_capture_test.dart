import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/screens/admin/ai_theme_dialogs.dart';
import 'package:minihomemusic_client/screens/admin/admin_voice_shared_panel.dart';
import 'package:minihomemusic_client/state/admin_voice_controller.dart';

import '../test/support/fakes.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('New Year offline film inserts', (tester) async {
    final root = Directory.current.path.endsWith('/client') ? '..' : '.';
    const name = '爸妈的跨年舞会';
    const theme = AIRecommendTheme(
      id: 'ny',
      name: name,
      directory: name,
      keywords: '八九十年代的华语老歌，适合跳慢三，前奏长一点',
      scheduleTime: '20:00',
      scheduleMode: 'daily',
      voiceCommand: '刷新跨年舞会',
      count: 4,
      maxSongs: 30,
      scheduleEnabled: false,
      createdAt: '2026-12-31T14:00:00+08:00',
      lastRefreshedAt: '2026-12-31T15:00:00+08:00',
    );
    final server = FakeServer(
      tracks: [
        for (final (id, title) in [
          ('a', '旧唱片'),
          ('b', '等一场雪'),
          ('e', '第一支舞'),
          ('d', '那年的灯火'),
        ])
          Track(
            id: 'local:$id',
            type: 'local',
            title: title,
            artist: '小家乐团',
            album: name,
            duration: 216,
            streamUrl: '/api/stream/local?id=local:$id',
            cover: '/api/library/cover?id=local:$id',
            playlistId: 'folder:ny',
            playlistName: name,
            filename: '$title.mp3',
          ),
      ],
    );
    for (final track in server.tracks) {
      server.trackFolderAssignments[track.id] = 'folder:ny';
      server.coverOverrides[track.id] = File(
        '$root/client/build/promo_covers/local_${track.id.split(':').last}.png',
      ).readAsBytesSync();
    }
    server.playlistOverrides = const [
      Playlist(id: 'all', name: '全部歌曲', kind: 'system', count: 4),
      Playlist(id: 'folder:ny', name: name, kind: 'folder', count: 4),
    ];
    server.settings = server.settings.copyWith(
      aiSelectEnabled: true,
      aiApiKeySet: true,
      aiRecommendThemes: const [theme],
    );
    server.sharedVoiceConfig['scenes'] = [
      {
        'name': '舞会模式',
        'steps': [
          {'command': '打开落地灯'},
          {'command': '关闭客厅主灯'},
        ],
      },
    ];
    final h = (await tester.runAsync(
      () => TestHarness.create(
        server: server,
        extraPreferences: {'mhm_ui_theme': 'liquid-glass'},
      ),
    ))!;
    addTearDown(h.disposeSync);
    final voice = AdminVoiceController(h.controller);
    addTearDown(voice.dispose);
    await voice.loadShared();
    final key = GlobalKey();
    Future<void> mount(Size size) async {
      await tester.pumpWidget(
        FittedBox(
          child: SizedBox.fromSize(
            size: size,
            child: RepaintBoundary(
              key: key,
              child: MediaQuery(
                data: MediaQueryData(size: size),
                child: MiniHomeMusicApp(
                  controller: h.controller,
                  autoInitialize: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> shot(String label) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File(
        '$root/promo/build/ny-$label.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    }

    await mount(const Size(1080, 1440));
    final context = tester.element(find.byType(Scaffold).first);
    showAiThemeEditorDialog(
      context,
      editing: theme,
      existingThemes: const [theme],
      onSave: (_) async {},
    );
    await shot('theme');
    Navigator.of(context).pop();
    await tester.pumpAndSettle(
      const Duration(milliseconds: 500),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
    await mount(const Size(1280, 800));
    await tester.tap(find.text(name).first);
    await tester.pump(const Duration(milliseconds: 500));
    await shot('list');
    await mount(const Size(430, 900));
    await shot('phone');
    await tester.tap(find.byTooltip('选择输出设备').first);
    await shot('output');
    expect(find.text('客厅音箱'), findsWidgets);
    Navigator.of(tester.element(find.byType(Scaffold).first)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await mount(const Size(540, 800));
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
    await tester.tap(find.text('舞会模式'));
    await shot('scene');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
