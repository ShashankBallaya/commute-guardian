import '../models/journey.dart';
import '../models/line.dart';

/// Where the train is, in the words somebody who is NOT on it can use.
///
/// The phone's own emergency SOS sends a dot on a map. Only this app can say
/// which line, which way, and the two stations the train is between.
class HelpPlace {
  const HelpPlace({
    required this.where,
    this.lineName,
    this.towards,
    this.passed,
    this.passedAt,
  });

  /// From the ride as the service reports it.
  ///
  /// [wrongWayNear] wins over the chain: a train going the other way is between
  /// no two stations of this ride, and saying so would send help to the wrong
  /// one.
  factory HelpPlace.of({
    required Journey journey,
    required int reachedIndex,
    required bool atStation,
    required Line? line,
    required String? towards,
    required DateTime? passedAt,
    String? wrongWayNear,
  }) {
    final chain = journey.chain;
    final lineName = line == null ? null : lineWords(line.name);
    if (wrongWayNear != null) {
      return HelpPlace(where: 'Near $wrongWayNear', lineName: lineName);
    }
    final last = chain.length - 1;
    if (reachedIndex < 0 || last < 1) {
      return HelpPlace(
        where: 'Near ${chain.firstOrNull?.name ?? ''}',
        lineName: lineName,
        towards: towards,
      );
    }
    final reached = chain[reachedIndex.clamp(0, last)].name;
    if (atStation || reachedIndex >= last) {
      return HelpPlace(
        where: 'At $reached',
        lineName: lineName,
        towards: towards,
      );
    }
    return HelpPlace(
      where: 'Between $reached and ${chain[reachedIndex + 1].name}',
      lineName: lineName,
      towards: towards,
      passed: reached,
      passedAt: passedAt,
    );
  }

  /// "Between Kalwa and Thane".
  final String where;
  final String? lineName;

  /// The end of the line the train runs to, as its own board says it.
  final String? towards;
  final String? passed;
  final DateTime? passedAt;

  /// "Central Main: CSMT - Kalyan" is the data's name for it. Nobody on the
  /// other end of a phone call says it.
  static String lineWords(String name) {
    final head = name.split(':').first.trim();
    return head == 'Central Main' ? 'Central' : head;
  }

  String? _direction(String prefix) => lineName == null
      ? null
      : '$prefix$lineName line'
            '${towards == null ? '' : ', towards $towards'}.';

  /// The quiet line under [where].
  String detail(String Function(DateTime) time) => [
    ?_direction(''),
    if (passed != null && passedAt != null)
      'Passed $passed at ${time(passedAt!)}.',
  ].join(' ');

  /// The text message, whole. English, because it may be read by a control
  /// room, and short, because SMS splits a long one and may lose half of it.
  String message({
    required String Function(DateTime) time,
    ({double lat, double lng})? position,
  }) => [
    'I need help.',
    if (lineName == null)
      'I am on a local train, ${where[0].toLowerCase()}${where.substring(1)}.'
    else
      'I am on a $lineName line train'
          '${towards == null ? '' : ' towards $towards'}, '
          '${where[0].toLowerCase()}${where.substring(1)}.',
    if (passed != null && passedAt != null)
      'Passed $passed at ${time(passedAt!)}.',
    if (position != null)
      'My location: https://maps.google.com/?q='
          '${position.lat.toStringAsFixed(5)},'
          '${position.lng.toStringAsFixed(5)}',
  ].join(' ');
}
