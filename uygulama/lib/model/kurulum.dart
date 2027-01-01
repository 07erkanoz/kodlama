import 'package:flutter/foundation.dart';

class KurulumSatiri {
  const KurulumSatiri(this.tur, this.metin);

  /// 'adim', 'tamam', 'uyari' ya da 'satir'.
  final String tur;
  final String metin;
}

/// Kurulumun tek satırı (Windows): Git, Codex, Flutter…
class KurulumIsi {
  KurulumIsi(this.kimlik, this.durum, this.neden);
  final String kimlik;

  /// 'sirada', 'suruyor', 'tamam', 'vardi' ya da 'hata'.
  String durum;

  /// Kurulamadıysa nedeni.
  String? neden;

  bool get hazir => durum == 'tamam' || durum == 'vardi';
  bool get bekliyor => durum == 'sirada' || durum == 'suruyor';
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

  /// Satır satır durum; Windows köprüsü bildirir. Yeniden denenen satır
  /// yerinde değişir.
  List<KurulumIsi> isler = [];

  void _isleriYaz(Object? liste) {
    if (liste is! List) return;
    isler = [
      for (final x in liste.whereType<Map>())
        KurulumIsi(
          x['kimlik'] as String? ?? '',
          x['durum'] as String? ?? 'sirada',
          x['neden'] as String?,
        ),
    ];
  }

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
        _isleriYaz(e['isler']);
      case 'is':
        final x = isler.where((x) => x.kimlik == e['kimlik']).firstOrNull;
        final durum = e['durum'] as String? ?? 'sirada';
        final neden = e['neden'] as String?;
        if (x == null) {
          isler = [
            ...isler,
            KurulumIsi(e['kimlik'] as String? ?? '', durum, neden),
          ];
        } else {
          x
            ..durum = durum
            ..neden = neden;
        }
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
        _isleriYaz(e['isler']);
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
    _isleriYaz(d['isler']);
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
/// Köprüye sorulan girişin durumu; [bilinmiyor]: ulaşılamadı.
enum GirisYoklama { suruyor, yok, bilinmiyor }

class GirisDurumu extends ChangeNotifier {
  String? ajan;
  bool calisiyor = false;
  String? url;
  String? kod;
  bool kodIste = false;
  bool? basarili;
  String? hata;

  /// Giriş bu sunucuda yapılıyor (null: köprünün makinesi).
  String? sunucu;

  /// Bu denemenin adı: başka cihazın ya da önceki denemenin olayı karışmaz.
  String? kimlik;

  /// Giriş penceresi açık (ya da açılıyor): ikincisi açılmaz. Hangi makinenin
  /// girişi olursa olsun tek pencere vardır.
  static bool pencerede = false;

  void baslat(String yeniAjan, {String? sunucu, String? kimlik}) {
    ajan = yeniAjan;
    this.sunucu = sunucu;
    this.kimlik = kimlik;
    calisiyor = true;
    url = null;
    kod = null;
    kodIste = false;
    basarili = null;
    hata = null;
    notifyListeners();
  }

  /// Köprüdeki girişin şu anki durumu (`giris_durum`): uygulama yeniden
  /// açıldıysa ya da olaylar bağlantı yokken geldiyse.
  void yukle(Map<String, dynamic> r, {String? sunucu, String? kimlik}) {
    ajan = r['ajan'] as String?;
    this.sunucu = sunucu;
    this.kimlik = kimlik;
    calisiyor = r['calisiyor'] == true;
    url = r['url'] as String?;
    kod = r['kod'] as String?;
    kodIste = r['kod_iste'] == true;
    basarili = calisiyor ? null : r['basarili'] == true;
    hata = calisiyor ? null : r['hata'] as String?;
    notifyListeners();
  }

  /// Kullanıcı vazgeçti: sonradan gelen olay ve yanıtlar sayılmaz.
  void birak() {
    ajan = kimlik = null;
    calisiyor = false;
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
    if (ajan == null) return; // bu cihazdan başlatılmadı
    if (e['ajan'] != null && e['ajan'] != ajan) return;
    if (kimlik != null && e.containsKey('kimlik') && e['kimlik'] != kimlik) {
      return;
    }
    switch (e['tur']) {
      case 'url':
        // Kimliksiz ikinci adres (eski köprü): başka cihazın girişi.
        if (url != null && !e.containsKey('kimlik')) return;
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
