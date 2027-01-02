import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/help_providers.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_icon.dart';
import '../widgets/pressable.dart';
import '../widgets/screen_header.dart';
import 'help_contact_screen.dart';

/// The people SOS can message, five at most.
class HelpContactsScreen extends ConsumerWidget {
  const HelpContactsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final people = ref.watch(helpContactsProvider).valueOrNull ?? const [];
    const most = HelpContactsNotifier.most;
    final soft = TextStyle(
      fontSize: TypeScale.label,
      height: 1.35,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    void edit([int? index]) => unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => HelpContactScreen(index: index),
        ),
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'Emergency contacts',
                backKey: const Key('help_contacts_back'),
                onBack: () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(top: 10, bottom: 16),
                  children: [
                    Text(
                      'Up to $most people you can message from SOS on a ride. '
                      'Saved on this phone only.',
                      style: soft,
                    ),
                    const SizedBox(height: 18),
                    for (final (i, person) in people.indexed)
                      Semantics(
                        button: true,
                        child: Pressable(
                          key: Key('help_person_$i'),
                          onTap: () => edit(i),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 64),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              border: Border(
                                top: BorderSide(color: palette.hairline),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        person.label,
                                        style: TextStyle(
                                          fontSize: TypeScale.button,
                                          height: 1.2,
                                          fontWeight: FontWeight.w700,
                                          color: palette.text,
                                        ),
                                      ),
                                      if (person.name.isNotEmpty)
                                        Text(person.number, style: soft),
                                    ],
                                  ),
                                ),
                                AppIcon(
                                  AppGlyph.forward,
                                  size: 22,
                                  color: palette.textSoft,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (people.length < most)
                AppButton(
                  key: const Key('help_add_person'),
                  label: 'Add a person',
                  onTap: edit,
                )
              else
                Text(
                  'That is all $most. Press a person to change them.',
                  textAlign: TextAlign.center,
                  style: soft,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
