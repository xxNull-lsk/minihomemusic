import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Weather and playback animations can keep scheduling frames indefinitely.
// Only wait for the page route, then let the overlay hide the previous page.
Future<void> pumpPageTransition(
  WidgetTester tester,
  Finder page, {
  bool popping = false,
}) async {
  for (var i = 0; i < 20 && page.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(page, findsOneWidget);
  final route = ModalRoute.of(tester.element(page))!;
  final animation = route.animation!;
  final target = popping
      ? AnimationStatus.dismissed
      : AnimationStatus.completed;
  for (var i = 0; i < 40 && animation.status != target; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(animation.status, target, reason: 'Route transition for $page');
  await tester.pump();
}
