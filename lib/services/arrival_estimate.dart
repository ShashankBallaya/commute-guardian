import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../models/station.dart';

/// The minutes left to the rider's stop, as a range.
typedef ArrivalRange = ({int from, int to});

/// Everything the estimate can say after one fix.
///
/// `arrival` is the rider's stop and `nextMinutes` the very next station; each
/// is null when there is nothing honest to say. `held` is a train standing far
/// longer than a stop takes. An `arrival` beside it then counts from the moment
/// the train moves again.
typedef RideTiming = ({ArrivalRange? arrival, int? nextMinutes, bool held});

const RideTiming noTiming = (arrival: null, nextMinutes: null, held: false);

/// Works out how long is left to the rider's stop from where the train IS.
///
/// Not a timetable. Each leg has its NORMAL minutes, the median over every
/// published train that calls at both ends (`tool/build_run_minutes.py`), and
/// the leg under way counts for the part of it still ahead. A late train needs
/// no correction, because the estimate starts from the train and not from a
/// departure time.
///
/// CHECKED AGAINST 18 RECORDED RIDES, 30 Dec 2026: the middle error is under a
/// minute at every distance. Scaling by how fast the ride had run so far was
/// tried on the same rides and made it WORSE, so there is no pace in here.
///
/// IT DECIDES NOTHING. The alarm goes by stations and distance, and never
/// reads this.
class ArrivalEstimate {
  ArrivalEstimate({
    required this.chain,
    required this.legMinutes,
    this.changes = const {},
  });

  final List<Station> chain;

  /// Normal minutes, keyed `from>to`. A pair that is absent is not known, and
  /// a ride that crosses one gets no estimate.
  final Map<String, double> legMinutes;

  /// The stations where the rider changes trains. Nobody can know how long the
  /// wait for the next train is, so there is no estimate until it is over.
  final Set<String> changes;

  static const assetPath = 'assets/stations/run_minutes.json';

  static Map<String, double> parse(String raw) => {
    for (final entry in (jsonDecode(raw) as Map<String, dynamic>).entries)
      entry.key: (entry.value as num).toDouble(),
  };

  static Future<Map<String, double>> loadLegMinutes() async =>
      parse(await rootBundle.loadString(assetPath));

  /// Nothing is said before the ride is this close.
  static const maxMinutes = 20.0;

  /// How far each side of the estimate the range reaches. On the recorded
  /// rides about two arrivals in three fell inside it.
  static const early = 0.8;
  static const late = 1.3;

  /// The part of a leg's normal minutes spent standing at the platform, so not
  /// counted once the train is between stations. On 155 recorded legs, 30 Dec
  /// 2026, taking it off put the next station within a minute nine times in ten.
  static const dwellMinutes = 0.7;

  /// A train that has not moved [_movedM] for this long is held, and nobody can
  /// know for how long. Longer than any ordinary stop.
  static const heldAfter = Duration(minutes: 2);
  static const _movedM = 100.0;
  static const _maxAccuracyM = 150.0;

  double? _anchorLat;
  double? _anchorLng;
  DateTime? _movedAt;

  /// What can be said after this fix.
  RideTiming onFix({
    required double lat,
    required double lng,
    required double accuracyM,
    required DateTime at,
    required int reachedIndex,
    required bool atStation,
  }) {
    if (accuracyM > _maxAccuracyM) return noTiming;
    final anchorLat = _anchorLat;
    final anchorLng = _anchorLng;
    if (anchorLat == null ||
        anchorLng == null ||
        Station.metresBetween(anchorLat, anchorLng, lat, lng) > _movedM) {
      _anchorLat = lat;
      _anchorLng = lng;
      _movedAt = at;
    }
    final last = chain.length - 1;
    if (reachedIndex < 0 || reachedIndex >= last) return noTiming;
    // Standing where they board or change, the rider is waiting for a train.
    // Nobody can know how long, and no train is held.
    if (atStation &&
        (reachedIndex == 0 || changes.contains(chain[reachedIndex].id))) {
      return noTiming;
    }
    final held = at.difference(_movedAt ?? at) > heldAfter;
    return (
      arrival: _arrival(lat, lng, reachedIndex, atStation: atStation),
      nextMinutes: held
          ? null
          : _nextMinutes(lat, lng, reachedIndex, atStation: atStation),
      held: held,
    );
  }

  int? _nextMinutes(
    double lat,
    double lng,
    int reachedIndex, {
    required bool atStation,
  }) {
    final from = chain[reachedIndex];
    final to = chain[reachedIndex + 1];
    final leg = legMinutes['${from.id}>${to.id}'];
    if (leg == null) return null;
    final minutes = atStation
        ? leg
        : (leg - dwellMinutes) * _partAhead(from, to, lat, lng);
    return minutes.round().clamp(1, 99);
  }

  ArrivalRange? _arrival(
    double lat,
    double lng,
    int reachedIndex, {
    required bool atStation,
  }) {
    final last = chain.length - 1;
    for (var i = reachedIndex; i < last; i++) {
      if (!changes.contains(chain[i].id)) continue;
      if (i > reachedIndex || atStation) return null;
    }

    var minutes = 0.0;
    for (var i = reachedIndex; i < last; i++) {
      final leg = legMinutes['${chain[i].id}>${chain[i + 1].id}'];
      if (leg == null) return null;
      minutes += i == reachedIndex && !atStation
          ? leg * _partAhead(chain[i], chain[i + 1], lat, lng)
          : leg;
    }
    if (minutes > maxMinutes) return null;
    final from = (minutes * early).floor().clamp(1, 99);
    final to = (minutes * late).ceil();
    return (from: from, to: to > from ? to : from + 1);
  }

  static double _partAhead(Station from, Station to, double lat, double lng) {
    final leg = from.distanceM(to.lat, to.lng);
    return leg <= 0 ? 0 : (to.distanceM(lat, lng) / leg).clamp(0.0, 1.0);
  }
}

/// How every surface says it.
String arrivalWords(ArrivalRange range) =>
    'about ${range.from} to ${range.to} min';

/// The rider's stop in one line, or null when there is nothing to say.
String? timingWords(RideTiming timing) => switch (timing) {
  (arrival: final range?, nextMinutes: _, held: true) =>
    'Held up, then ${range.from} to ${range.to} min',
  (arrival: null, nextMinutes: _, held: true) => 'Held up',
  (arrival: final range?, nextMinutes: _, held: false) => arrivalWords(range),
  _ => null,
};
