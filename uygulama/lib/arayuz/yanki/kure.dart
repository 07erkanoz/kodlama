import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'figurler.dart';
import 'hareket.dart';

/// Yankı'nın ışık küresi (shaders/yanki_kure.frag): içinde akan renkler,
/// sesle dalgalanan kenar, çevresine yayılan ışık. Shader yüklenemezse
/// (eski GPU) [EchoPainter]'ın çekirdeğine düşer.
class KurePainter extends CustomPainter {
  KurePainter(this.clock, this.m, {this.olcek = .30}) : super(repaint: clock);
  final ValueListenable<double> clock;
  final AjanMotion m;

  /// Kürenin yarıçapı, kısa kenarın oranı.
  final double olcek;

  static ui.FragmentProgram? _program;
  static Future<void>? _yukleniyor;

  static Future<void> yukle() => _yukleniyor ??= () async {
    try {
      _program = await ui.FragmentProgram.fromAsset('shaders/yanki_kure.frag');
    } catch (e) {
      debugPrint('Yankı küresi yüklenemedi: $e');
    }
  }();

  static bool get hazir => _program != null;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final program = _program;
    if (program == null) {
      OrbPainter(clock, m).paint(canvas, size);
      return;
    }
    final shader = program.fragmentShader()
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, m.t)
      ..setFloat(3, m.level.clamp(0.0, 1.4))
      ..setFloat(4, m.listen)
      ..setFloat(5, m.speak)
      ..setFloat(6, m.work)
      ..setFloat(7, olcek);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(KurePainter old) => old.m != m || old.olcek != olcek;
}
