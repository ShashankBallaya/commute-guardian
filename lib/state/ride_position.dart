import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the service last saw the phone. For the map and for a call for help.
class RidePosition {
  const RidePosition({
    required this.lat,
    required this.lng,
    required this.accuracyM,
    required this.at,
  });

  final double lat;
  final double lng;
  final double accuracyM;
  final DateTime at;
}

/// On its own, like the speed: it changes with every fix, and the ride screen
/// shows none of it.
final ridePositionProvider = StateProvider<RidePosition?>((ref) => null);
