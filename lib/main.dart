import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'chip8.dart';
import 'gc_bench.dart';
import 'json_bench.dart';
import 'physics.dart';
import 'pong_rom.dart';
import 'raytracer.dart';

// Set at compile time by dart2wasm; false under dart2js.
const bool kIsWasm = bool.fromEnvironment('dart.tool.dart2wasm');

/// Synthetic benchmark ROM: draw + ALU + RNG + BCD + memory store + branches,
/// looping forever. Deterministic apart from Cxkk (seeded xorshift).
const List<int> benchRom = [
  0x00, 0xE0, // 0x200 CLS
  0x60, 0x00, // 0x202 V0 = 0 (x)
  0x61, 0x00, // 0x204 V1 = 0 (y)
  0x62, 0x07, // 0x206 V2 = 7
  0x63, 0xB2, // 0x208 V3 = 0xB2
  // loop:
  0xA3, 0x00, // 0x20A I = 0x300 (sprite)
  0xD0, 0x15, // 0x20C DRW V0,V1,5
  0x70, 0x03, // 0x20E V0 += 3
  0x71, 0x05, // 0x210 V1 += 5
  0x82, 0x34, // 0x212 V2 += V3 (carry)
  0x83, 0x23, // 0x214 V3 ^= V2
  0xC4, 0x1F, // 0x216 V4 = rnd & 0x1F
  0x84, 0x06, // 0x218 V4 >>= 1
  0xA4, 0x00, // 0x21A I = 0x400
  0xF2, 0x33, // 0x21C BCD V2
  0xF4, 0x55, // 0x21E store V0..V4
  0x32, 0x00, // 0x220 SE V2, 0
  0x12, 0x0A, // 0x222 JP loop
  0x12, 0x0A, // 0x224 JP loop
];

void main() => runApp(const BenchApp());

final String _jsonDoc = buildJson(500);
int _jsonOp() => parseChecksum(_jsonDoc);
int _gcOp() => churn(20000);

class BenchApp extends StatelessWidget {
  const BenchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Home(),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String mode = switch (Uri.base.queryParameters['mode']) {
    'pong' => 'pong',
    'ray' => 'ray',
    'phys' => 'phys',
    'json' => 'json',
    'gc' => 'gc',
    _ => 'bench',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101418),
      body: Column(
        children: [
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _modeButton('Benchmark', mode == 'bench', () => setState(() => mode = 'bench')),
              const SizedBox(width: 12),
              _modeButton('Ray', mode == 'ray', () => setState(() => mode = 'ray')),
              const SizedBox(width: 12),
              _modeButton('Physics', mode == 'phys', () => setState(() => mode = 'phys')),
              const SizedBox(width: 12),
              _modeButton('JSON', mode == 'json', () => setState(() => mode = 'json')),
              const SizedBox(width: 12),
              _modeButton('GC', mode == 'gc', () => setState(() => mode = 'gc')),
              const SizedBox(width: 12),
              _modeButton('Pong', mode == 'pong', () => setState(() => mode = 'pong')),
            ],
          ),
          Expanded(
            child: switch (mode) {
              'pong' => const GameScreen(),
              'ray' => const RayScreen(),
              'phys' => const PhysScreen(),
              'json' => OpBenchScreen(
                  title: 'JSON PARSE (500 items, ~86KB)',
                  benchKey: 'json',
                  op: _jsonOp),
              'gc' => OpBenchScreen(
                  title: 'GC CHURN (20k nodes + lists)',
                  benchKey: 'gc',
                  op: _gcOp),
              _ => const BenchScreen(),
            },
          ),
        ],
      ),
    );
  }

  Widget _modeButton(String label, bool active, VoidCallback onTap) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: active ? Colors.greenAccent : Colors.white54,
      ),
      child: Text(label),
    );
  }
}

class BenchScreen extends StatefulWidget {
  const BenchScreen({super.key});

  @override
  State<BenchScreen> createState() => _BenchScreenState();
}

class _BenchScreenState extends State<BenchScreen>
    with SingleTickerProviderStateMixin {
  static const int _chunk = 10000; // instructions per inner batch
  static const int _budgetUs = 8000; // ~8ms of compute per frame

  late final Chip8 chip;
  late final Ticker _ticker;
  final Stopwatch _frameWatch = Stopwatch();
  final Stopwatch _reportWatch = Stopwatch()..start();

  int _cyclesSinceReport = 0;
  int _computeUsSinceReport = 0;
  double _cps = 0;
  final List<double> _samples = [];

  @override
  void initState() {
    super.initState();
    chip = Chip8();
    chip.loadRom(benchRom);
    // 5-row sprite at 0x300.
    const sprite = [0x3C, 0x7E, 0xFF, 0x7E, 0x3C];
    for (int k = 0; k < sprite.length; k++) {
      chip.memory[0x300 + k] = sprite[k];
    }
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration _) {
    _frameWatch
      ..reset()
      ..start();
    int done = 0;
    while (_frameWatch.elapsedMicroseconds < _budgetUs) {
      chip.run(_chunk);
      done += _chunk;
    }
    _cyclesSinceReport += done;
    _computeUsSinceReport += _frameWatch.elapsedMicroseconds;

    if (_reportWatch.elapsedMilliseconds >= 1000) {
      // Cycles per second of pure compute time — immune to rAF throttling
      // (occluded windows, headless), measures codegen only.
      final cps = _cyclesSinceReport / (_computeUsSinceReport / 1e6);
      _samples.add(cps);
      final line = 'BENCH mode=${kIsWasm ? 'wasm' : 'js'} '
          'cps=${cps.toStringAsFixed(0)} '
          'avg=${_avg().toStringAsFixed(0)} samples=${_samples.length}';
      // ignore: avoid_print
      print(line);
      // Mirror into document.title so headless harnesses can scrape it.
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(label: line),
      );
      _reportWatch
        ..reset()
        ..start();
      _cyclesSinceReport = 0;
      _computeUsSinceReport = 0;
      setState(() => _cps = cps);
    } else {
      setState(() {});
    }
  }

  double _avg() {
    if (_samples.isEmpty) return 0;
    return _samples.reduce((a, b) => a + b) / _samples.length;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mcps = _cps / 1e6;
    final avgMcps = _avg() / 1e6;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'CHIP-8 bench — ${kIsWasm ? 'WASM' : 'JS'}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${mcps.toStringAsFixed(1)} M cycles/s   '
          '(avg ${avgMcps.toStringAsFixed(1)}, n=${_samples.length})',
          style: const TextStyle(color: Colors.greenAccent, fontSize: 20),
        ),
        const SizedBox(height: 16),
        Screen(chip: chip),
      ],
    );
  }
}

class RayScreen extends StatefulWidget {
  const RayScreen({super.key});

  @override
  State<RayScreen> createState() => _RayScreenState();
}

class _RayScreenState extends State<RayScreen>
    with SingleTickerProviderStateMixin {
  static const int rtW = 480;
  static const int rtH = 270;

  late final RayTracer rt;
  late final Ticker _ticker;
  final Stopwatch _frameWatch = Stopwatch();
  final Stopwatch _reportWatch = Stopwatch()..start();

  ui.Image? _img;
  bool _decoding = false;
  int _frames = 0;
  int _computeUs = 0;
  double _msf = 0;
  final List<double> _samples = [];

  @override
  void initState() {
    super.initState();
    rt = RayTracer(rtW, rtH);
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration elapsed) {
    final t = elapsed.inMicroseconds / 1e6;
    _frameWatch
      ..reset()
      ..start();
    rt.render(t);
    _frameWatch.stop();
    _computeUs += _frameWatch.elapsedMicroseconds;
    _frames++;

    if (!_decoding) {
      _decoding = true;
      // Copy so the decoder never races the next frame's writes.
      ui.decodeImageFromPixels(
          Uint8List.fromList(rt.pixels), rtW, rtH, ui.PixelFormat.rgba8888,
          (img) {
        _img?.dispose();
        _img = img;
        _decoding = false;
        if (mounted) setState(() {});
      });
    }

    if (_reportWatch.elapsedMilliseconds >= 1000 && _frames > 0) {
      // ms of pure compute per frame — immune to rAF throttling.
      _msf = _computeUs / _frames / 1000;
      _samples.add(_msf);
      final line = 'BENCH mode=${kIsWasm ? 'wasm' : 'js'} bench=ray '
          'msf=${_msf.toStringAsFixed(2)} '
          'avg=${_avg().toStringAsFixed(2)} samples=${_samples.length}';
      // ignore: avoid_print
      print(line);
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(label: line),
      );
      _reportWatch
        ..reset()
        ..start();
      _frames = 0;
      _computeUs = 0;
    }
  }

  double _avg() {
    if (_samples.isEmpty) return 0;
    return _samples.reduce((a, b) => a + b) / _samples.length;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _img?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'RAY TRACER ${rtW}x$rtH — ${kIsWasm ? 'WASM' : 'JS'}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${_msf.toStringAsFixed(1)} ms/frame   '
          '(avg ${_avg().toStringAsFixed(1)}, n=${_samples.length})',
          style: const TextStyle(color: Colors.greenAccent, fontSize: 20),
        ),
        const SizedBox(height: 16),
        AspectRatio(
          aspectRatio: rtW / rtH,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 32),
            decoration:
                BoxDecoration(border: Border.all(color: Colors.white24)),
            child: _img == null
                ? const SizedBox.expand()
                : RawImage(image: _img, fit: BoxFit.contain),
          ),
        ),
      ],
    );
  }
}

class OpBenchScreen extends StatefulWidget {
  const OpBenchScreen(
      {required this.title, required this.benchKey, required this.op, super.key});

  final String title;
  final String benchKey;
  final int Function() op;

  @override
  State<OpBenchScreen> createState() => _OpBenchScreenState();
}

class _OpBenchScreenState extends State<OpBenchScreen>
    with SingleTickerProviderStateMixin {
  static const int _budgetUs = 8000;

  late final Ticker _ticker;
  final Stopwatch _frameWatch = Stopwatch();
  final Stopwatch _reportWatch = Stopwatch()..start();

  int _ops = 0;
  int _computeUs = 0;
  int _check = 0;
  double _msOp = 0;
  final List<double> _samples = [];

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration _) {
    _frameWatch
      ..reset()
      ..start();
    int done = 0;
    while (_frameWatch.elapsedMicroseconds < _budgetUs) {
      _check = widget.op();
      done++;
    }
    _frameWatch.stop();
    _computeUs += _frameWatch.elapsedMicroseconds;
    _ops += done;

    if (_reportWatch.elapsedMilliseconds >= 1000 && _ops > 0) {
      // ms of pure compute per operation — immune to rAF throttling.
      _msOp = _computeUs / _ops / 1000;
      _samples.add(_msOp);
      final line = 'BENCH mode=${kIsWasm ? 'wasm' : 'js'} '
          'bench=${widget.benchKey} msop=${_msOp.toStringAsFixed(3)} '
          'avg=${_avg().toStringAsFixed(3)} samples=${_samples.length}';
      // ignore: avoid_print
      print(line);
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(label: line),
      );
      _reportWatch
        ..reset()
        ..start();
      _ops = 0;
      _computeUs = 0;
      setState(() {});
    }
  }

  double _avg() {
    if (_samples.isEmpty) return 0;
    return _samples.reduce((a, b) => a + b) / _samples.length;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '${widget.title} — ${kIsWasm ? 'WASM' : 'JS'}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${_msOp.toStringAsFixed(2)} ms/op   '
          '(avg ${_avg().toStringAsFixed(2)}, n=${_samples.length})',
          style: const TextStyle(color: Colors.greenAccent, fontSize: 20),
        ),
        const SizedBox(height: 12),
        Text(
          'checksum: $_check',
          style: const TextStyle(color: Colors.white38, fontSize: 13),
        ),
      ],
    );
  }
}

class PhysScreen extends StatefulWidget {
  const PhysScreen({super.key});

  @override
  State<PhysScreen> createState() => _PhysScreenState();
}

class _PhysScreenState extends State<PhysScreen>
    with SingleTickerProviderStateMixin {
  static const int bodies = 6000;
  static const double worldW = 800;
  static const double worldH = 450;

  late final PhysicsWorld world;
  late final Ticker _ticker;
  final Stopwatch _stepWatch = Stopwatch();
  final Stopwatch _reportWatch = Stopwatch()..start();

  // Point buffer for one-call rendering.
  final Float32List _pts = Float32List(bodies * 2);

  int _steps = 0;
  int _computeUs = 0;
  double _mss = 0;
  final List<double> _samples = [];

  @override
  void initState() {
    super.initState();
    world = PhysicsWorld(worldW, worldH, bodies, radius: 2);
    // Deterministic dense grid spawn in the upper half.
    int i = 0;
    outer:
    for (int row = 0; row < 60; row++) {
      for (int col = 0; col < 100; col++) {
        if (i >= bodies) break outer;
        world.addBody(
            12.0 + col * 7.75 + (row.isOdd ? 2.3 : 0.0), 10.0 + row * 6.0);
        i++;
      }
    }
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration _) {
    _stepWatch
      ..reset()
      ..start();
    world.step();
    _stepWatch.stop();
    _computeUs += _stepWatch.elapsedMicroseconds;
    _steps++;

    for (int i = 0; i < world.count; i++) {
      _pts[i * 2] = world.x[i];
      _pts[i * 2 + 1] = world.y[i];
    }

    if (_reportWatch.elapsedMilliseconds >= 1000 && _steps > 0) {
      // ms of pure compute per physics step — immune to rAF throttling.
      _mss = _computeUs / _steps / 1000;
      _samples.add(_mss);
      final line = 'BENCH mode=${kIsWasm ? 'wasm' : 'js'} bench=phys '
          'bodies=$bodies mss=${_mss.toStringAsFixed(2)} '
          'avg=${_avg().toStringAsFixed(2)} samples=${_samples.length}';
      // ignore: avoid_print
      print(line);
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(label: line),
      );
      _reportWatch
        ..reset()
        ..start();
      _steps = 0;
      _computeUs = 0;
    }
    setState(() {});
  }

  double _avg() {
    if (_samples.isEmpty) return 0;
    return _samples.reduce((a, b) => a + b) / _samples.length;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'PHYSICS $bodies bodies — ${kIsWasm ? 'WASM' : 'JS'}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${_mss.toStringAsFixed(2)} ms/step   '
          '(avg ${_avg().toStringAsFixed(2)}, n=${_samples.length})',
          style: const TextStyle(color: Colors.greenAccent, fontSize: 20),
        ),
        const SizedBox(height: 16),
        AspectRatio(
          aspectRatio: worldW / worldH,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 32),
            decoration:
                BoxDecoration(border: Border.all(color: Colors.white24)),
            child: CustomPaint(
              painter: PointsPainter(_pts, world.count, worldW, worldH,
                  world.radius),
              size: Size.infinite,
            ),
          ),
        ),
      ],
    );
  }
}

class PointsPainter extends CustomPainter {
  PointsPainter(this.pts, this.count, this.worldW, this.worldH, this.radius);

  final Float32List pts;
  final int count;
  final double worldW;
  final double worldH;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / worldW;
    canvas.save();
    canvas.scale(scale, size.height / worldH);
    final paint = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = radius * 2
      ..strokeCap = StrokeCap.round;
    canvas.drawRawPoints(ui.PointMode.points, pts, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PointsPainter oldDelegate) => true;
}

class GameScreen extends StatefulWidget {
  const GameScreen({super.key});

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen>
    with SingleTickerProviderStateMixin {
  // Classic pacing: ~10 instructions per 60 Hz frame ≈ 600 ips.
  static const int _instructionsPerFrame = 10;

  static final Map<LogicalKeyboardKey, int> _keymap = {
    LogicalKeyboardKey.digit1: 0x1,
    LogicalKeyboardKey.digit2: 0x2,
    LogicalKeyboardKey.digit3: 0x3,
    LogicalKeyboardKey.digit4: 0xC,
    LogicalKeyboardKey.keyQ: 0x4,
    LogicalKeyboardKey.keyW: 0x5,
    LogicalKeyboardKey.keyE: 0x6,
    LogicalKeyboardKey.keyR: 0xD,
    LogicalKeyboardKey.keyA: 0x7,
    LogicalKeyboardKey.keyS: 0x8,
    LogicalKeyboardKey.keyD: 0x9,
    LogicalKeyboardKey.keyF: 0xE,
    LogicalKeyboardKey.keyZ: 0xA,
    LogicalKeyboardKey.keyX: 0x0,
    LogicalKeyboardKey.keyC: 0xB,
    LogicalKeyboardKey.keyV: 0xF,
    // Convenience for Pong: paddle = hex keys 1 (up) / 4 (down).
    LogicalKeyboardKey.arrowUp: 0x1,
    LogicalKeyboardKey.arrowDown: 0x4,
  };

  late final Chip8 chip;
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    chip = Chip8();
    chip.loadRom(pongRom);
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration _) {
    chip.run(_instructionsPerFrame);
    chip.tickTimers();
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final k = _keymap[event.logicalKey];
    if (k == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent) chip.keys[k] = 1;
    if (event is KeyUpEvent) chip.keys[k] = 0;
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'PONG — ${kIsWasm ? 'WASM' : 'JS'}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Paletă: ↑ / ↓  (sau 1 / Q)',
            style: TextStyle(color: Colors.white54, fontSize: 14),
          ),
          const SizedBox(height: 16),
          Screen(chip: chip),
        ],
      ),
    );
  }
}

/// Shared 64×32 framebuffer view.
class Screen extends StatelessWidget {
  const Screen({super.key, required this.chip});

  final Chip8 chip;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 2,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 32),
        decoration: BoxDecoration(border: Border.all(color: Colors.white24)),
        child: CustomPaint(
          painter: FramebufferPainter(chip),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class FramebufferPainter extends CustomPainter {
  FramebufferPainter(this.chip);

  final Chip8 chip;
  final Paint _px = Paint()..color = Colors.greenAccent;

  @override
  void paint(Canvas canvas, Size size) {
    final cw = size.width / Chip8.screenWidth;
    final ch = size.height / Chip8.screenHeight;
    final fb = chip.framebuffer;
    for (int y = 0; y < Chip8.screenHeight; y++) {
      final base = y * Chip8.screenWidth;
      for (int x = 0; x < Chip8.screenWidth; x++) {
        if (fb[base + x] != 0) {
          canvas.drawRect(Rect.fromLTWH(x * cw, y * ch, cw, ch), _px);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant FramebufferPainter oldDelegate) => true;
}
