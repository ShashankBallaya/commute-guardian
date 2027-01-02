import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/permissions_gateway.dart';
import '../state/readiness_providers.dart';
import '../state/ride_providers.dart';
import 'open_oem_guidance.dart';
import 'practice_ride_screen.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_icon.dart';
import '../widgets/balanced_text.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/position_dot.dart';
import '../widgets/swap.dart';

final permissionsGatewayProvider = Provider<PermissionsGateway>(
  (ref) => const PermissionsGateway(),
);

/// Onboarding. Six screens, and only the first is about persuasion.
///
/// The rest exist because THE PERMISSIONS ARE THE PRODUCT: without background
/// location this app stops watching the moment the screen goes off, which is
/// exactly when a sleeping rider needs it. Nobody outside the owner's two
/// phones can grant that correctly without being walked through it.
///
/// Every step is skippable. A rider who refuses everything still gets an app
/// that works while they are looking at it, and refusing is not a dead end.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  /// SEVEN SINCE 6 SEP 2026, when the OEM step was added.
  ///
  /// It counts steps a given phone may SKIP, and that is deliberate rather
  /// than overlooked: iOS has skipped the battery step since the day it was
  /// written and the rail has always counted it. A skip is instant, so the
  /// rider sees the dot advance and never a screen that is not there, and the
  /// alternative is a rail whose length depends on an async lookup that has
  /// not answered on the first frame.
  static const _stops = 7;
  int _step = 0;
  bool _busy = false;

  PermissionsGateway get _permissions => ref.read(permissionsGatewayProvider);

  @override
  void initState() {
    super.initState();
    // WARM THE PHONE LOOKUP FROM THE FIRST SCREEN, four taps before the step
    // that needs it. It is a platform channel round trip, and asking for it at
    // the moment of use meant the step read "still loading" and skipped itself
    // silently, which is the same silence this whole step exists to end.
    ref.read(oemGuidanceProvider);
  }

  void _next() {
    if (_step == _stops - 1) {
      widget.onDone();
      return;
    }
    setState(() => _step++);
  }

  /// Runs a permission request, then moves on WHETHER OR NOT IT WAS GRANTED.
  ///
  /// Refusing is a legitimate answer and must not trap the rider on a screen.
  /// The app degrades; it does not stop.
  Future<void> _ask(Future<void> Function() request) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await request();
    } catch (_) {
      // No plugin (tests) or a platform that refuses to answer. Moving on is
      // the safe reading: the ride path re-asks anyway.
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _next();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        // The lines run off the top of the phone.
        top: false,
        // The step CROSSES rather than cutting: the lines bend a new way and
        // the words change in one move.
        child: Swap(
          alignment: Alignment.topCenter,
          child: KeyedSubtree(
            key: ValueKey(_step),
            child: switch (_step) {
              0 => _welcome(),
              1 => _disclosure(),
              2 => _background(),
              3 => _notifications(),
              4 => _battery(),
              5 => _oem(),
              _ => _ready(),
            },
          ),
        ),
      ),
    );
  }

  Widget _welcome() => _Panel(
    key: const Key('onboarding_welcome'),
    art: LineArt.welcome,
    heading: 'Never miss your station',
    body: "Sleep, read, scroll. We'll wake you at your destination.",
    action: 'Get started',
    onAction: _next,
  );

  /// Play requires this BEFORE the runtime prompt: what is accessed, why, that
  /// it happens in the background, and an affirmative action. A screen that
  /// only says "we need location" is a rejection.
  Widget _disclosure() => _Panel(
    key: const Key('onboarding_disclosure'),
    art: LineArt.corner,
    heading: 'We watch the line so you do not have to',
    body:
        'Commute Guardian uses your location in the background, with '
        'the screen off and the app closed, to announce each station and '
        'wake you before your stop.\n\n'
        'Your location leaves your phone only if you send it. There is no '
        'account and no server of ours.\n\n'
        'We count rides anonymously and get crash reports, so we can fix '
        'problems. You can turn off the ride counts in Settings.',
    action: 'Continue',
    onAction: () => _ask(_permissions.requestWhileInUse),
    quiet: 'Not now',
    onQuiet: _next,
  );

  /// The drop-out point, and the reason onboarding cannot be one screen. On
  /// Android 11+ "Allow all the time" is not offered in the same dialog: the
  /// rider gets foreground only, and background is a separate trip to
  /// Settings. Most never finish it, and the app silently becomes useless on a
  /// locked phone.
  Widget _background() => _Panel(
    key: const Key('onboarding_background'),
    art: LineArt.bend,
    heading: 'One more tap, and you can pocket the phone',
    body:
        'Android asks for this separately. Without it we stop watching '
        'the moment your screen goes off, which is exactly when you need '
        'us.',
    action: 'Open settings',
    onAction: () => _ask(_permissions.openSettings),
    // The label they are hunting for is Android's, not ours.
    caption: 'Choose "Allow all the time"',
    quiet: 'Not now',
    onQuiet: _next,
  );

  Widget _notifications() => _Panel(
    key: const Key('onboarding_notifications'),
    art: LineArt.drop,
    heading: 'The controls live in your notifications',
    body:
        'While a journey runs we keep one notification up. It is how '
        'you end a ride or keep tracking a little longer without '
        'unlocking the phone.',
    action: 'Allow notifications',
    onAction: () => _ask(_permissions.requestNotifications),
    quiet: 'Not now',
    onQuiet: _next,
  );

  /// Android only. The 3T's own logs record the permission picture at every
  /// ride start precisely because this one decides whether the ride survives a
  /// locked screen.
  Widget _battery() {
    if (!_permissions.isAndroid) {
      // Nothing to ask on iOS. Skip rather than show an empty promise.
      WidgetsBinding.instance.addPostFrameCallback((_) => _next());
      return const SizedBox.shrink();
    }
    return _Panel(
      key: const Key('onboarding_battery'),
      art: LineArt.rise,
      heading: 'Let us keep running while you doze',
      body:
          'Some phones put background apps to sleep to save power. We need '
          'an exception, or we may be stopped before your stop.',
      action: 'Allow',
      onAction: () => _ask(
        ref.read(rideServiceClientProvider).requestBatteryOptimizationExemption,
      ),
      quiet: 'Not now',
      onQuiet: _next,
    );
  }

  /// The second battery list, the one Android has no API for.
  ///
  /// SHOWN HERE BECAUSE SETTINGS IS TOO LATE. The guidance screen has existed
  /// since 26 Aug 2026 and Settings has always linked to it, but a rider only
  /// goes looking after something has already gone wrong, and a ride lost to an
  /// OEM killer looks exactly like a bug in the geofence chain. On 5 Sep 2026 a
  /// tester's Xiaomi died 5m32s into its first ride and the owner fixed it by
  /// hand from the phone's own settings, standing on a platform, because
  /// nothing in the app had ever mentioned it.
  ///
  /// ONLY THE PHONES THAT NEED IT. On a Pixel this step does not exist:
  /// warning somebody about a setting their phone does not have teaches them to
  /// distrust the rest of what we say.
  ///
  /// IT IS INSTRUCTIONS, NEVER A STATUS. Nothing here can be read back, so
  /// nothing here claims to have worked. Same rule that keeps it off the
  /// readiness card.
  Widget _oem() {
    // UNANSWERED READS AS "NOTHING TO SAY", the same as an unknown phone, and
    // the warm-up in initState is what makes that safe: the lookup starts five
    // taps before this step and answers in about a millisecond on a real
    // handset. Holding here instead would put a native call in front of a
    // screen, which is the shape of the 10 Aug 2026 white screen, and this
    // step is not worth that risk.
    final guidance = ref.watch(oemGuidanceProvider).valueOrNull;
    if (guidance == null || !guidance.needsAttention) {
      // Unknown phone, iOS, or a brand with no second list. Skip rather than
      // warn somebody about a setting their phone does not have.
      WidgetsBinding.instance.addPostFrameCallback((_) => _next());
      return const SizedBox.shrink();
    }
    return _Panel(
      key: const Key('onboarding_oem'),
      art: LineArt.branch,
      heading: 'Your ${guidance.brandLabel} needs one more thing',
      body:
          '${guidance.brandLabel} phones keep a second list that decides which '
          'apps may run in the background, and no app can set it for you. It '
          'takes about a minute, and without it we can be stopped mid-journey.',
      action: 'Show me how',
      onAction: _showOemGuidance,
      quiet: 'Not now',
      onQuiet: _next,
    );
  }

  Future<void> _showOemGuidance() async {
    final guidance = ref.read(oemGuidanceProvider).valueOrNull;
    if (guidance == null || !guidance.needsAttention) {
      _next();
      return;
    }
    await showOemGuidance(context, ref);
    // However they left it, done or not, onboarding carries on. Refusing never
    // traps anyone, and this step can be finished later from Settings.
    if (mounted) _next();
  }

  /// The first ride is where people got lost, so the last step is a ride they
  /// cannot get wrong.
  Widget _ready() => _Panel(
    key: const Key('onboarding_ready'),
    art: LineArt.arrived,
    heading: 'Try it before your first train',
    body:
        'A short practice ride. Hear a station, feel the alarm, and learn '
        'how to stop it.',
    action: 'Start practice ride',
    onAction: _practise,
    quiet: 'Not now',
    onQuiet: _next,
  );

  Future<void> _practise() async {
    // SETUP IS DONE NOW, not when the practice ends. The locked-phone test is
    // where a hard phone may kill the app, and that rider must come back to
    // Home, never to the permission screens again.
    unawaited(ref.read(appDatabaseProvider).markOnboardingSeen());
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => PracticeRideScreen(
          doneLabel: 'Plan my first journey',
          onDone: () => Navigator.of(context).pop(),
        ),
      ),
    );
    if (mounted) _next();
  }
}

/// One step: the lines, what it is about, and what to press.
///
/// THE WORDS SCROLL, THE BUTTONS DO NOT. The disclosure is long by law (Play
/// requires what, why and that it is background), and on a 3T a fixed layout
/// once pushed "Not now" off the bottom of the screen.
class _Panel extends StatelessWidget {
  const _Panel({
    super.key,
    required this.art,
    required this.heading,
    required this.body,
    required this.action,
    required this.onAction,
    this.caption,
    this.quiet,
    this.onQuiet,
  });

  final LineArt art;
  final String heading;
  final String body;
  final String action;
  final VoidCallback onAction;
  final String? caption;
  final String? quiet;
  final VoidCallback? onQuiet;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final size = MediaQuery.sizeOf(context);
    final first = art == LineArt.welcome;
    // The first and the last step are the moments. The questions between them
    // ask quietly.
    final loud = first || art == LineArt.arrived;
    final scale = math.min(
      size.width / 411,
      size.height * (first ? 0.56 : 0.34) / art.height,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: FillOrScroll(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ArtView(art: art, scale: scale),
                if (first) const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
                  child: Semantics(
                    header: true,
                    child: BalancedText(
                      heading,
                      style: TextStyle(
                        fontSize: first ? 33 : TypeScale.display,
                        height: 1.1,
                        fontWeight: FontWeight.w600,
                        color: palette.text,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(22, 12, 22, first ? 32 : 20),
                  child: Text(
                    body,
                    style: TextStyle(
                      fontSize: TypeScale.body,
                      height: 1.32,
                      fontWeight: FontWeight.w600,
                      color: palette.textSoft,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(22, 0, 22, quiet == null ? 20 : 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (caption case final caption?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    caption,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: TypeScale.body,
                      fontWeight: FontWeight.w600,
                      color: palette.text,
                    ),
                  ),
                ),
              AppButton(
                key: const Key('onboarding_action'),
                label: action,
                tone: loud ? ButtonTone.solid : ButtonTone.tint,
                onTap: onAction,
              ),
              // BOTH, not just the label: a control that scales under the thumb
              // and does nothing is a dead tap on a new rider's first screen.
              if (quiet != null && onQuiet != null)
                QuietAction(
                  key: const Key('onboarding_skip'),
                  label: quiet!,
                  onTap: onQuiet,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The four lines of the network, bent a new way for every step. Drawn on a
/// sheet 411 wide, which is the sketch's own measure.
enum LineArt {
  welcome(420, 60, 150, [
    'M60 -40V250Q60 400 210 400H2000',
    'M82 -40V250Q82 378 210 378H2000',
    'M104 -40V250Q104 356 210 356H2000',
    'M126 -40V250Q126 334 210 334H2000',
  ]),
  corner(226, 96, 196, [
    'M-10 196H226A110 110 0 0 0 336 86V-40',
    'M-10 176H226A90 90 0 0 0 316 86V-40',
    'M-10 156H226A70 70 0 0 0 296 86V-40',
    'M-10 136H226A50 50 0 0 0 276 86V-40',
  ]),
  bend(240, 162, 128, _bend),
  drop(226, 300, 196, [
    'M110 -40V86A110 110 0 0 0 220 196H2000',
    'M130 -40V86A90 90 0 0 0 220 176H2000',
    'M150 -40V86A70 70 0 0 0 220 156H2000',
    'M170 -40V86A50 50 0 0 0 220 136H2000',
  ]),
  rise(240, 162, 128, _bend, mirrored: true),
  branch(226, 296, 198, [
    'M-10 118H120A40 40 0 0 1 160 158A40 40 0 0 0 200 198H2000',
    'M-10 98H2000',
    'M-10 78H2000',
    'M-10 58H2000',
  ]),
  arrived(210, 330, 176, [
    'M-10 176H330',
    'M-10 156H140A90 90 0 0 0 230 66V-40',
    'M-10 136H140A70 70 0 0 0 210 66V-40',
    'M-10 116H140A50 50 0 0 0 190 66V-40',
  ]);

  const LineArt(
    this.height,
    this.dotX,
    this.dotY,
    this.paths, {
    this.mirrored = false,
  });

  static const _bend = [
    'M-10 94H130A32 32 0 0 1 162 126V130A88 88 0 0 0 250 218H2000',
    'M-10 74H130A52 52 0 0 1 182 126V130A68 68 0 0 0 250 198H2000',
    'M-10 54H130A72 72 0 0 1 202 126V130A48 48 0 0 0 250 178H2000',
    'M-10 34H130A92 92 0 0 1 222 126V130A28 28 0 0 0 250 158H2000',
  ];

  final double height;

  /// Where the rider is, on the Central line.
  final double dotX;
  final double dotY;

  /// Central, Western, Harbour, Trans Harbour.
  final List<String> paths;
  final bool mirrored;
}

class _ArtView extends StatelessWidget {
  const _ArtView({required this.art, required this.scale});

  final LineArt art;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final width = MediaQuery.sizeOf(context).width;
    final x = art.mirrored ? width - art.dotX * scale : art.dotX * scale;
    final y = art.dotY * scale;
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: art.height * scale,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: ClipRect(
                child: CustomPaint(painter: _ArtPainter(art, scale, palette)),
              ),
            ),
            if (art == LineArt.arrived)
              Positioned(
                left: x - 22,
                top: y - 22,
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.central,
                    shape: BoxShape.circle,
                  ),
                  child: AppIcon(
                    AppGlyph.check,
                    size: 32,
                    weight: 3,
                    color: palette.onFill,
                  ),
                ),
              )
            else
              Positioned(
                left: x - 17,
                top: y - 17,
                child: PositionDot(color: palette.central, ring: 17),
              ),
          ],
        ),
      ),
    );
  }
}

class _ArtPainter extends CustomPainter {
  const _ArtPainter(this.art, this.scale, this.palette);

  final LineArt art;
  final double scale;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (art.mirrored) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    canvas.scale(scale);
    final colors = [
      palette.central,
      palette.western,
      palette.harbour,
      palette.transHarbour,
    ];
    // Central last, so it is on top where the rider's dot sits.
    for (var i = art.paths.length - 1; i >= 0; i--) {
      canvas.drawPath(
        parseLinePath(art.paths[i]),
        Paint()
          ..color = colors[i]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );
    }
  }

  @override
  bool shouldRepaint(_ArtPainter old) =>
      old.art != art || old.scale != scale || old.palette != palette;
}
