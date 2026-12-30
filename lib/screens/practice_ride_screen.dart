import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../foreground/practice_task_handler.dart'
    show PracticeTaskHandler, practiceReady, practiceSpoken;
import '../services/audio_output_gateway.dart';
import '../services/practice_sounds.dart';
import '../services/pulse_output.dart';
import '../services/ride_service_client.dart';
import '../services/self_audio_interruption.dart';
import '../state/alarm_trial.dart';
import '../state/readiness_providers.dart';
import '../state/ride_providers.dart';
import '../state/settings_providers.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_icon.dart';
import '../widgets/balanced_text.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/position_dot.dart';
import '../widgets/swap.dart';
import 'onboarding_screen.dart' show permissionsGatewayProvider;
import 'open_oem_guidance.dart';
import 'wake_alert_screen.dart';

final practiceSoundsProvider = Provider.autoDispose<PracticeSounds>((ref) {
  final sounds = PracticeSounds();
  ref.onDispose(sounds.stop);
  return sounds;
});

enum _Step { station, pulse, alarm, lock, question, done, fix }

/// A ride from Thane to Diva that happens in the rider's hand: a station is
/// spoken, the pulse plays, the real alarm rings until they answer it, and then
/// the phone is locked to find out whether this phone lets us speak.
///
/// It is offered once after setup and stays in Settings. Skip is always there.
class PracticeRideScreen extends ConsumerStatefulWidget {
  const PracticeRideScreen({
    super.key,
    required this.onDone,
    this.doneLabel = 'Done',
  });

  /// Finished or skipped.
  final VoidCallback onDone;
  final String doneLabel;

  @override
  ConsumerState<PracticeRideScreen> createState() => _PracticeRideScreenState();
}

class _PracticeRideScreenState extends ConsumerState<PracticeRideScreen>
    with WidgetsBindingObserver {
  // Read in initState and not on first use: Skip in the first second would
  // make dispose the first use, and by then `ref` is gone.
  late final RideServiceClient _client;
  late final PracticeSounds _sounds;
  late final AlarmTrial _alarm;
  late final StreamSubscription<ServiceEvent> _events;

  /// How long a locked phone must stay quiet before the silence means
  /// something.
  static final _silence = PracticeTaskHandler.wait + const Duration(seconds: 8);

  _Step _step = _Step.station;

  /// Where the train is, in stations from Thane.
  double _train = 0;
  Timer? _depart;

  int _alarmStep = 1;
  bool _sounding = false;

  /// The locked-phone test. [_lockedAt] is null while the app is in front.
  DateTime? _lockedAt;
  bool _spoken = false;
  bool _tooSoon = false;

  /// Null until the test has run.
  bool? _worksLocked;
  bool _stoppedByPhone = false;

  /// What the fix page shows. Null is a phone that will not say.
  double? _volume;
  bool _mayRunFreely = true;

  @override
  void initState() {
    super.initState();
    _client = ref.read(rideServiceClientProvider);
    _sounds = ref.read(practiceSoundsProvider);
    _alarm = ref.read(alarmTrialProvider.notifier);
    WidgetsBinding.instance.addObserver(this);
    _events = _client.events.listen(_onEvent);
    unawaited(_readPhone());
    // The rider sees the train at Thane first, then sees it leave.
    _depart = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      setState(() => _train = 1);
      _hear(PracticeSound.kalwa);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _depart?.cancel();
    unawaited(_events.cancel());
    unawaited(_sounds.stop());
    unawaited(_client.stopPractice());
    super.dispose();
  }

  void _go(_Step step) {
    _depart?.cancel();
    setState(() => _step = step);
  }

  Future<void> _hear(PracticeSound sound) async {
    setState(() => _sounding = true);
    unawaited(_readPhone());
    await _sounds.play(sound);
    if (mounted) setState(() => _sounding = false);
  }

  void _toPulse() {
    _go(_Step.pulse);
    // Between two stations, which is where a pulse belongs.
    setState(() => _train = 1.5);
    _playPulse();
  }

  void _playPulse() {
    _hear(PracticeSound.pulse);
    final settings = ref.read(appSettingsProvider).valueOrNull;
    if (settings?.vibrateWithPulse ?? true) {
      unawaited(
        PulseOutput(
          log: (_) {},
          interruptionFilter: SelfAudioInterruptionFilter(),
        ).buzz(),
      );
    }
  }

  void _toAlarm() {
    unawaited(_sounds.stop());
    _go(_Step.alarm);
    _ring();
  }

  void _ring() {
    _alarmStep = 1;
    _alarm.start(
      hold: true,
      onStep: (step) {
        if (!mounted || _step != _Step.alarm) return;
        setState(() => _alarmStep = step);
        if (step == 2) unawaited(_sounds.play(PracticeSound.wake));
      },
    );
  }

  void _awake() {
    if (_step != _Step.alarm) return;
    _alarm.stop();
    unawaited(_sounds.stop());
    unawaited(_toLock());
  }

  Future<void> _toLock() async {
    _spoken = false;
    _tooSoon = false;
    _stoppedByPhone = false;
    _go(_Step.lock);
    final started = await _client.startPractice();
    if (!mounted) {
      if (started) unawaited(_client.stopPractice());
      return;
    }
    if (_step != _Step.lock) {
      if (started) unawaited(_client.stopPractice());
      return;
    }
    // The phone refused the service a ride needs. Nothing was tested, and the
    // last page says so instead of giving a tick.
    if (!started) _finish(null);
  }

  void _finish(bool? worksLocked) {
    _worksLocked = worksLocked;
    unawaited(_client.stopPractice());
    _go(_Step.done);
  }

  void _toFix({required bool stoppedByPhone}) {
    _stoppedByPhone = stoppedByPhone;
    unawaited(_client.stopPractice());
    unawaited(_readPhone());
    _go(_Step.fix);
  }

  void _onEvent(ServiceEvent event) {
    switch (event) {
      // The other way to say "I'm awake", and the one a pocket allows.
      case MediaButtonPressed():
        _awake();
      case PracticeReported(state: practiceReady):
        // The phone was locked before the service had finished starting.
        if (_lockedAt != null) _client.goPractice();
      case PracticeReported(state: practiceSpoken):
        _spoken = true;
        if (_lockedAt == null && _step == _Step.lock) _go(_Step.question);
      default:
        break;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
        if (_step == _Step.alarm) {
          _alarm.stop();
          unawaited(_sounds.stop());
        }
        if (_step == _Step.lock) {
          _lockedAt = DateTime.now();
          _client.goPractice();
        }
      case AppLifecycleState.resumed:
        unawaited(_readPhone());
        if (_step == _Step.alarm) _ring();
        if (_step == _Step.lock && _lockedAt != null) unawaited(_unlocked());
      default:
        break;
    }
  }

  Future<void> _unlocked() async {
    final away = DateTime.now().difference(_lockedAt!);
    // Words the service sent while the screen was off arrive just after it.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    _lockedAt = null;
    if (!mounted || _step != _Step.lock) return;
    if (_spoken) {
      _client.holdPractice();
      _go(_Step.question);
    } else if (away > _silence) {
      _toFix(stoppedByPhone: true);
    } else {
      _client.holdPractice();
      setState(() => _tooSoon = true);
    }
  }

  Future<void> _readPhone() async {
    final volume = await _client.mediaVolume();
    var free = true;
    final permissions = ref.read(permissionsGatewayProvider);
    if (permissions.isAndroid) {
      try {
        free = await permissions.isIgnoringBatteryOptimizations();
      } catch (_) {
        // The phone will not say, so nothing is claimed about it.
      }
    }
    if (!mounted) return;
    setState(() {
      _volume = volume;
      _mayRunFreely = free;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Held for as long as this screen lives, so a step change cannot end them.
    ref
      ..watch(alarmTrialProvider)
      ..watch(practiceSoundsProvider);
    // Station and pulse are ONE page on which the train moves.
    final page = _step == _Step.pulse ? _Step.station : _step;
    return Scaffold(
      body: Swap(
        alignment: Alignment.topCenter,
        child: KeyedSubtree(
          key: ValueKey(page),
          child: switch (_step) {
            _Step.station || _Step.pulse => _riding(),
            _Step.alarm => _ringing(),
            _Step.lock => _lock(),
            _Step.question => _question(),
            _Step.done => _done(),
            _Step.fix => _fix(),
          },
        ),
      ),
    );
  }

  Widget _riding() {
    final pulse = _step == _Step.pulse;
    final silent = (_volume ?? 1) < 0.05;
    return _Page(
      onSkip: widget.onDone,
      actions: [
        AppButton(
          key: const Key('practice_next'),
          label: 'Next',
          tone: ButtonTone.tint,
          onTap: pulse ? _toAlarm : _toPulse,
        ),
      ],
      children: [
        const SizedBox(height: 4),
        _Line(train: _train),
        const Spacer(),
        const SizedBox(height: 24),
        Swap(
          alignment: Alignment.topLeft,
          child: Column(
            key: ValueKey(pulse),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _SoundMark(sounding: _sounding),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      pulse
                          ? 'Pocket Pulse'
                          : '\u201cNow approaching Kalwa.\u201d',
                      style: TextStyle(
                        fontSize: TypeScale.row,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: context.palette.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SmallButton(
                    key: const Key('practice_play'),
                    label: 'Play',
                    onTap: pulse
                        ? _playPulse
                        : () => _hear(PracticeSound.kalwa),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _Body(
                silent
                    ? 'Your volume is at zero. Turn it up, then press Play.'
                    : pulse
                    ? 'A soft sound that means your phone is still with you.'
                    : 'We say every station out loud, even when your phone is '
                          'locked.',
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ],
    );
  }

  /// THE REAL SCREEN, not a drawing of it: the button the rider learns here is
  /// the one they will look for half asleep.
  Widget _ringing() => Stack(
    children: [
      WakeAlertScreen(
        destinationName: 'Diva',
        lastPassedLine: 'Mumbra passed',
        rung: _alarmStep,
        climbing: _alarmStep < 3,
        onAcknowledge: _awake,
      ),
      Positioned(
        top: 0,
        left: 66,
        right: 22,
        child: SafeArea(bottom: false, child: _Header(onSkip: widget.onDone)),
      ),
    ],
  );

  Widget _lock() => _Page(
    onSkip: widget.onDone,
    children: [
      const Spacer(),
      // The drawing sits inside its square, so the square moves out to put the
      // lock's own edge in line with the words.
      Transform.translate(
        offset: const Offset(-9, 0),
        child: AppIcon(AppGlyph.lock, size: 56, color: context.palette.central),
      ),
      const SizedBox(height: 22),
      const _Heading('Now lock your phone'),
      const SizedBox(height: 12),
      const _Body(
        'Press the side button and put it in your pocket or bag. In 30 seconds '
        'we say a station. Then open the app again.',
      ),
      const SizedBox(height: 16),
      _Body(
        key: const Key('practice_lock_note'),
        _tooSoon
            ? 'That was too soon. Lock it again and wait for the station.'
            : 'Some phones block sound when locked. Find out now, not on the '
                  'train.',
        strong: _tooSoon,
      ),
      const Spacer(flex: 2),
    ],
  );

  Widget _question() => _Page(
    onSkip: widget.onDone,
    actions: [
      AppButton(
        key: const Key('practice_heard'),
        label: 'Yes, I heard it',
        onTap: () => _finish(true),
      ),
      const SizedBox(height: 10),
      AppButton(
        key: const Key('practice_not_heard'),
        label: 'No, I heard nothing',
        tone: ButtonTone.tint,
        onTap: () => _toFix(stoppedByPhone: false),
      ),
    ],
    children: const [
      Spacer(),
      _Heading('Did you hear the station?'),
      SizedBox(height: 12),
      _Body(
        'We said \u201cNow approaching Diva\u201d while your phone was locked.',
      ),
      Spacer(flex: 2),
    ],
  );

  Widget _done() {
    final tested = _worksLocked ?? false;
    return _Page(
      actions: [
        AppButton(
          key: const Key('practice_done'),
          label: widget.doneLabel,
          onTap: widget.onDone,
        ),
        QuietAction(
          key: const Key('practice_again'),
          label: tested ? 'Test the locked phone again' : 'Test it now',
          onTap: _toLock,
        ),
      ],
      children: [
        const Spacer(),
        Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: context.palette.central,
            shape: BoxShape.circle,
          ),
          child: AppIcon(
            AppGlyph.check,
            size: 32,
            weight: 3,
            color: context.palette.onFill,
          ),
        ),
        const SizedBox(height: 20),
        _Heading(tested ? 'You\u2019re ready' : 'One thing left'),
        const SizedBox(height: 12),
        _Body(
          tested
              ? 'You heard the stations, stopped the alarm, and it works with '
                    'the phone locked.'
              : 'You heard the stations and you stopped the alarm. We could '
                    'not test the locked phone. Allow location for this app, '
                    'then test it.',
        ),
        const Spacer(flex: 2),
      ],
    );
  }

  Widget _fix() {
    final guidance = ref.watch(oemGuidanceProvider).valueOrNull;
    final brand = guidance != null && guidance.needsAttention
        ? guidance.brandLabel
        : null;
    final volume = _volume;
    final percent = volume == null ? null : (volume * 100).round();
    final low = volume == null || volume < AudioOutputGateway.lowVolume;
    return _Page(
      onSkip: widget.onDone,
      actions: [
        AppButton(
          key: const Key('practice_retry'),
          label: 'Test again',
          onTap: _toLock,
        ),
        QuietAction(
          key: const Key('practice_later'),
          label: 'Finish later',
          onTap: widget.onDone,
        ),
      ],
      children: [
        const SizedBox(height: 12),
        _Heading(
          brand == null
              ? 'Let\u2019s fix the sound'
              : 'Let\u2019s fix the sound on your $brand',
        ),
        if (_stoppedByPhone) ...[
          const SizedBox(height: 12),
          const _Body('Your phone stopped the app before it could speak.'),
        ],
        const SizedBox(height: 20),
        _FixRow(
          title: 'Turn up the media volume',
          note: switch (percent) {
            null => 'Use the volume-up button.',
            0 => 'It is at zero. Use the volume-up button.',
            _ when low => 'It is at $percent%. Use the volume-up button.',
            _ => 'It is at $percent%.',
          },
          done: !low,
        ),
        const _FixRow(
          title: 'Check your earphones',
          note: 'If connected, only they play the sound.',
        ),
        if (!_mayRunFreely)
          _FixRow(
            title: 'Background use',
            note: 'Battery saving can stop us.',
            action: 'Allow',
            onAction: () async {
              await _client.requestBatteryOptimizationExemption();
              await _readPhone();
            },
          ),
        if (brand != null)
          _FixRow(
            key: const Key('practice_maker_steps'),
            title: '$brand settings',
            note: 'They can block us too.',
            action: 'Show me',
            onAction: () => showOemGuidance(context, ref),
          ),
        const SizedBox(height: 20),
      ],
    );
  }
}

/// Header, words that scroll, and buttons that never do.
class _Page extends StatelessWidget {
  const _Page({required this.children, this.actions = const [], this.onSkip});

  final List<Widget> children;
  final List<Widget> actions;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(onSkip: onSkip),
          Expanded(
            child: FillOrScroll(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ),
          ...actions,
          SizedBox(height: actions.lastOrNull is QuietAction ? 8 : 20),
        ],
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({this.onSkip});

  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          'Practice ride',
          style: TextStyle(
            fontSize: TypeScale.label,
            fontWeight: FontWeight.w600,
            color: context.palette.textSoft,
          ),
        ),
      ),
      if (onSkip != null)
        Transform.translate(
          offset: const Offset(12, 0),
          child: QuietAction(
            key: const Key('practice_skip'),
            label: 'Skip',
            onTap: onSkip,
          ),
        )
      else
        const SizedBox(height: 50),
    ],
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: BalancedText(
      text,
      style: TextStyle(
        fontSize: TypeScale.display,
        height: 1.1,
        fontWeight: FontWeight.w600,
        color: context.palette.text,
      ),
    ),
  );
}

class _Body extends StatelessWidget {
  const _Body(this.text, {super.key, this.strong = false});

  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: TypeScale.body,
      height: 1.32,
      fontWeight: FontWeight.w600,
      color: strong ? context.palette.text : context.palette.textSoft,
    ),
  );
}

class _FixRow extends StatelessWidget {
  const _FixRow({
    super.key,
    required this.title,
    required this.note,
    this.done = false,
    this.action,
    this.onAction,
  });

  final String title;
  final String note;

  /// Only for what the phone itself reports.
  final bool done;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: TypeScale.button,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  note,
                  style: TextStyle(
                    fontSize: TypeScale.small,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: palette.textSoft,
                  ),
                ),
              ],
            ),
          ),
          if (done) ...[
            const SizedBox(width: 12),
            AppIcon(AppGlyph.check, color: palette.central, weight: 2.6),
          ],
          if (action case final action?) ...[
            const SizedBox(width: 12),
            SmallButton(label: action, onTap: onAction!),
          ],
        ],
      ),
    );
  }
}

/// Four stations and a train that really moves between them. The one authored
/// movement of the practice: it is what "2 stations to go" means.
class _Line extends StatelessWidget {
  const _Line({required this.train});

  final double train;

  static const _names = ['Thane', 'Kalwa', 'Mumbra', 'Diva'];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = palette.central;
    final still = MediaQuery.disableAnimationsOf(context);
    final row = MediaQuery.textScalerOf(context).scale(46);
    final left = _names.length - 1 - train.floor();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: '$left stations to go',
          excludeSemantics: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Swap(
                alignment: Alignment.bottomLeft,
                child: Text(
                  '$left',
                  key: ValueKey(left),
                  style: TextStyle(
                    fontSize: TypeScale.hero,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  'stations to go',
                  style: TextStyle(
                    fontSize: TypeScale.button,
                    fontWeight: FontWeight.w600,
                    color: palette.textSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TweenAnimationBuilder<double>(
          tween: Tween(end: train),
          duration: still ? Duration.zero : const Duration(milliseconds: 900),
          curve: Motion.travel,
          child: Padding(
            padding: const EdgeInsets.only(left: 44),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, name) in _names.indexed)
                  SizedBox(
                    height: row,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        name,
                        style: TextStyle(
                          fontSize: i == _names.length - 1
                              ? TypeScale.title
                              : TypeScale.stop,
                          fontWeight: FontWeight.w600,
                          color: i < train.floor()
                              ? palette.textSoft
                              : palette.text,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          builder: (context, at, names) => CustomPaint(
            painter: _LinePainter(
              at: at,
              row: row,
              color: color,
              ahead: palette.ahead(color),
              ground: palette.ground,
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                names!,
                Positioned(
                  left: 13 - 15,
                  top: row * (at + 0.5) - 15,
                  child: PositionDot(color: color, radius: 7.5, ring: 15),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter({
    required this.at,
    required this.row,
    required this.color,
    required this.ahead,
    required this.ground,
  });

  final double at;
  final double row;
  final Color color;
  final Color ahead;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    double y(double station) => row * (station + 0.5);
    void rail(double from, double to, Color color) => canvas.drawLine(
      Offset(13, y(from)),
      Offset(13, y(to)),
      Paint()
        ..color = color
        ..strokeWidth = 3,
    );
    rail(0, at, color);
    rail(at, 3, ahead);
    for (var i = 0; i < 4; i++) {
      final last = i == 3;
      final centre = Offset(13, y(i.toDouble()));
      canvas
        ..drawCircle(centre, last ? 9 : 5, Paint()..color = ground)
        ..drawCircle(
          centre,
          last ? 9 : 5,
          Paint()
            ..color = i <= at || last ? color : ahead
            ..style = PaintingStyle.stroke
            ..strokeWidth = last ? 3.5 : 2.5,
        );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.at != at ||
      old.row != row ||
      old.color != color ||
      old.ahead != ahead ||
      old.ground != ground;
}

/// Five bars that move while a sound plays and rest when it stops, so a rider
/// who hears nothing can still see that something was playing.
class _SoundMark extends StatefulWidget {
  const _SoundMark({required this.sounding});

  final bool sounding;

  @override
  State<_SoundMark> createState() => _SoundMarkState();
}

class _SoundMarkState extends State<_SoundMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_SoundMark old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.sounding && !MediaQuery.disableAnimationsOf(context)) {
      if (!_beat.isAnimating) _beat.repeat();
    } else if (_beat.isAnimating) {
      _beat.animateTo(1, duration: Motion.enter, curve: Motion.easeOut);
    }
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size(30, 28),
      painter: _BarsPainter(_beat, context.palette.central),
    ),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.beat, this.color) : super(repaint: beat);

  final Animation<double> beat;
  final Color color;

  static const _rest = [0.35, 0.75, 1.0, 0.6, 0.4];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < _rest.length; i++) {
      // Whole at both ends of a beat, so it starts and stops without a jump.
      final dip = math.sin(beat.value * math.pi * (i.isEven ? 2 : 3)).abs();
      final half = size.height / 2 * _rest[i] * (1 - 0.6 * dip) - 1.75;
      final x = 2 + i * 6.5;
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.color != color;
}
