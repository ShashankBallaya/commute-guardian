import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// docs/data-inventory.md promises that journey history is "never backed up
/// off the phone". Android backs an app up to the rider's Google account
/// unless the manifest says no, and until 29 Dec 2026 it did not say no.
///
/// It is a ride fault too: a restore would bring back "a ride is in flight"
/// from another phone and offer to resume a journey nobody is on.
void main() {
  test('Android is told not to back the app up, on every version', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android:allowBackup="false"'));
    // Android 12 and later ignore allowBackup for a phone to phone transfer.
    expect(
      manifest,
      contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
    );

    final rules = File(
      'android/app/src/main/res/xml/data_extraction_rules.xml',
    ).readAsStringSync();
    for (final section in ['cloud-backup', 'device-transfer']) {
      final body = rules.substring(
        rules.indexOf('<$section>'),
        rules.indexOf('</$section>'),
      );
      for (final domain in [
        'root',
        'file',
        'database',
        'sharedpref',
        'external',
      ]) {
        expect(body, contains('<exclude domain="$domain" path="." />'));
      }
    }
  });
}
