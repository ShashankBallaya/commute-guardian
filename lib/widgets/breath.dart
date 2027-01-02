import 'dart:async';

import 'package:flutter/widgets.dart';

/// The clock of the ring round the rider's dot, from 0 to 1 and then a rest.
///
/// TWELVE STEPS A SECOND, NOT SIXTY. An animation that never ends draws the
/// whole screen sixty times a second, and on the 3T that was one processor
/// core, all the time, for a ring that moves half a pixel. OnePlus counts the
/// last five minutes, screen on or off: on 2 Jan 2027 it closed the app as
/// "abnormally busy" ninety seconds after the phone was locked, in the middle
/// of a ride. So nothing in Travel Mode may animate without an end, and this
/// stops too when nobody can see it.
class Breath extends ValueNotifier<double> with WidgetsBindingObserver {
  Breath() : super(0);

  static const step = Duration(milliseconds: 83);

  /// One breath of 2.4 seconds, and as long again at rest.
  static const _breathing = 29;
  static const _all = 58;

  Timer? _timer;
  int _at = 0;
  bool _on = false;

  bool get isOn => _on;

  void start() {
    if (_on) return;
    _on = true;
    WidgetsBinding.instance.addObserver(this);
    _run(WidgetsBinding.instance.lifecycleState);
  }

  /// Holds the ring at [at].
  void stop({double at = 0}) {
    if (_on) WidgetsBinding.instance.removeObserver(this);
    _on = false;
    _timer?.cancel();
    _timer = null;
    _at = 0;
    value = at;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _run(state);

  void _run(AppLifecycleState? state) {
    final seen =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (!seen) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(step, (_) {
      _at = (_at + 1) % _all;
      // The same value twice tells nobody, so a rest costs nothing.
      value = _at >= _breathing ? 0 : _at / _breathing;
    });
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
