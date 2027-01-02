import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/rail_map.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'breath.dart';
import 'app_icon.dart';
import 'pressable.dart';
import 'swap.dart';

/// A station as the map writes it.
class MapStop {
  const MapStop({
    required this.name,
    required this.color,
    this.time,
    this.wakes = false,
    this.isChange = false,
    this.isMajor = false,
  });

  final String name;

  /// Of the line the rider leaves on.
  final Color color;
  final String? time;

  /// The alarm starts here.
  final bool wakes;
  final bool isChange;

  /// Lines meet or part here, so it is a place people know the map by.
  final bool isMajor;
}

/// The ride on a real map, turned so that the train always runs DOWN the
/// screen, the same way as the line on the ride screen.
///
/// It opens on the whole ride. Two fingers, a double press or the button bring
/// it close to the rider.
class RideMap extends StatefulWidget {
  const RideMap({
    super.key,
    required this.map,
    required this.track,
    required this.stops,
    required this.reachedIndex,
    required this.fix,
    required this.unsure,
    required this.kmLeftWords,
  });

  final RailMap map;
  final RideTrack track;
  final List<MapStop> stops;
  final int reachedIndex;

  /// Where the phone was last seen, on [RailMap]'s own grid.
  final Offset? fix;

  /// [fix] is old, rough or missing, so the rider is only about there.
  final bool unsure;

  /// "14 km", for the button that points at the rider's stop.
  final String kmLeftWords;

  @override
  State<RideMap> createState() => _RideMapState();
}

/// What is looked at: the middle of the screen, on the turned grid, and how
/// many pixels a kilometre takes.
@immutable
class _View {
  const _View(this.centre, this.scale);

  final Offset centre;
  final double scale;

  Offset toScreen(Offset p, Size size) =>
      (p - centre) * scale + size.center(Offset.zero);

  Offset toMap(Offset p, Size size) =>
      (p - size.center(Offset.zero)) / scale + centre;

  /// The scale by its ratio and not by its size, or a zoom races at one end.
  static _View between(_View a, _View b, double t) => _View(
    Offset.lerp(a.centre, b.centre, t)!,
    a.scale * math.pow(b.scale / a.scale, t),
  );

  @override
  bool operator ==(Object other) =>
      other is _View && other.centre == centre && other.scale == scale;

  @override
  int get hashCode => Object.hash(centre, scale);
}

class _RideMapState extends State<RideMap> with TickerProviderStateMixin {
  late final AnimationController _move =
      AnimationController(vsync: this, duration: Motion.move)..addListener(() {
        final t = _curve.transform(_move.value);
        setState(() => _view = _View.between(_from!, _to!, t));
      });
  final _ring = Breath();

  /// The rider's dot runs from one fix to the next, as the train did.
  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: Motion.move,
  )..addListener(() => _goAlong(Motion.easeOut.transform(_glide.value)));

  Offset _shown = Offset.zero;
  Offset _glideFrom = Offset.zero;

  /// Words already measured, because a zoom draws the same names every frame.
  final Map<Object, TextPainter> _measured = {};

  /// Which side of its station each name is on. It stays there while it can,
  /// or the names would jump across the line under the rider's fingers.
  final Map<int, int> _sides = {};

  Curve _curve = Motion.travel;
  _View? _from, _to;

  /// Null shows the whole ride, whatever the size of the screen.
  _View? _view;

  /// Brought close by a press, the map goes along with the train until the
  /// rider moves it.
  bool _following = false;

  /// Pictures of the ground, for the moments its size changes. An old phone
  /// cuts every metre of coast again for each new size: 50 to 65 ms a frame on
  /// the 3T, 2 Jan 2027. The ride and the names on top are always drawn.
  _Still? _wide, _near;
  bool _pinching = false;

  Offset _grabbed = Offset.zero;
  double _grabbedScale = 1;
  Offset _pressedAt = Offset.zero;

  double _turn = 0;
  Rect _ride = Rect.zero;

  @override
  void initState() {
    super.initState();
    _lay();
    _shown = _you;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The light may have changed.
    _forget();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still) {
      _ring.stop(at: 0.3);
    } else if (TickerMode.valuesOf(context).enabled) {
      _ring.start();
    } else {
      _ring.stop();
    }
  }

  @override
  void didUpdateWidget(RideMap old) {
    super.didUpdateWidget(old);
    if (old.track != widget.track) {
      _lay();
      _sides.clear();
      _forget();
    }
    // Before the first press, which then has one picture less to wait for.
    if (_wide == null && !_size.isEmpty && !_move.isAnimating) {
      final whole = _whole(_size);
      _takeStills(whole, whole);
    }
    final you = _you;
    if (you == _shown) return;
    _glideFrom = _shown;
    final far = (you - _shown).distance;
    // After a long silence the train is somewhere else. It did not fly there.
    // And a pixel or two needs no journey: that kept the phone drawing for
    // half of every second.
    if (MediaQuery.disableAnimationsOf(context) ||
        far > 1.5 ||
        far * (_view ?? _whole(_size)).scale < 3) {
      _glide.stop();
      _goAlong(1, rebuild: false);
    } else {
      _glide.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _move.dispose();
    _glide.dispose();
    for (final words in _measured.values) {
      words.dispose();
    }
    _ring.dispose();
    _wide?.image.dispose();
    _near?.image.dispose();
    super.dispose();
  }

  void _goAlong(double t, {bool rebuild = true}) {
    _shown = Offset.lerp(_glideFrom, _you, t)!;
    if (_following && !_move.isAnimating) {
      _view = _View(_shown, _view?.scale ?? _closeScale(_whole(_size)));
    }
    if (rebuild) setState(() {});
  }

  void _forget() {
    _wide?.image.dispose();
    _near?.image.dispose();
    _wide = _near = null;
  }

  _Still _take(_View view, double room) {
    final size = _size * room;
    final dots = MediaQuery.devicePixelRatioOf(context);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dots);
    _paintGround(canvas, size, widget.map, view, _turn, context.palette);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (size.width * dots).ceil(),
      (size.height * dots).ceil(),
    );
    picture.dispose();
    return _Still(image, view, size);
  }

  /// Ready for a change of size that has [close] as its nearest view.
  void _takeStills(_View close, _View whole) {
    if (_size.isEmpty) return;
    final wide = _wide;
    if (wide == null || wide.view != whole || wide.size != _size * 1.6) {
      _forget();
      // The ground just outside the whole ride comes in from the sides.
      _wide = _take(whole, 1.6);
    }
    if (_near?.view == close) return;
    _near?.image.dispose();
    _near = _isWhole(close, whole) ? null : _take(close, 1);
  }

  void _lay() {
    final stations = widget.track.stations;
    final way = stations.last - stations.first;
    _turn = way == Offset.zero ? 0 : math.pi / 2 - way.direction;
    final all = [
      for (final leg in widget.track.legs)
        for (final p in leg) _turned(p),
    ];
    _ride = Rect.fromPoints(all.first, all.first);
    for (final p in all) {
      _ride = _ride.expandToInclude(Rect.fromPoints(p, p));
    }
  }

  Offset _turned(Offset p) {
    final c = math.cos(_turn), s = math.sin(_turn);
    return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
  }

  Size _size = Size.zero;
  double _text = 1;

  /// Room round the ride for the names at its two ends and beside it.
  _View _whole(Size size) {
    final scale = math.min(
      math.max(size.height - 104 * _text, 40) / math.max(_ride.height, 0.01),
      math.max(size.width - 150, 40) / math.max(_ride.width, 0.01),
    );
    // One station is a kilometre or two. Filling the screen with it would show
    // nothing else.
    final shown = math.min(scale, 110.0);
    return _View(_ride.center + Offset(14 / shown, -6 * _text / shown), shown);
  }

  double _closeScale(_View whole) => math.max(whole.scale * 2.1, 50);

  double _mostScale(_View whole) => math.max(whole.scale * 8, 260);

  ({int leg, Offset point, List<Offset> done})? get _place {
    final fix = widget.fix;
    return fix == null ? null : widget.track.locate(fix, widget.reachedIndex);
  }

  /// Turned. The last station reached stands in for a phone with no fix.
  Offset get _you => _turned(
    _place?.point ??
        widget.fix ??
        widget.track.stations[widget.reachedIndex.clamp(
          0,
          widget.track.stations.length - 1,
        )],
  );

  bool _isWhole(_View view, _View whole) => view.scale <= whole.scale * 1.04;

  void _go(_View to, {required _View whole, Curve curve = Motion.travel}) {
    _curve = curve;
    _from = _view ?? whole;
    _to = to;
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() => _view = to);
      return;
    }
    final from = _from!;
    if (from.scale != to.scale) {
      _takeStills(from.scale > to.scale ? from : to, whole);
    }
    _move.forward(from: 0).whenComplete(() {
      // Back to "the whole ride", which still fits if the screen turns.
      if (mounted && to == whole) setState(() => _view = null);
    });
  }

  void _goWhole(_View whole, {Curve curve = Motion.travel}) {
    _following = false;
    _go(whole, whole: whole, curve: curve);
  }

  _View _kept(Offset centre, double scale) => _View(
    Offset(
      centre.dx.clamp(_ride.left - 2, _ride.right + 2),
      centre.dy.clamp(_ride.top - 2, _ride.bottom + 2),
    ),
    scale,
  );

  /// Past either end of the zoom the map gives a little, and then comes back.
  /// A hard stop feels like a frozen screen.
  double _soft(double scale, _View whole) {
    final edge = scale.clamp(whole.scale, _mostScale(whole));
    return edge * math.pow(scale / edge, 0.3);
  }

  void _letGo(ScaleEndDetails details, _View whole) {
    final view = _view ?? whole;
    if (_pinching) setState(() => _pinching = false);
    if (_isWhole(view, whole)) {
      _goWhole(whole, curve: Motion.easeOut);
      return;
    }
    // A flick carries on for a moment in the way the finger went.
    final thrown = details.velocity.pixelsPerSecond * 0.12 / view.scale;
    final to = _kept(
      view.centre - thrown,
      math.min(view.scale, _mostScale(whole)),
    );
    if (to != view) _go(to, whole: whole, curve: Motion.easeOut);
  }

  void _goClose(_View whole) {
    _following = true;
    _go(_View(_you, _closeScale(whole)), whole: whole);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final size = _size = box.biggest;
        _text = math.min(MediaQuery.textScalerOf(context).scale(1), 1.3);
        final whole = _whole(size);
        final view = _view ?? whole;
        final isWhole = _isWhole(view, whole);
        final stop = view.toScreen(_turned(widget.track.stations.last), size);
        final stopSeen = (Offset.zero & size).deflate(8).contains(stop);
        final you = view.toScreen(_shown, size);
        final place = _place;
        final resizing =
            _pinching || _move.isAnimating && _from?.scale != _to?.scale;
        final showStop = !stopSeen && !isWhole;
        final toStop = '${widget.stops.last.name}, ${widget.kmLeftWords}';
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              key: const Key('ride_map'),
              behavior: HitTestBehavior.opaque,
              onScaleStart: (details) {
                _move.stop();
                _following = false;
                _grabbed = view.toMap(details.localFocalPoint, size);
                _grabbedScale = view.scale;
              },
              onScaleUpdate: (details) {
                final scale = _soft(_grabbedScale * details.scale, whole);
                if (!_pinching && scale != _grabbedScale) {
                  _takeStills(view, whole);
                  _pinching = true;
                }
                // What was under the fingers stays under them.
                final centre =
                    _grabbed -
                    (details.localFocalPoint - size.center(Offset.zero)) /
                        scale;
                setState(() => _view = _kept(centre, scale));
              },
              onScaleEnd: (details) => _letGo(details, whole),
              onDoubleTapDown: (details) => _pressedAt = details.localPosition,
              onDoubleTap: () => isWhole
                  ? _go(
                      _View(view.toMap(_pressedAt, size), _closeScale(whole)),
                      whole: whole,
                    )
                  : _goWhole(whole),
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _MapPainter(
                    map: widget.map,
                    wide: resizing ? _wide : null,
                    near: resizing ? _near : null,
                    // About as wide as its words.
                    stopButton: showStop
                        ? Rect.fromCenter(
                            center: Offset(size.width / 2, size.height - 31),
                            width: (toStop.length * 8.5 + 56) * _text,
                            height: 54,
                          )
                        : null,
                    track: widget.track,
                    stops: widget.stops,
                    reachedIndex: widget.reachedIndex,
                    place: place,
                    unsure: widget.unsure,
                    view: view,
                    turn: _turn,
                    you: you,
                    palette: palette,
                    // Names that come and go would flicker on the way, so they
                    // leave first and return where the map comes to rest.
                    names: _move.isAnimating && _curve == Motion.travel
                        ? (2 * (_move.value - 0.5).abs() * 1.6 - 0.6).clamp(
                            0.0,
                            1.0,
                          )
                        : 1,
                    measured: _measured,
                    sides: _sides,
                    text: _text,
                    font: DefaultTextStyle.of(context).style,
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _YouPainter(
                    at: you,
                    color: _colourHere,
                    ground: palette.ground,
                    unsure: widget.unsure,
                    ring: _ring,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 14,
              top: 8,
              child: KeyedSubtree(
                key: const Key('map_zoom'),
                child: Swap(
                  alignment: Alignment.centerRight,
                  child: _MapButton(
                    key: ValueKey(isWhole),
                    label: isWhole ? 'Near you' : 'Whole ride',
                    onTap: () => isWhole ? _goClose(whole) : _goWhole(whole),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 14,
              bottom: 10,
              child: Swap(
                rise: 0.2,
                child: !showStop
                    ? const SizedBox(key: ValueKey('seen'))
                    : _MapButton(
                        key: const Key('map_to_stop'),
                        label: toStop,
                        towards: (stop - size.center(Offset.zero)).direction,
                        onTap: () {
                          _following = false;
                          _go(
                            _View(
                              _turned(widget.track.stations.last),
                              view.scale,
                            ),
                            whole: whole,
                          );
                        },
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Color get _colourHere =>
      widget.stops[widget.reachedIndex.clamp(0, widget.stops.length - 1)].color;
}

/// Which way north is, once the map has been turned.
double northTurn(RideTrack track) {
  final way = track.stations.last - track.stations.first;
  return way == Offset.zero ? 0 : math.pi / 2 - way.direction;
}

class _MapButton extends StatelessWidget {
  const _MapButton({
    super.key,
    required this.label,
    required this.onTap,
    this.towards,
  });

  final String label;
  final VoidCallback onTap;

  /// The direction the arrow points, clockwise from the right.
  final double? towards;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Semantics(
        button: true,
        child: Pressable(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 8),
            decoration: BoxDecoration(
              color: palette.well,
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x2E000000),
                  blurRadius: 10,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: TypeScale.label,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: palette.text,
                    ),
                  ),
                ),
                if (towards case final towards?) ...[
                  const SizedBox(width: 8),
                  Transform.rotate(
                    angle: towards,
                    child: AppIcon(
                      AppGlyph.arrow,
                      size: 20,
                      color: palette.text,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _YouPainter extends CustomPainter {
  _YouPainter({
    required this.at,
    required this.color,
    required this.ground,
    required this.unsure,
    required this.ring,
  }) : super(repaint: ring);

  final Offset at;
  final Color color;
  final Color ground;
  final bool unsure;
  final Breath ring;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeOut.transform(ring.value);
    // Unsure is a place and not a point: it is wide, and it stands still.
    final radius = unsure ? 44.0 : 13 + 13 * t;
    canvas
      ..drawCircle(
        at,
        radius,
        Paint()..color = color.withValues(alpha: unsure ? 0.22 : 0.4 * (1 - t)),
      )
      ..drawCircle(at, 13, Paint()..color = ground)
      ..drawCircle(at, 9, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_YouPainter old) =>
      old.at != at ||
      old.color != color ||
      old.ground != ground ||
      old.unsure != unsure;
}

/// The ground as it was drawn for one [view].
class _Still {
  const _Still(this.image, this.view, this.size);

  final ui.Image image;
  final _View view;

  /// On the screen, which is more than the screen for the whole ride.
  final Size size;
}

/// Everything that is there without the ride, in kilometres.
void _paintGround(
  Canvas canvas,
  Size size,
  RailMap map,
  _View view,
  double turn,
  Palette palette,
) {
  final scale = view.scale;
  final cos = math.cos(turn), sin = math.sin(turn);
  canvas
    ..save()
    ..translate(size.width / 2, size.height / 2)
    ..scale(scale)
    ..translate(-view.centre.dx, -view.centre.dy)
    ..rotate(turn);
  final middle = Offset(
    view.centre.dx * cos + view.centre.dy * sin,
    view.centre.dy * cos - view.centre.dx * sin,
  );
  final seen = Rect.fromCircle(
    center: middle,
    radius: size.bottomRight(Offset.zero).distance / 2 / scale,
  );
  final water = Paint()..color = palette.mapWater;
  final land = Paint()..color = palette.ground;
  // The sea, the islands in it, and then the water on the land.
  final (sea, lakes) = (map.water.first, map.water.skip(1));
  if (sea.bounds.overlaps(seen)) {
    canvas.drawPath(sea.path, water);
    for (final island in map.islands) {
      if (island.bounds.overlaps(seen)) canvas.drawPath(island.path, land);
    }
  }
  // Smaller than three pixels is only dirt on the screen.
  for (final lake in lakes) {
    if (lake.bounds.overlaps(seen) && lake.bounds.longestSide * scale > 3) {
      canvas.drawPath(lake.path, water);
    }
  }
  final rail = Paint()
    ..color = palette.mapRail
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.3 / scale
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
  for (final other in map.rail) {
    if (other.bounds.overlaps(seen)) canvas.drawPath(other.path, rail);
  }
  canvas.restore();
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.map,
    required this.wide,
    required this.near,
    required this.stopButton,
    required this.track,
    required this.stops,
    required this.reachedIndex,
    required this.place,
    required this.unsure,
    required this.view,
    required this.turn,
    required this.you,
    required this.palette,
    required this.names,
    required this.measured,
    required this.sides,
    required this.text,
    required this.font,
  });

  final RailMap map;

  /// Only while the size of the map changes.
  final _Still? wide, near;
  final Rect? stopButton;
  final RideTrack track;
  final List<MapStop> stops;
  final int reachedIndex;
  final ({int leg, Offset point, List<Offset> done})? place;
  final bool unsure;
  final _View view;
  final double turn;
  final Offset you;
  final Palette palette;

  /// How much of the smaller names is there, for a zoom that is under way.
  final double names;
  final Map<Object, TextPainter> measured;
  final Map<int, int> sides;
  final double text;
  final TextStyle font;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final scale = view.scale;
    final cos = math.cos(turn), sin = math.sin(turn);
    Offset screen(Offset p) => view.toScreen(
      Offset(p.dx * cos - p.dy * sin, p.dx * sin + p.dy * cos),
      size,
    );

    // ---- The ground ---------------------------------------------------------
    if (wide case final wide?) {
      _still(canvas, size, wide, 1);
      if (near case final near?) {
        final part =
            math.log(scale / wide.view.scale) /
            math.log(near.view.scale / wide.view.scale);
        _still(canvas, size, near, part.clamp(0.0, 1.0));
      }
    } else {
      _paintGround(canvas, size, map, view, turn, palette);
    }

    // ---- In kilometres -----------------------------------------------------
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale)
      ..translate(-view.centre.dx, -view.centre.dy)
      ..rotate(turn);
    Paint line(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width / scale
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    // ---- The ride ----------------------------------------------------------
    Path path(List<Offset> points) => Path()..addPolygon(points, false);
    final here = place?.leg ?? reachedIndex;
    final legs = [for (final leg in track.legs) path(leg)];
    for (final leg in legs) {
      canvas.drawPath(leg, line(palette.ground, 10));
    }
    for (final (i, leg) in legs.indexed) {
      final color = stops[i].color;
      if (i < here) {
        canvas.drawPath(leg, line(color, 4.5));
      } else {
        canvas.drawPath(leg, line(palette.ahead(color), 3.5));
      }
    }
    if (place case final place?) {
      canvas.drawPath(path(place.done), line(stops[place.leg].color, 4.5));
    }
    canvas.restore();

    if (measured.length > 400) {
      for (final old in measured.values) {
        old.dispose();
      }
      measured.clear();
    }
    // ---- The names ---------------------------------------------------------
    final onScreen = [for (final p in track.stations) screen(p)];
    final screenArea = Offset.zero & size;
    final routeOnScreen = [
      for (final leg in track.legs)
        for (final p in leg) screen(p),
    ];

    /// How many pieces of the line run through [box].
    int crossings(Rect box) {
      var count = 0;
      for (var i = 0; i < routeOnScreen.length - 1; i++) {
        final a = routeOnScreen[i], b = routeOnScreen[i + 1];
        if (math.max(a.dx, b.dx) < box.left ||
            math.min(a.dx, b.dx) > box.right ||
            math.max(a.dy, b.dy) < box.top ||
            math.min(a.dy, b.dy) > box.bottom) {
          continue;
        }
        double side(Offset p) =>
            (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);
        final corners = [
          side(box.topLeft),
          side(box.topRight),
          side(box.bottomLeft),
          side(box.bottomRight),
        ];
        if (corners.any((s) => s > 0) && corners.any((s) => s < 0)) count++;
      }
      return count;
    }

    final last = stops.length - 1;
    final taken = <Rect>[
      Rect.fromCircle(center: you, radius: 15),
      Rect.fromCircle(center: onScreen[last], radius: 14),
      // The button in the corner.
      Rect.fromLTRB(size.width - 20 - 112 * text, 0, size.width, 60),
      ?stopButton,
    ];
    final named = <int>{};

    TextPainter words(List<(String, TextStyle)> parts, {bool halo = false}) =>
        measured.putIfAbsent(
          (
            [
              for (final (words, style) in parts) '$words ${style.hashCode}',
            ].join(),
            halo,
            palette.ground,
            text,
          ),
          () {
            return TextPainter(
              text: TextSpan(
                children: [
                  for (final (words, style) in parts)
                    TextSpan(
                      text: words,
                      style: !halo
                          ? font.merge(style)
                          // Built from nothing, because a style may not hold a
                          // colour and a paint at once.
                          : TextStyle(
                              fontFamily: font.fontFamily,
                              fontFamilyFallback: font.fontFamilyFallback,
                              fontSize: style.fontSize,
                              height: style.height,
                              fontWeight: style.fontWeight,
                              letterSpacing: font.letterSpacing,
                              fontFeatures: style.fontFeatures,
                              foreground: Paint()
                                ..style = PaintingStyle.stroke
                                ..strokeWidth = 5
                                ..strokeJoin = StrokeJoin.round
                                ..color = palette.ground,
                            ),
                    ),
                ],
              ),
              textDirection: TextDirection.ltr,
              textScaler: TextScaler.linear(text),
              maxLines: 1,
            )..layout();
          },
        );

    /// Beside [at], on the side with the least of the line in it, or above or
    /// below where the line runs across the screen. False when there is room
    /// nowhere. What [must] be there is written all the same.
    bool write(
      int who,
      Offset at,
      double gap,
      List<(String, TextStyle)> name, {
      (String, TextStyle)? under,
      bool must = false,
    }) {
      final top = words(name);
      final below = under == null ? null : words([under]);
      final height = top.height + (below?.height ?? 0);
      final beside = at.dy - top.height / 2;
      const edge = 6.0;
      double kept(double x, double width) =>
          math.max(edge, math.min(x, size.width - edge - width));
      (Rect, Rect?)? best;
      var bestSide = 0;
      var fewest = 1 << 30;
      for (var side = 0; side < 4; side++) {
        final corner = switch (side) {
          0 => Offset(at.dx + gap, beside),
          1 => Offset(at.dx - gap - top.width, beside),
          2 => Offset(at.dx - top.width / 2, at.dy - gap * 0.7 - height),
          _ => Offset(at.dx - top.width / 2, at.dy + gap * 0.7),
        };
        final x = kept(corner.dx, top.width);
        final box = Offset(x, corner.dy) & top.size;
        Rect? second;
        if (below != null) {
          second =
              Offset(
                kept(
                  side == 1 ? box.right - below.width : box.left,
                  below.width,
                ),
                box.bottom,
              ) &
              below.size;
        }
        final all = second == null ? box : box.expandToInclude(second);
        final cut =
            (x - corner.dx).abs() > 0.5 ||
            all.top < 20 ||
            all.bottom > size.height - 4;
        if (cut && !must) continue;
        final over = taken
            .where(
              (t) =>
                  t.overlaps(box.inflate(2)) ||
                  (second != null && t.overlaps(second)),
            )
            .length;
        if (over > 0 && !must) continue;
        final through = crossings(box);
        // Above and below only where nothing runs up or down there.
        if (side > 1 && !must && through > 0) continue;
        final cost =
            through * 10 +
            over * 200 +
            (cut ? 400 : 0) +
            (sides[who] == side ? 0 : 15) +
            (side > 1 ? 6 : side);
        if (cost < fewest) {
          (best, bestSide, fewest) = ((box, second), side, cost);
        }
      }
      if (best == null) return false;
      sides[who] = bestSide;
      final (box, second) = best;
      taken.add(box);
      if (second != null) taken.add(second);
      for (final halo in [true, false]) {
        words(name, halo: halo).paint(canvas, box.topLeft);
        if (second != null) {
          words([under!], halo: halo).paint(canvas, second.topLeft);
        }
      }
      return true;
    }

    TextStyle style(double size, Color color, [int weight = 600]) => TextStyle(
      fontSize: size,
      height: 1.25,
      fontWeight: weight == 700 ? FontWeight.w700 : FontWeight.w600,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final soft = style(TypeScale.small, palette.textSoft);

    bool visible(Offset p) => screenArea.inflate(20).contains(p);

    // Where the bell has no room of its own, the rider's stop says it.
    final bell = stops.lastIndexWhere((s) => s.wakes);
    final crowded =
        bell >= 0 &&
        bell == last - 1 &&
        (onScreen[bell] - onScreen[last]).distance < 46 * text;
    if (visible(onScreen[last])) {
      write(
        last,
        onScreen[last],
        24,
        [(stops[last].name, style(25, palette.text, 700))],
        under: crowded ? ('Wakes you at ${stops[bell].name}', soft) : null,
        must: true,
      );
      named.add(last);
    }
    if (visible(you)) {
      write(-1, you, 28, [
        (
          unsure ? 'About here' : 'You are here',
          style(TypeScale.button, palette.text, 700),
        ),
      ], must: true);
    }

    List<(String, TextStyle)> nameOf(int i) => [
      (
        stops[i].name,
        style(
          TypeScale.label,
          i <= reachedIndex ? palette.textSoft : palette.text,
        ),
      ),
      if (stops[i].time case final time?) ('  $time', soft),
    ];
    // A long ride seen whole names the places people know it by and a few
    // between them, and the rest as the map comes closer.
    var along = 0.0;
    for (var i = 0; i < last; i++) {
      along += (onScreen[i + 1] - onScreen[i]).distance;
    }
    final apart = along / last > 30 * text ? 0.0 : 52 * text;
    // Who gets the room first, when a long ride cannot name everybody.
    final order = <int>{
      for (var i = 0; i < last; i++)
        if (stops[i].wakes && !(crowded && i == bell)) i,
      if (reachedIndex + 1 < last && reachedIndex >= 0) reachedIndex + 1,
      for (var i = 0; i < last; i++)
        if (stops[i].isChange) i,
      0,
      for (var i = 0; i < last; i++)
        if (stops[i].isMajor) i,
      for (var d = 2; d <= last; d++) ...[
        if (reachedIndex + d < last) math.max(0, reachedIndex + d),
        if (reachedIndex - d + 2 > 0) reachedIndex - d + 2,
      ],
    };
    final known = {
      for (var i = 0; i < last; i++)
        if (stops[i].wakes || stops[i].isChange || stops[i].isMajor) i,
      reachedIndex + 1,
      0,
    };
    final faded = names < 1;
    if (faded) {
      canvas.saveLayer(
        screenArea,
        Paint()..color = Color.fromRGBO(0, 0, 0, names),
      );
    }
    for (final i in order) {
      if (i >= last || i < 0 || named.contains(i)) continue;
      if (!visible(onScreen[i]) || (crowded && i == bell)) continue;
      if (!known.contains(i) &&
          named.any((n) => (onScreen[n] - onScreen[i]).distance < apart)) {
        continue;
      }
      final wakes = stops[i].wakes;
      final done = write(
        i,
        onScreen[i],
        wakes ? 24 : 16,
        wakes
            ? [(stops[i].name, style(TypeScale.button, palette.text, 700))]
            : nameOf(i),
        under: wakes ? ('Wakes you here', soft) : null,
      );
      if (done) named.add(i);
    }
    if (faded) canvas.restore();

    // ---- The stations ------------------------------------------------------
    for (final (i, at) in onScreen.indexed) {
      if (!visible(at)) continue;
      final stop = stops[i];
      // On an arrival the colour is the train's that brought them.
      final color = stop.color;
      if (i == last) {
        canvas
          ..drawCircle(at, 14, Paint()..color = palette.ground)
          ..drawCircle(
            at,
            9.5,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4.5,
          );
        continue;
      }
      // The rider's own dot is on top of it.
      if ((at - you).distance < 14) continue;
      if (stop.wakes && named.contains(i)) {
        canvas
          ..drawCircle(at, 17, Paint()..color = palette.ground)
          ..drawCircle(at, 14, Paint()..color = color)
          ..save()
          ..translate(at.dx - 9, at.dy - 9.3)
          ..scale(0.75)
          ..drawPath(
            glyphPath(AppGlyph.bell),
            Paint()
              ..color = palette.onFill
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.6
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          )
          ..restore();
        continue;
      }
      final big = named.contains(i);
      canvas
        ..drawCircle(at, big ? 5 : 2.6, Paint()..color = palette.ground)
        ..drawCircle(
          at,
          big ? 5 : 2.6,
          Paint()
            ..color = i <= reachedIndex ? color : palette.ahead(color)
            ..style = PaintingStyle.stroke
            ..strokeWidth = big ? 2.8 : 1.6,
        );
    }

    // ---- Into the screen above and below -----------------------------------
    for (final (from, to) in [(0.0, 22.0), (size.height, size.height - 14)]) {
      canvas.drawRect(
        Rect.fromLTRB(0, math.min(from, to), size.width, math.max(from, to)),
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, from), Offset(0, to), [
            palette.ground,
            palette.ground.withValues(alpha: 0),
          ]),
      );
    }
  }

  void _still(Canvas canvas, Size size, _Still still, double opacity) {
    if (opacity == 0) return;
    final grown = view.scale / still.view.scale;
    canvas.drawImageRect(
      still.image,
      Offset.zero &
          Size(still.image.width.toDouble(), still.image.height.toDouble()),
      Rect.fromCenter(
        center: view.toScreen(still.view.centre, size),
        width: still.size.width * grown,
        height: still.size.height * grown,
      ),
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, opacity)
        ..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.view != view ||
      old.wide != wide ||
      old.near != near ||
      old.stopButton != stopButton ||
      old.you != you ||
      old.reachedIndex != reachedIndex ||
      old.unsure != unsure ||
      old.palette != palette ||
      old.names != names ||
      old.text != text ||
      old.stops != stops ||
      old.track != track;
}
