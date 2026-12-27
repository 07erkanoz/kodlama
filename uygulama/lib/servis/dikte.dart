import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../dil/dil.dart';
import 'bildirim.dart';

/// Mikrofonla yazma: Android'in kendi konuşma tanıması (Dikte.kt). Klavye
/// açılmaz, ajan kotası harcanmaz; sözler duyuldukça gelir.
class Dikte extends ChangeNotifier {
  static const _kanal = MethodChannel('atolye/dikte');

  static bool get destekleniyor => Bildirim.destekleniyor;

  /// Aynı anda tek dinleme olur: olaylar onundur.
  static Dikte? _etkin;

  bool _acik = false, _bitiyor = false, _atildi = false;
  bool get acik => _acik;
  bool get bitiyor => _bitiyor;

  /// Kesinleşen ve hâlâ değişebilen söz.
  String kesin = '', ara = '';
  String get metin => ekle(kesin, ara);

  /// Neden kendiliğinden durduğu.
  String? hata;

  /// Mikrofonun yüksekliği (0…1).
  final seviye = ValueNotifier<double>(0);
  final sure = Stopwatch();

  /// [duyulan] sözü [once]'nin sonuna boşlukla ekler.
  static String ekle(String once, String duyulan) {
    final d = duyulan.trim();
    if (d.isEmpty) return once;
    if (once.isEmpty || once.endsWith('\n') || once.endsWith(' ')) {
      return '$once$d';
    }
    return '$once $d';
  }

  Future<void> basla() async {
    _acik = true;
    _etkin = this;
    _kanal.setMethodCallHandler(_olay);
    try {
      if (await _kanal.invokeMethod<bool>('var') != true) {
        return _durdu('yok');
      }
      if (!await Bildirim.mikrofonIzni()) return _durdu('izin');
      if (!_acik || _atildi) return; // izin sorulurken vazgeçildi
      await _kanal.invokeMethod<void>('basla', {
        'dil': Dil.kod == 'en' ? 'en-US' : 'tr-TR',
      });
      sure.start();
      _bildir();
    } on PlatformException catch (e) {
      _durdu(e.code);
    } on MissingPluginException {
      _durdu('yok');
    }
  }

  static Future<void> _olay(MethodCall m) async {
    final d = _etkin;
    if (d == null || !d._acik) return;
    final a = m.arguments;
    switch (m.method) {
      case 'soz' when a is Map:
        d
          ..kesin = a['kesin'] as String? ?? ''
          ..ara = a['ara'] as String? ?? ''
          .._bildir();
      case 'seviye' when a is num:
        if (!d._atildi) d.seviye.value = a.toDouble();
      case 'durdu' when a is Map:
        d
          ..kesin = a['metin'] as String? ?? d.metin
          ..ara = '';
        d._durdu('${a['neden']}');
    }
  }

  void _durdu(String neden) {
    if (!_acik) return;
    _acik = false;
    sure.stop();
    hata = switch (neden) {
      'sessiz' => null, // uzun sessizlik: duyulan kutuda, söylenecek şey yok
      'izin' => tx('Mikrofon izni verilmedi.'),
      'ag' => tx('Konuşma tanımaya ulaşılamadı; internetini denetle.'),
      'dil' => tx(
        'Telefonunun konuşma tanıması bu dili bilmiyor. Telefon ayarlarından '
        'dil paketini indirebilirsin.',
      ),
      'yok' => tx(
        'Bu telefonda sesle yazma yok; klavyenin mikrofonunu kullanabilirsin.',
      ),
      _ => tx('Mikrofon açılamadı. Yeniden dene.'),
    };
    _bildir();
  }

  /// Dinlemeyi bitirir; son söz de içinde, duyulanın tamamı döner.
  Future<String> bitir() async {
    if (!_acik) return metin;
    _bitiyor = true;
    _bildir();
    String? m;
    try {
      m = await _kanal
          .invokeMethod<String>('bitir')
          .timeout(const Duration(seconds: 3));
    } catch (_) {} // tanıyıcı cevap vermedi: o ana dek duyulan yeter
    _acik = false;
    sure.stop();
    return m == null || m.isEmpty ? metin : m;
  }

  Future<void> vazgec() async {
    _acik = false;
    sure.stop();
    try {
      await _kanal.invokeMethod<void>('vazgec');
    } catch (_) {}
  }

  void _bildir() {
    if (!_atildi) notifyListeners();
  }

  @override
  void dispose() {
    _atildi = true;
    if (identical(_etkin, this)) _etkin = null;
    seviye.dispose();
    super.dispose();
  }
}
