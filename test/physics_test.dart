import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:chip8_bench/physics.dart';

void main() {
  test('addBody stores position and increments count', () {
    final w = PhysicsWorld(800, 450, 16);
    w.addBody(100, 50);
    expect(w.count, 1);
    expect(w.x[0], 100);
    expect(w.y[0], 50);
  });

  test('a free body accelerates downward under gravity', () {
    final w = PhysicsWorld(800, 450, 16);
    w.addBody(400, 50);
    final y0 = w.y[0];
    w.step();
    final y1 = w.y[0];
    w.step();
    final y2 = w.y[0];
    expect(y1, greaterThan(y0));
    expect(y2 - y1, greaterThan(y1 - y0), reason: 'velocity must grow');
  });

  test('floor constraint keeps bodies above the bottom edge', () {
    final w = PhysicsWorld(800, 450, 16);
    w.addBody(400, 449);
    for (int i = 0; i < 10; i++) {
      w.step();
    }
    expect(w.y[0], lessThanOrEqualTo(450 - w.radius + 1e-9));
  });

  test('side walls clamp bodies inside', () {
    final w = PhysicsWorld(800, 450, 16);
    w.addBody(1, 100); // partially outside the left wall
    w.step();
    expect(w.x[0], greaterThanOrEqualTo(w.radius - 1e-9));
  });

  test('two overlapping bodies are pushed apart', () {
    final w = PhysicsWorld(800, 450, 16);
    w.addBody(400, 100);
    w.addBody(402, 100); // overlap: distance 2 < 2r = 6
    w.step();
    final dx = w.x[1] - w.x[0], dy = w.y[1] - w.y[0];
    final dist = math.sqrt(dx * dx + dy * dy);
    expect(dist, greaterThan(2 * w.radius * 0.9),
        reason: 'solver must separate the pair');
  });

  test('pair straddling a grid cell boundary is still resolved', () {
    final w = PhysicsWorld(800, 450, 16);
    // Cell size is 2r = 6; boundary at x=6. Place the pair across it.
    w.addBody(5.0, 100);
    w.addBody(7.0, 100);
    w.step();
    final dx = w.x[1] - w.x[0], dy = w.y[1] - w.y[0];
    final dist = math.sqrt(dx * dx + dy * dy);
    expect(dist, greaterThan(2 * w.radius * 0.9));
  });

  test('simulation is deterministic', () {
    PhysicsWorld build() {
      final w = PhysicsWorld(800, 450, 128);
      for (int i = 0; i < 100; i++) {
        w.addBody(40.0 + (i % 20) * 7.1, 20.0 + (i ~/ 20) * 7.3);
      }
      return w;
    }

    final a = build();
    final b = build();
    for (int i = 0; i < 60; i++) {
      a.step();
      b.step();
    }
    for (int i = 0; i < a.count; i++) {
      expect(a.x[i], b.x[i]);
      expect(a.y[i], b.y[i]);
    }
  });

  test('does not explode: bodies stay finite and inside bounds', () {
    final w = PhysicsWorld(800, 450, 256);
    for (int i = 0; i < 200; i++) {
      w.addBody(30.0 + (i % 25) * 6.5, 20.0 + (i ~/ 25) * 6.7);
    }
    for (int i = 0; i < 180; i++) {
      w.step();
    }
    for (int i = 0; i < w.count; i++) {
      expect(w.x[i].isFinite && w.y[i].isFinite, isTrue);
      expect(w.x[i], inInclusiveRange(w.radius - 1e-6, 800 - w.radius + 1e-6));
      expect(w.y[i], lessThanOrEqualTo(450 - w.radius + 1e-6));
    }
  });
}
