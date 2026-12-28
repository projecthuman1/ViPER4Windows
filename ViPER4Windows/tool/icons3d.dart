// Renders the app's 3D icons: small ray-marched models (signed distance
// fields) with soft light, shadow and gloss, saved as PNGs with alpha.
//
//   dart compile exe tool/icons3d.dart -o icons3d.exe
//   icons3d.exe assets/icons3d [size] [name ...]
//
// Everything is drawn by this file; nothing comes from an icon pack.
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

typedef Sdf = double Function(double x, double y, double z);
typedef Sdf2 = double Function(double x, double y);
typedef Pt = (double, double);

double _len(double x, double y) => sqrt(x * x + y * y);
double _len3(double x, double y, double z) => sqrt(x * x + y * y + z * z);
double _clamp(double v, double a, double b) => v < a
    ? a
    : v > b
    ? b
    : v;

// ---- 2D shapes ---------------------------------------------------------

Sdf2 circle(double cx, double cy, double r) =>
    (x, y) => _len(x - cx, y - cy) - r;

Sdf2 rect(double cx, double cy, double hw, double hh, [double r = 0]) =>
    (x, y) {
      final dx = (x - cx).abs() - hw + r, dy = (y - cy).abs() - hh + r;
      return _len(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - r;
    };

Sdf2 poly(List<Pt> v) => (x, y) {
  var d = double.infinity;
  var s = 1.0;
  for (var i = 0, j = v.length - 1; i < v.length; j = i, i++) {
    final ex = v[j].$1 - v[i].$1, ey = v[j].$2 - v[i].$2;
    final wx = x - v[i].$1, wy = y - v[i].$2;
    final t = _clamp((wx * ex + wy * ey) / (ex * ex + ey * ey), 0, 1);
    final bx = wx - ex * t, by = wy - ey * t;
    d = min(d, bx * bx + by * by);
    final a = y >= v[i].$2, b = y < v[j].$2, c = ex * wy > ey * wx;
    if ((a && b && c) || (!a && !b && !c)) s = -s;
  }
  return s * sqrt(d);
};

/// An arc of a ring, round ends; angles in degrees, counter-clockwise.
Sdf2 arc(double cx, double cy, double r, double from, double to, double w) {
  final mid = (from + to) / 2 * pi / 180, ap = (to - from) / 2 * pi / 180;
  final cm = cos(mid), sm = sin(mid), ca = cos(ap), sa = sin(ap);
  return (x, y) {
    final px = x - cx, py = y - cy;
    final u = px * cm + py * sm, v = (-px * sm + py * cm).abs();
    if (atan2(v, u) <= ap) return (_len(px, py) - r).abs() - w;
    return _len(u - ca * r, v - sa * r) - w;
  };
}

Sdf2 line(double ax, double ay, double bx, double by, double w) => (x, y) {
  final dx = bx - ax, dy = by - ay, px = x - ax, py = y - ay;
  final t = _clamp((px * dx + py * dy) / (dx * dx + dy * dy), 0, 1);
  return _len(px - dx * t, py - dy * t) - w;
};

Sdf2 u2(List<Sdf2> s) => (x, y) {
  var d = s.first(x, y);
  for (var i = 1; i < s.length; i++) {
    d = min(d, s[i](x, y));
  }
  return d;
};
Sdf2 cut2(Sdf2 a, Sdf2 b) =>
    (x, y) => max(a(x, y), -b(x, y));

Sdf2 starShape(int n, double r, double inner) => poly([
  for (var i = 0; i < 2 * n; i++)
    (
      (i.isEven ? r : inner) * cos(pi / 2 + pi * i / n),
      (i.isEven ? r : inner) * sin(pi / 2 + pi * i / n),
    ),
]);

// ---- 3D shapes ---------------------------------------------------------

/// A 2D shape with depth [h] (half) and round edges [r].
Sdf ex(Sdf2 s, double h, [double r = 0.07, double cz = 0]) => (x, y, z) {
  final a = s(x, y) + r, b = (z - cz).abs() - h + r;
  return _len(max(a, 0), max(b, 0)) + min(max(a, b), 0) - r;
};

/// A puffy version: thick in the middle, thin at the edge.
Sdf puff(Sdf2 s, double h, [double cz = 0]) => (x, y, z) {
  final a = s(x, y);
  final inside = max(-a, 0.0);
  final t = h * sqrt(_clamp(inside / (h * 1.1), 0, 1)) + 0.02;
  final b = (z - cz).abs() - t;
  return (_len(max(a, 0), max(b, 0)) + min(max(a, b), 0)) * 0.55;
};

Sdf ball(double cx, double cy, double cz, double r) =>
    (x, y, z) => _len3(x - cx, y - cy, z - cz) - r;

Sdf egg(double cx, double cy, double cz, double a, double b, double c) =>
    (x, y, z) {
      final px = x - cx, py = y - cy, pz = z - cz;
      final k0 = _len3(px / a, py / b, pz / c);
      final k1 = _len3(px / (a * a), py / (b * b), pz / (c * c));
      return k1 == 0 ? -min(a, min(b, c)) : k0 * (k0 - 1) / k1;
    };

Sdf box(
  double cx,
  double cy,
  double cz,
  double a,
  double b,
  double c, [
  double r = 0.06,
]) => (x, y, z) {
  final dx = (x - cx).abs() - a + r;
  final dy = (y - cy).abs() - b + r;
  final dz = (z - cz).abs() - c + r;
  return _len3(max(dx, 0), max(dy, 0), max(dz, 0)) +
      min(max(dx, max(dy, dz)), 0) -
      r;
};

/// A standing cylinder (axis y).
Sdf can(
  double cx,
  double cy,
  double cz,
  double rad,
  double h, [
  double r = 0.05,
]) => (x, y, z) {
  final a = _len(x - cx, z - cz) - rad + r, b = (y - cy).abs() - h + r;
  return _len(max(a, 0), max(b, 0)) + min(max(a, b), 0) - r;
};

Sdf rod(
  double ax,
  double ay,
  double az,
  double bx,
  double by,
  double bz,
  double r,
) => (x, y, z) {
  final dx = bx - ax, dy = by - ay, dz = bz - az;
  final px = x - ax, py = y - ay, pz = z - az;
  final t = _clamp(
    (px * dx + py * dy + pz * dz) / (dx * dx + dy * dy + dz * dz),
    0,
    1,
  );
  return _len3(px - dx * t, py - dy * t, pz - dz * t) - r;
};

/// A ring lying flat (around axis y).
Sdf ring(double cy, double rad, double w) =>
    (x, y, z) => _len(_len(x, z) - rad, y - cy) - w;

Sdf un(List<Sdf> s, [double k = 0]) => (x, y, z) {
  var d = s.first(x, y, z);
  for (var i = 1; i < s.length; i++) {
    final e = s[i](x, y, z);
    if (k == 0) {
      d = min(d, e);
    } else {
      final h = max(k - (d - e).abs(), 0.0) / k;
      d = min(d, e) - h * h * k / 4;
    }
  }
  return d;
};
Sdf cut(Sdf a, Sdf b) =>
    (x, y, z) => max(a(x, y, z), -b(x, y, z));
Sdf both(Sdf a, Sdf b) =>
    (x, y, z) => max(a(x, y, z), b(x, y, z));

Sdf turn(Sdf s, {double rx = 0, double ry = 0, double rz = 0}) {
  final a = rx * pi / 180, b = ry * pi / 180, c = rz * pi / 180;
  final ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b);
  final cc = cos(c), sc = sin(c);
  return (x, y, z) {
    // Inverse turns: z, then y, then x.
    final px = x * cc + y * sc, py = -x * sc + y * cc;
    final qx = px * cb - z * sb, qz = px * sb + z * cb;
    return s(qx, py * ca + qz * sa, -py * sa + qz * ca);
  };
}

extension on Sdf {
  Sdf at(double dx, double dy, [double dz = 0]) =>
      (x, y, z) => this(x - dx, y - dy, z - dz);
}

// ---- models ------------------------------------------------------------

class Part {
  final Sdf s;
  final int top, bottom;

  /// 0 = soft clay, 1 = polished.
  final double gloss;

  /// Light of its own, 0..1.
  final double glow;
  const Part(this.s, this.top, this.bottom, {this.gloss = .6, this.glow = 0});
}

class Model {
  final List<Part> parts;
  final double yaw, pitch, zoom;
  const Model(this.parts, {this.yaw = -24, this.pitch = 16, this.zoom = 1});
}

const yellowT = 0xFFFFE66B, yellowB = 0xFFFF9A1F;
const orangeT = 0xFFFFB45C, orangeB = 0xFFFF4D2E;
const redB = 0xFFE01846;
const cyanT = 0xFF6BF7F0, blueB = 0xFF1F5BFF;
const greenT = 0xFF8CFFB0, greenB = 0xFF08B36B;
const whiteT = 0xFFFFFFFF;
const flameCore = 0xFFFFF6B0;

Part vio(Sdf s) => Part(s, 0xFFB98CFF, 0xFF6A2CF0);
Part pink(Sdf s) => Part(s, 0xFFFF7AD9, 0xFFE0218A);
Part blue(Sdf s) => Part(s, 0xFF6FC8FF, blueB);
Part cyan(Sdf s) => Part(s, cyanT, 0xFF0A9FD8);
Part green(Sdf s) => Part(s, greenT, greenB);
Part yel(Sdf s) => Part(s, yellowT, yellowB);
Part org(Sdf s) => Part(s, orangeT, orangeB);
Part red(Sdf s) => Part(s, 0xFFFF7B7B, redB);
Part white(Sdf s) => Part(s, whiteT, 0xFFD5D0F5);
Part dark(Sdf s) => Part(s, 0xFF5A4C9C, 0xFF2A1E5E, gloss: .8);

List<Pt> _scale(List<Pt> p, double k, [double dy = 0]) => [
  for (final (x, y) in p) (x * k, y * k + dy),
];

/// Rounds a polygon's corners (Chaikin's corner cutting).
List<Pt> _smooth(List<Pt> p) {
  var v = p;
  for (var n = 0; n < 2; n++) {
    v = [
      for (var i = 0; i < v.length; i++)
        for (final t in const [.22, .78])
          (
            v[i].$1 * (1 - t) + v[(i + 1) % v.length].$1 * t,
            v[i].$2 * (1 - t) + v[(i + 1) % v.length].$2 * t,
          ),
    ];
  }
  return v;
}

const List<Pt> _boltPts = [
  (.18, .98),
  (-.6, -.12),
  (-.08, -.12),
  (-.22, -.98),
  (.6, .18),
  (.06, .18),
  (.44, .98),
];

const List<Pt> _flamePts = [
  (.05, 1.0),
  (.32, .55),
  (.62, .1),
  (.62, -.45),
  (.32, -.88),
  (-.1, -.95),
  (-.55, -.7),
  (-.68, -.2),
  (-.45, .25),
  (-.28, .02),
  (-.16, .5),
];

const List<Pt> _shieldPts = [
  (0, .98),
  (.45, .8),
  (.82, .72),
  (.8, .05),
  (.5, -.55),
  (0, -.95),
  (-.5, -.55),
  (-.8, .05),
  (-.82, .72),
  (-.45, .8),
];

const List<Pt> _dropPts = [
  (0, 1.15),
  (.4, .35),
  (.68, -.2),
  (.56, -.72),
  (0, -1.0),
  (-.56, -.72),
  (-.68, -.2),
  (-.4, .35),
];

Sdf2 _sparkle(double cx, double cy, double r) => (x, y) {
  final px = (x - cx).abs() / r, py = (y - cy).abs() / r;
  // |x|^.58 + |y|^.58 = 1, as a distance (close enough to march).
  return (pow(px + 1e-4, .58) + pow(py + 1e-4, .58) - 1) * r * .32;
};

Sdf2 _heart(double k) => (x, y) {
  final px = x.abs() / k, py = y / k + .58;
  if (py + px > 1) return (_len(px - .25, py - .75) - sqrt2 / 4) * k;
  final t = .5 * max(px + py, 0.0);
  return sqrt(
        min(
          px * px + (py - 1) * (py - 1),
          (px - t) * (px - t) + (py - t) * (py - t),
        ),
      ) *
      (px - py).sign *
      k;
};

Sdf2 _sawBlade(int n, double r, double inner) => poly([
  for (var i = 0; i < n; i++) ...[
    (inner * cos(2 * pi * i / n), inner * sin(2 * pi * i / n)),
    (r * cos(2 * pi * (i + .18) / n), r * sin(2 * pi * (i + .18) / n)),
  ],
]);

Sdf2 _check(double k, double dy, double w) => u2([
  line(-.42 * k, .02 * k + dy, -.12 * k, -.3 * k + dy, w),
  line(-.12 * k, -.3 * k + dy, .45 * k, .34 * k + dy, w),
]);

Sdf2 _tri(double cx, double k) => poly([
  (cx - .42 * k, .62 * k),
  (cx - .42 * k, -.62 * k),
  (cx + .62 * k, 0),
]);

/// A cylinder lying on its side (axis x).
Sdf _side(double rad, double h, [double r = .08]) =>
    turn(can(0, 0, 0, rad, h, r), rz: 90);

/// A cylinder facing the viewer (axis z).
Sdf _face(double rad, double h, [double r = .08]) =>
    turn(can(0, 0, 0, rad, h, r), rx: 90);

final Map<String, Model Function()> models = {
  'home': () => Model([
    vio(ex(rect(0, -.32, .6, .52, .08), .5, .07)),
    pink(ex(poly(const [(-.98, .08), (0, .98), (.98, .08)]), .62, .1)),
    yel(ex(rect(0, -.5, .2, .34, .06), .12, .04, .5)),
  ]),
  'speaker': () => Model([
    vio(
      ex(
        poly(const [
          (-.94, -.3),
          (-.55, -.3),
          (-.02, -.78),
          (-.02, .78),
          (-.55, .3),
          (-.94, .3),
        ]),
        .3,
        .1,
      ),
    ),
    cyan(ex(arc(0, 0, .42, -48, 48, .1), .12, .08)),
    pink(ex(arc(0, 0, .84, -48, 48, .1), .12, .08)),
  ]),
  // A bass box: cabinet, rubber ring, cone with its cap, and a port.
  'subwoofer': () {
    // The cone goes in towards the middle.
    double cone(double x, double y, double z) {
      final r = _len(x, y - .16);
      return max(r - .56, (z - .3 - r * .42).abs() - .03) * .8;
    }

    final hole = _face(.6, .4, .02).at(0, .16, .62);
    return Model(
      [
        vio(
          cut(
            box(0, 0, 0, .84, .98, .56, .14),
            un([
              hole,
              _face(.13, .3, .02).at(-.42, -.74, .6),
              _face(.13, .3, .02).at(.42, -.74, .6),
            ]),
          ),
        ),
        dark(turn(ring(0, .6, .1), rx: 90).at(0, .16, .56)),
        pink(cone),
        yel(egg(0, .16, .36, .2, .2, .13)),
        dark(box(0, 0, 0, .78, .9, .28, .1)),
      ],
      yaw: -26,
      pitch: 10,
      zoom: .98,
    );
  },
  'gamepad': () => Model(
    [
      vio(
        un([
          ex(rect(0, .14, .8, .42, .3), .24, .16),
          egg(-.66, -.2, 0, .3, .48, .24),
          egg(.66, -.2, 0, .3, .48, .24),
        ], .12),
      ),
      white(
        un([
          box(-.5, .22, .24, .22, .075, .08, .03),
          box(-.5, .22, .24, .075, .22, .08, .03),
        ]),
      ),
      yel(ball(.5, .39, .22, .1)),
      cyan(ball(.67, .22, .22, .1)),
      pink(ball(.5, .05, .22, .1)),
      green(ball(.33, .22, .22, .1)),
      dark(
        un([
          _face(.16, .1, .06).at(-.22, -.1, .26),
          _face(.16, .1, .06).at(.22, -.1, .26),
        ]),
      ),
    ],
    yaw: -18,
    pitch: 14,
  ),
  'equalizer': () => Model([
    cyan(box(-.75, -.45, 0, .18, .42, .2, .12)),
    vio(box(-.25, .02, 0, .18, .88, .2, .12)),
    pink(box(.25, -.26, 0, .18, .6, .2, .12)),
    yel(box(.75, -.1, 0, .18, .76, .2, .12)),
  ]),
  'note': () => Model([
    pink(
      un([
        turn(egg(0, 0, 0, .34, .25, .24), rz: 20).at(-.5, -.62),
        turn(egg(0, 0, 0, .34, .25, .24), rz: 20).at(.5, -.46),
        rod(-.24, -.55, 0, -.24, .62, 0, .09),
        rod(.76, -.4, 0, .76, .78, 0, .09),
        ex(
          poly(const [(-.33, .4), (.85, .56), (.85, .92), (-.33, .76)]),
          .13,
          .07,
        ),
      ], .08),
    ),
  ]),
  'planet': () => Model([
    blue(ball(0, 0, 0, .58)),
    pink(turn(ring(0, .9, .075), rx: 18, rz: 24)),
    yel(ball(.62, .7, .3, .13)),
  ], pitch: 8),
  'gauge': () => Model([
    green(ex(arc(0, -.28, .82, 130, 190, .14), .16, .1)),
    yel(ex(arc(0, -.28, .82, 70, 112, .14), .16, .1)),
    red(ex(arc(0, -.28, .82, -10, 50, .14), .16, .1)),
    white(
      un([rod(0, -.28, .1, .34, .3, .1, .075), ball(0, -.28, .08, .19)], .06),
    ),
  ]),
  'faders': () => Model([
    dark(
      un([
        for (final x in const [-.62, .0, .62]) box(x, 0, 0, .08, .9, .08, .07),
      ]),
    ),
    cyan(box(-.62, .38, .1, .25, .17, .2, .08)),
    pink(box(0, -.34, .1, .25, .17, .2, .08)),
    yel(box(.62, .12, .1, .25, .17, .2, .08)),
  ]),
  'mic': () => Model([
    pink(rod(0, .22, 0, 0, .58, 0, .36)),
    vio(
      un([
        ex(arc(0, .2, .6, 180, 360, .085), .085, .08),
        rod(0, -.4, 0, 0, -.75, 0, .08),
        can(0, -.84, 0, .42, .09, .08),
      ], .05),
    ),
  ]),
  'speech': () => Model([
    cyan(
      un([
        ex(rect(0, .14, .92, .62, .3), .3, .14),
        ex(poly(const [(-.5, -.3), (-.08, -.4), (-.56, -.92)]), .2, .08),
      ], .08),
    ),
    for (final x in const [-.42, .0, .42]) white(ball(x, .14, .26, .14)),
  ]),
  'pads': () => Model([
    dark(box(0, 0, -.22, .98, .98, .14, .14)),
    for (var i = 0; i < 9; i++)
      [pink, yel, cyan, vio, green, org, blue, pink, vio][i](
        box((i % 3 - 1) * .6, (1 - i ~/ 3) * .6, .02, .24, .24, .18, .09),
      ),
  ]),
  'wand': () => Model([
    dark(turn(can(0, -.42, 0, .13, .62, .05), rz: -40).at(.02, -.02)),
    white(turn(can(0, .3, 0, .15, .16, .05), rz: -40).at(.02, -.02)),
    yel(turn(puff(starShape(5, .5, .25), .26), rz: 14).at(.42, .46, .06)),
    pink(puff(_sparkle(-.5, .56, .36), .16)),
    cyan(puff(_sparkle(.68, -.5, .3), .14)),
  ], yaw: -14),
  'sparkles': () => Model([
    yel(puff(_sparkle(-.14, -.1, .95), .3)),
    pink(puff(_sparkle(.66, .66, .42), .18)),
    cyan(puff(_sparkle(.66, -.62, .34), .15)),
  ]),
  'bolt': () => Model([yel(ex(poly(_boltPts), .24, .11))]),
  'headphones': () => Model([
    vio(ex(arc(0, -.05, .76, 0, 180, .11), .11, .1)),
    pink(
      un([_side(.36, .16, .12).at(-.7, -.3), _side(.36, .16, .12).at(.7, -.3)]),
    ),
    dark(un([_side(.28, .09).at(-.47, -.3), _side(.28, .09).at(.47, -.3)])),
  ], yaw: -32),
  'layers': () => Model(
    [
      blue(box(0, -.55, 0, .82, .13, .82, .12)),
      vio(box(0, -.03, 0, .82, .13, .82, .12)),
      pink(box(0, .49, 0, .82, .13, .82, .12)),
    ],
    yaw: -45,
    pitch: 32,
    zoom: .92,
  ),
  'shield': () => Model([
    green(ex(poly(_smooth(_shieldPts)), .22, .1)),
    white(ex(_check(1, .06, .11), .09, .06, .22)),
  ]),
  'keyboard': () => Model([
    dark(box(0, 0, -.1, 1.0, .64, .16, .14)),
    for (var r = 0; r < 2; r++)
      for (var c = 0; c < 4; c++)
        [cyan, vio, pink, yel][(r + c) % 4](
          box(-.66 + c * .44, .33 - r * .34, .12, .16, .12, .1, .05),
        ),
    white(box(0, -.37, .12, .5, .11, .1, .05)),
  ], pitch: 28),
  'cloud': () => Model([
    white(
      un([
        egg(-.45, .16, 0, .48, .42, .34),
        egg(.08, .42, 0, .52, .5, .38),
        egg(.55, .14, 0, .42, .38, .32),
        ex(rect(.03, -.06, .86, .22, .2), .26, .18),
      ], .1),
    ),
    blue(
      un([
        rod(0, .16, .4, 0, -.5, .4, .12),
        ex(poly(const [(-.44, -.4), (.44, -.4), (0, -.98)]), .13, .08, .4),
      ], .04),
    ),
  ]),
  'saw': () => Model([
    Part(
      ex(cut2(_sawBlade(12, 1.02, .74), circle(0, 0, .16)), .1, .03),
      whiteT,
      0xFF8E8AC8,
      gloss: 1,
    ),
    red(cut(ex(circle(0, 0, .44), .17, .06), ex(circle(0, 0, .16), .4, 0))),
  ]),
  'flame': () => Model([
    Part(puff(poly(_smooth(_flamePts)), .34), orangeT, redB, glow: .12),
    Part(
      puff(poly(_scale(_smooth(_flamePts), .52, -.4)), .2, .24),
      flameCore,
      yellowB,
      glow: .35,
    ),
  ]),
  'dice': () {
    final pips = un([
      for (final (a, b) in const [(-.34, .34), (.34, -.34), (.0, .0)])
        ball(a, b, .76, .16),
      for (final a in const [-.34, .34])
        for (final b in const [-.34, .34]) ...[
          ball(.76, a, b, .16),
          ball(-.76, a, b, .16),
        ],
      ball(0, .76, 0, .2),
    ]);
    return Model(
      [
        pink(cut(box(0, 0, 0, .72, .72, .72, .2), pips)),
        white(both(box(0, 0, 0, .68, .68, .68, .18), pips)),
      ],
      yaw: -38,
      pitch: 28,
    );
  },
  'drum': () => Model([
    red(can(0, -.18, 0, .78, .42)),
    white(can(0, .28, 0, .74, .06, .04)),
    yel(un([ring(.26, .8, .075), ring(-.6, .8, .075)])),
    org(
      un([
        rod(-.95, .95, .2, -.1, .46, .2, .06),
        ball(-.1, .46, .2, .11),
        rod(.95, .95, 0, .25, .46, .1, .06),
        ball(.25, .46, .1, .11),
      ]),
    ),
  ], pitch: 24),
  'rocket': () => Model([
    white(turn(egg(0, .1, 0, .36, .85, .36), rz: -32)),
    pink(
      turn(
        both(egg(0, .1, 0, .375, .865, .375), box(0, .92, 0, 1, .42, 1, 0)),
        rz: -32,
      ),
    ),
    blue(turn(ball(0, .16, .28, .17), rz: -32)),
    vio(
      turn(
        un([
          ex(poly(const [(.22, -.1), (.68, -.66), (.2, -.5)]), .09, .05),
          ex(poly(const [(-.22, -.1), (-.68, -.66), (-.2, -.5)]), .09, .05),
        ]),
        rz: -32,
      ),
    ),
    Part(
      turn(egg(0, -.84, 0, .18, .3, .18), rz: -32),
      yellowT,
      orangeB,
      glow: .4,
    ),
  ], yaw: -14),
  'skull': () {
    final holes = un([
      egg(-.3, .08, .6, .2, .22, .4),
      egg(.3, .08, .6, .2, .22, .4),
      ex(poly(const [(0, -.1), (-.11, -.3), (.11, -.3)]), .5, .02, .7),
      box(-.14, -.72, .5, .028, .16, .3, .02),
      box(.14, -.72, .5, .028, .16, .3, .02),
    ]);
    final head = un([
      egg(0, .2, 0, .74, .68, .64),
      box(0, -.5, .12, .4, .28, .34, .12),
    ], .22);
    return Model(
      [white(cut(head, holes)), dark(egg(0, .1, 0, .6, .52, .4))],
      yaw: -18,
      pitch: 8,
    );
  },
  'crown': () => Model([
    yel(
      ex(
        poly(const [
          (-.82, -.6),
          (.82, -.6),
          (.95, .48),
          (.44, .02),
          (0, .72),
          (-.44, .02),
          (-.95, .48),
        ]),
        .2,
        .08,
      ),
    ),
    pink(ball(0, .78, 0, .14)),
    cyan(ball(-.94, .54, 0, .13)),
    cyan(ball(.94, .54, 0, .13)),
    red(ball(0, -.3, .2, .13)),
    blue(ball(-.45, -.32, .2, .1)),
    blue(ball(.45, -.32, .2, .1)),
  ]),
  'star': () => Model([yel(puff(starShape(5, 1.0, .48), .34).at(0, -.06))]),
  'heart': () => Model([pink(puff(_heart(1.6), .42))]),
  'gem': () => Model([
    Part(
      (x, y, z) {
        // A cut stone: flat top, eight sides, a point below.
        var d = y - .42;
        for (var i = 0; i < 8; i++) {
          final a = i * pi / 4 + .2;
          final q = x * cos(a) + z * sin(a);
          d = max(d, max(q * .72 + y * .69 - .78, q * .77 - y * .64 - .62));
        }
        return d - .02;
      },
      cyanT,
      blueB,
      gloss: 1,
      glow: .08,
    ),
  ], pitch: 20),
  'vinyl': () => Model(
    [
      Part(
        (x, y, z) {
          final r = _len(x, y);
          final g = r > .42 && r < .92 ? .01 * sin(r * 70) : 0.0;
          return (ex(circle(0, 0, .96), .07, .04)(x, y, z) + g) * .7;
        },
        0xFF6E5EC0,
        0xFF2A1E5E,
        gloss: 1,
      ),
      pink(ex(circle(0, 0, .36), .1, .04)),
      white(ex(circle(0, 0, .08), .13, .03)),
    ],
    yaw: -30,
    pitch: 20,
  ),
  'moon': () => Model([
    yel(puff(cut2(circle(-.05, 0, .92), circle(.42, .24, .74)), .36)),
    white(puff(_sparkle(.5, .36, .36), .14)),
  ]),
  'sun': () => Model([
    yel(ball(0, 0, 0, .52)),
    org(
      un([
        for (var i = 0; i < 8; i++)
          rod(
            .72 * cos(i * pi / 4),
            .72 * sin(i * pi / 4),
            0,
            .9 * cos(i * pi / 4),
            .9 * sin(i * pi / 4),
            0,
            .1,
          ),
      ]),
    ),
  ]),
  'play': () => Model([
    green(ex(circle(0, 0, .95), .2, .12)),
    white(ex(_tri(.02, .72), .14, .09, .2)),
  ]),
  'stop': () => Model([
    red(ex(circle(0, 0, .95), .2, .12)),
    white(ex(rect(0, 0, .36, .36, .1), .14, .07, .2)),
  ]),
  'folder': () => Model([
    org(
      ex(
        u2([rect(0, -.05, .92, .62, .12), rect(-.46, .5, .42, .22, .12)]),
        .12,
        .06,
        -.16,
      ),
    ),
    white(box(.04, .18, 0, .74, .5, .05, .04)),
    yel(
      ex(
        poly(const [(-.92, -.68), (.92, -.68), (1.0, .3), (-.84, .3)]),
        .1,
        .07,
        .2,
      ),
    ),
  ]),
  'pencil': () => Model([
    yel(turn(can(0, .12, 0, .22, .56, .03), rz: -42)),
    pink(turn(can(0, .8, 0, .22, .13, .07), rz: -42)),
    white(
      turn(
        (x, y, z) =>
            max(_len(x, z) * .9 - (y + .98) * .4, y + .43).toDouble() * .9,
        rz: -42,
      ),
    ),
    dark(turn(ball(0, -.86, 0, .09), rz: -42)),
  ]),
  'maracas': () => Model([
    org(turn(egg(0, .42, 0, .4, .46, .4), rz: 28).at(-.18, -.02)),
    yel(turn(rod(0, 0, 0, 0, -.8, 0, .1), rz: 28).at(-.18, -.02)),
    green(turn(egg(0, .42, 0, .4, .46, .4), rz: -28).at(.18, -.02, .3)),
    yel(turn(rod(0, 0, 0, 0, -.8, 0, .1), rz: -28).at(.18, -.02, .3)),
  ], yaw: -10),
  'bomb': () => Model([
    dark(
      un([
        ball(-.08, -.18, 0, .68),
        turn(can(0, .62, 0, .2, .16), rz: -32).at(-.02, -.1),
      ]),
    ),
    org(ex(arc(.72, .42, .3, 80, 190, .055), .055, .05)),
    Part(puff(_sparkle(.8, .72, .36), .16), flameCore, yellowB, glow: .5),
  ]),
  'hammer': () => Model([
    org(turn(rod(0, -.85, 0, 0, .5, 0, .13), rz: 32)),
    blue(
      turn(
        un([
          box(0, .52, 0, .58, .26, .26, .08),
          box(-.5, .52, 0, .16, .32, .32, .08),
        ]),
        rz: 32,
      ),
    ),
  ]),
  'spring': () => Model([
    pink(
      un([
        for (var i = 0; i < 4; i++)
          turn(ring(0, .56, .1), rz: 9).at(0, -.66 + i * .34),
      ]),
    ),
    cyan(can(0, .68, 0, .62, .1, .08)),
    cyan(can(0, -.92, 0, .62, .1, .08)),
  ]),
  'swap': () => Model([
    cyan(
      un([
        ex(arc(0, 0, .7, 25, 150, .13), .13, .1),
        ex(poly(const [(.28, .34), (1.04, .34), (.66, -.16)]), .16, .06),
      ], .03),
    ),
    pink(
      un([
        ex(arc(0, 0, .7, 205, 330, .13), .13, .1),
        ex(poly(const [(-.28, -.34), (-1.04, -.34), (-.66, .16)]), .16, .06),
      ], .03),
    ),
  ]),
  'target': () => Model([
    red(ex(circle(0, 0, .96), .12, .05)),
    white(ex(circle(0, 0, .68), .17, .05)),
    red(ex(circle(0, 0, .42), .22, .05)),
    yel(ex(circle(0, 0, .17), .28, .05)),
  ]),
  'drop': () {
    final side = poly(_smooth(_dropPts));
    return Model([
      Part((x, y, z) => side(_len(x, z), y) * .9, cyanT, blueB, gloss: 1),
      white(ball(-.24, -.18, .5, .1)),
    ]);
  },
  'knob': () => Model([
    dark(_face(.95, .12).at(0, 0, -.2)),
    vio(_face(.66, .26, .12).at(0, 0, .1)),
    yel(rod(.12, .14, .36, .36, .42, .36, .075)),
  ]),
  'smile': () => Model(
    [
      yel(ball(0, 0, 0, .92)),
      dark(
        un([
          egg(-.3, .2, .82, .1, .17, .1),
          egg(.3, .2, .82, .1, .17, .1),
          both(
            ex(arc(0, .02, .46, 205, 335, .07), .6, .02, .6),
            ball(0, 0, 0, .97),
          ),
        ]),
      ),
    ],
    yaw: -14,
    pitch: 8,
  ),
  'forward': () => Model([
    org(ex(_tri(-.48, .95), .22, .12)),
    pink(ex(_tri(.36, .95), .22, .12)),
  ]),
  'bulb': () => Model([
    Part(
      un([ball(0, .22, 0, .66), can(0, -.4, 0, .32, .18, .06)], .25),
      yellowT,
      yellowB,
      glow: .25,
      gloss: 1,
    ),
    vio(
      un([
        ring(-.62, .25, .08),
        ring(-.78, .22, .08),
        can(0, -.75, 0, .22, .2, .08),
      ]),
    ),
  ]),
  'megaphone': () => Model([
    org(
      turn((x, y, z) {
        final r = .2 + (_clamp(x, -.35, .8) + .35) * .36;
        return max((_len(y, z) - r) * .85, (x - .2).abs() - .56) - .05;
      }, rz: 14),
    ),
    white(turn(_side(.62, .04, .03).at(.82, 0), rz: 14)),
    vio(
      turn(
        un([_side(.25, .2).at(-.56, 0), rod(-.3, -.2, 0, -.2, -.72, 0, .1)]),
        rz: 14,
      ),
    ),
  ], yaw: 24),
  'trash': () => Model([
    red(can(0, -.22, 0, .56, .66, .1)),
    white(
      un([can(0, .52, 0, .68, .08, .07), box(0, .68, 0, .2, .1, .08, .06)]),
    ),
  ]),
  'plus': () => Model([
    green(
      ex(u2([rect(0, 0, .88, .28, .12), rect(0, 0, .28, .88, .12)]), .26, .12),
    ),
  ]),
  'check': () => Model([
    green(ex(circle(0, 0, .95), .2, .12)),
    white(ex(_check(1.15, -.02, .13), .12, .08, .2)),
  ]),
  'warning': () {
    final tri = poly(const [(-.8, -.68), (.8, -.68), (0, .74)]);
    return Model([
      yel(ex((x, y) => tri(x, y) - .14, .2, .12)),
      dark(un([rod(0, .3, .2, 0, -.1, .2, .1), ball(0, -.42, .2, .11)])),
    ]);
  },
  'power': () => Model([
    Part(
      un([
        ex(arc(0, -.06, .72, 128, 412, .14), .16, .12),
        ex(rect(0, .5, .14, .42, .13), .16, .12),
      ]),
      greenT,
      greenB,
      glow: .1,
    ),
  ]),
  'gear': () {
    final bar = rect(0, 0, .96, .18, .06);
    return Model([
      vio(
        ex(
          cut2(
            u2([
              circle(0, 0, .68),
              for (var i = 0; i < 4; i++)
                (x, y) {
                  final c = cos(i * pi / 4), s = sin(i * pi / 4);
                  return bar(x * c + y * s, -x * s + y * c);
                },
            ]),
            circle(0, 0, .3),
          ),
          .22,
          .07,
        ),
      ),
    ]);
  },
  'wave': () => Model([
    for (final (i, h) in const [.2, .55, .85, .45, .25].indexed)
      [cyan, blue, vio, pink, org][i](
        rod(-.8 + i * .4, -h, 0, -.8 + i * .4, h, 0, .13),
      ),
  ]),
  // A smith's anvil on its block: horn, face, waist and foot.
  'anvil': () => Model(
    [
      Part(
        un([
          ex(
            poly(const [
              (-.62, .62),
              (.8, .62),
              (.8, .2),
              (.42, .1),
              (.3, -.18),
              (.52, -.46),
              (-.52, -.46),
              (-.3, -.18),
              (-.38, .12),
              (-.62, .24),
            ]),
            .32,
            .06,
          ),
          // The horn, a cone that ends in a round point.
          (x, y, z) {
            final t = _clamp((x + 1.08) / .56, 0, 1);
            return _len3(x + 1.08 - .56 * t, y - .42, z) * .8 - .03 - .16 * t;
          },
          box(0, -.5, 0, .62, .1, .42, .06),
        ], .05),
        0xFFB9C6F5,
        0xFF4A4F9A,
        gloss: 1,
      ),
      org(can(0, -.82, 0, .66, .22, .08)),
      Part(puff(_sparkle(.3, .9, .3), .13, .1), flameCore, yellowB, glow: .5),
    ],
    yaw: -22,
    pitch: 14,
    zoom: .95,
  ),
  // A press: two pillars, the ram on its rod, the bed and what it squeezes.
  'press': () => Model(
    [
      vio(
        un([
          box(0, .84, 0, .86, .16, .34, .08),
          box(0, -.84, 0, .92, .16, .42, .08),
        ]),
      ),
      white(
        un([
          can(-.68, 0, 0, .09, .74, .02),
          can(.68, 0, 0, .09, .74, .02),
          can(0, .5, 0, .14, .3, .02),
        ]),
      ),
      pink(box(0, .1, 0, .5, .2, .32, .07)),
      Part(box(0, -.52, 0, .36, .13, .24, .06), yellowT, orangeB, glow: .3),
    ],
    yaw: -26,
    pitch: 14,
  ),
  // A bent pipe with its two flanges.
  'pipe': () {
    // A quarter bend around (.42, -.42), as thick as the straight ends.
    double bend(double x, double y, double z) {
      final px = x - .42, py = y + .42;
      final q = _len(_len(px, py) - .6, z) - .27;
      return max(q, max(px, -py));
    }

    return Model(
      [
        cyan(
          cut(
            un([
              bend,
              can(-.18, -.62, 0, .27, .24, .02),
              _side(.27, .24, .02).at(.62, .18),
            ], .02),
            un([
              can(-.18, -.9, 0, .17, .3, .01),
              _side(.17, .3, .01).at(.95, .18),
            ]),
          ),
        ),
        blue(
          un([
            cut(
              can(-.18, -.84, 0, .42, .1, .04),
              can(-.18, -.9, 0, .17, .4, .01),
            ),
            cut(
              _side(.42, .1, .04).at(.84, .18),
              _side(.17, .4, .01).at(.9, .18),
            ),
          ]),
        ),
        dark(
          un([
            can(-.18, -.84, 0, .175, .05, .01),
            _side(.175, .05, .01).at(.84, .18),
          ]),
        ),
      ],
      yaw: 28,
      pitch: 16,
      zoom: 1.16,
    );
  },
  // A speaker torn open by what comes out of it: light in the crack.
  'krach': () {
    final tear = ex(
      poly(const [
        (.5, 1.2),
        (.2, .5),
        (.42, .36),
        (-.06, .02),
        (.16, -.14),
        (-.42, -1.2),
        (-.62, -1.2),
        (-.2, -.2),
        (-.42, -.06),
        (0, .3),
        (-.18, .46),
        (.2, 1.2),
      ]),
      1.2,
      .01,
    );
    // The cone goes in towards the middle.
    double cone(double x, double y, double z) {
      final r = _len(x, y);
      return max(r - .68, (z + .06 - r * .42).abs() - .05) * .8;
    }

    return Model(
      [
        vio(
          cut(
            cut(ex(circle(0, 0, .98), .26, .1), ex(circle(0, 0, .72), .6, 0)),
            tear,
          ),
        ),
        dark(cut(turn(ring(0, .7, .1), rx: 90).at(0, 0, .22), tear)),
        pink(cut(cone, tear)),
        org(cut(egg(0, 0, .06, .24, .24, .16), tear)),
        Part(ex(circle(0, 0, .9), .05, .02, -.2), flameCore, yellowB, glow: .9),
      ],
      yaw: -20,
      pitch: 10,
    );
  },
  // Three rows of bricks.
  'wall': () => Model(
    [
      org(
        un([
          box(-.5, .6, 0, .45, .26, .3, .07),
          box(.5, .6, 0, .45, .26, .3, .07),
        ]),
      ),
      red(
        un([
          box(-.74, 0, 0, .21, .26, .3, .07),
          box(0, 0, 0, .45, .26, .3, .07),
          box(.74, 0, 0, .21, .26, .3, .07),
        ]),
      ),
      pink(
        un([
          box(-.5, -.6, 0, .45, .26, .3, .07),
          box(.5, -.6, 0, .45, .26, .3, .07),
        ]),
      ),
    ],
    yaw: -28,
    pitch: 16,
  ),
  // Steps from the dark into the light.
  'steps': () => Model(
    [
      dark(box(-.68, -.62, 0, .3, .3, .4, .07)),
      vio(box(0, -.36, 0, .3, .56, .4, .07)),
      Part(box(.68, -.06, 0, .3, .86, .4, .07), yellowT, yellowB, glow: .25),
    ],
    yaw: -28,
    pitch: 18,
    zoom: .98,
  ),
  // One long bar, and the short ones around it.
  'longbar': () => Model(
    [
      pink(box(0, 0, 0, 1.02, .27, .24, .2)),
      cyan(
        un([
          box(-.8, .66, 0, .22, .2, .2, .16),
          box(-.2, .66, 0, .22, .2, .2, .16),
        ]),
      ),
      yel(
        un([
          box(.2, -.66, 0, .22, .2, .2, .16),
          box(.8, -.66, 0, .22, .2, .2, .16),
        ]),
      ),
    ],
    yaw: -20,
    pitch: 12,
  ),
  // Three links, every second one turned.
  'chain': () {
    Sdf link(double cx) => (x, y, z) {
      final px = (x - cx).abs() - .2;
      return _len(_len(max(px, 0), y) - .27, z) - .105;
    };

    return Model(
      [
        yel(turn(link(-.68), rx: 35, rz: 35)),
        org(turn(turn(link(0), rx: -55), rz: 35)),
        yel(turn(link(.68), rx: 35, rz: 35)),
      ],
      yaw: -10,
      pitch: 8,
    );
  },
  // A rusty nut on the end of its bolt.
  'nut': () {
    final hex = poly([
      for (var i = 0; i < 6; i++)
        (.98 * cos(i * pi / 3 + .2), .98 * sin(i * pi / 3 + .2)),
    ]);
    return Model(
      [
        Part(
          cut(ex(hex, .28, .12), ex(circle(0, 0, .5), .6, 0)),
          0xFFFF9A5A,
          0xFFA8331C,
          gloss: .3,
        ),
        Part(
          (x, y, z) {
            // (The thread: rings along the bolt.)
            final side = _len(x, y) > .44 ? .014 * sin(z * 42) : 0.0;
            return (ex(circle(0, 0, .48), .52, .08)(x, y, z) + side) * .7;
          },
          0xFFD9D4F2,
          0xFF6C679C,
          gloss: .9,
        ),
      ],
      yaw: -36,
      pitch: 20,
    );
  },
  // A steel door that swings shut in its frame, with a wheel on it.
  'door': () {
    // The door turns on the left side of the frame.
    Sdf swung(Sdf s) => turn(s, ry: -38).at(-.62, 0, .1);
    return Model(
      [
        vio(
          cut(
            box(0, 0, 0, .92, .98, .2, .08),
            box(0, -.02, 0, .62, .74, .5, .03),
          ),
        ),
        dark(box(0, 0, -.12, .7, .8, .06, .02)),
        Part(
          swung(box(.62, -.02, .1, .6, .73, .11, .05)),
          0xFFB9C6F5,
          0xFF4A4F9A,
          gloss: 1,
        ),
        yel(
          swung(
            un([
              turn(ring(0, .3, .065), rx: 90).at(.62, 0, .3),
              rod(.33, 0, .3, .91, 0, .3, .05),
              rod(.62, -.29, .3, .62, .29, .3, .05),
              ball(.62, 0, .3, .1),
            ]),
          ),
        ),
      ],
      yaw: 14,
      pitch: 12,
      zoom: .97,
    );
  },
  // A grindstone on its stand, throwing sparks.
  'grindstone': () => Model(
    [
      Part(
        cut(
          _face(.66, .24, .06).at(-.14, .24),
          _face(.2, .6, .01).at(-.14, .24),
        ),
        0xFFFF9A5A,
        0xFFA8331C,
        gloss: .3,
      ),
      white(_face(.21, .34, .05).at(-.14, .24)),
      vio(
        un([
          ex(
            poly(const [(-.36, .1), (.08, .1), (.34, -.84), (-.62, -.84)]),
            .1,
            .04,
            -.36,
          ),
          ex(
            poly(const [(-.36, .1), (.08, .1), (.34, -.84), (-.62, -.84)]),
            .1,
            .04,
            .36,
          ),
          box(-.14, -.86, 0, .66, .1, .52, .06),
        ]),
      ),
      Part(
        un([
          rod(.5, .02, .1, .98, .3, .1, .05),
          rod(.52, -.12, .1, 1.04, -.08, .1, .06),
          rod(.46, -.26, .1, .86, -.46, .1, .05),
        ]),
        flameCore,
        yellowB,
        glow: .5,
      ),
    ],
    yaw: -28,
    pitch: 12,
  ),
  'chip': () => Model([
    dark(box(0, 0, 0, .66, .66, .14, .1)),
    yel(
      un([
        for (var i = -1; i <= 1; i++) ...[
          box(i * .38, 0, -.02, .07, .94, .05, .03),
          box(0, i * .38, -.02, .94, .07, .05, .03),
        ],
      ]),
    ),
    cyan(box(0, 0, .14, .34, .34, .06, .05)),
  ]),
  'surround': () => Model([
    yel(ball(0, 0, 0, .28)),
    vio(
      un([
        ex(arc(0, 0, .58, -55, 55, .1), .1, .08),
        ex(arc(0, 0, .58, 125, 235, .1), .1, .08),
      ]),
    ),
    pink(
      un([
        ex(arc(0, 0, .92, -45, 45, .1), .1, .08),
        ex(arc(0, 0, .92, 135, 225, .1), .1, .08),
      ]),
    ),
  ]),
};

// ---- rendering ---------------------------------------------------------

double _lin(int c) => pow(c / 255, 2.2).toDouble();

double _step(double v, double a, double b) {
  final t = _clamp((v - a) / (b - a), 0, 1);
  return t * t * (3 - 2 * t);
}

/// Soft studio light seen in direction (x, y, z).
double _studio(double x, double y, double z) =>
    _step(y, .45, .8) * _step(-x + .6, 0, .5) * _step(z + .5, 0, .5) * 1.15 +
    _step(x, .72, .88) * .35 +
    .06 +
    .1 * max(y, 0.0);

Uint8List render(Model m, int size) {
  const ss = 3;
  final cy = cos(m.yaw * pi / 180), sy = sin(m.yaw * pi / 180);
  final cp = cos(m.pitch * pi / 180), sp = sin(m.pitch * pi / 180);
  final parts = m.parts;

  // Camera space: x right, y up, z to the viewer.
  (double, int) scene(double x, double y, double z) {
    final y1 = y * cp + z * sp, z1 = -y * sp + z * cp;
    final mx = x * cy - z1 * sy, mz = x * sy + z1 * cy;
    var d = double.infinity;
    var which = 0;
    for (var i = 0; i < parts.length; i++) {
      final e = parts[i].s(mx, y1, mz);
      if (e < d) {
        d = e;
        which = i;
      }
    }
    return (d, which);
  }

  double map(double x, double y, double z) => scene(x, y, z).$1;

  final out = Uint8List(size * size * 4);
  final span = 1.3 / m.zoom;
  // Key light: up, left, front.
  const lx = -.46, ly = .72, lz = .52;
  // The eye, for a light perspective.
  const eye = 7.0;
  for (var py = 0; py < size; py++) {
    for (var px = 0; px < size; px++) {
      var r = 0.0, g = 0.0, b = 0.0, hits = 0;
      for (var s = 0; s < ss * ss; s++) {
        final u = ((px + (s % ss + .5) / ss) / size * 2 - 1) * span;
        final v = (1 - (py + (s ~/ ss + .5) / ss) / size * 2) * span;
        final dl = _len3(u, v, eye);
        final dx = u / dl, dy = v / dl, dz = -eye / dl;
        var t = 4.8;
        var hit = false;
        for (var i = 0; i < 160 && t < 10; i++) {
          final d = map(dx * t, dy * t, eye + dz * t);
          if (d < .0012) {
            hit = true;
            break;
          }
          t += d * .85;
        }
        if (!hit) continue;
        hits++;
        final x = dx * t, y = dy * t, z = eye + dz * t;
        const e = .0025;
        var nx = map(x + e, y, z) - map(x - e, y, z);
        var ny = map(x, y + e, z) - map(x, y - e, z);
        var nz = map(x, y, z + e) - map(x, y, z - e);
        final nl = max(_len3(nx, ny, nz), 1e-9);
        nx /= nl;
        ny /= nl;
        nz /= nl;
        final part = parts[scene(x, y, z).$2];
        final k = _clamp((y - x * .25 + .85) / 1.7, 0, 1);
        double mix(int shift) {
          final a = _lin(part.bottom >> shift & 255);
          return a + (_lin(part.top >> shift & 255) - a) * k;
        }

        final cr = mix(16), cg = mix(8), cb = mix(0);
        // Soft shadow from the other parts, and dark corners.
        var sh = 1.0;
        var q = .04;
        for (var i = 0; i < 26 && q < 2.2 && sh > .02; i++) {
          final d = map(
            x + nx * .02 + lx * q,
            y + ny * .02 + ly * q,
            z + nz * .02 + lz * q,
          );
          sh = min(sh, 7 * d / q + .12);
          q += _clamp(d, .025, .2);
        }
        sh = _clamp(sh, 0, 1);
        var ao = 0.0;
        for (var i = 1; i <= 5; i++) {
          final h = .05 * i;
          ao += (h - map(x + nx * h, y + ny * h, z + nz * h)) / (1 << i);
        }
        final occ = _clamp(1 - 3.4 * ao, .25, 1);
        final nd = nx * lx + ny * ly + nz * lz;
        final fill = max(nx * .75 + nz * .45 - ny * .1, 0.0);
        final back = max(-ny, 0.0);
        final lit =
            .3 * occ +
            .95 * max(nd, 0) * sh +
            .28 * _clamp((nd + .5) / 1.5, 0, 1) * occ +
            part.glow;
        // (A little over real light: the icons sit on a dark page.)
        // Reflection, stronger at the edges.
        final vn = -(dx * nx + dy * ny + dz * nz);
        final rx = dx + 2 * vn * nx, ry = dy + 2 * vn * ny;
        final rz = dz + 2 * vn * nz;
        final fr = .05 + .75 * pow(1 - _clamp(vn, 0, 1), 4);
        final refl = _studio(rx, ry, rz) * (.35 + .65 * sh) * occ;
        final hl = max(rx * lx + ry * ly + rz * lz, 0.0);
        final spec = pow(hl, 18 + 70 * part.gloss) * (.25 + .6 * part.gloss);
        final shine = refl * (fr * 1.1 + .2 * part.gloss) + spec * sh;
        r += cr * lit * 1.18 + cr * fill * .22 + back * .05 + shine;
        g += cg * lit * 1.18 + cg * fill * .16 + back * .02 + shine;
        b += cb * lit * 1.18 + cb * fill * .34 + back * .12 + shine;
      }
      if (hits == 0) continue;
      int enc(double v) {
        final l = v / hits;
        // A gentle shoulder keeps bright spots coloured.
        final t = l < .7 ? l : .7 + .3 * (1 - exp(-(l - .7) / .3));
        return (pow(_clamp(t, 0, 1), 1 / 2.2) * 255).round();
      }

      final o = (py * size + px) * 4;
      out[o] = enc(r);
      out[o + 1] = enc(g);
      out[o + 2] = enc(b);
      out[o + 3] = (hits * 255 / (ss * ss)).round();
    }
  }
  return out;
}

// ---- PNG ---------------------------------------------------------------

Uint8List png(Uint8List rgba, int w, int h) {
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  final out = BytesBuilder()..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  void word(int v) =>
      out.add((ByteData(4)..setUint32(0, v)).buffer.asUint8List());
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    var c = 0xFFFFFFFF;
    for (final b in body) {
      c = table[(c ^ b) & 255] ^ (c >> 8);
    }
    word(data.length);
    out.add(body);
    word(c ^ 0xFFFFFFFF);
  }

  // Row filter "Sub" on every line packs smooth shading well.
  final raw = Uint8List(h * (1 + w * 4));
  var o = 0;
  for (var y = 0; y < h; y++) {
    raw[o++] = 1;
    for (var x = 0; x < w * 4; x++) {
      final i = y * w * 4 + x;
      raw[o++] = rgba[i] - (x >= 4 ? rgba[i - 4] : 0);
    }
  }
  final size = ByteData(8)
    ..setUint32(0, w)
    ..setUint32(4, h);
  chunk('IHDR', [...size.buffer.asUint8List(), 8, 6, 0, 0, 0]);
  chunk('IDAT', ZLibEncoder(level: 9).convert(raw));
  chunk('IEND', const []);
  return out.toBytes();
}

void _draw(String dir, String name, int size) => File(
  '$dir/$name.png',
).writeAsBytesSync(png(render(models[name]!(), size), size, size));

Future<void> main(List<String> args) async {
  final dir = args.first;
  final size = args.length > 1 ? int.parse(args[1]) : 160;
  final names = args.length > 2 ? args.sublist(2) : models.keys.toList();
  Directory(dir).createSync(recursive: true);
  final queue = [...names];
  await Future.wait([
    for (var i = 0; i < max(1, min(8, Platform.numberOfProcessors - 2)); i++)
      () async {
        while (queue.isNotEmpty) {
          final n = queue.removeLast();
          await Isolate.run(() => _draw(dir, n, size));
        }
      }(),
  ]);
  stdout.writeln('${names.length} icons');
}
