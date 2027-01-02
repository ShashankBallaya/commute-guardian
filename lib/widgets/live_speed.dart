import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/ride_speed.dart';

/// Hands the speed to [builder] and takes it back when it is too old to show.
/// On its own, so a reading every second redraws one bar and not the ride.
class LiveSpeed extends ConsumerStatefulWidget {
  const LiveSpeed({super.key, required this.builder});

  final Widget Function(double? kmh) builder;

  @override
  ConsumerState<LiveSpeed> createState() => _LiveSpeedState();
}

class _LiveSpeedState extends ConsumerState<LiveSpeed> {
  Timer? _stale;

  @override
  void dispose() {
    _stale?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kmh = ref.watch(rideSpeedProvider).shownKmh(DateTime.now());
    _stale?.cancel();
    if (kmh != null) {
      _stale = Timer(RideSpeed.staleAfter + const Duration(seconds: 1), () {
        if (mounted) setState(() {});
      });
    }
    return widget.builder(kmh);
  }
}
