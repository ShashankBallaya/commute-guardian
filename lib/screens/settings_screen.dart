import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_icon.dart';
import '../widgets/pressable.dart';
import '../widgets/pulse_switch.dart';
import '../widgets/screen_header.dart';
import '../widgets/swap.dart';

/// Whether a readiness item is satisfied. Not an error state: an unmet item is
/// something to fix, not something that has gone wrong, and the palette has no
/// status red for exactly that reason.
///
/// [checking] exists because these values come from the platform now and arrive
/// a frame or two late. THE CARD MAY NOT GUESS IN THE MEANTIME. Defaulting to
/// ok would tell a rider whose location is revoked that they are ready, and
/// defaulting to needsAttention would send a rider who is fine hunting for a
/// setting. A dim dot and no detail says the honest thing, which is nothing yet.
enum ReadinessState { ok, needsAttention, checking }

/// One row of the readiness card.
class ReadinessItem {
  const ReadinessItem({
    required this.label,
    required this.state,
    this.detail,
    this.onFix,
  });

  final String label;
  final ReadinessState state;

  /// What goes wrong if it stays unmet. Only shown when it is unmet, because a
  /// satisfied item needs no explanation.
  final String? detail;
  final VoidCallback? onFix;
}

/// Screen 6, Settings. The screen Pocket Pulse has been waiting for.
///
/// Nothing here is crimson. Crimson starts or ends a JOURNEY, and no control on
/// this screen does either, so the palette's one accent simply does not appear.
///
/// THREE ITEMS FROM THE HANDOVER'S SCREEN 6 LIST ARE DELIBERATELY ABSENT, and
/// they are worth naming so nobody adds them back as an oversight:
///
///   - The wake "stations before" stepper. Nothing may become a second way to
///     change leadTimeS, which is locked at 90 s, and two controls for one
///     behaviour is the same disease as two projectors for one position. This
///     used to say "Screen 4's WakeChoice toggle already owns that choice"; that
///     toggle was REMOVED on 11 Aug 2026 because it owned nothing and changed
///     nothing. Choosing the distance is where the stepper belongs when Guardian
///     Plus exists, on THIS screen, before a ride rather than during one.
///   - Alarm volume behaviour. The ladder is [0.3, 0.6, 1.0] and climbs until
///     acknowledged. A volume control's only function would be to make the alarm
///     worse at the single job this product exists to do.
///   - A plain haptics toggle. `vibration` is wired into the wake ladder through
///     wake_alert_output.dart, so one switch would let a rider quietly disable
///     part of their own alarm. It is scoped to the pulse instead, and the
///     caption states the guarantee rather than leaving it to be discovered.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.readiness,
    required this.availableLanguages,
    required this.versionLine,
    required this.onBack,
    required this.onPulseInterval,
    required this.onCrowdMode,
    required this.onVibrateWithPulse,
    required this.onAnnounceEveryStation,
    required this.onShareAnonymousUsage,
    required this.onLanguage,
    this.onPreviewPulse,
    this.onTryAlarm,
    this.onPracticeRide,
    this.alarmPlaying = false,
    this.onVersionLongPress,
    this.onSendRideLog,
    this.oemBrandLabel,
    this.onOpenOemGuidance,
    this.oemAcknowledged = false,
    this.helpContactNames = const [],
    this.onHelpContacts,
  });

  /// The people SOS on a ride can message.
  final List<String> helpContactNames;
  final VoidCallback? onHelpContacts;

  final AppSettings settings;
  final List<ReadinessItem> readiness;

  /// The rider's phone brand, when it is one that keeps its own autostart list.
  /// Null on every other phone, and on iOS, which hides the row entirely.
  final String? oemBrandLabel;

  /// Opens the guidance screen. Null hides the row, like every other optional
  /// route on this screen.
  final VoidCallback? onOpenOemGuidance;

  /// Whether the rider has already said they did it. Changes the wording only:
  /// nothing here is a status, because the setting cannot be read back.
  final bool oemAcknowledged;

  /// Only what the device can actually speak. See TtsLanguageGateway: offering
  /// a language with no voice behind it silences the wake alarm.
  final Set<AppLanguage> availableLanguages;

  /// "Commute Guardian 1.0.0 (1)". The line every support conversation starts
  /// with, and this app already has a false-positive antivirus problem.
  final String versionLine;

  final VoidCallback onBack;
  final ValueChanged<int> onPulseInterval;
  final ValueChanged<bool> onCrowdMode;
  final ValueChanged<bool> onVibrateWithPulse;
  final ValueChanged<bool> onAnnounceEveryStation;
  final ValueChanged<bool> onShareAnonymousUsage;
  final ValueChanged<AppLanguage> onLanguage;
  final VoidCallback? onPreviewPulse;

  /// Starts or stops the alarm trial. Null hides the section, which is what a
  /// live ride does: the alarm of a ride must never be played with.
  final VoidCallback? onTryAlarm;
  final bool alarmPlaying;

  /// Opens the practice ride. Null hides the row, as a live ride does.
  final VoidCallback? onPracticeRide;

  /// Opens the share sheet on the rider's recent ride logs. Null hides the row
  /// entirely, which is what a widget test that does not care gets.
  final VoidCallback? onSendRideLog;

  /// The way back to the debug screen, hidden under a long press on the version
  /// line, which is where a dev door has always belonged and where no rider will
  /// find it by accident.
  ///
  /// The debug screen is DEMOTED, never deleted: every bench in this project
  /// runs through it, and the ride that has to verify the whole build is still
  /// ahead of us.
  final VoidCallback? onVersionLongPress;

  static const _intervals = [0, 2, 3, 5, 10];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(
      fontSize: TypeScale.small,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 4),
              child: ScreenHeader(
                title: 'Settings',
                backKey: const Key('settings_back'),
                onBack: onBack,
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 24),
                children: [
                  _readiness(),
                  if (oemBrandLabel != null && onOpenOemGuidance != null)
                    _oem(),
                  if (onTryAlarm case final tryAlarm?) _alarm(tryAlarm),
                  if (onHelpContacts case final edit?) _help(edit),
                  _pulse(),
                  _announcements(),
                  _privacy(),
                  if (onSendRideLog != null) _rideLog(),
                  const SizedBox(height: 28),
                  Text(
                    'Station data © OpenStreetMap contributors',
                    style: small,
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      onLongPress: onVersionLongPress,
                      // Opaque, so the press lands on the padding around a
                      // short line of text rather than only on the glyphs.
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(versionLine, style: small),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _readiness() => _Section(
    title: 'Travel Mode readiness',
    subtitle:
        'What the app needs to wake you while your phone is locked '
        'in a pocket.',
    children: [for (final item in readiness) _ReadinessRow(item: item)],
  );

  /// THE SECOND PERMISSION, the one no app can grant or read. It sits right
  /// under the readiness rows because it answers the same question, and apart
  /// from them because those are facts read off the phone and this is not.
  Widget _oem() => _Section(
    title: 'Your $oemBrandLabel',
    subtitle:
        '$oemBrandLabel phones keep their own list of apps allowed to run in '
        'the background. It can stop Travel Mode without telling you.',
    children: [
      _LinkRow(
        key: const Key('settings_oem_row'),
        label: oemAcknowledged ? 'Check the steps again' : 'See what to change',
        onTap: onOpenOemGuidance!,
      ),
    ],
  );

  Widget _alarm(VoidCallback tryAlarm) => _Section(
    title: 'Wake-up alarm',
    subtitle: 'Hear what wakes you before your stop.',
    children: [
      Swap(
        alignment: Alignment.centerLeft,
        child: alarmPlaying
            ? _Row(
                key: const ValueKey('playing'),
                label: 'Playing. It gets louder.',
                trailing: SmallButton(
                  key: const Key('settings_stop_alarm'),
                  label: 'Stop',
                  onTap: tryAlarm,
                ),
              )
            : _Row(
                key: const ValueKey('silent'),
                label: 'Try the alarm',
                trailing: SmallButton(
                  key: const Key('settings_try_alarm'),
                  label: 'Play',
                  onTap: tryAlarm,
                ),
              ),
      ),
      if (onPracticeRide case final practise?)
        _Row(
          label: 'Practice ride',
          trailing: SmallButton(
            key: const Key('settings_practice_ride'),
            label: 'Start',
            onTap: practise,
          ),
        ),
    ],
  );

  Widget _help(VoidCallback edit) => _Section(
    title: 'SOS on a ride',
    subtitle:
        'Opens a call to 112 or 139, or a message to your people. Nothing is '
        'sent until you press send.',
    children: [
      _LinkRow(
        key: const Key('settings_help_contact'),
        label: helpContactNames.isEmpty
            ? 'Add emergency contacts'
            : helpContactNames.join(', '),
        onTap: edit,
      ),
    ],
  );

  Widget _pulse() => _Section(
    title: 'Pocket Pulse',
    // "with you", not "in your pocket": many riders carry the phone in a bag,
    // and the pulse never proved possession, only that the sound still reaches
    // them. AND IT NAMES THE SPEAKER, because with no earphones the chime plays
    // out loud, and a rider about to sit in a quiet carriage is owed that
    // sentence before they switch it on (9 Aug 2026, 98 chimes in two hours).
    subtitle:
        'A quiet sound, in your earphones or out loud, so you know your '
        'phone is still with you without checking.',
    children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _Segmented(
          labels: [for (final m in _intervals) m == 0 ? 'Off' : '$m min'],
          selected: _intervals.indexOf(settings.pulseIntervalMinutes),
          onChanged: (i) => onPulseInterval(_intervals[i]),
        ),
      ),
      _SwitchRow(
        label: 'Crowd mode',
        detail: 'Every 45 seconds. For a packed train.',
        value: settings.crowdMode,
        onChanged: onCrowdMode,
        switchKey: const Key('settings_crowd_mode'),
      ),
      // ON BOTH PLATFORMS. An iPhone buzzed 7 times out of 7 from a locked
      // pocket (`docs/adr/0003`), so hiding this there would leave a rider
      // buzzing every 45 seconds with no way to stop it.
      _SwitchRow(
        label: 'Vibrate with the pulse',
        detail: 'The wake alarm always vibrates.',
        value: settings.vibrateWithPulse,
        onChanged: onVibrateWithPulse,
        switchKey: const Key('settings_vibrate'),
      ),
      if (onPreviewPulse case final hear?)
        _Row(
          label: 'Hear it now',
          trailing: SmallButton(
            key: const Key('settings_preview_pulse'),
            label: 'Play',
            onTap: hear,
          ),
        ),
    ],
  );

  Widget _announcements() => _Section(
    title: 'Announcements',
    children: [
      _SwitchRow(
        label: 'Name every station',
        // Interchanges are named too, because they are stations the rider has
        // to act at. Saying only "your stop" would make the switch sound more
        // drastic than it is.
        detail:
            'Off announces only your stop and any train change, '
            'and still wakes you.',
        value: settings.announceEveryStation,
        onChanged: onAnnounceEveryStation,
        switchKey: const Key('settings_announce_every'),
      ),
      _LanguagePicker(
        available: availableLanguages,
        selected: settings.language,
        onChanged: onLanguage,
      ),
    ],
  );

  Widget _privacy() => _Section(
    title: 'Privacy',
    children: [
      _SwitchRow(
        label: 'Share anonymous usage',
        detail: 'Never your location, and never where you travel.',
        value: settings.shareAnonymousUsage,
        onChanged: onShareAnonymousUsage,
        switchKey: const Key('settings_share_usage'),
      ),
    ],
  );

  Widget _rideLog() => _Section(
    title: 'Ride log',
    subtitle:
        'If a station was missed or the alarm did not wake you, send this '
        'and we can see what the app did. It lists the stations you passed '
        'and the times.',
    children: [
      _LinkRow(
        key: const Key('settings_send_ride_log'),
        label: 'Send the last ride log',
        onTap: onSendRideLog!,
      ),
    ],
  );
}

/// A heading, what it is about, and rows between hairlines. No boxes: the
/// headings do the grouping.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.subtitle});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: TextStyle(
                fontSize: TypeScale.title,
                height: 1.15,
                fontWeight: FontWeight.w600,
                color: palette.text,
              ),
            ),
          ),
          if (subtitle case final subtitle?) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: TypeScale.small,
                height: 1.28,
                fontWeight: FontWeight.w600,
                color: palette.textSoft,
              ),
            ),
          ],
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

/// One row under a hairline: what it is, and what it says or does.
class _Row extends StatelessWidget {
  const _Row({super.key, required this.label, this.detail, this.trailing});

  final String label;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: TypeScale.button,
                    height: 1.18,
                    fontWeight: FontWeight.w600,
                    color: palette.text,
                  ),
                ),
                if (detail case final detail?) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: TypeScale.small,
                      height: 1.22,
                      fontWeight: FontWeight.w600,
                      color: palette.textSoft,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing case final trailing?) ...[
            const SizedBox(width: 12),
            trailing,
          ],
        ],
      ),
    );
  }
}

/// A row that goes somewhere. One that plays a sound has a button instead.
class _LinkRow extends StatelessWidget {
  const _LinkRow({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: PressableRow(
      onTap: onTap,
      radius: 0,
      child: _Row(
        label: label,
        trailing: Transform.translate(
          offset: const Offset(7, 0),
          child: AppIcon(
            AppGlyph.forward,
            size: 22,
            color: context.palette.textSoft,
          ),
        ),
      ),
    ),
  );
}

class _ReadinessRow extends StatelessWidget {
  const _ReadinessRow({required this.item});

  final ReadinessItem item;

  @override
  Widget build(BuildContext context) {
    // Only an item KNOWN to be unmet shows a detail and a Fix. A row still
    // being read shows neither: there is nothing to explain yet.
    final unmet = item.state == ReadinessState.needsAttention;
    final onFix = unmet ? item.onFix : null;
    return _Row(
      label: item.label,
      detail: unmet ? item.detail : null,
      trailing: onFix != null
          ? SmallButton(
              key: Key('settings_fix_${item.label}'),
              label: 'Fix',
              onTap: onFix,
            )
          : item.state == ReadinessState.ok
          ? Semantics(
              label: 'ready',
              child: Transform.translate(
                offset: const Offset(4, 0),
                child: AppIcon(
                  AppGlyph.check,
                  size: 24,
                  weight: 2.4,
                  color: context.palette.text,
                ),
              ),
            )
          : null,
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.switchKey,
    this.detail,
  });

  final String label;
  final String? detail;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Key switchKey;

  @override
  Widget build(BuildContext context) {
    // THE WHOLE ROW IS THE TARGET, as it is in Travel Mode, and one thing to a
    // screen reader: the label, its explanation and the state together.
    return MergeSemantics(
      child: PressableRow(
        radius: 0,
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onChanged(!value);
        },
        child: _Row(
          label: label,
          detail: detail,
          trailing: Transform.translate(
            offset: const Offset(6, 0),
            child: PulseSwitch(
              key: switchKey,
              value: value,
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    );
  }
}

/// One choice out of a few, side by side.
class _Segmented extends StatelessWidget {
  const _Segmented({
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.enabled,
    this.keyPrefix = 'settings_interval',
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  /// Which segments may be pressed. Null means all of them.
  final List<bool>? enabled;

  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.well,
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          for (final (i, label) in labels.indexed)
            Expanded(child: _segment(palette, i, label)),
        ],
      ),
    );
  }

  Widget _segment(Palette palette, int i, String label) {
    final on = i == selected;
    final open = enabled?[i] ?? true;
    // IgnorePointer AND NOT A NULL CALLBACK: a locked segment that still dips
    // under the thumb reads as broken rather than as not yet.
    return IgnorePointer(
      ignoring: !open,
      child: Semantics(
        button: true,
        selected: on,
        enabled: open,
        child: Pressable(
          key: Key('${keyPrefix}_$i'),
          onTap: () => onChanged(i),
          // The 4 px of ground above and below belong to the target, so it is
          // 48 tall while the choice drawn inside it is 40.
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: AnimatedContainer(
              duration: Motion.swap,
              curve: Motion.easeOut,
              constraints: const BoxConstraints(minHeight: 40),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.text.withValues(alpha: on ? 1 : 0),
                borderRadius: BorderRadius.circular(11),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              // Five of these share a small phone, so at a large text size the
              // word shrinks to its segment rather than losing its end.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: TypeScale.small,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                    color: on
                        ? palette.ground
                        : open
                        ? palette.textSoft
                        : palette.textFaint,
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

/// The voice of the announcements.
///
/// ALL THREE ARE DRAWN, and one this phone has no voice for cannot be picked. A
/// Hindi or Marathi speaker who sees nothing concludes the app has no plan for
/// them.
class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({
    required this.available,
    required this.selected,
    required this.onChanged,
  });

  /// What this phone can speak.
  final Set<AppLanguage> available;

  final AppLanguage selected;
  final ValueChanged<AppLanguage> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const offered = AppLanguage.values;
    final missing = [
      for (final l in offered)
        if (!available.contains(l)) l.label,
    ];
    final note = missing.isNotEmpty
        ? 'This phone has no ${missing.join(' or ')} voice yet. Add it in the '
              "phone's text-to-speech settings."
        : selected == AppLanguage.english
        ? null
        : 'The voice changes from your next ride. The screens stay in English.';
    return Container(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Voice',
            style: TextStyle(
              fontSize: TypeScale.button,
              fontWeight: FontWeight.w600,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 8),
          _Segmented(
            keyPrefix: 'settings_language',
            labels: [for (final l in offered) l.label],
            selected: offered.indexOf(selected).clamp(0, offered.length - 1),
            enabled: [for (final l in offered) available.contains(l)],
            onChanged: (i) => onChanged(offered[i]),
          ),
          if (note != null) ...[
            const SizedBox(height: 10),
            Text(
              note,
              style: TextStyle(
                fontSize: TypeScale.small,
                height: 1.28,
                fontWeight: FontWeight.w600,
                color: palette.textSoft,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
