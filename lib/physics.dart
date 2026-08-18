import 'dart:math' as math;
import 'dart:typed_data';

/// 2D particle physics engine — benchmark workload #3 for dart2wasm vs
/// dart2js. Verlet integration, uniform-radius circle collisions resolved via
/// a spatial hash grid, wall constraints. All storage preallocated; zero
/// allocations inside [step], so the measurement stays on codegen.
class PhysicsWorld {
  PhysicsWorld(this.width, this.height, int capacity, {this.radius = 3.0})
    : x = Float64List(capacity),
      y = Float64List(capacity),
      px = Float64List(capacity),
      py = Float64List(capacity),
      _cell = radius * 2,
      _cols = (width / (radius * 2)).ceil() + 1,
      _rows = (height / (radius * 2)).ceil() + 1 {
    _head = Int32List(_cols * _rows);
    _next = Int32List(capacity);
  }

  final double width;
  final double height;
  final double radius;

  final Float64List x;
  final Float64List y;
  final Float64List px;
  final Float64List py;

  int count = 0;

  final double _cell;
  final int _cols;
  final int _rows;
  late final Int32List _head;
  late final Int32List _next;

  static const double dt = 1 / 60;
  static const double gravity = 900; // px/s²
  static const int solverIterations = 2;

  /// Adds a body at rest at (bx, by).
  void addBody(double bx, double by) {
    x[count] = bx;
    y[count] = by;
    px[count] = bx;
    py[count] = by;
    count++;
  }

  /// Advances the simulation by one fixed [dt] step.
  void step() {
    final n = count;
    const g = gravity * dt * dt;
    const damping = 0.998;

    // Verlet integration.
    for (int i = 0; i < n; i++) {
      final cx = x[i], cy = y[i];
      final vx = (cx - px[i]) * damping;
      final vy = (cy - py[i]) * damping;
      px[i] = cx;
      py[i] = cy;
      x[i] = cx + vx;
      y[i] = cy + vy + g;
    }

    final r2 = radius * 2;
    final minDist2 = r2 * r2;

    for (int iter = 0; iter < solverIterations; iter++) {
      // Rebuild the spatial hash.
      _head.fillRange(0, _head.length, -1);
      for (int i = 0; i < n; i++) {
        int cx = x[i] ~/ _cell;
        int cy = y[i] ~/ _cell;
        if (cx < 0) {
          cx = 0;
        } else if (cx >= _cols) {
          cx = _cols - 1;
        }
        if (cy < 0) {
          cy = 0;
        } else if (cy >= _rows) {
          cy = _rows - 1;
        }
        final cellIdx = cy * _cols + cx;
        _next[i] = _head[cellIdx];
        _head[cellIdx] = i;
      }

      // Resolve collisions against own + neighbor cells.
      for (int i = 0; i < n; i++) {
        int cx = x[i] ~/ _cell;
        int cy = y[i] ~/ _cell;
        if (cx < 0) {
          cx = 0;
        } else if (cx >= _cols) {
          cx = _cols - 1;
        }
        if (cy < 0) {
          cy = 0;
        } else if (cy >= _rows) {
          cy = _rows - 1;
        }
        for (int oy = -1; oy <= 1; oy++) {
          final ny = cy + oy;
          if (ny < 0 || ny >= _rows) continue;
          for (int ox = -1; ox <= 1; ox++) {
            final nx = cx + ox;
            if (nx < 0 || nx >= _cols) continue;
            int j = _head[ny * _cols + nx];
            while (j >= 0) {
              if (j > i) {
                final dx = x[j] - x[i];
                final dy = y[j] - y[i];
                final d2 = dx * dx + dy * dy;
                if (d2 < minDist2 && d2 > 1e-12) {
                  // Push the pair apart, half each.
                  final d = _sqrt(d2);
                  final overlap = 0.5 * (r2 - d) / d;
                  final mx = dx * overlap;
                  final my = dy * overlap;
                  x[i] -= mx;
                  y[i] -= my;
                  x[j] += mx;
                  y[j] += my;
                }
              }
              j = _next[j];
            }
          }
        }
      }

      // Wall constraints.
      final maxX = width - radius, maxY = height - radius;
      for (int i = 0; i < n; i++) {
        if (x[i] < radius) {
          x[i] = radius;
        } else if (x[i] > maxX) {
          x[i] = maxX;
        }
        if (y[i] < radius) {
          y[i] = radius;
        } else if (y[i] > maxY) {
          y[i] = maxY;
        }
      }
    }
  }

  static double _sqrt(double v) => math.sqrt(v);
}
