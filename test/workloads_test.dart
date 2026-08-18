import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:chip8_bench/gc_bench.dart';
import 'package:chip8_bench/json_bench.dart';

void main() {
  group('json_bench', () {
    test('buildJson produces a valid JSON array of the requested size', () {
      final data = jsonDecode(buildJson(3)) as List<dynamic>;
      expect(data.length, 3);
      final first = data[0] as Map<String, dynamic>;
      expect(first['id'], 0);
      expect(first['email'], 'user0@example.com');
      expect(first['tags'], isA<List<dynamic>>());
      expect((first['address'] as Map<String, dynamic>)['zip'], '10000');
    });

    test('buildJson is deterministic', () {
      expect(buildJson(20), buildJson(20));
    });

    test('parseChecksum matches the hand-computed value for one item', () {
      // Item 0: id 0 + "user_0_0"(8) + "user0@example.com"(17) + active(1)
      //         + score 0 + tags 5+4+2 + city "city0"(5) + zip "10000"(5) = 47
      expect(parseChecksum(buildJson(1)), 47);
    });

    test('parseChecksum is deterministic across calls', () {
      final json = buildJson(50);
      expect(parseChecksum(json), parseChecksum(json));
    });
  });

  group('gc_bench', () {
    test('churn(0) is zero', () {
      expect(churn(0), 0);
    });

    test('churn matches an independently computed checksum', () {
      // Nodes: sum of (i*31)&0x7FFF for i<100 (no wrap: max 3069).
      int nodes = 0;
      for (int i = 0; i < 100; i++) {
        nodes += i * 31;
      }
      // One chunk of 100 boxed values (c*100+i)^0x55.
      int lists = 0;
      for (int i = 0; i < 100; i++) {
        lists += i ^ 0x55;
      }
      expect(churn(100), nodes + lists);
    });

    test('churn is deterministic', () {
      expect(churn(5000), churn(5000));
    });
  });
}
