import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ride_providers.dart';

/// Somebody the rider wants told. On this phone and nowhere else.
class HelpContact {
  const HelpContact({required this.name, required this.number});

  final String name;
  final String number;

  /// What to call them. A number, when no name was given.
  String get label => name.isEmpty ? number : name;

  /// What a dialler takes, from what people type: "+91 98200 12345". Null when
  /// it cannot be a phone number.
  static String? clean(String typed) {
    final digits = typed.replaceAll(RegExp(r'[\s\-().]'), '');
    return RegExp(r'^\+?\d{7,15}$').hasMatch(digits) ? digits : null;
  }
}

/// Up to [most] people, in the order they were added.
class HelpContactsNotifier extends AsyncNotifier<List<HelpContact>> {
  static const key = 'help_contacts';

  /// The owner's number, 2 Jan 2027. More than this is a list to read, on a
  /// screen that is opened in a hurry.
  static const most = 5;

  @override
  Future<List<HelpContact>> build() async {
    final stored = await ref.read(appDatabaseProvider).flag(key);
    if (stored == null) return const [];
    return [
      for (final person in jsonDecode(stored) as List)
        HelpContact(
          name: (person as Map)['name'] as String,
          number: person['number'] as String,
        ),
    ];
  }

  /// Changes the person at [index], or adds one when it is null. The same
  /// number twice is one person: a message to all must not reach them twice.
  Future<void> save(HelpContact contact, {int? index}) async {
    final people = [...await future];
    final same = people.indexWhere((p) => p.number == contact.number);
    if (index != null) {
      people[index] = contact;
      if (same >= 0 && same != index) people.removeAt(same);
    } else if (same >= 0) {
      people[same] = contact;
    } else if (people.length < most) {
      people.add(contact);
    }
    await _write(people);
  }

  Future<void> removeAt(int index) async =>
      _write([...await future]..removeAt(index));

  Future<void> _write(List<HelpContact> people) async {
    await ref
        .read(appDatabaseProvider)
        .setFlag(
          key,
          jsonEncode([
            for (final p in people) {'name': p.name, 'number': p.number},
          ]),
        );
    state = AsyncData(people);
  }
}

final helpContactsProvider =
    AsyncNotifierProvider<HelpContactsNotifier, List<HelpContact>>(
      HelpContactsNotifier.new,
    );
