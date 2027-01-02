import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// The app's own line icons, drawn at one weight on a 24 grid.
///
/// Drawn here rather than taken from Material's font, because half of these
/// have to sit beside the line art and match its round ends.
enum AppGlyph {
  sun(
    'M8 12a4 4 0 1 0 8 0a4 4 0 1 0 -8 0M12 2.5v2M12 19.5v2M2.5 12h2M19.5 12h2'
    'M5.3 5.3l1.4 1.4M17.3 17.3l1.4 1.4M18.7 5.3l-1.4 1.4M6.7 17.3l-1.4 1.4',
  ),
  moon('M20 14.5A8.5 8.5 0 1 1 9.5 4a7 7 0 0 0 10.5 10.5z'),
  history('M4 5v5h5M4.6 10a8 8 0 1 1 -.6 5M12 8v5l3 2'),
  sliders(
    'M3 8h9M18 8h3M3 16h3M12 16h9M12.3 8a2.7 2.7 0 1 0 5.4 0a2.7 2.7 0 1 0 '
    '-5.4 0M6.3 16a2.7 2.7 0 1 0 5.4 0a2.7 2.7 0 1 0 -5.4 0',
  ),
  back('M15 5l-7 7l7 7'),
  forward('M9 5l7 7l-7 7'),
  arrow('M5 12h14M13 6l6 6l-6 6'),
  check('M5 12.5l4.5 4.5l9.5 -10'),
  clear('M6 6l12 12M18 6l-12 12'),
  bell(
    'M6 10a6 6 0 0 1 12 0q0 5 2.5 7h-17q2.5 -2 2.5 -7z'
    'M10 20.5q2 1.8 4 0',
  ),
  phone(
    'M6 3h3l2 5l-2.5 1.5a11 11 0 0 0 6 6l1.5 -2.5l5 2v3a3 3 0 0 1 -3 3'
    'a15 15 0 0 1 -15 -15a3 3 0 0 1 3 -3z',
  ),
  message('M4 5h16v11h-10l-5 4v-4h-1z'),

  /// A folded sheet.
  map(
    'M9 4l-6 2.5v13.5l6 -2.5l6 2.5l6 -2.5v-13.5l-6 2.5zM9 4v13.5M15 6.5v13.5',
  ),
  lock(
    'M7 11h10a2 2 0 0 1 2 2v6a2 2 0 0 1 -2 2h-10a2 2 0 0 1 -2 -2v-6'
    'a2 2 0 0 1 2 -2M8 11v-3a4 4 0 0 1 8 0v3',
  );

  const AppGlyph(this.path);
  final String path;
}

class AppIcon extends StatelessWidget {
  const AppIcon(
    this.glyph, {
    super.key,
    required this.color,
    this.size = 26,
    this.weight = 2,
  });

  final AppGlyph glyph;
  final Color color;
  final double size;

  /// Stroke width on the 24 grid.
  final double weight;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _GlyphPainter(glyph, color, weight),
  );
}

final _paths = <AppGlyph, ui.Path>{};

/// [glyph] on its 24 grid, for a painter that draws it among other things.
ui.Path glyphPath(AppGlyph glyph) =>
    _paths.putIfAbsent(glyph, () => parseLinePath(glyph.path));

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color, this.weight);

  final AppGlyph glyph;
  final Color color;
  final double weight;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    canvas.drawPath(
      glyphPath(glyph),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = weight
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color || old.weight != weight;
}

/// Reads the small part of the SVG path language this app's art is written in:
/// M, L, H, V, A, Q and Z, absolute and relative.
ui.Path parseLinePath(String d) {
  final path = ui.Path();
  final tokens = RegExp(
    r'[A-Za-z]|-?(?:\d*\.\d+|\d+)',
  ).allMatches(d).map((m) => m[0]!).toList();
  var i = 0, x = 0.0, y = 0.0, sx = 0.0, sy = 0.0;
  var command = 'M';
  double next() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (RegExp('[A-Za-z]').hasMatch(tokens[i])) command = tokens[i++];
    final relative = command == command.toLowerCase();
    final ox = relative ? x : 0.0, oy = relative ? y : 0.0;
    switch (command.toUpperCase()) {
      case 'M':
        x = ox + next();
        y = oy + next();
        path.moveTo(sx = x, sy = y);
        // Further pairs after a move are lines, which is SVG's own rule.
        command = relative ? 'l' : 'L';
      case 'L':
        x = ox + next();
        y = oy + next();
        path.lineTo(x, y);
      case 'H':
        path.lineTo(x = ox + next(), y);
      case 'V':
        path.lineTo(x, y = oy + next());
      case 'Q':
        final cx = ox + next(), cy = oy + next();
        x = ox + next();
        y = oy + next();
        path.quadraticBezierTo(cx, cy, x, y);
      case 'A':
        final rx = next(), ry = next();
        final turn = next();
        final large = next() == 1, sweep = next() == 1;
        x = ox + next();
        y = oy + next();
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          rotation: turn,
          largeArc: large,
          clockwise: sweep,
        );
      case 'Z':
        path.close();
        x = sx;
        y = sy;
      default:
        throw FormatException('no such path command', command);
    }
  }
  return path;
}
