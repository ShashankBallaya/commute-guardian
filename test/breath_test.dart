import 'dart:io';

import 'package:commute_guardian/theme/app_theme.dart';
import 'package:commute_guardian/theme/palette.dart';
import 'package:commute_guardian/widgets/breath.dart';
import 'package:commute_guardian/widgets/position_dot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// OnePlus closed a ride on 2 Jan 2027 because the dot on its screen kept a
/// processor core busy. These hold the cost of the ring, not its looks.
void main() {
  Widget dot({bool still = false}) => MediaQuery(
    data: MediaQueryData(disableAnimations: still),
    child: MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: const Center(child: PositionDot(color: Colors.orange)),
    ),
  );

  testWidgets('at most twelve steps a second, and a rest', (tester) async {
    final breath = Breath()..start();
    var steps = 0;
    breath.addListener(() => steps++);
    await tester.pump(const Duration(seconds: 48));
    breath.dispose();
    expect(steps / 48, inInclusiveRange(4, 7));
  });

  testWidgets('NOTHING MOVES WITH THE PHONE LOCKED', (tester) async {
    final breath = Breath()..start();
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    var steps = 0;
    breath.addListener(() => steps++);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 5));
    expect(steps, 0);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 2));
    breath.dispose();
    expect(steps, greaterThan(0));
  });

  testWidgets('a screen on top stops the dot under it', (tester) async {
    await tester.pumpWidget(dot());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse);
    final context = tester.element(find.byType(PositionDot));
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('less motion holds it still', (tester) async {
    await tester.pumpWidget(dot(still: true));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('NO ANIMATION WITHOUT AN END on a screen of a ride', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      // The practice ride is a minute long and there is no ride under it.
      if (file.path.contains('practice_ride_screen')) continue;
      final code = file
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      if (RegExp(r'\b_\w+\s*(\.\.|\.)repeat\(').hasMatch(code)) {
        found.add(file.path);
      }
    }
    expect(found, isEmpty);
  });
}
