import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Sesli konuşmada ne zaman ne oldu (bağlandı, duyuldu, araç çağrıldı, sustu):
/// "neden cevap vermedi" sorusu buradan yanıtlanır. Yalnız bu cihazda durur;
/// söylenen hiçbir söz yazılmaz.
abstract final class SesGunlugu {
  static const _enCok = 600;
  static final _yeni = <String>[];
  static Timer? _birazdan;
  static Future<void> _yazma = Future.value();

  static Future<File> _dosya() async => File(
    '${(await getApplicationSupportDirectory()).path}'
    '${Platform.pathSeparator}ses_gunlugu.txt',
  );

  static void yaz(String ne) {
    _yeni.add('${DateTime.now().toIso8601String().substring(0, 23)} $ne');
    _birazdan ??= Timer(const Duration(seconds: 1), () => unawaited(_kaydet()));
  }

  static Future<void> _kaydet() {
    _birazdan?.cancel();
    _birazdan = null;
    return _yazma = _yazma.then((_) async {
      if (_yeni.isEmpty) return;
      final eklenen = List.of(_yeni);
      _yeni.clear();
      try {
        final d = await _dosya();
        final hepsi = [
          if (await d.exists()) ...await d.readAsLines(),
          ...eklenen,
        ];
        await d.writeAsString(
          '${hepsi.skip(hepsi.length > _enCok ? hepsi.length - _enCok : 0).join('\n')}\n',
        );
      } catch (_) {} // günlük tutulamıyorsa konuşma etkilenmez
    });
  }

  static Future<String> oku() async {
    await _kaydet();
    try {
      return await (await _dosya()).readAsString();
    } catch (_) {
      return '';
    }
  }
}
