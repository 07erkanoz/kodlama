import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Köprünün sunduğu APK'yı uygulamanın önbelleğine alır; yükleyiciye buradan
/// verilir (FileProvider "derleme/" yolu). Önce geçici dosyaya iner, boyutu
/// tutarsa yerine konur: yarım kalan indirme yükleyiciye bozuk dosya olarak
/// gitmez. Bir saatten eski indirilenler silinir (süren başka indirmeye
/// dokunulmaz).
Future<String> apkIndir(
  Uri adres,
  String ad, {
  void Function(double? oran)? ilerleme,
}) async {
  final klasor = Directory('${(await getTemporaryDirectory()).path}/derleme');
  await klasor.create(recursive: true);
  final simdi = DateTime.now();
  await for (final f in klasor.list()) {
    try {
      if (f is File &&
          simdi.difference(await f.lastModified()).inMinutes > 60) {
        await f.delete();
      }
    } catch (_) {}
  }
  final temiz = ad.replaceAll(RegExp(r'[^\w.\-]'), '_');
  final hedef = File('${klasor.path}/$temiz');
  final gecici = File(
    '${klasor.path}/.${simdi.microsecondsSinceEpoch}-$temiz.part',
  );
  final h = HttpClient()..idleTimeout = const Duration(seconds: 60);
  try {
    final yanit = await (await h.getUrl(adres)).close();
    if (yanit.statusCode != 200) {
      throw HttpException('APK alınamadı (${yanit.statusCode})');
    }
    final toplam = yanit.contentLength;
    final yazici = gecici.openWrite();
    var gelen = 0;
    try {
      await for (final parca in yanit.timeout(const Duration(seconds: 60))) {
        yazici.add(parca);
        gelen += parca.length;
        ilerleme?.call(toplam > 0 ? gelen / toplam : null);
      }
    } finally {
      await yazici.close();
    }
    if (toplam > 0 && gelen != toplam) {
      throw HttpException(
        'indirme yarım kaldı (${gelen ~/ 1048576} / ${toplam ~/ 1048576} MB); '
        'bağlantı koptu, yeniden dene',
      );
    }
    await gecici.rename(hedef.path);
    return hedef.path;
  } catch (_) {
    try {
      await gecici.delete();
    } catch (_) {}
    rethrow;
  } finally {
    h.close();
  }
}
