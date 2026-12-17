import 'package:flutter/foundation.dart';

class KurulumSatiri {
  const KurulumSatiri(this.tur, this.metin);

  /// 'adim', 'tamam', 'uyari' ya da 'satir'.
  final String tur;
  final String metin;
}

/// Köprünün çalıştırdığı kurulum betiğinin (kur.sh) durumu. Olaylar köprüden
/// canlı gelir; ekran açılırken `kur_durum` ile o ana kadarki hâli yüklenir.
class KurulumDurumu extends ChangeNotifier {
  static const enFazlaSatir = 300;

  /// Hiç başlatıldı mı (bu oturumda ya da köprüde)?
  bool basladi = false;
  bool calisiyor = false;
  bool bitti = false;
  int? kod;
  String? hata;
  String adim = '';
  List<String> adimlar = [];
  List<String> ajanlar = [];
  String asama = '';
  final satirlar = <KurulumSatiri>[];

  /// Sunucu kurulumunun türü: ajan kurulumu ('') ya da 'tailscale'.
  String tur = '';

  /// Tailscale girişi için tarayıcıda açılacak adres (gelince).
  String? url;

  /// Tailscale kurulumu bitince sunucunun tailnet bilgisi: durum, ad, ip.
  Map<String, dynamic>? tailscale;

  /// Bitti ama sudo parolası gerekiyor (ya da yanlıştı).
  bool parola = false;

  bool get basarili => bitti && kod == 0;
  bool get basarisiz => bitti && kod != 0;

  void sifirla() {
    basladi = false;
    calisiyor = false;
    bitti = false;
    kod = null;
    hata = null;
    adim = '';
    adimlar = [];
    ajanlar = [];
    asama = '';
    satirlar.clear();
    tur = '';
    url = null;
    tailscale = null;
    parola = false;
    notifyListeners();
  }

  void _ekle(String tur, String metin) {
    satirlar.add(KurulumSatiri(tur, metin));
    if (satirlar.length > enFazlaSatir) satirlar.removeAt(0);
  }

  void isle(Map<String, dynamic> e) {
    final metin = e['metin'] as String? ?? '';
    switch (e['tur']) {
      case 'basladi':
        sifirla();
        basladi = true;
        calisiyor = true;
        ajanlar = ((e['ajanlar'] as List?) ?? const []).cast<String>();
        asama = e['asama'] as String? ?? '';
        tur = e['is'] as String? ?? '';
      case 'url':
        url = e['url'] as String?;
      case 'adim':
        // "basladi" kaçtıysa (ekran sonradan açıldı) da panel ilerlemeyi göstersin.
        basladi = true;
        adim = metin;
        adimlar = [...adimlar, metin];
        _ekle('adim', metin);
      case 'tamam' || 'uyari' || 'satir':
        _ekle(e['tur'] as String, metin);
      case 'bitti':
        // Başlatılamadı (istek hata verdi) da bir bitiştir: panel "başlatılıyor"da kalmasın.
        basladi = true;
        calisiyor = false;
        bitti = true;
        kod = (e['kod'] as num?)?.toInt();
        hata = e['hata'] as String?;
        parola = e['parola'] == true;
        final ts = e['tailscale'];
        tailscale = ts is Map ? ts.cast<String, dynamic>() : null;
      default:
        return;
    }
    notifyListeners();
  }

  /// Köprünün `kur_durum` ya da `sunucu_kur_durum` yanıtından (ekran sonradan
  /// açıldıysa ya da kurulum zaten sürüyorsa).
  void yukle(Map<String, dynamic> d) {
    if (d['var'] != true) return;
    basladi = true;
    calisiyor = d['calisiyor'] == true;
    // Eski köprünün sunucu_kur_durum'u "bitti" vermez: sürmüyorsa bitmiştir.
    bitti = d['bitti'] as bool? ?? !calisiyor;
    kod = (d['kod'] as num?)?.toInt();
    hata = null;
    tur = d['is'] as String? ?? '';
    url = d['url'] as String?;
    final ts = d['tailscale'];
    tailscale = ts is Map ? ts.cast<String, dynamic>() : null;
    adim = d['adim'] as String? ?? '';
    adimlar = ((d['adimlar'] as List?) ?? const []).cast<String>();
    ajanlar = ((d['ajanlar'] as List?) ?? const []).cast<String>();
    asama = d['asama'] as String? ?? '';
    satirlar
      ..clear()
      ..addAll(
        ((d['satirlar'] as List?) ?? const []).cast<Map>().map(
          (m) => KurulumSatiri(
            m['tur'] as String? ?? 'satir',
            m['metin'] as String? ?? '',
          ),
        ),
      );
    notifyListeners();
  }
}

/// Bir ajanın hesabına giriş akışı. Köprü CLI'ın giriş komutunu çalıştırır;
/// adres ve (Codex'te) cihaz kodu buraya gelir, hesap girişi tarayıcıda yapılır.
class GirisDurumu extends ChangeNotifier {
  String? ajan;
  bool calisiyor = false;
  String? url;
  String? kod;
  bool kodIste = false;
  bool? basarili;
  String? hata;

  void baslat(String yeniAjan) {
    ajan = yeniAjan;
    calisiyor = true;
    url = null;
    kod = null;
    kodIste = false;
    basarili = null;
    hata = null;
    notifyListeners();
  }

  /// Başlatılamadı (CLI kurulu değil, bağlantı yok…).
  void basarisiz(String neden) {
    calisiyor = false;
    basarili = false;
    hata = neden;
    notifyListeners();
  }

  void isle(Map<String, dynamic> e) {
    if (ajan != null && e['ajan'] != null && e['ajan'] != ajan) return;
    switch (e['tur']) {
      case 'url':
        url = e['url'] as String?;
      case 'kod':
        kod = e['kod'] as String?;
      case 'kod_iste':
        kodIste = true;
      case 'bitti':
        calisiyor = false;
        basarili = e['basarili'] == true;
        hata = e['hata'] as String?;
      default:
        return;
    }
    notifyListeners();
  }
}
