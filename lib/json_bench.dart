/// String/JSON workload — benchmark #4 for dart2wasm vs dart2js.
///
/// Unlike the other workloads (typed arrays, scalar math), this one exercises
/// what real apps spend time on: string building, `jsonDecode`, map/list
/// traversal — the paths where dart2wasm's string representation historically
/// pays an interop tax against JS engines' native strings.
library;

import 'dart:convert';

/// Builds a deterministic JSON document: an array of [items] objects with
/// strings, numbers, bools and a nested list.
String buildJson(int items) {
  final sb = StringBuffer('[');
  for (int i = 0; i < items; i++) {
    if (i > 0) sb.write(',');
    sb.write('{"id":$i,'
        '"name":"user_${i}_${(i * 2654435761) & 0xFFFF}",'
        '"email":"user$i@example.com",'
        '"active":${i.isEven},'
        '"score":${(i * 37 % 1000) / 10},'
        '"tags":["alpha","tag$i","x${i % 7}"],'
        '"address":{"city":"city${i % 50}","zip":"${10000 + i}"}}');
  }
  sb.write(']');
  return sb.toString();
}

/// Parses [json] and walks the whole structure, folding field values into a
/// checksum. The checksum both prevents dead-code elimination and pins the
/// parse as correct.
int parseChecksum(String json) {
  final data = jsonDecode(json) as List<dynamic>;
  int sum = 0;
  for (final item in data) {
    final map = item as Map<String, dynamic>;
    sum += map['id'] as int;
    sum += (map['name'] as String).length;
    sum += (map['email'] as String).length;
    if (map['active'] as bool) sum += 1;
    sum += ((map['score'] as num) * 10).round();
    for (final tag in map['tags'] as List<dynamic>) {
      sum += (tag as String).length;
    }
    final addr = map['address'] as Map<String, dynamic>;
    sum += (addr['city'] as String).length + (addr['zip'] as String).length;
  }
  return sum;
}
