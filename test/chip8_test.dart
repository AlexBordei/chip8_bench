import 'package:flutter_test/flutter_test.dart';
import 'package:chip8_bench/chip8.dart';

Chip8 boot(List<int> rom, {int seed = 0x2A5F1D3B}) {
  final c = Chip8(seed: seed);
  c.loadRom(rom);
  return c;
}

void main() {
  test('6xkk loads immediate into Vx and advances pc', () {
    final c = boot([0x6A, 0x42]);
    c.step();
    expect(c.v[0xA], 0x42);
    expect(c.pc, 0x202);
  });

  test('7xkk adds immediate with 8-bit wrap and does not touch VF', () {
    final c = boot([0x60, 0xFF, 0x70, 0x01]);
    c.v[0xF] = 0x55;
    c.step();
    c.step();
    expect(c.v[0], 0x00);
    expect(c.v[0xF], 0x55);
  });

  test('8xy4 add sets VF=1 on carry and truncates result', () {
    final c = boot([0x80, 0x14]);
    c.v[0] = 0xC8;
    c.v[1] = 0x64;
    c.step();
    expect(c.v[0], (0xC8 + 0x64) & 0xFF);
    expect(c.v[0xF], 1);
  });

  test('8xy4 add sets VF=0 without carry', () {
    final c = boot([0x80, 0x14]);
    c.v[0] = 2;
    c.v[1] = 3;
    c.v[0xF] = 1;
    c.step();
    expect(c.v[0], 5);
    expect(c.v[0xF], 0);
  });

  test('8xy5 sub sets VF=1 when no borrow', () {
    final c = boot([0x80, 0x15]);
    c.v[0] = 10;
    c.v[1] = 3;
    c.step();
    expect(c.v[0], 7);
    expect(c.v[0xF], 1);
  });

  test('8xy5 sub sets VF=0 on borrow and wraps', () {
    final c = boot([0x80, 0x15]);
    c.v[0] = 3;
    c.v[1] = 10;
    c.step();
    expect(c.v[0], (3 - 10) & 0xFF);
    expect(c.v[0xF], 0);
  });

  test('8xy3 xors registers', () {
    final c = boot([0x80, 0x13]);
    c.v[0] = 0xF0;
    c.v[1] = 0x0F;
    c.step();
    expect(c.v[0], 0xFF);
  });

  test('8xy6 shifts right and stores LSB in VF', () {
    final c = boot([0x80, 0x06]);
    c.v[0] = 0x05;
    c.step();
    expect(c.v[0], 0x02);
    expect(c.v[0xF], 1);
  });

  test('1nnn jumps', () {
    final c = boot([0x12, 0x34]);
    c.step();
    expect(c.pc, 0x234);
  });

  test('2nnn/00EE call and return round-trip', () {
    // 0x200: CALL 0x204; 0x202: NOP-ish target after return; 0x204: RET
    final c = boot([0x22, 0x04, 0x60, 0x00, 0x00, 0xEE]);
    c.step();
    expect(c.pc, 0x204);
    expect(c.sp, 1);
    c.step();
    expect(c.pc, 0x202);
    expect(c.sp, 0);
  });

  test('3xkk skips next instruction when equal', () {
    final c = boot([0x30, 0x07]);
    c.v[0] = 0x07;
    c.step();
    expect(c.pc, 0x204);
  });

  test('3xkk does not skip when not equal', () {
    final c = boot([0x30, 0x07]);
    c.v[0] = 0x08;
    c.step();
    expect(c.pc, 0x202);
  });

  test('Annn loads I', () {
    final c = boot([0xA1, 0x23]);
    c.step();
    expect(c.i, 0x123);
  });

  test('Dxyn draws sprite into framebuffer, VF=0 without collision', () {
    // I=0x300, sprite 0xFF (one row of 8 pixels), draw at (0,0)
    final c = boot([0xA3, 0x00, 0xD0, 0x11]);
    c.memory[0x300] = 0xFF;
    c.v[0] = 0;
    c.step();
    c.step();
    for (int x = 0; x < 8; x++) {
      expect(c.framebuffer[x], 1, reason: 'pixel $x should be set');
    }
    expect(c.v[0xF], 0);
  });

  test('Dxyn XOR-erases on redraw and sets VF=1 on collision', () {
    final c = boot([0xA3, 0x00, 0xD0, 0x11, 0xD0, 0x11]);
    c.memory[0x300] = 0xFF;
    c.step();
    c.step();
    c.step();
    for (int x = 0; x < 8; x++) {
      expect(c.framebuffer[x], 0, reason: 'pixel $x should be erased');
    }
    expect(c.v[0xF], 1);
  });

  test('Dxyn wraps coordinates modulo screen size', () {
    final c = boot([0xA3, 0x00, 0xD0, 0x11]);
    c.memory[0x300] = 0x80; // single leftmost pixel
    c.v[0] = 64 + 2; // x wraps to 2
    c.v[1] = 32 + 2; // y wraps to 2
    c.step();
    c.step();
    expect(c.framebuffer[2 * Chip8.screenWidth + 2], 1);
  });

  test('00E0 clears framebuffer', () {
    final c = boot([0x00, 0xE0]);
    c.framebuffer.fillRange(0, c.framebuffer.length, 1);
    c.step();
    expect(c.framebuffer.every((p) => p == 0), isTrue);
  });

  test('Fx33 stores BCD of Vx at I', () {
    final c = boot([0xF0, 0x33]);
    c.v[0] = 254;
    c.i = 0x400;
    c.step();
    expect(c.memory[0x400], 2);
    expect(c.memory[0x401], 5);
    expect(c.memory[0x402], 4);
  });

  test('Fx55/Fx65 store and load V0..Vx', () {
    final c = boot([0xF2, 0x55, 0xF2, 0x65]);
    c.v[0] = 11;
    c.v[1] = 22;
    c.v[2] = 33;
    c.i = 0x500;
    c.step();
    expect(c.memory[0x500], 11);
    expect(c.memory[0x501], 22);
    expect(c.memory[0x502], 33);
    c.v.fillRange(0, 3, 0);
    c.i = 0x500;
    c.step();
    expect(c.v[0], 11);
    expect(c.v[1], 22);
    expect(c.v[2], 33);
  });

  test('Cxkk produces masked random value, deterministic per seed', () {
    final c1 = boot([0xC0, 0x0F], seed: 123);
    final c2 = boot([0xC0, 0x0F], seed: 123);
    c1.step();
    c2.step();
    expect(c1.v[0] & ~0x0F, 0, reason: 'value must be masked by kk');
    expect(c1.v[0], c2.v[0], reason: 'same seed must give same value');
  });

  test('Ex9E skips when key in Vx is pressed', () {
    final c = boot([0xE0, 0x9E]);
    c.v[0] = 0x4;
    c.keys[0x4] = 1;
    c.step();
    expect(c.pc, 0x204);
  });

  test('Ex9E does not skip when key is not pressed', () {
    final c = boot([0xE0, 0x9E]);
    c.v[0] = 0x4;
    c.step();
    expect(c.pc, 0x202);
  });

  test('ExA1 skips when key in Vx is NOT pressed', () {
    final c = boot([0xE0, 0xA1]);
    c.v[0] = 0x4;
    c.step();
    expect(c.pc, 0x204);
  });

  test('Fx15/Fx07 set and read the delay timer, tickTimers decrements', () {
    final c = boot([0xF0, 0x15, 0xF1, 0x07]);
    c.v[0] = 3;
    c.step();
    expect(c.delayTimer, 3);
    c.tickTimers();
    c.step();
    expect(c.v[1], 2);
  });

  test('Fx1E adds Vx to I', () {
    final c = boot([0xF0, 0x1E]);
    c.i = 0x100;
    c.v[0] = 0x20;
    c.step();
    expect(c.i, 0x120);
  });
}
