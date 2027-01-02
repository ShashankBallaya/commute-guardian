import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/help_providers.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/screen_header.dart';

/// One person the rider's message can go to. TYPED, not picked from the phone book:
/// one name does not need permission to read all of them.
class HelpContactScreen extends ConsumerStatefulWidget {
  const HelpContactScreen({super.key, this.index});

  /// Their place in the list, or null to add somebody.
  final int? index;

  @override
  ConsumerState<HelpContactScreen> createState() => _HelpContactScreenState();
}

class _HelpContactScreenState extends ConsumerState<HelpContactScreen> {
  final _name = TextEditingController();
  final _number = TextEditingController();
  bool _refused = false;

  @override
  void initState() {
    super.initState();
    final index = widget.index;
    if (index == null) return;
    final person = ref
        .read(helpContactsProvider)
        .valueOrNull
        ?.elementAtOrNull(index);
    _name.text = person?.name ?? '';
    _number.text = person?.number ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final number = HelpContact.clean(_number.text);
    if (number == null) return setState(() => _refused = true);
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    await ref
        .read(helpContactsProvider.notifier)
        .save(
          HelpContact(name: name, number: number),
          index: widget.index,
        );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _remove() async {
    await ref.read(helpContactsProvider.notifier).removeAt(widget.index!);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final soft = TextStyle(
      fontSize: TypeScale.label,
      height: 1.35,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: widget.index == null ? 'Add a person' : 'Change person',
                backKey: const Key('help_contact_back'),
                onBack: () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: FillOrScroll(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 10),
                      Text(
                        'You can message them from SOS on a ride. Saved on this '
                        'phone only.',
                        style: soft,
                      ),
                      const SizedBox(height: 24),
                      Text('Name', style: soft),
                      _Field(
                        key: const Key('help_contact_name'),
                        controller: _name,
                        hint: 'Aai',
                        maxLength: 20,
                        capitals: TextCapitalization.words,
                        action: TextInputAction.next,
                      ),
                      const SizedBox(height: 22),
                      Text('Phone number', style: soft),
                      _Field(
                        key: const Key('help_contact_number'),
                        controller: _number,
                        hint: '98200 12345',
                        keyboard: TextInputType.phone,
                        action: TextInputAction.done,
                        onChanged: (_) {
                          if (_refused) setState(() => _refused = false);
                        },
                        onDone: () => unawaited(_save()),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _refused ? 'Check this number.' : '',
                        key: const Key('help_contact_error'),
                        style: soft.copyWith(color: palette.text),
                      ),
                      const Spacer(),
                      const SizedBox(height: 16),
                      AppButton(
                        key: const Key('help_contact_save'),
                        label: 'Save',
                        onTap: () => unawaited(_save()),
                      ),
                      if (widget.index != null) ...[
                        const SizedBox(height: 10),
                        AppButton(
                          key: const Key('help_contact_remove'),
                          label: 'Remove this person',
                          tone: ButtonTone.quiet,
                          onTap: () => unawaited(_remove()),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    super.key,
    required this.controller,
    required this.hint,
    required this.action,
    this.maxLength,
    this.keyboard,
    this.capitals = TextCapitalization.none,
    this.onChanged,
    this.onDone,
  });

  final TextEditingController controller;
  final String hint;
  final int? maxLength;
  final TextInputType? keyboard;
  final TextCapitalization capitals;
  final TextInputAction action;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const style = TextStyle(
      fontSize: TypeScale.title,
      fontWeight: FontWeight.w600,
    );
    final rule = UnderlineInputBorder(
      borderSide: BorderSide(color: palette.text, width: 1.5),
    );
    return TextField(
      controller: controller,
      maxLength: maxLength,
      keyboardType: keyboard,
      textCapitalization: capitals,
      textInputAction: action,
      onChanged: onChanged,
      onSubmitted: onDone == null ? null : (_) => onDone!(),
      cursorColor: palette.text,
      style: style.copyWith(color: palette.text),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: style.copyWith(color: palette.textFaint),
        counterText: '',
        filled: false,
        border: rule,
        enabledBorder: rule,
        focusedBorder: rule,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
      ),
    );
  }
}
