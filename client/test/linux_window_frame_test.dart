import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/services/linux_window_controller.dart';
import 'package:minihomemusic_client/theme.dart';
import 'package:minihomemusic_client/widgets/linux_window_frame.dart';

class _FakeWindowPlatform implements LinuxWindowPlatform {
  final List<String> calls = <String>[];
  bool maximized = false;
  bool fullScreen = false;

  @override
  Future<void> minimize() async => calls.add('minimize');

  @override
  Future<void> maximize() async {
    calls.add('maximize');
    maximized = true;
  }

  @override
  Future<void> unmaximize() async {
    calls.add('unmaximize');
    maximized = false;
  }

  @override
  Future<void> close() async => calls.add('close');

  @override
  Future<void> startDragging() async => calls.add('drag');

  @override
  Future<void> startResizing(LinuxWindowResizeEdge edge) async =>
      calls.add('resize:${edge.name}');

  @override
  Future<bool> isMaximized() async => maximized;

  @override
  Future<bool> isFullScreen() async => fullScreen;
}

Future<void> _pumpFrame(
  WidgetTester tester,
  LinuxWindowController controller, {
  AppThemeSpec? theme,
}) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(theme ?? AppThemes.aurora),
      home: LinuxWindowFrame(
        controller: controller,
        child: const ColoredBox(
          key: ValueKey<String>('window-content'),
          color: Colors.transparent,
          child: SizedBox.expand(),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _tapAndSettle(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 150));
}

void main() {
  group('LinuxWindowFrame', () {
    testWidgets(
      'intercepts GTK close before the window can be destroyed',
      (tester) async {
        const channel = MethodChannel('window_manager');
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'setPreventClose') {
            calls.add('prevent:${call.arguments['isPreventClose']}');
          } else if (call.method == 'close' || call.method == 'destroy') {
            calls.add(call.method);
          }
          return false;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final controller = LinuxWindowController(listenToWindowEvents: true);
        addTearDown(controller.dispose);
        await controller.initialize();
        await controller.close();
        // The test binding cancels Flutter exit requests. Do not retry via GTK.
        await controller.onWindowClose();
        expect(calls, ['prevent:true', 'close']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'floating top-right controls drive minimize, maximize, restore and close',
      (WidgetTester tester) async {
        final platform = _FakeWindowPlatform();
        final controller = LinuxWindowController(platform: platform);
        addTearDown(controller.dispose);
        await _pumpFrame(tester, controller);

        expect(
          find.byKey(const ValueKey<String>('linux-window-title-bar')),
          findsNothing,
        );
        final closeRect = tester.getRect(
          find.byKey(const ValueKey<String>('linux-window-close')),
        );
        expect(closeRect.top, 7);
        expect(closeRect.right, 800 - 8);
        expect(
          tester
              .widgetList<Semantics>(find.byType(Semantics))
              .any((semantics) => semantics.properties.label == '最小化'),
          isTrue,
        );

        await _tapAndSettle(
          tester,
          find.byKey(const ValueKey<String>('linux-window-minimize')),
        );
        expect(platform.calls, contains('minimize'));

        await _tapAndSettle(
          tester,
          find.byKey(const ValueKey<String>('linux-window-maximize')),
        );
        expect(platform.calls, contains('maximize'));
        expect(controller.isMaximized, isTrue);
        expect(find.byIcon(Icons.filter_none_rounded), findsOneWidget);

        await _tapAndSettle(
          tester,
          find.byKey(const ValueKey<String>('linux-window-maximize')),
        );
        expect(platform.calls, contains('unmaximize'));
        expect(controller.isMaximized, isFalse);
        expect(find.byIcon(Icons.crop_square_rounded), findsOneWidget);

        await _tapAndSettle(
          tester,
          find.byKey(const ValueKey<String>('linux-window-close')),
        );
        expect(platform.calls, contains('close'));
      },
    );

    testWidgets('dragging blank window space starts a native move drag', (
      WidgetTester tester,
    ) async {
      final platform = _FakeWindowPlatform();
      final controller = LinuxWindowController(platform: platform);
      addTearDown(controller.dispose);
      await _pumpFrame(tester, controller);

      await tester.drag(
        find.byKey(const ValueKey<String>('linux-window-drag-area')),
        const Offset(90, 0),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(platform.calls, contains('drag'));
    });

    testWidgets('child controls still respond while blank areas drag the window', (
      WidgetTester tester,
    ) async {
      final platform = _FakeWindowPlatform();
      final controller = LinuxWindowController(platform: platform);
      addTearDown(controller.dispose);
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var tapped = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemes.aurora),
          home: LinuxWindowFrame(
            controller: controller,
            child: Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => tapped += 1,
                  child: const Text('内容按钮'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('内容按钮'));
      await tester.pump();
      expect(tapped, 1);
      expect(platform.calls, isNot(contains('drag')));

      await tester.dragFrom(const Offset(30, 120), const Offset(80, 0));
      await tester.pump(const Duration(milliseconds: 80));
      expect(platform.calls, contains('drag'));
    });

    testWidgets('edge handles start resizing and hide while maximized', (
      WidgetTester tester,
    ) async {
      final platform = _FakeWindowPlatform();
      final controller = LinuxWindowController(platform: platform);
      addTearDown(controller.dispose);
      await _pumpFrame(tester, controller);

      final rightEdge = find.byKey(
        const ValueKey<String>('linux-window-resize-right'),
      );
      expect(rightEdge, findsOneWidget);
      await tester.tap(rightEdge);
      await tester.pump();
      expect(platform.calls, contains('resize:right'));

      controller.onWindowMaximize();
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('linux-window-resize-right')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('linux-window-resize-bottomLeft')),
        findsNothing,
      );

      controller.onWindowUnmaximize();
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('linux-window-resize-right')),
        findsOneWidget,
      );
    });

    testWidgets('content fills the window without a separate title bar', (
      WidgetTester tester,
    ) async {
      final controller = LinuxWindowController(platform: _FakeWindowPlatform());
      addTearDown(controller.dispose);
      await _pumpFrame(tester, controller);

      final content = find.byKey(const ValueKey<String>('window-content'));
      expect(tester.getTopLeft(content), Offset.zero);
      expect(tester.getSize(content), const Size(800, 600));
      expect(
        find.byKey(const ValueKey<String>('linux-window-title-bar')),
        findsNothing,
      );
    });

    testWidgets('every appearance preset renders floating window controls', (
      WidgetTester tester,
    ) async {
      final controller = LinuxWindowController(platform: _FakeWindowPlatform());
      addTearDown(controller.dispose);

      for (final spec in AppThemes.all) {
        await _pumpFrame(tester, controller, theme: spec);
        expect(tester.takeException(), isNull, reason: spec.label);
        expect(
          find.byKey(const ValueKey<String>('linux-window-close')),
          findsOneWidget,
          reason: spec.label,
        );
      }
    });
  });
}
