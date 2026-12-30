import 'package:flutter/material.dart';

import '../services/oem_guidance.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/screen_header.dart';
import '../widgets/swap.dart';

/// The screen that tells a rider what their own phone brand does to this app.
///
/// IT IS INSTRUCTIONS, NOT A STATUS, and the difference decides the whole
/// design. Nothing here can be read back: the autostart list has no API, so
/// this screen can never show a green tick and must never pretend to. What it
/// can do is name the rider's phone, give the steps in the skin's own words,
/// open the screen those steps happen on where the platform allows it, and
/// take the rider's word that they have done it. See
/// lib/services/oem_guidance.dart.
///
/// THE CONFIRMATION IS PINNED, THE READING SCROLLS, and that was measured
/// rather than chosen. The first draft put everything in one ListView, and at
/// 360x640 (the 3T, the device every bench runs on) the "I have done this"
/// button was not merely below the fold: it was never built. A rider on a
/// budget Android, which is most of this market, met a screen whose primary
/// action did not exist until they scrolled past five steps. The steps are a
/// document and scroll like one. The confirmation is a control and stays put.
///
/// The deep link sits WITH the steps rather than in the footer, because it is
/// about them: it opens the screen those steps are performed on. Only the
/// answer to "have you done it" is pinned.
///
/// SEEN ONCE, MAYBE TWICE, which is what earns it any motion at all. The steps
/// stagger in (40 ms apart, 240 ms each) off one controller, because a
/// numbered list that assembles reads as a sequence and one that appears whole
/// reads as a wall. It is decorative, and it is gone entirely under reduced
/// motion. Everything else here is press feedback, which the design system
/// already owns.
class OemGuidanceScreen extends StatefulWidget {
  const OemGuidanceScreen({
    super.key,
    required this.guidance,
    required this.onBack,
    required this.onOpenSetting,
    required this.onAcknowledge,
    this.acknowledged = false,
  });

  final OemGuidance guidance;
  final VoidCallback onBack;

  /// Opens the skin's own autostart screen. Answers with the component that
  /// opened, or null when this phone has none that resolve, which this screen
  /// says out loud rather than hiding.
  final Future<String?> Function() onOpenSetting;

  /// The rider says they have done it. Their word, recorded as their word.
  final VoidCallback onAcknowledge;

  final bool acknowledged;

  @override
  State<OemGuidanceScreen> createState() => _OemGuidanceScreenState();
}

class _OemGuidanceScreenState extends State<OemGuidanceScreen> {
  /// Set once the deep link has been tried and this phone had nothing to open.
  /// Null means it has not been tried.
  bool? _deepLinkWorked;

  Future<void> _openSetting() async {
    final opened = await widget.onOpenSetting();
    if (!mounted) return;
    setState(() => _deepLinkWorked = opened != null);
  }

  @override
  Widget build(BuildContext context) {
    final guidance = widget.guidance;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 4),
              child: ScreenHeader(
                title: 'Keeping Travel Mode alive',
                backKey: const Key('oem_back'),
                onBack: widget.onBack,
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 20),
                children: [
                  Text(
                    'Your ${guidance.brandLabel} needs one more setting',
                    style: TextStyle(
                      fontSize: TypeScale.display,
                      fontWeight: FontWeight.w600,
                      color: context.palette.text,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    // SAYS WHAT IT CANNOT DO. The app already holds every
                    // permission Android offers, so a rider who has granted
                    // them all deserves to know why they are being asked for
                    // something else, and that this one is out of our reach.
                    '${guidance.brandLabel} phones keep a second list that '
                    'decides whether an app may run in the background. The '
                    'app cannot read it or change it, and it can stop Travel '
                    'Mode without telling either of us.',
                    style: TextStyle(
                      fontSize: TypeScale.body,
                      height: 1.32,
                      fontWeight: FontWeight.w600,
                      color: context.palette.textSoft,
                    ),
                  ),
                  const SizedBox(height: 22),
                  _Steps(steps: guidance.steps),
                  const SizedBox(height: 18),
                  // CROSSFADED, NOT SWAPPED. A control that vanishes and is
                  // replaced by a paragraph in one frame reads as a glitch,
                  // and this particular swap lands the moment a rider has just
                  // pressed something, which is when they are watching hardest.
                  Swap(
                    child: _deepLinkWorked == false
                        ? Text(
                            key: const Key('oem_open_unavailable'),
                            'This phone will not open that screen directly. '
                            'Follow the steps above by hand.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: TypeScale.label,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                              color: context.palette.textSoft,
                            ),
                          )
                        : AppButton(
                            key: const Key('oem_open_setting'),
                            label: 'Open the setting',
                            tone: ButtonTone.tint,
                            onTap: _openSetting,
                          ),
                  ),
                ],
              ),
            ),
            _Confirmation(
              acknowledged: widget.acknowledged,
              onAcknowledge: widget.onAcknowledge,
            ),
          ],
        ),
      ),
    );
  }
}

/// The pinned foot: the one control this screen exists to offer, and the one
/// sentence that keeps it honest.
class _Confirmation extends StatelessWidget {
  const _Confirmation({
    required this.acknowledged,
    required this.onAcknowledge,
  });

  final bool acknowledged;
  final VoidCallback onAcknowledge;

  @override
  Widget build(BuildContext context) {
    return Container(
      // A hairline rather than a card, so the foot reads as the edge of the
      // document above it rather than as a fourth surface.
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.hairline)),
      ),
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppButton(
            key: const Key('oem_acknowledge'),
            label: acknowledged ? 'Done' : 'I have done this',
            onTap: onAcknowledge,
            enabled: !acknowledged,
          ),
          const SizedBox(height: 10),
          Text(
            // THE HONEST FOOTNOTE. This is the rider's word and the app
            // records it as exactly that. Writing "verified" here would be the
            // one lie this screen is in a position to tell.
            'The app cannot check this setting. This is your own note.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: TypeScale.small,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: context.palette.textSoft,
            ),
          ),
        ],
      ),
    );
  }
}

/// The numbered steps, staggered in off ONE controller.
///
/// One controller with an [Interval] per row, rather than one controller and a
/// delayed start per row. Five controllers and five pending futures is a lot of
/// machinery for a decoration, and the futures outlive a fast back-press: they
/// resolve into a disposed State and are only harmless because every one of
/// them checks `mounted`. An interval cannot outlive the animation it belongs
/// to.
class _Steps extends StatefulWidget {
  const _Steps({required this.steps});

  final List<String> steps;

  @override
  State<_Steps> createState() => _StepsState();
}

class _StepsState extends State<_Steps> with SingleTickerProviderStateMixin {
  /// 40 ms between rows (inside the 30 to 80 ms band a stagger reads in) and
  /// 240 ms for each row's own fade. The whole cascade for five steps is
  /// therefore 400 ms, while no single element is on screen for longer than
  /// 240, which is the number that decides whether motion feels quick.
  static const _step = Motion.stagger;
  static const _fade = Motion.enter;

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    final total = _fade + _step * (widget.steps.length - 1);
    _controller = AnimationController(vsync: this, duration: total);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion is read here rather than in initState because it is a
    // MediaQuery, and it decides whether this runs at all.
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (!_controller.isAnimating && _controller.value == 0) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = _controller.duration!.inMilliseconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, step) in widget.steps.indexed) ...[
          _Step(
            number: index + 1,
            isLast: index == widget.steps.length - 1,
            text: step,
            progress: CurvedAnimation(
              parent: _controller,
              curve: Interval(
                (_step.inMilliseconds * index) / total,
                (_step.inMilliseconds * index + _fade.inMilliseconds) / total,
                // A strong ease-out, the same curve the press feedback uses.
                // Flutter's stock curves are too soft to read at 240 ms.
                curve: Motion.easeOut,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.isLast,
    required this.text,
    required this.progress,
  });

  final int number;
  final bool isLast;
  final String text;
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) {
    // FadeTransition and SlideTransition rather than Opacity and
    // Transform.translate inside an AnimatedBuilder: these two repaint without
    // rebuilding the subtree under them, which is the whole reason Flutter
    // ships them.
    return FadeTransition(
      opacity: progress,
      child: SlideTransition(
        // A fraction of the row's own height, not a hardcoded 8 px, so a step
        // that wraps to three lines rises by the same proportion as one that
        // does not. Never from zero: nothing arrives from nowhere.
        position: Tween<Offset>(
          begin: const Offset(0, 0.25),
          end: Offset.zero,
        ).animate(progress),
        child: CustomPaint(
          painter: isLast ? null : _StepLine(context.palette.central),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A stop on the line, with its number in it: the steps are done
              // in order, the way stations are passed.
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.palette.ground,
                  shape: BoxShape.circle,
                  border: Border.all(color: context.palette.central, width: 3),
                ),
                child: Text(
                  '$number',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: context.palette.text,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: 3, bottom: isLast ? 0 : 20),
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: TypeScale.body,
                      height: 1.32,
                      fontWeight: FontWeight.w600,
                      color: context.palette.text,
                    ),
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

class _StepLine extends CustomPainter {
  const _StepLine(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(
    const Offset(14, 14),
    Offset(14, size.height + 2),
    Paint()
      ..color = color
      ..strokeWidth = 3,
  );

  @override
  bool shouldRepaint(_StepLine old) => old.color != color;
}
