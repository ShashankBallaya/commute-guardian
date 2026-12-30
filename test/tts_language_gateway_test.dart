import 'package:commute_guardian/models/app_settings.dart';
import 'package:commute_guardian/services/tts_language_gateway.dart';
import 'package:flutter_test/flutter_test.dart';

/// A ride must never begin in a language the phone cannot say: that is a silent
/// alarm.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a voice the phone has lost becomes English', () async {
    final gateway = _Phone(() async => {AppLanguage.english});
    expect(await gateway.speakable(AppLanguage.hindi), AppLanguage.english);
  });

  test('a voice it has is kept', () async {
    final gateway = _Phone(
      () async => {AppLanguage.english, AppLanguage.hindi},
    );
    expect(await gateway.speakable(AppLanguage.hindi), AppLanguage.hindi);
  });

  test('English asks nothing', () async {
    final gateway = _Phone(() => throw StateError('asked'));
    expect(await gateway.speakable(AppLanguage.english), AppLanguage.english);
  });
}

class _Phone extends TtsLanguageGateway {
  _Phone(this._voices);
  final Future<Set<AppLanguage>> Function() _voices;
  @override
  Future<Set<AppLanguage>> available() => _voices();
}
