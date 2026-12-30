import 'dart:io';

import 'package:commute_guardian/theme/app_theme.dart';
import 'package:commute_guardian/theme/motion.dart';
import 'package:commute_guardian/widgets/enter_once.dart';
import 'package:commute_guardian/widgets/screen_header.dart';
import 'package:commute_guardian/widgets/swap.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Counts how many times it was built from nothing.
class _Mounts extends StatefulWidget {
  const _Mounts(this.onMount);

  final VoidCallback onMount;

  @override
  State<_Mounts> createState() => _MountsState();
}

class _MountsState extends State<_Mounts> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 90, height: 90);
}

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Center(child: child),
  ),
);

void main() {
  testWidgets('a child on its way out takes no taps', (tester) async {
    var taps = 0;
    Widget page(String name) => _app(
      Swap(
        child: GestureDetector(
          key: ValueKey(name),
          behavior: HitTestBehavior.opaque,
          onTap: name == 'old' ? () => taps++ : null,
          // The new child is smaller, so the old one is still uncovered at its
          // edge: the exact place a second tap would land.
          child: SizedBox.square(dimension: name == 'old' ? 200 : 20),
        ),
      ),
    );
    await tester.pumpWidget(page('old'));
    final edge =
        tester.getCenter(find.byKey(const ValueKey('old'))) +
        const Offset(80, 0);
    await tester.tapAt(edge);
    expect(taps, 1, reason: 'it answers while it is the current child');

    await tester.pumpWidget(page('new'));
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byKey(const ValueKey('old')), findsOneWidget);
    await tester.tapAt(edge);
    expect(taps, 1, reason: 'a double tap must not act twice');
    await tester.pumpAndSettle();
  });

  testWidgets('leaving does not rebuild a child from nothing', (tester) async {
    var mounts = 0;
    Widget page({required bool first}) => _app(
      Swap(
        child: first
            ? KeyedSubtree(
                key: const ValueKey('a'),
                child: _Mounts(() => mounts++),
              )
            : const SizedBox(key: ValueKey('b')),
      ),
    );
    await tester.pumpWidget(page(first: true));
    await tester.pumpWidget(page(first: false));
    await tester.pump(const Duration(milliseconds: 40));
    expect(mounts, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('reduced motion keeps the fade and drops the rise', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const EnterOnce(child: Text('card')), reduced: true),
    );
    await tester.pump(const Duration(milliseconds: 20));
    final fade = tester.widget<FadeTransition>(
      find
          .descendant(
            of: find.byType(EnterOnce),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, lessThan(1));
    final early = tester.getTopLeft(find.text('card'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('card')), early);
  });

  testWidgets('the back arrow clears the 48 dp floor and has a name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var backs = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenHeader(
            title: 'History',
            backKey: const Key('back'),
            onBack: () => backs++,
          ),
        ),
      ),
    );
    final size = tester.getSize(find.byKey(const Key('back')));
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    await tester.tap(find.byKey(const Key('back')));
    expect(backs, 1);
    semantics.dispose();
  });

  test('Android pushes a page in under 300 ms, iOS keeps its edge swipe', () {
    final builders = commuteGuardianTheme().pageTransitionsTheme.builders;
    expect(
      builders[TargetPlatform.android]!.transitionDuration,
      lessThan(const Duration(milliseconds: 300)),
    );
    expect(
      builders[TargetPlatform.android],
      isA<PredictiveBackPageTransitionsBuilder>(),
    );
    expect(
      builders[TargetPlatform.iOS],
      isA<CupertinoPageTransitionsBuilder>(),
    );
  });

  test('no screen types out its own easing curve', () {
    // Motion is one file so that two cards on one screen settle alike.
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !file.path.endsWith('motion.dart') &&
            file
                .readAsStringSync()
                .split('\n')
                .where((line) => !line.trimLeft().startsWith('//'))
                .any((line) => RegExp(r'\bCubic\(').hasMatch(line)))
          file.path,
    ];
    expect(offenders, isEmpty);
    expect(Motion.exit, lessThan(Motion.enter));
  });
}
