import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/settings_providers.dart';
import 'app_buttons.dart';
import 'app_icon.dart';

/// The sun and the moon: switches the whole app between dark and light.
///
/// Shows where a press GOES, not where the app is: a sun on the dark version.
class LightSwitch extends ConsumerWidget {
  const LightSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final light = ref.watch(lightVersionProvider).valueOrNull ?? false;
    return IconAction(
      key: const Key('light_switch'),
      glyph: light ? AppGlyph.moon : AppGlyph.sun,
      label: light ? 'Switch to dark' : 'Switch to light',
      onTap: () => unawaited(ref.read(lightVersionProvider.notifier).toggle()),
    );
  }
}
