import 'dart:convert';

import 'package:flutter/foundation.dart';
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

/// The clock time at each station of the ride, as far as it is known, and the
/// way still to go.
@immutable
class RideTimes {
  const RideTimes({
    this.expected = const [],
    this.passedIndex,
    this.passedAt,
    this.kmLeft,
  });

  /// By place on the chain, null where there is nothing honest to say.
  final List<DateTime?> expected;

  /// The last station the ride was seen to reach, and when.
  final int? passedIndex;
  final DateTime? passedAt;

  /// Along the line to the rider's stop, in the steps the screen shows.
  final double? kmLeft;

  static const none = RideTimes();

  DateTime? at(int index) => index == passedIndex
      ? passedAt
      : expected.elementAtOrNull(index < 0 ? expected.length : index);

  @override
  bool operator ==(Object other) =>
      other is RideTimes &&
      other.passedIndex == passedIndex &&
      other.passedAt == passedAt &&
      other.kmLeft == kmLeft &&
      listEquals(other.expected, expected);

  @override
  int get hashCode =>
      Object.hash(passedIndex, passedAt, kmLeft, Object.hashAll(expected));
}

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
/// minute at every distance. On 26 rides the next day, fast trains took 0.60 to
/// 0.74 of the normal minutes, so how this ride has run so far counts too, with
/// a weight that lets one slow leg change little. See [_pace].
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
  static const maxAccuracyM = 150.0;

  /// A clock time is shown this far ahead and no further. On 26 recorded rides
  /// (31 Dec 2026) four times in five it was right to 5 minutes at 15 minutes
  /// out, and only to 7 at 20.
  static const maxClockMinutes = 15.0;

  /// A clock time on screen stays until the estimate has left it by this much,
  /// so it does not go back and forth between two minutes.
  static const _settled = Duration(seconds: 60);

  /// How much normal time counts as evidence before this ride does.
  static const _paceWeight = 10.0;

  int? _seenIndex;
  int? _passedIndex;
  DateTime? _passedAt;
  double _rodeMinutes = 0;
  double _normalMinutes = 0;
  var _expected = <DateTime?>[];
  double? _kmLeft;

  RideTimes get times => RideTimes(
    expected: List.unmodifiable(_expected),
    passedIndex: _passedIndex,
    passedAt: _passedAt,
    kmLeft: _kmLeft,
  );

  /// How this train runs against the normal minutes. A fast train took 0.60 to
  /// 0.74 of them on the recorded rides and a slow one all of them, and the
  /// stations already behind the rider say which one this is.
  double get _pace =>
      ((_rodeMinutes + _paceWeight) / (_normalMinutes + _paceWeight)).clamp(
        0.6,
        1.0,
      );

  void _notePassed(int reachedIndex, DateTime at) {
    final seen = _seenIndex;
    _seenIndex = reachedIndex;
    // The first index is where the ride was picked up, not a station passed.
    if (seen == null || reachedIndex <= seen) return;
    final from = _passedIndex;
    final since = _passedAt;
    if (from != null &&
        since != null &&
        from > 0 &&
        reachedIndex == from + 1 &&
        !changes.contains(chain[from].id) &&
        !changes.contains(chain[reachedIndex].id)) {
      final leg = legMinutes['${chain[from].id}>${chain[reachedIndex].id}'];
      final rode = at.difference(since).inSeconds / 60;
      if (leg != null && rode > 0 && rode <= leg * 2) {
        _normalMinutes += leg;
        _rodeMinutes += rode;
      }
    }
    _passedIndex = reachedIndex;
    _passedAt = at;
  }

  void _expect(
    double lat,
    double lng,
    DateTime at,
    int reachedIndex, {
    required bool atStation,
  }) {
    final next = List<DateTime?>.filled(chain.length, null);
    var minutes = 0.0;
    for (var i = reachedIndex; i < chain.length - 1; i++) {
      if (i > reachedIndex && changes.contains(chain[i].id)) break;
      final leg = legMinutes['${chain[i].id}>${chain[i + 1].id}'];
      if (leg == null) break;
      minutes +=
          _pace *
          (i == reachedIndex && !atStation
              ? (leg - dwellMinutes) *
                    _partAhead(chain[i], chain[i + 1], lat, lng)
              : leg);
      if (minutes > maxClockMinutes) break;
      final time = at.add(Duration(seconds: (minutes * 60).round()));
      final shown = _expected.elementAtOrNull(i + 1);
      next[i + 1] = shown != null && time.difference(shown).abs() < _settled
          ? shown
          : time;
    }
    _expected = next;
  }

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
    if (reachedIndex < chain.length) _notePassed(reachedIndex, at);
    if (accuracyM > maxAccuracyM) return noTiming;
    _kmLeft = reachedIndex < 0 || reachedIndex >= chain.length
        ? null
        : _kmFrom(lat, lng, reachedIndex);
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
    if (reachedIndex < 0 || reachedIndex >= last) {
      _expected = [];
      return noTiming;
    }
    // Standing where they board or change, the rider is waiting for a train.
    // Nobody can know how long, and no train is held.
    if (atStation &&
        (reachedIndex == 0 || changes.contains(chain[reachedIndex].id))) {
      _expected = [];
      return noTiming;
    }
    final held = at.difference(_movedAt ?? at) > heldAfter;
    if (held) {
      _expected = [];
    } else {
      _expect(lat, lng, at, reachedIndex, atStation: atStation);
    }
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
    final minutes =
        _pace *
        (atStation
            ? leg
            : (leg - dwellMinutes) * _partAhead(from, to, lat, lng));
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
    minutes *= _pace;
    if (minutes > maxMinutes) return null;
    final from = (minutes * early).floor().clamp(1, 99);
    final to = (minutes * late).ceil();
    return (from: from, to: to > from ? to : from + 1);
  }

  /// Whole kilometres far out and tenths near the stop, as the screen writes
  /// them, so a new value is sent when it reads differently and not before.
  double _kmFrom(double lat, double lng, int reachedIndex) {
    var metres = 0.0;
    for (var i = reachedIndex; i < chain.length - 1; i++) {
      final leg = chain[i].distanceM(chain[i + 1].lat, chain[i + 1].lng);
      metres += i == reachedIndex
          ? leg * _partAhead(chain[i], chain[i + 1], lat, lng)
          : leg;
    }
    final km = metres / 1000;
    return km < 9.95 ? (km * 10).round() / 10 : km.roundToDouble();
  }

  static double _partAhead(Station from, Station to, double lat, double lng) {
    final leg = from.distanceM(to.lat, to.lng);
    return leg <= 0 ? 0 : (to.distanceM(lat, lng) / leg).clamp(0.0, 1.0);
  }
}

/// How every surface says it.
String arrivalWords(ArrivalRange range) =>
    'about ${range.from} to ${range.to} min';
