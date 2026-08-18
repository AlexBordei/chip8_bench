import 'dart:math' as math;
import 'dart:typed_data';

/// Minimal ray tracer in pure Dart — benchmark workload #2 for dart2wasm vs
/// dart2js. Scalar math only (no vector objects), zero allocations in the
/// per-pixel loop, so the measurement stays on codegen, not the GC.
///
/// Scene: checkerboard ground plane + 3 spheres (one mirror-ish), one point
/// light, hard shadows, single reflection bounce, sky gradient.
class RayTracer {
  RayTracer(this.width, this.height)
      : pixels = Uint8List(width * height * 4);

  final int width;
  final int height;

  /// RGBA output buffer.
  final Uint8List pixels;

  // Sphere scene arrays (SoA, updated per frame from `time`).
  final Float64List _sx = Float64List(3);
  final Float64List _sy = Float64List(3);
  final Float64List _sz = Float64List(3);
  final Float64List _sr = Float64List(3);
  final Float64List _cr = Float64List(3);
  final Float64List _cg = Float64List(3);
  final Float64List _cb = Float64List(3);
  final Float64List _refl = Float64List(3);

  // Light position.
  static const double _lx = 3.0, _ly = 4.0, _lz = -2.0;

  // "Output registers" for _trace — avoids allocating a color object.
  double _outR = 0, _outG = 0, _outB = 0;

  /// Ray/sphere intersection. Returns the nearest positive hit distance along
  /// the ray, or -1 when the ray misses. Direction must be normalized.
  static double intersectSphere(
      double ox, double oy, double oz,
      double dx, double dy, double dz,
      double cx, double cy, double cz, double r) {
    final ocx = ox - cx, ocy = oy - cy, ocz = oz - cz;
    final b = ocx * dx + ocy * dy + ocz * dz;
    final c = ocx * ocx + ocy * ocy + ocz * ocz - r * r;
    final disc = b * b - c;
    if (disc < 0) return -1;
    final sq = math.sqrt(disc);
    double t = -b - sq;
    if (t > 1e-4) return t;
    t = -b + sq;
    if (t > 1e-4) return t;
    return -1;
  }

  void _updateScene(double time) {
    _sx[0] = math.sin(time) * 1.2;
    _sy[0] = 0.0;
    _sz[0] = 1.5 + math.cos(time) * 0.6;
    _sr[0] = 1.0;
    _cr[0] = 0.95; _cg[0] = 0.25; _cb[0] = 0.2;
    _refl[0] = 0.3;

    _sx[1] = -1.6;
    _sy[1] = -0.3;
    _sz[1] = 2.5;
    _sr[1] = 0.7;
    _cr[1] = 0.9; _cg[1] = 0.9; _cb[1] = 0.95;
    _refl[1] = 0.7;

    _sx[2] = 1.8;
    _sy[2] = -0.5;
    _sz[2] = 3.0;
    _sr[2] = 0.5;
    _cr[2] = 0.2; _cg[2] = 0.85; _cb[2] = 0.35;
    _refl[2] = 0.2;
  }

  /// True when the segment from (ox,oy,oz) towards the light is blocked.
  bool _inShadow(double ox, double oy, double oz) {
    double ldx = _lx - ox, ldy = _ly - oy, ldz = _lz - oz;
    final dist = math.sqrt(ldx * ldx + ldy * ldy + ldz * ldz);
    final inv = 1 / dist;
    ldx *= inv; ldy *= inv; ldz *= inv;
    for (int i = 0; i < 3; i++) {
      final t = intersectSphere(ox, oy, oz, ldx, ldy, ldz,
          _sx[i], _sy[i], _sz[i], _sr[i]);
      if (t > 0 && t < dist) return true;
    }
    return false;
  }

  /// Traces one ray; result lands in _outR/_outG/_outB (0..1).
  void _trace(double ox, double oy, double oz,
      double dx, double dy, double dz, int depth) {
    // Nearest sphere.
    double bestT = double.infinity;
    int bestI = -1;
    for (int i = 0; i < 3; i++) {
      final t = intersectSphere(ox, oy, oz, dx, dy, dz,
          _sx[i], _sy[i], _sz[i], _sr[i]);
      if (t > 0 && t < bestT) { bestT = t; bestI = i; }
    }

    // Ground plane y = -1 (only when looking down).
    double planeT = double.infinity;
    if (dy < -1e-6) {
      final t = (-1.0 - oy) / dy;
      if (t > 1e-4) planeT = t;
    }

    if (bestI < 0 && planeT == double.infinity) {
      // Sky gradient: horizon-white to zenith-blue.
      final k = 0.5 * (dy + 1.0);
      _outR = 0.85 - 0.45 * k;
      _outG = 0.9 - 0.3 * k;
      _outB = 1.0;
      return;
    }

    if (planeT < bestT) {
      // Checkerboard ground.
      final px = ox + dx * planeT, py = -1.0, pz = oz + dz * planeT;
      final check = ((px.floor() + pz.floor()) & 1) == 0;
      double r = check ? 0.85 : 0.25;
      double g = check ? 0.85 : 0.25;
      double b = check ? 0.85 : 0.28;
      double light = 0.15;
      if (!_inShadow(px, py + 1e-3, pz)) {
        double ldx = _lx - px, ldy = _ly - py, ldz = _lz - pz;
        final inv = 1 / math.sqrt(ldx * ldx + ldy * ldy + ldz * ldz);
        light += 0.85 * (ldy * inv).clamp(0.0, 1.0); // plane normal is +y
      }
      _outR = r * light; _outG = g * light; _outB = b * light;
      return;
    }

    // Sphere hit.
    final i = bestI;
    final px = ox + dx * bestT, py = oy + dy * bestT, pz = oz + dz * bestT;
    double nx = (px - _sx[i]) / _sr[i];
    double ny = (py - _sy[i]) / _sr[i];
    double nz = (pz - _sz[i]) / _sr[i];

    double light = 0.12;
    if (!_inShadow(px + nx * 1e-3, py + ny * 1e-3, pz + nz * 1e-3)) {
      double ldx = _lx - px, ldy = _ly - py, ldz = _lz - pz;
      final inv = 1 / math.sqrt(ldx * ldx + ldy * ldy + ldz * ldz);
      final ndotl = (nx * ldx + ny * ldy + nz * ldz) * inv;
      if (ndotl > 0) light += 0.88 * ndotl;
    }

    double r = _cr[i] * light, g = _cg[i] * light, b = _cb[i] * light;

    final refl = _refl[i];
    if (refl > 0 && depth < 2) {
      final dn = dx * nx + dy * ny + dz * nz;
      final rx = dx - 2 * dn * nx;
      final ry = dy - 2 * dn * ny;
      final rz = dz - 2 * dn * nz;
      _trace(px + nx * 1e-3, py + ny * 1e-3, pz + nz * 1e-3, rx, ry, rz, depth + 1);
      r = r * (1 - refl) + _outR * refl;
      g = g * (1 - refl) + _outG * refl;
      b = b * (1 - refl) + _outB * refl;
    }

    _outR = r; _outG = g; _outB = b;
  }

  /// Renders one full frame into [pixels]. [time] animates sphere positions;
  /// the same [time] always produces the same image.
  void render(double time) {
    _updateScene(time);
    const camX = 0.0, camY = 0.6, camZ = -4.0;
    final aspect = width / height;
    const tanF = 0.5773502691896257; // tan(30°) → 60° vertical FOV
    final px = pixels;
    int o = 0;
    for (int y = 0; y < height; y++) {
      final ndcY = (1 - 2 * (y + 0.5) / height) * tanF;
      for (int x = 0; x < width; x++) {
        final ndcX = (2 * (x + 0.5) / width - 1) * aspect * tanF;
        final invLen = 1 / math.sqrt(ndcX * ndcX + ndcY * ndcY + 1);
        _trace(camX, camY, camZ, ndcX * invLen, ndcY * invLen, invLen, 0);
        px[o] = (_outR.clamp(0.0, 1.0) * 255).toInt();
        px[o + 1] = (_outG.clamp(0.0, 1.0) * 255).toInt();
        px[o + 2] = (_outB.clamp(0.0, 1.0) * 255).toInt();
        px[o + 3] = 255;
        o += 4;
      }
    }
  }
}
