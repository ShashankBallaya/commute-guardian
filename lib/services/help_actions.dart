import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the phone's own dialler or message app, ALREADY FILLED IN, and stops
/// there. The rider presses call or send. The app never does either: it asks
/// for no permission to, and a pocket must not be able to ring the police.
class HelpActions {
  const HelpActions();

  /// False when the phone has nothing that answers, so the screen can say so.
  Future<bool> dial(String number) => _open('tel:$number');

  /// No [numbers] lets the rider choose the person in their message app.
  Future<bool> write({List<String> numbers = const [], required String body}) =>
      _open(smsUri(numbers: numbers, body: body, isIos: Platform.isIOS));

  /// The two platforms disagree about the separator, and the wrong one loses
  /// the whole message without a word.
  static String smsUri({
    List<String> numbers = const [],
    required String body,
    required bool isIos,
  }) {
    final text = 'body=${Uri.encodeComponent(body)}';
    final to = numbers.join(',');
    if (!isIos) return 'sms:$to?$text';
    // An iPhone takes several people only in this longer form.
    return numbers.length > 1
        ? 'sms:/open?addresses=$to&$text'
        : 'sms:$to&$text';
  }

  Future<bool> _open(String uri) async {
    try {
      return await launchUrl(
        Uri.parse(uri),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}

final helpActionsProvider = Provider<HelpActions>((ref) => const HelpActions());
