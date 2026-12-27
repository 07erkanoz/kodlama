import 'dart:async';

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../servis/dikte.dart';

/// Mikrofonla yazarken yazma kutusunun içi: sözler akar, altta ses dalgası,
/// süre ve üç düğme (vazgeç, kutuda bırak, hemen gönder).
class DikteSeridi extends StatefulWidget {
  const DikteSeridi({
    super.key,
    required this.dikte,
    required this.once,
    required this.vazgec,
    required this.birak,
    required this.gonder,
    this.enAzSatir = 2,
  });

  final Dikte dikte;

  /// Kutuda zaten yazılı olan.
  final String once;
  final int enAzSatir;
  final VoidCallback vazgec, birak;
  final VoidCallback? gonder;

  @override
  State<DikteSeridi> createState() => _DikteSeridiState();
}

class _DikteSeridiState extends State<DikteSeridi> {
  /// Son seviyeler, eskiden yeniye; her çubuk bir ölçüm.
  final _dalga = ValueNotifier<List<double>>(const []);
  late final Timer _saat;

  @override
  void initState() {
    super.initState();
    _saat = Timer.periodic(const Duration(milliseconds: 80), (_) {
      final l = [..._dalga.value, widget.dikte.seviye.value];
      _dalga.value = l.length > 120 ? l.sublist(l.length - 120) : l;
    });
  }

  @override
  void dispose() {
    _saat.cancel();
    _dalga.dispose();
    super.dispose();
  }

  String get _sure {
    final s = widget.dikte.sure.elapsed.inSeconds;
    return '${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final d = widget.dikte;
    final yazi = t.textTheme.bodyLarge?.copyWith(fontSize: 16, height: 1.45);
    final kesin = Dikte.ekle(widget.once, d.kesin);
    final bos = kesin.isEmpty && d.ara.isEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 210),
          child: SingleChildScrollView(
            reverse: true, // en son söz görünsün
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: 23.2 * widget.enAzSatir,
                minWidth: double.infinity,
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    if (bos)
                      TextSpan(
                        text: tx('Dinliyorum…'),
                        style: TextStyle(color: r.outline),
                      )
                    else ...[
                      TextSpan(text: kesin),
                      TextSpan(
                        text: Dikte.ekle(kesin, d.ara).substring(kesin.length),
                        style: TextStyle(
                          color: r.onSurface.withValues(alpha: .55),
                        ),
                      ),
                    ],
                  ],
                ),
                style: yazi,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 8, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: tx('Vazgeç'),
                onPressed: widget.vazgec,
                icon: const Icon(Icons.close_rounded),
              ),
              Expanded(
                child: ExcludeSemantics(
                  child: SizedBox(
                    height: 34,
                    child: CustomPaint(painter: _Dalga(_dalga, r.primary)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: ValueListenableBuilder(
                  valueListenable: _dalga,
                  builder: (context, _, _) => Text(
                    _sure,
                    style: t.textTheme.bodySmall?.copyWith(
                      color: r.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: tx('Kutuda bırak'),
                onPressed: d.bitiyor ? null : widget.birak,
                icon: const Icon(Icons.check_rounded),
              ),
              const SizedBox(width: 4),
              IconButton.filled(
                tooltip: tx('Hemen gönder'),
                onPressed: d.bitiyor || bos ? null : widget.gonder,
                style: IconButton.styleFrom(
                  backgroundColor: r.onSurface,
                  foregroundColor: r.surface,
                ),
                icon: d.bitiyor
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.arrow_upward_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Dalga extends CustomPainter {
  _Dalga(this.dalga, this.renk) : super(repaint: dalga);
  final ValueNotifier<List<double>> dalga;
  final Color renk;

  @override
  void paint(Canvas canvas, Size boy) {
    const adim = 5.0;
    final l = dalga.value;
    final boya = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final n = (boy.width / adim).floor();
    for (var i = 0; i < n; i++) {
      final j = l.length - n + i;
      final v = j < 0 ? 0.0 : l[j];
      final y = 1.5 + v * (boy.height / 2 - 3);
      boya.color = renk.withValues(alpha: j < 0 ? .25 : .45 + .55 * v);
      final x = i * adim + 2;
      canvas.drawLine(
        Offset(x, boy.height / 2 - y),
        Offset(x, boy.height / 2 + y),
        boya,
      );
    }
  }

  @override
  bool shouldRepaint(_Dalga eski) => eski.renk != renk;
}
