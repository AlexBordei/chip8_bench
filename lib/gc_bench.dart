/// Allocation/GC-pressure workload — benchmark #5 for dart2wasm vs dart2js.
///
/// The deliberate opposite of the zero-allocation discipline used elsewhere:
/// each call allocates thousands of short-lived small objects (linked nodes,
/// growable lists, boxed values) and lets them die — measuring WasmGC against
/// V8's generational GC on the churn pattern real apps produce.
library;

class _Node {
  _Node(this.value, this.next);

  final int value;
  final _Node? next;
}

/// Allocates a linked list of [n] nodes plus per-chunk growable lists, then
/// traverses everything and returns a deterministic checksum. All garbage is
/// dead when the call returns.
int churn(int n) {
  _Node? head;
  for (int i = 0; i < n; i++) {
    head = _Node((i * 31) & 0x7FFF, head);
  }

  // Growable lists of boxed values, rebuilt in chunks.
  int listSum = 0;
  const chunk = 100;
  for (int c = 0; c < n ~/ chunk; c++) {
    final list = <int>[];
    for (int i = 0; i < chunk; i++) {
      list.add((c * chunk + i) ^ 0x55);
    }
    for (final v in list) {
      listSum += v;
    }
  }

  int nodeSum = 0;
  _Node? cur = head;
  while (cur != null) {
    nodeSum += cur.value;
    cur = cur.next;
  }
  return nodeSum + listSum;
}
