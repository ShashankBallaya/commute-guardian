import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../models/station.dart';
import '../theme/palette.dart';
import 'arrival_estimate.dart';
import 'ride_numbers.dart';
import 'route_legs.dart';

/// What became of a card that was handed to the phone.
enum CardDrawn {
  yes,

  /// The rider took the notification away.
  gone,

  /// This phone draws no cards, so the ordinary notification has to say it.
  no,
}

/// The ride as a line on the lock screen: the progress notification of Android
/// 16, and the lock screen card of an iPhone.
///
/// ON TOP of the ordinary notification and never in place of it. An older
/// phone has no such thing, and the alarm's "I'm awake" button belongs to the
/// ordinary one. So nothing here may fail loudly or be waited for by a ride.
abstract final class RideCard {
  static const _channel = MethodChannel('commute_guardian/ride_card');

  /// Plain values only, because both sides of the channel read them, and equal
  /// maps mean there is nothing new to draw.
  static Map<String, Object?> of({
    required ({String title, String text}) words,
    required List<Station> chain,
    required AppLanguage language,
    required int reachedIndex,
    required bool atStation,
    required RideTiming timing,
    required RideTimes times,
    required List<RouteLeg> legs,
    required Set<int> bells,
    required bool waking,
    required int buttons,
    Station? carriedTo,
  }) {
    final last = chain.length - 1;
    final reached = reachedIndex.clamp(0, last < 0 ? 0 : last);
    final arrived = reached >= last;
    final minutes = arrived || atStation || timing.held
        ? null
        : timing.nextMinutes;
    String? lineOf(int leg) {
      for (final part in legs) {
        if (leg >= part.start && leg < part.end) return part.lineId;
      }
      return null;
    }

    String name(int i) => chain.isEmpty ? '' : chain[i].nameIn(language);
    List<int> colors(Palette palette) => [
      for (var i = 0; i < last; i++) palette.line(lineOf(i)).toARGB32(),
    ];
    final left = last - reached;
    return {
      'title': words.title,
      'text': words.text,
      'waking': waking,
      'buttons': buttons,
      'stations': chain.length,
      // In quarters of a station, or the phone would draw it again with every
      // fix for a movement nobody can see.
      'place': chain.isEmpty
          ? 0.0
          : (placeOnChain(chain, reachedIndex, times, atStation: atStation) * 4)
                    .floor() /
                4,
      'bell': bells.isEmpty ? -1 : bells.first,
      // Joined, so that two equal maps are equal.
      'dark': colors(Palette.dark).join(','),
      'light': colors(Palette.light).join(','),
      'atStation': atStation || arrived,
      'station': arrived && carriedTo != null
          ? carriedTo.nameIn(language)
          : name(arrived || atStation ? reached : reached + 1),
      'minutes': minutes,
      'held': timing.held,
      'left': arrived
          ? ''
          : left == 1
          ? 'Your stop is next'
          : '$left stations to go',
      'wakesAt': bells.isEmpty ? '' : 'Wakes you at ${name(bells.first)}',
      'end': name(last < 0 ? 0 : last),
      'endAt': arrived || times.expected.length != chain.length
          ? null
          : times.expected.last?.millisecondsSinceEpoch,
    };
  }

  static Future<CardDrawn> show(Map<String, Object?> card) async {
    try {
      return switch (await _channel
          .invokeMethod<String>('show', card)
          .timeout(const Duration(seconds: 2))) {
        'drawn' => CardDrawn.yes,
        'gone' => CardDrawn.gone,
        _ => CardDrawn.no,
      };
    } catch (_) {
      return CardDrawn.no;
    }
  }

  /// The iPhone card outlives the app unless it is told. Android's goes with
  /// the service.
  static Future<void> end() async {
    try {
      await _channel.invokeMethod<void>('end');
    } catch (_) {}
  }
}
