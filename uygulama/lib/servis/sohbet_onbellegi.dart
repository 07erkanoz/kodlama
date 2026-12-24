import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Açılan sohbetlerin son bölümü bu cihazda da durur: sohbet bağlantı
/// beklenmeden açılır, köprüden yalnız yenileri gelir. Android'in önbellek
/// klasöründe olduğundan buluta yedeklenmez, yer daralırsa sistem siler.
class SohbetOnbellegi {
  SohbetOnbellegi({this.klasor, this.kopru = 'yerel'});

  /// Hangi köprünün sohbetleri: kopyalanmış bir kurulumda aynı kimlikli iki
  /// sohbet birbirine karışmasın diye her köprünün klasörü ayrıdır.
  final String kopru;

  /// Testte verilir; yoksa uygulamanın önbellek klasörü.
  final Directory? klasor;

  static const _enCok = 40;
  static const _enBuyuk = 1500000;
  Future<Directory?>? _yer;

  Future<Directory?> _dizin() => _yer ??= () async {
    try {
      final d =
          klasor ??
          Directory(
            '${(await getApplicationCacheDirectory()).path}/sohbetler/'
            '${kopru.replaceAll(RegExp(r'[^\w-]'), '_')}',
          );
      return await d.create(recursive: true);
    } catch (_) {
      return null;
    }
  }();

  static final _kimlik = RegExp(r'^[\w-]{1,64}$');

  Future<File?> _dosya(String id) async {
    if (!_kimlik.hasMatch(id)) return null;
    final d = await _dizin();
    return d == null ? null : File('${d.path}/$id.json');
  }

  Future<Map<String, dynamic>?> oku(String id) async {
    try {
      final f = await _dosya(id);
      if (f == null || !await f.exists()) return null;
      final m = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return m['son'] is int && m['olaylar'] is List ? m : null;
    } catch (_) {
      return null;
    }
  }

  /// Köprünün "gecmis" yanıtı (son bölüm). Yarım kalan yazma eskisini bozmaz.
  Future<void> yaz(String id, Map<String, dynamic> yanit) async {
    try {
      final f = await _dosya(id);
      if (f == null) return;
      final metin = jsonEncode(yanit);
      if (metin.length > _enBuyuk) return await sil(id);
      final gecici = File('${f.path}.${_sayac++}');
      await gecici.writeAsString(metin);
      await gecici.rename(f.path);
      await _buda();
    } catch (_) {}
  }

  /// Saklanan bölümün ardından gelenler. Çok uzadıysa silinir: sonraki açılış
  /// son bölümü yeniden alır.
  Future<void> ekle(String id, int sonra, Map<String, dynamic> yanit) async {
    final yeni = yanit['olaylar'] as List;
    if (yeni.isEmpty) return;
    final eski = await oku(id);
    if (eski == null || eski['son'] != sonra) return;
    final hepsi = [...eski['olaylar'] as List, ...yeni];
    if (hepsi.length > 600) return sil(id);
    await yaz(id, {
      ...yanit,
      'olaylar': hepsi,
      'bas': eski['bas'],
      'eski': eski['eski'],
    });
  }

  static int _sayac = 0;

  Future<void> sil(String id) async {
    try {
      await (await _dosya(id))?.delete();
    } catch (_) {}
  }

  /// Köprü makine listesinden silindi.
  Future<void> bosalt() async {
    try {
      await (await _dizin())?.delete(recursive: true);
    } catch (_) {}
    _yer = null;
  }

  Future<void> _buda() async {
    final d = await _dizin();
    if (d == null) return;
    final hepsi = <(DateTime, File)>[
      await for (final f in d.list())
        if (f is File) ((await f.stat()).modified, f),
    ];
    if (hepsi.length <= _enCok) return;
    hepsi.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, f) in hepsi.take(hepsi.length - _enCok)) {
      await f.delete();
    }
  }
}
