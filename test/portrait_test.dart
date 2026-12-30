import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The phone turns over in a pocket and the screen must not. Held in the two
/// platform files and not in Dart, so it is true before the first frame.
void main() {
  test('Android opens and stays in portrait', () {
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains('android:screenOrientation="portrait"'),
    );
  });

  test('so does an iPhone', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final iphone = RegExp(
      r'<key>UISupportedInterfaceOrientations</key>\s*<array>(.*?)</array>',
      dotAll: true,
    ).firstMatch(plist)!.group(1)!;
    expect(iphone, contains('UIInterfaceOrientationPortrait'));
    expect(iphone, isNot(contains('Landscape')));
  });
}
