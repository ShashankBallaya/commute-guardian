import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/readiness_providers.dart';
import '../state/ride_providers.dart';
import 'oem_guidance_screen.dart';

/// Opens the steps for this phone's brand, and completes when they close.
/// Nothing opens on a phone that needs no steps.
///
/// ONE DOOR, because Settings, onboarding and the practice ride all send a
/// rider here and the wording must only ever live in one place.
Future<void> showOemGuidance(BuildContext context, WidgetRef ref) async {
  final guidance = ref.read(oemGuidanceProvider).valueOrNull;
  if (guidance == null || !guidance.needsAttention) return;
  final gateway = ref.read(oemGatewayProvider);
  final database = ref.read(appDatabaseProvider);
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => Consumer(
        builder: (context, ref, _) => OemGuidanceScreen(
          guidance: guidance,
          acknowledged: ref.watch(oemGuidanceDoneProvider).valueOrNull ?? false,
          onBack: () => Navigator.of(context).maybePop(),
          onOpenSetting: gateway.openAutoStart,
          onAcknowledge: () async {
            await database.markOemGuidanceDone();
            ref.invalidate(oemGuidanceDoneProvider);
            // Back where the rider came from: they have finished here.
            if (context.mounted) await Navigator.of(context).maybePop();
          },
        ),
      ),
    ),
  );
}
