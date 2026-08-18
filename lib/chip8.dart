import 'dart:typed_data';

/// CHIP-8 interpreter core. Pure Dart, typed-data only, no allocations in the
/// hot path — the whole point is benchmarking dart2js vs dart2wasm codegen.
class Chip8 {
  static const int screenWidth = 64;
  static const int screenHeight = 32;

  final Uint8List memory = Uint8List(4096);
  final Uint8List v = Uint8List(16);
  final Uint16List stack = Uint16List(16);
  final Uint8List framebuffer = Uint8List(screenWidth * screenHeight);
  final Uint8List keys = Uint8List(16);

  int i = 0;
  int pc = 0x200;
  int sp = 0;
  int delayTimer = 0;
  int soundTimer = 0;

  // xorshift32 state — deterministic RNG, no object allocation per call.
  int _rng;

  Chip8({int seed = 0x2A5F1D3B}) : _rng = seed == 0 ? 1 : seed {
    _loadFont();
  }

  static const List<int> _font = [
    0xF0, 0x90, 0x90, 0x90, 0xF0, // 0
    0x20, 0x60, 0x20, 0x20, 0x70, // 1
    0xF0, 0x10, 0xF0, 0x80, 0xF0, // 2
    0xF0, 0x10, 0xF0, 0x10, 0xF0, // 3
    0x90, 0x90, 0xF0, 0x10, 0x10, // 4
    0xF0, 0x80, 0xF0, 0x10, 0xF0, // 5
    0xF0, 0x80, 0xF0, 0x90, 0xF0, // 6
    0xF0, 0x10, 0x20, 0x40, 0x40, // 7
    0xF0, 0x90, 0xF0, 0x90, 0xF0, // 8
    0xF0, 0x90, 0xF0, 0x10, 0xF0, // 9
    0xF0, 0x90, 0xF0, 0x90, 0x90, // A
    0xE0, 0x90, 0xE0, 0x90, 0xE0, // B
    0xF0, 0x80, 0x80, 0x80, 0xF0, // C
    0xE0, 0x90, 0x90, 0x90, 0xE0, // D
    0xF0, 0x80, 0xF0, 0x80, 0xF0, // E
    0xF0, 0x80, 0xF0, 0x80, 0x80, // F
  ];

  void _loadFont() {
    for (int k = 0; k < _font.length; k++) {
      memory[0x50 + k] = _font[k];
    }
  }

  void loadRom(List<int> bytes) {
    for (int k = 0; k < bytes.length; k++) {
      memory[0x200 + k] = bytes[k];
    }
  }

  /// Execute one instruction.
  void step() {
    final op = (memory[pc] << 8) | memory[pc + 1];
    pc = (pc + 2) & 0xFFF;
    final x = (op >> 8) & 0xF;
    final y = (op >> 4) & 0xF;
    final kk = op & 0xFF;
    final nnn = op & 0xFFF;

    switch (op >> 12) {
      case 0x0:
        if (op == 0x00E0) {
          framebuffer.fillRange(0, framebuffer.length, 0);
        } else if (op == 0x00EE) {
          sp--;
          pc = stack[sp];
        }
        break;
      case 0x1:
        pc = nnn;
        break;
      case 0x2:
        stack[sp] = pc;
        sp++;
        pc = nnn;
        break;
      case 0x3:
        if (v[x] == kk) pc = (pc + 2) & 0xFFF;
        break;
      case 0x4:
        if (v[x] != kk) pc = (pc + 2) & 0xFFF;
        break;
      case 0x5:
        if (v[x] == v[y]) pc = (pc + 2) & 0xFFF;
        break;
      case 0x6:
        v[x] = kk;
        break;
      case 0x7:
        v[x] = (v[x] + kk) & 0xFF;
        break;
      case 0x8:
        switch (op & 0xF) {
          case 0x0:
            v[x] = v[y];
            break;
          case 0x1:
            v[x] |= v[y];
            break;
          case 0x2:
            v[x] &= v[y];
            break;
          case 0x3:
            v[x] ^= v[y];
            break;
          case 0x4:
            final sum = v[x] + v[y];
            v[x] = sum & 0xFF;
            v[0xF] = sum > 0xFF ? 1 : 0;
            break;
          case 0x5:
            final noBorrow = v[x] >= v[y] ? 1 : 0;
            v[x] = (v[x] - v[y]) & 0xFF;
            v[0xF] = noBorrow;
            break;
          case 0x6:
            final lsb = v[x] & 1;
            v[x] >>= 1;
            v[0xF] = lsb;
            break;
          case 0x7:
            final noBorrow = v[y] >= v[x] ? 1 : 0;
            v[x] = (v[y] - v[x]) & 0xFF;
            v[0xF] = noBorrow;
            break;
          case 0xE:
            final msb = (v[x] >> 7) & 1;
            v[x] = (v[x] << 1) & 0xFF;
            v[0xF] = msb;
            break;
        }
        break;
      case 0x9:
        if (v[x] != v[y]) pc = (pc + 2) & 0xFFF;
        break;
      case 0xA:
        i = nnn;
        break;
      case 0xB:
        pc = (nnn + v[0]) & 0xFFF;
        break;
      case 0xC:
        // xorshift32
        int r = _rng;
        r ^= (r << 13) & 0xFFFFFFFF;
        r ^= r >> 17;
        r ^= (r << 5) & 0xFFFFFFFF;
        _rng = r;
        v[x] = r & kk;
        break;
      case 0xD:
        final px = v[x] % screenWidth;
        final py = v[y] % screenHeight;
        final n = op & 0xF;
        int collided = 0;
        for (int row = 0; row < n; row++) {
          final sy = py + row;
          if (sy >= screenHeight) break;
          final sprite = memory[(i + row) & 0xFFF];
          final base = sy * screenWidth;
          for (int bit = 0; bit < 8; bit++) {
            if (sprite & (0x80 >> bit) == 0) continue;
            final sx = px + bit;
            if (sx >= screenWidth) break;
            final idx = base + sx;
            if (framebuffer[idx] == 1) collided = 1;
            framebuffer[idx] ^= 1;
          }
        }
        v[0xF] = collided;
        break;
      case 0xE:
        if (kk == 0x9E) {
          if (keys[v[x] & 0xF] != 0) pc = (pc + 2) & 0xFFF;
        } else if (kk == 0xA1) {
          if (keys[v[x] & 0xF] == 0) pc = (pc + 2) & 0xFFF;
        }
        break;
      case 0xF:
        switch (kk) {
          case 0x07:
            v[x] = delayTimer;
            break;
          case 0x0A:
            // Wait for key: rewind pc until a key is down.
            int found = -1;
            for (int k = 0; k < 16; k++) {
              if (keys[k] != 0) {
                found = k;
                break;
              }
            }
            if (found >= 0) {
              v[x] = found;
            } else {
              pc = (pc - 2) & 0xFFF;
            }
            break;
          case 0x15:
            delayTimer = v[x];
            break;
          case 0x18:
            soundTimer = v[x];
            break;
          case 0x1E:
            i = (i + v[x]) & 0xFFF;
            break;
          case 0x29:
            i = 0x50 + (v[x] & 0xF) * 5;
            break;
          case 0x33:
            final val = v[x];
            memory[i] = val ~/ 100;
            memory[(i + 1) & 0xFFF] = (val ~/ 10) % 10;
            memory[(i + 2) & 0xFFF] = val % 10;
            break;
          case 0x55:
            for (int k = 0; k <= x; k++) {
              memory[(i + k) & 0xFFF] = v[k];
            }
            break;
          case 0x65:
            for (int k = 0; k <= x; k++) {
              v[k] = memory[(i + k) & 0xFFF];
            }
            break;
        }
        break;
    }
  }

  /// Execute [cycles] instructions.
  void run(int cycles) {
    for (int k = 0; k < cycles; k++) {
      step();
    }
  }

  /// 60 Hz timer tick.
  void tickTimers() {
    if (delayTimer > 0) delayTimer--;
    if (soundTimer > 0) soundTimer--;
  }
}
