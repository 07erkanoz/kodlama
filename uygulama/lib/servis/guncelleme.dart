import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../dil/dil.dart';
import 'guncelleme_stub.dart' if (dart.library.io) 'guncelleme_io.dart' as ag;
import 'termux.dart';

/// Atölye'nin yayımlandığı depo. `.github/workflows/apk.yml` main'e her
/// gönderimde `apk-<N>` etiketiyle bir sürüm açar, APK'yı ve Windows
/// kurulumunu `--build-number 100+N` ile derler: sürüm kodu etiketten çıkar.
const guncellemeDeposu = '07erkanoz/kodlama';
const _kodFarki = 100;
const _windowsKurulumu = 'atolye-windows-x64-kurulum.exe';
const _uygulama = MethodChannel('atolye/uygulama');

bool get _windows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Atölye burada kendini güncelleyebilir: Android'de ve Windows'a kurulum
/// dosyasıyla kurulduysa (zip'ten açılan kopya güncellenmez).
bool get guncellenebilir =>
    Termux.destekleniyor || _windows && ag.kurulumlaKuruldu;

/// Kurulu sürüm; bu platformda güncelleme yoksa null ([goster]: yalnız
/// yazılacak, güncellenemeyen kopyanınki de gelir).
Future<({int kod, String ad})?> kuruluSurum({bool goster = false}) async {
  if (!_windows) return Termux.surum();
  if (!goster && !guncellenebilir) return null;
  final m = await _uygulama.invokeMapMethod<String, Object?>('surum');
  if (m == null) return null;
  return (kod: (m['kod'] as num).toInt(), ad: '${m['ad']}'.split('+').first);
}

/// GitHub'daki bir Atölye sürümü.
class Surum {
  const Surum({
    required this.numara,
    required this.ad,
    required this.apk,
    required this.boyut,
    this.tarih,
    this.sha256,
    this.notlar = '',
  });

  /// `apk-<numara>` etiketindeki sayı.
  final int numara;
  final String ad;

  /// Bu platformda kurulacak dosya (APK ya da Windows kurulumu).
  final Uri apk;
  final int boyut;
  final DateTime? tarih;

  /// GitHub'ın varlık için verdiği özet (yoksa null: doğrulanmadan kurulur).
  final String? sha256;
  final String notlar;

  /// Derleme numarası (Android'de versionCode).
  int get kod => numara + _kodFarki;
}

final _etiket = RegExp(r'^apk-(\d+)$');

/// GitHub `releases` yanıtından bu platformun dosyası olan Atölye sürümleri,
/// yeniden eskiye.
List<Surum> surumleriAyikla(List<dynamic> yanit) {
  final out = <Surum>[];
  for (final r in yanit.whereType<Map>()) {
    if (r['draft'] == true) continue;
    final m = _etiket.firstMatch(r['tag_name'] as String? ?? '');
    if (m == null) continue;
    final varlik = ((r['assets'] as List?) ?? const []).whereType<Map>().where((
      a,
    ) {
      final ad = a['name'] as String? ?? '';
      return _windows ? ad == _windowsKurulumu : ad.endsWith('.apk');
    }).firstOrNull;
    final adres = varlik?['browser_download_url'] as String?;
    if (adres == null) continue;
    final ozet = varlik!['digest'] as String?;
    out.add(
      Surum(
        numara: int.parse(m[1]!),
        ad: (r['name'] as String?)?.trim().isNotEmpty == true
            ? r['name'] as String
            : r['tag_name'] as String,
        apk: Uri.parse(adres),
        boyut: (varlik['size'] as num?)?.toInt() ?? 0,
        tarih: DateTime.tryParse(r['published_at'] as String? ?? ''),
        sha256: ozet != null && ozet.startsWith('sha256:')
            ? ozet.substring(7).toLowerCase()
            : null,
        notlar: r['body'] as String? ?? '',
      ),
    );
  }
  out.sort((a, b) => b.numara.compareTo(a.numara));
  return out;
}

/// [surumler] içinde [mevcutKod]'dan yeni olanların en yenisi.
Surum? yeniSurumuBul(List<Surum> surumler, int mevcutKod) {
  for (final s in surumler) {
    if (s.kod > mevcutKod) return s;
  }
  return null;
}

/// Bulunan yeni sürüm (ana ekran ve Ayarlar dinler); yoksa null.
final yeniSurum = ValueNotifier<Surum?>(null);

/// GitHub'da yeni sürüm arar. Güncellenemeyen yerde null
/// döner. Ağ hatası fırlatılır.
Future<Surum?> guncellemeDenetle() async {
  final mevcut = await kuruluSurum();
  if (mevcut == null) return null;
  final surumler = surumleriAyikla(await ag.surumleriGetir(guncellemeDeposu));
  return yeniSurum.value = yeniSurumuBul(surumler, mevcut.kod);
}

/// İndirir, SHA-256 ile doğrular ve Android'in yükleme ekranını açar. Kurulum
/// izni yoksa izin ekranını açar ve false döner. Windows'ta uygulama kapanır,
/// kurulum kendi başına biter ve yeni sürümü açar.
Future<bool> guncellemeyiKur(
  Surum s, {
  void Function(double? oran)? ilerleme,
}) async {
  if (_windows) {
    // İmzasız kurulum: Android'in imza denetiminin karşılığı bu özettir.
    if (s.sha256 == null) {
      throw StateError(tx('sürümün özeti yok, doğrulanamıyor'));
    }
    final yol = await ag.surumuIndir(s.apk, s.sha256, ilerleme: ilerleme);
    await _isBitsin();
    await ag.windowsKur(yol);
    return true;
  }
  if (!await Termux.kurulumIzniVar()) {
    await Termux.kurulumIzniAc();
    return false;
  }
  final yol = await ag.surumuIndir(s.apk, s.sha256, ilerleme: ilerleme);
  await Termux.apkKur(yol);
  return true;
}

/// Bu bilgisayarın köprüsünde kesilecek bir iş (çalışan ajan, izleme, kurulum)
/// var mı; Calisma bağlar. Windows'ta güncelleme köprüyü de kapatır.
Future<bool> Function()? guncellemeMesgul;
bool _simdi = false;

/// İndirilen sürüm beklemeden kurulsun.
void guncellemeyiSimdiKur() => _simdi = true;

/// Kurulumdan önce çalışan işin bitmesini bekler.
Future<void> _isBitsin() async {
  _simdi = false;
  var yanitsiz = 0;
  while (!_simdi) {
    try {
      if (!(await guncellemeMesgul?.call() ?? false)) return;
      yanitsiz = 0;
    } catch (_) {
      // Bir anlık kopmada iş sürüyor olabilir; uzun süre yanıt yoksa köprü kapalıdır.
      if (++yanitsiz > 12) return;
    }
    guncellemeIndirmesi.value = const IndirmeDurumu(
      calisiyor: true,
      bekliyor: true,
    );
    for (var i = 0; i < 10 && !_simdi; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
}

@visibleForTesting
Future<void> guncellemeBekle() => _isBitsin();

/// Süren bir güncelleme indirmesinin durumu: ana ekrandaki şerit de Ayarlar
/// da aynı indirmeyi gösterir (biri başlatınca öteki ilerlemeyi görür).
class IndirmeDurumu {
  const IndirmeDurumu({
    this.calisiyor = false,
    this.bekliyor = false,
    this.oran,
    this.hata,
  });
  final bool calisiyor;

  /// İndi; kurulum için çalışan işin bitmesi bekleniyor.
  final bool bekliyor;

  /// 0..1; boyut bilinmiyorsa null.
  final double? oran;
  final String? hata;
}

final guncellemeIndirmesi = ValueNotifier(const IndirmeDurumu());

/// [s]'yi indirip kurulum ekranını açar; durumu [guncellemeIndirmesi]'ne
/// yazar. Zaten bir indirme sürüyorsa bir şey yapmaz.
Future<void> guncellemeyiBaslat(Surum s) async {
  if (guncellemeIndirmesi.value.calisiyor) return;
  guncellemeIndirmesi.value = const IndirmeDurumu(calisiyor: true);
  try {
    final tamam = await guncellemeyiKur(
      s,
      ilerleme: (o) =>
          guncellemeIndirmesi.value = IndirmeDurumu(calisiyor: true, oran: o),
    );
    guncellemeIndirmesi.value = IndirmeDurumu(
      hata: tamam
          ? null
          : tx(
              'Atölye\'ye "bilinmeyen uygulamaları yükle" izni ver, sonra yeniden dene.',
            ),
    );
  } catch (e) {
    guncellemeIndirmesi.value = IndirmeDurumu(
      hata: tx('Kurulamadı: {e}', {'e': e}),
    );
  }
}
