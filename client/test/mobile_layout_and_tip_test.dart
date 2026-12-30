import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/main.dart';
import 'package:minihomemusic_client/utils/screen_orientation.dart';
import 'package:minihomemusic_client/widgets/top_tip.dart';

import 'support/fakes.dart';

void main() {
  group('responsive screen orientation', () {
    test('tall phone aspect ratios lock to portrait', () {
      expect(shouldLockPortraitForSize(const Size(1080, 2400)), isTrue);
      expect(shouldLockPortraitForSize(const Size(1080, 1920)), isTrue);
      expect(shouldLockPortraitForSize(const Size(2400, 1080)), isTrue);
      expect(
        preferredOrientationsForSize(const Size(1080, 2400)),
        <DeviceOrientation>[DeviceOrientation.portraitUp],
      );
    });

    test('tablets, foldables and wide windows keep all orientations', () {
      const sizes = <Size>[
        Size(1536, 2048), // 3:4 tablet
        Size(1280, 800), // 16:10 tablet
        Size(1200, 1200), // square unfolded foldable
      ];
      for (final size in sizes) {
        expect(shouldLockPortraitForSize(size), isFalse, reason: '$size');
        expect(
          preferredOrientationsForSize(size),
          DeviceOrientation.values,
          reason: '$size',
        );
      }
    });

    test('empty sizes fall back to supporting all orientations', () {
      expect(shouldLockPortraitForSize(Size.zero), isFalse);
      expect(preferredOrientationsForSize(Size.zero), DeviceOrientation.values);
    });

    testWidgets('app applies orientation policy dynamically on mobile', (
      WidgetTester tester,
    ) async {
      final harness = (await tester.runAsync(() => TestHarness.create()))!;
      addTearDown(harness.disposeSync);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      final orientationCalls = <List<String>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (
        MethodCall call,
      ) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientationCalls.add(
            (call.arguments as List<Object?>).cast<String>(),
          );
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MiniHomeMusicApp(controller: harness.controller, autoInitialize: false),
      );
      await tester.pump();
      await tester.pump();
      expect(
        orientationCalls,
        isNotEmpty,
        reason: 'portrait policy should be applied on startup',
      );
      expect(orientationCalls.last, <String>['DeviceOrientation.portraitUp']);

      // Unfolding/switching to a near-square tablet window should allow
      // landscape without restarting the app.
      tester.view.physicalSize = const Size(1600, 1200);
      await tester.pump();
      await tester.pump();
      expect(orientationCalls.last, <String>[
        'DeviceOrientation.portraitUp',
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.portraitDown',
        'DeviceOrientation.landscapeRight',
      ]);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.disposeSync();
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('top tips', () {
    testWidgets('tips render at the top and disappear after their duration', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showTopTip(context, '顶部提示信息'),
                  child: const Text('显示提示'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('显示提示'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('顶部提示信息'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      final rect = tester.getRect(find.text('顶部提示信息'));
      expect(rect.top, lessThan(120));
      expect(rect.bottom, lessThan(160));

      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('顶部提示信息'), findsNothing);
    });

    testWidgets('a new tip replaces the previous one', (
      WidgetTester tester,
    ) async {
      late BuildContext tipContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                tipContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      showTopTip(tipContext, '第一条提示');
      await tester.pump();
      expect(find.text('第一条提示'), findsOneWidget);

      showTopTip(tipContext, '第二条提示');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('第一条提示'), findsNothing);
      expect(find.text('第二条提示'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
    });
  });
}
