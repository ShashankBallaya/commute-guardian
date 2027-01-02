import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/journey.dart';
import '../services/help_actions.dart';
import '../services/help_message.dart';
import '../services/route_legs.dart';
import '../state/help_providers.dart';
import '../state/journey_providers.dart';
import '../state/ride_position.dart';
import '../state/ride_providers.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/station_line.dart' show dayClockWords;
import '../widgets/app_buttons.dart';
import '../widgets/app_icon.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/pressable.dart';
import '../widgets/screen_header.dart';
import 'help_contact_screen.dart';
import 'help_contacts_screen.dart';

/// What SOS on a ride opens: where the train is, to read out, and three ways to
/// reach somebody.
///
/// NOTHING HERE SENDS. Each row opens the phone's own app, filled in, and the
/// rider presses call or send there. That is also why it needs no "are you
/// sure": an SOS pressed by a pocket costs nothing.
///
/// NEVER PAID. A rider in trouble loses nothing by being on the free version.
class HelpScreen extends ConsumerStatefulWidget {
  const HelpScreen({super.key, required this.journey});

  final Journey journey;

  @override
  ConsumerState<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends ConsumerState<HelpScreen> {
  /// The ride as it last was. A ride that ends under this screen must not move
  /// the rider back to where they boarded.
  LiveRide? _ride;
  DateTime? _passedAt;

  HelpPlace _place() {
    final live = ref.watch(liveRideProvider).valueOrNull;
    final times = ref.watch(rideTimesProvider);
    if (live != null) {
      _ride = live;
      _passedAt = times.passedIndex == live.reachedIndex
          ? times.passedAt
          : null;
    }
    final repo = ref.watch(stationRepositoryProvider).valueOrNull;
    final reached = _ride?.reachedIndex ?? -1;
    final chain = widget.journey.chain;
    final stops = routeStops(widget.journey, repo?.linesById ?? const {});
    final here = math.max(0, reached);
    final lineId = stops.elementAtOrNull(here)?.lineId;
    final wrongWay = _ride?.wrongWay?.stationId;
    return HelpPlace.of(
      journey: widget.journey,
      reachedIndex: reached,
      atStation: _ride?.atStation ?? false,
      line: repo?.linesById[lineId],
      towards: here >= chain.length - 1
          ? null
          : repo?.planner
                .towards(chain[here].id, chain[here + 1].id, lineId: lineId)
                ?.name,
      passedAt: _passedAt,
      wrongWayNear: wrongWay == null
          ? null
          : repo?.stationsById[wrongWay]?.name,
    );
  }

  Future<void> _open(Future<bool> opening, String otherwise) async {
    if (await opening || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(otherwise)));
  }

  /// The first person goes straight to the form, and after that to the list.
  void _editContacts({required bool none}) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            none ? const HelpContactScreen() : const HelpContactsScreen(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final actions = ref.watch(helpActionsProvider);
    final people = ref.watch(helpContactsProvider).valueOrNull ?? const [];
    final position = ref.watch(ridePositionProvider);
    final place = _place();
    String time(DateTime at) => dayClockWords(context, at);
    final message = place.message(
      time: time,
      position: position == null
          ? null
          : (lat: position.lat, lng: position.lng),
    );
    Widget messageTo(
      List<String> numbers, {
      required Key key,
      required String label,
      required String detail,
    }) => _Way(
      key: key,
      glyph: AppGlyph.message,
      label: label,
      detail: detail,
      onTap: () => _open(
        actions.write(numbers: numbers, body: message),
        'This phone did not open its message app.',
      ),
    );
    final soft = TextStyle(
      fontSize: TypeScale.label,
      height: 1.35,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    final detail = place.detail(time);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ScreenHeader(
                    title: 'Get help',
                    backKey: const Key('help_back'),
                    onBack: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: FillOrScroll(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 12),
                          Text('Tell them where you are', style: soft),
                          const SizedBox(height: 4),
                          Text(
                            place.where,
                            key: const Key('help_where'),
                            style: TextStyle(
                              fontSize: TypeScale.display,
                              height: 1.15,
                              letterSpacing: -0.3,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          if (detail.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(detail, style: soft),
                          ],
                          const SizedBox(height: 18),
                          _Way(
                            key: const Key('help_call_112'),
                            glyph: AppGlyph.phone,
                            label: 'Call 112',
                            detail: 'Police, ambulance, fire',
                            onTap: () => _open(
                              actions.dial('112'),
                              'This phone did not open its dialler. Dial 112.',
                            ),
                          ),
                          _Way(
                            key: const Key('help_call_139'),
                            glyph: AppGlyph.phone,
                            label: 'Call 139',
                            detail: 'Railway helpline',
                            onTap: () => _open(
                              actions.dial('139'),
                              'This phone did not open its dialler. Dial 139.',
                            ),
                          ),
                          if (people.isEmpty)
                            messageTo(
                              const [],
                              key: const Key('help_message'),
                              label: 'Message someone',
                              detail: 'SMS. You choose the person next.',
                            ),
                          if (people.length > 1)
                            messageTo(
                              [for (final p in people) p.number],
                              key: const Key('help_message_all'),
                              label: 'Message all ${people.length}',
                              detail: 'One message to everyone below',
                            ),
                          for (final (i, person) in people.indexed)
                            messageTo(
                              [person.number],
                              key: Key('help_message_$i'),
                              label: 'Message ${person.label}',
                              detail: 'SMS, works without internet',
                            ),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  people.length == 1
                                      ? '${people.single.label} gets this message'
                                      : 'They get this message',
                                  style: soft,
                                ),
                              ),
                              const SizedBox(width: 10),
                              SmallButton(
                                key: const Key('help_edit_contact'),
                                label: people.isEmpty
                                    ? 'Save a person'
                                    : 'Change',
                                onTap: () =>
                                    _editContacts(none: people.isEmpty),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.all(15),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: palette.hairline,
                                width: 1.5,
                              ),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(
                              message,
                              key: const Key('help_message_text'),
                              style: TextStyle(
                                fontSize: TypeScale.label,
                                height: 1.4,
                                fontWeight: FontWeight.w500,
                                color: palette.text,
                              ),
                            ),
                          ),
                          const Spacer(),
                          const SizedBox(height: 16),
                          Text(
                            'Nothing is sent until you press call or send.\n'
                            'Travel Mode stays on.',
                            textAlign: TextAlign.center,
                            style: soft,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One way to reach somebody, the whole row wide: this is pressed by a hand
/// that may be shaking.
class _Way extends StatelessWidget {
  const _Way({
    super.key,
    required this.glyph,
    required this.label,
    required this.detail,
    required this.onTap,
  });

  final AppGlyph glyph;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        child: Pressable(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: palette.well,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                AppIcon(glyph, color: palette.action),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: TypeScale.button,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        style: TextStyle(
                          fontSize: TypeScale.small,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: palette.textSoft,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// SOS, in the corner of a ride. Outlined and not red: red ends a ride here,
/// and this must never look like the button that does.
class SosButton extends StatelessWidget {
  const SosButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: 'SOS. Get help',
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Center(
            widthFactor: 1,
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                border: Border.all(color: palette.text, width: 2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                widthFactor: 1,
                child: Text(
                  'SOS',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: TypeScale.label,
                    height: 1.1,
                    letterSpacing: 0.5,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
