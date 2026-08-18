import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:chip8_bench/raytracer.dart';

void main() {
  group('intersectSphere', () {
    test('ray aimed at sphere center hits at distance minus radius', () {
      // Ray from origin along +z; unit sphere centered at z=5.
      final t = RayTracer.intersectSphere(0, 0, 0, 0, 0, 1, 0, 0, 5, 1);
      expect(t, closeTo(4.0, 1e-9));
    });

    test('ray pointing away from sphere misses', () {
      final t = RayTracer.intersectSphere(0, 0, 0, 0, 0, -1, 0, 0, 5, 1);
      expect(t, -1);
    });

    test('ray offset beyond radius misses', () {
      final t = RayTracer.intersectSphere(0, 2, 0, 0, 0, 1, 0, 0, 5, 1);
      expect(t, -1);
    });

    test('grazing ray at exactly one radius offset hits tangentially', () {
      final t = RayTracer.intersectSphere(0, 1, 0, 0, 0, 1, 0, 0, 5, 1);
      expect(t, closeTo(5.0, 1e-6));
    });

    test('origin inside sphere returns the exit distance', () {
      final t = RayTracer.intersectSphere(0, 0, 5, 0, 0, 1, 0, 0, 5, 1);
      expect(t, closeTo(1.0, 1e-9));
    });
  });

  group('render', () {
    test('fills the whole RGBA buffer with opaque pixels', () {
      final rt = RayTracer(64, 36);
      rt.render(0);
      for (int i = 3; i < rt.pixels.length; i += 4) {
        expect(rt.pixels[i], 255, reason: 'alpha at $i must be opaque');
      }
    });

    test('is deterministic for the same time value', () {
      final a = RayTracer(64, 36)..render(1.5);
      final b = RayTracer(64, 36)..render(1.5);
      expect(a.pixels, b.pixels);
    });

    test('produces different frames for different time values', () {
      final a = RayTracer(64, 36)..render(0);
      final b = RayTracer(64, 36)..render(2.0);
      expect(a.pixels, isNot(equals(b.pixels)));
    });

    test('image is not a flat color (scene actually shades)', () {
      final rt = RayTracer(64, 36);
      rt.render(0);
      final distinct = <int>{};
      for (int i = 0; i < rt.pixels.length; i += 4) {
        distinct.add((rt.pixels[i] << 16) | (rt.pixels[i + 1] << 8) | rt.pixels[i + 2]);
      }
      expect(distinct.length, greaterThan(20));
    });

    test('top rows are sky (blueish: b >= r) and bottom rows hit the ground', () {
      final rt = RayTracer(64, 36);
      rt.render(0);
      // Top-left corner pixel: sky gradient.
      expect(rt.pixels[2], greaterThanOrEqualTo(rt.pixels[0]),
          reason: 'sky should have blue >= red');
      // Bottom center: ground plane checker — dark or light, but lit.
      final bottom = ((36 - 1) * 64 + 32) * 4;
      final lum = rt.pixels[bottom] + rt.pixels[bottom + 1] + rt.pixels[bottom + 2];
      expect(lum, greaterThan(0));
    });

    test('normalization sanity: diagonal direction has unit length', () {
      // Guards the camera ray setup indirectly: a sphere placed along the
      // diagonal at distance d must be hit at ~d - r.
      final s = 5 / math.sqrt(3);
      final inv = 1 / math.sqrt(3);
      final t = RayTracer.intersectSphere(0, 0, 0, inv, inv, inv, s, s, s, 1);
      expect(t, closeTo(5.0 - 1.0, 1e-6));
    });
  });
}
