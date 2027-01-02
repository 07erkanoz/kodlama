import 'dart:async';

import 'package:flutter/foundation.dart';

import '../servis/kopru_istemci.dart';
import '../servis/sohbet_onbellegi.dart';
import 'kota_surdurme.dart';
import 'yanki_secimi.dart';
import 'sesli_konusma.dart';
import '../dil/dil.dart';

/// Sohbette görünen bir öğe. Köprünün olaylarından kurulur; geçmiş de canlı
/// akış da aynı [Sohbet.isle] yolundan geçer.
sealed class Oge {
  /// Öğeyi üreten ajan, oturumun ajanından farklıysa (Yankı'da Claude).
  String? kaynak;
}

class KullaniciOge extends Oge {
  KullaniciOge(this.metin, this.ekler, {this.inceleme, this.mesaj});
  String metin;

  /// Gönderenin verdiği kimlik (köprü 0.69+).
  final String? mesaj;

  /// Çok uzun ileti kısaltılmış geldiyse tamamını köprüden alır.
  Future<void> Function()? tamamla;
  int? _yer;
  final List<String> ekler;

  /// Kullanıcının değil, çapraz incelemenin yazana gönderdiği bulgular
  /// ({ajan, model, sayi}); sohbette kısa bir satır olarak görünür.
  final Map<String, dynamic>? inceleme;
}

/// Çapraz inceleme: başka bir ajan bu turun farkını inceliyor ya da inceledi.
class IncelemeOge extends Oge {
  IncelemeOge({
    required this.ajan,
    this.model,
    this.sayi,
    this.ust,
    this.basiEski = false,
    this.elle = false,
    this.degerlendirme = '',
    this.plan = false,
  });
  final String ajan;

  /// Raporu geldi, başladığı an henüz yüklenmemiş bir bölümde: o bölüm
  /// gelince [plan], [elle] ve [degerlendirme] tamamlanır.
  bool basiEski;

  /// Kod değil plan incelemesi (plan akışı).
  bool plan;
  final String? model;
  final int? sayi;
  int? ust;
  bool elle;

  /// Yazan ajanın önceki bulgulara yanıtı (doğruladığı, düzelttiği, itiraz
  /// ettiği); bu inceleme onu da görerek yapıldı.
  String degerlendirme;

  /// 'basladi' (inceliyor), 'rapor' ya da 'hata'.
  String durum = 'basladi';
  String? karar; // 'onay' | 'duzelt'

  /// Raporun köprüdeki kimliği (eski köprüde null).
  String? rapor;
  String ozet = '';
  List<Bulgu> bulgular = const [];
  String metin = '';
  String? hata;

  /// Bulgular yazan ajana gönderildi (kendiliğinden ya da düğmeyle).
  bool iletildi = false;
}

/// İncelemenin bir bulgusu: önem, yer (dosya:satır), kısa başlık, ayrıntı.
class Bulgu {
  const Bulgu({
    required this.onem,
    required this.metin,
    this.dosya,
    this.satir,
    this.baslik = '',
    this.ayrinti = '',
  });
  final String onem; // 'onemli' | 'not'
  final String metin; // tam metin (eski biçim)
  final String? dosya;
  final int? satir;
  final String baslik;
  final String ayrinti;

  factory Bulgu.json(Map b) => Bulgu(
    onem: b['onem'] as String? ?? 'not',
    metin: b['metin'] as String? ?? '',
    dosya: b['dosya'] as String?,
    satir: (b['satir'] as num?)?.toInt(),
    baslik: b['baslik'] as String? ?? '',
    ayrinti: b['ayrinti'] as String? ?? '',
  );
}

/// Ajan, parola ya da etkileşim isteyen bir komutu kullanıcının terminaline
/// hazırladı: kullanıcı açıp Enter'a basar, sonucu ajana döner.
class TerminalIstekOge extends Oge {
  TerminalIstekOge(this.tid, this.komut, this.neden, this.sunucu);
  final String tid;
  final String komut;
  final String neden;
  final String? sunucu;
  String durum = 'bekliyor'; // bekliyor, bitti, kapandi, zaman_asimi
  int? kod;
}

/// Ajan bir dosyayı (derlediği APK, rapor…) kullanıcıya gönderdi: köprüde
/// [yol]'da durur (Android'de "Kur", başka yerde "Aç" / "Paylaş"), ya da
/// kayıtlı bir [makine]'ye kopyalandı.
class TeslimOge extends Oge {
  TeslimOge({
    required this.id,
    required this.ad,
    required this.boyut,
    required this.aciklama,
    this.yol,
    this.apk = false,
    this.makine,
    this.hedef,
    this.zaman,
    this.cikis,
    this.goreli,
    this.github = false,
    this.zip,
    String? anahtar,
  }) : anahtar = anahtar ?? id;
  final String id;
  final String ad;
  final int boyut;
  final String aciklama;
  final String? yol;
  final bool apk;
  final String? makine;
  final String? hedef;
  final double? zaman; // köprünün saati (sn)

  /// 'derleme': köprü turun sonunda build klasöründe buldu; [goreli] oradaki yolu.
  final String? cikis;
  final String? goreli;

  /// Dosya GitHub'da: köprü oraya yönlendirir, makineye hiç inmez. Actions
  /// yapıtıysa inen zip'tir, dosya onun içindeki [zip] yolundadır.
  final bool github;
  final String? zip;

  /// İnmiş kopyanın anahtarı: aynı GitHub dosyası iki kartta bir kez iner.
  final String anahtar;
}

/// Ajan tasarımlarını (HTML mockup'lar, görseller) önizlemeye koydu
/// (tasarim_goster): kart dokununca cihaz çerçevesinde açılır.
class OnizlemeOge extends Oge {
  OnizlemeOge({
    required this.id,
    required this.baslik,
    required this.yollar,
    this.cihaz,
    this.tarayici = false,
    this.adim = 0,
    this.sorun = 0,
  });
  final String id;
  final String baslik;
  final List<String> yollar;
  final String? cihaz;

  /// Ajan sayfayı görünmeyen tarayıcıda denedi: [yollar] ekran görüntüleri,
  /// [adim] yaptığı adım, [sorun] sayfada çıkan hata sayısı.
  final bool tarayici;
  final int adim;
  final int sorun;
}

/// Ajanın köprüye bıraktığı uzun iş (izle): bitince ajan uyanır. Kart aynı
/// kalır, durumu değişir.
class IzlemeOge extends Oge {
  IzlemeOge({
    required this.id,
    required this.ad,
    required this.komut,
    this.makine,
    required this.basladi,
  });
  final String id;
  final String ad;
  final String komut;
  final String? makine;
  final double basladi; // köprünün saati (sn)

  /// 'suruyor', 'bitti', 'sure' (süresi doldu), 'kesildi', 'durduruldu',
  /// 'birakildi' (başka makinede durdurulamadı).
  String durum = 'suruyor';
  int? kod;
  double? sure; // sn
  String cikti = '';
}

/// Ajanın sohbetten kurduğu zamanlanmış iş (zamanla).
class ZamanlamaOge extends Oge {
  ZamanlamaOge(this.id, this.is_, this.durum);
  final String id;
  Map<String, dynamic> is_;
  String durum; // 'acik', 'duraklatildi', 'silindi'
}

/// Ajanın veritabanından okuyup gösterdiği tablo.
class TabloOge extends Oge {
  TabloOge({
    required this.id,
    required this.baslik,
    required this.sorgu,
    required this.kolonlar,
    required this.satirlar,
    this.fazla = false,
  });
  final String id;
  final String baslik;
  final String sorgu;
  final List<String> kolonlar;
  final List<List<Object?>> satirlar;

  /// Tabloda gösterilenden çok satır var.
  final bool fazla;
}

/// Plan akışı: plan kipinde biten turun planı. Kart Uygula, Kaydet ve Kuyruğa
/// böl düğmelerini taşır; [planKaynagi] 'arac' ise plan Claude'un plan aracından
/// geldi (akışta metin olarak yok, kartta gösterilir).
class PlanOge extends Oge {
  PlanOge({required this.id, required this.metin, required this.planKaynagi});
  final String id;
  final String metin;
  final String planKaynagi;

  /// Kaydedildiyse projedeki yolu (.atolye/plan.md).
  String? kayit;

  /// Uygula ya da Kuyruğa böl'e basıldı: düğmeler kapanır.
  String? sonuc;
}

/// İnceleme döngüsünün sonucu: "2 incelemede onaylandı · 1 not".
class IncelemeSonucOge extends Oge {
  IncelemeSonucOge({
    required this.karar,
    required this.acik,
    required this.notlar,
    this.ajan,
    this.sayi,
  });

  /// 'onay', 'duzelt' (sınırda açık kaldı), 'sinir', 'itiraz', 'durdu', 'kapandi',
  /// 'plan' (plan itirazlara göre güncellendi).
  final String karar;
  final int acik;
  final int notlar;
  final String? ajan;
  final int? sayi;
}

class MetinOge extends Oge {
  MetinOge(this.anahtar, this.metin, {this.akiyor = false});
  final String anahtar;
  String metin;
  bool akiyor;
}

/// Modelin düşünmesi (Claude thinking, Codex reasoning özeti).
class DusunceOge extends Oge {
  DusunceOge(this.anahtar, this.metin, {this.akiyor = false});
  final String anahtar;
  String metin;
  bool akiyor;
  final baslangic = DateTime.now();
  DateTime? bitis;

  /// Kullanıcı bu düşünceye dokunup açtı ya da katladı; null: ayardaki gibi.
  bool? acik;
}

class AracOge extends Oge {
  AracOge(this.aid, this.ad, this.ozet, this.girdi);
  final String aid;
  final String ad;
  final String ozet;
  String girdi;
  String? cikti;

  /// Uzun içerik kısaltılmış geldiyse tamamını köprüden alır (kart açılınca).
  Future<void> Function()? tamamla;
  int? _girdiYeri, _ciktiYeri;
  bool hata = false;
  bool bitti = false;

  /// Alt ajan aracıysa (Claude'un Agent/Task'ı): alt ajanın kendi adımları.
  /// Sohbete karışmaz, bu kartın altında toplanır.
  final altlar = <AracOge>[];

  /// Alt ajanın durumu (basladi, ilerliyor, bitti); arka planda çalışıyorsa
  /// aracın sonucu hemen döner, iş görev bildirimiyle biter.
  String? altDurum;
  bool arka = false;

  bool get altAjan => ad == 'Agent' || ad == 'Task' || altlar.isNotEmpty;

  /// Alt ajan hâlâ çalışıyor mu (arka planda olan da dahil).
  bool get altSuruyor =>
      altAjan &&
      (altDurum == 'basladi' ||
          altDurum == 'ilerliyor' ||
          (altDurum == null && !bitti));
}

class OnayOge extends Oge {
  OnayOge(
    this.rid,
    this.arac,
    this.ozet,
    this.girdi,
    this.neden, {
    this.guven = false,
  });

  /// Aracın değil projenin sorusu: kendi komutları çalışsın mı.
  final bool guven;
  final String rid;
  final String arac;
  final String ozet;
  final String girdi;
  final String neden;
  bool kapandi = false;
  String? karar;
}

class DosyaOge extends Oge {
  DosyaOge(this.yol, this.goreli, this.eylem);
  final String yol;
  final String goreli;
  final String eylem;
}

class BittiOge extends Oge {
  BittiOge(this.hata, this.maliyet, {this.kota});
  final String? hata;
  final double? maliyet;

  /// İş ajanın kullanım kotası dolduğu için durdu.
  final KotaDurusu? kota;
}

/// Sohbeti buradan sonra başka bir ajan yürütüyor.
class GecisOge extends Oge {
  GecisOge(this.ajan, this.onceki);
  final String ajan, onceki;
}

/// Turun dosya değişiklikleri kaydı: geri alınabilir (köprü turdan önce ve
/// sonra anlık görüntü alır).
class TurKaydiOge extends Oge {
  TurKaydiOge(this.no, this.sayi, this.dosyalar);
  final int no;
  final int sayi;
  final List<String> dosyalar;
  bool geriAlindi = false;
}

/// Claude Code bağlamı özetledi: elle ("Sıkıştır") ya da eşikte kendiliğinden.
class SikistirmaOge extends Oge {
  SikistirmaOge({required this.elle, this.once, this.sonra});
  final bool elle;
  final int? once, sonra;
}

class UyariOge extends Oge {
  UyariOge(this.metin, {this.bilgi = false, this.ssh, this.kur});
  final String metin;

  /// Ajan sunucuda kurulu değil: {sunucu, ajan} (kurma düğmesi için).
  final Map<String, dynamic>? kur;

  /// SSH hatasıysa köprünün ayrıntısı (çözüm düğmesi için).
  final Map<String, dynamic>? ssh;

  /// Hata değil, bilgi notu (ör. "İşi yapan: Claude", "Cihaz: ofis").
  final bool bilgi;
}

/// Bir oturumun sohbeti: öğeler, durum, bekleyen onaylar.
class Sohbet extends ChangeNotifier {
  Sohbet(this.istemci, Map<String, dynamic> ozet, {this.onbellek})
    : _ozet = ozet {
    _abone = istemci.olaylar.listen((m) {
      if (m['oturum'] == id) _canli(m);
    });
  }

  /// Geçmişin eski bir bölümü: ayrı kurulur, sohbetin başına eklenir.
  Sohbet._bolum(this.istemci, this._ozet) : onbellek = null;

  /// Sohbetin son bölümü bu cihazda da saklanır (uzaktaki köprülerde).
  final SohbetOnbellegi? onbellek;

  final KopruIstemci istemci;
  Map<String, dynamic> _ozet;
  StreamSubscription? _abone;

  final ogeler = <Oge>[];
  final _metinler = <String, MetinOge>{};
  final _dusunceler = <String, DusunceOge>{};

  /// Canlı izlenen turun başladığı an (geçmişten yüklenince bilinmez).
  DateTime? turBasi;

  /// API yanıt vermedi, ajan yeniden deniyor: (deneme, üst sınır). Ajandan
  /// yeni bir şey gelince kalkar.
  (int, int?)? yeniden;

  /// Claude Code bağlamı şu an özetliyor.
  bool sikistiriliyor = false;

  /// Claude'un önerdiği sonraki mesaj (tur sonunda); yazınca ya da yeni tur
  /// başlayınca kalkar.
  String? oneri;

  /// Bağlamın doluluğu: kullanılan ve üst sınır (token), yüzde.
  Map<String, dynamic>? get baglam =>
      _baglam ?? (_ozet['baglam'] as Map?)?.cast<String, dynamic>();
  Map<String, dynamic>? _baglam;
  final _araclar = <String, AracOge>{};
  final _onaylar = <String, OnayOge>{};
  bool yukleniyor = false;

  // Köprü (0.68+) geçmişi bölüm bölüm verir. Yerler kayıt dosyasındaki
  // konumlardır: [_bas] elimizdeki en eski olayın, [_son] en yeninin sonu.
  int? _bas, _son;

  /// Köprüde daha eski bölümler var (yukarı kaydırınca gelir).
  bool get eskiVar => _eskiVar;
  bool _eskiVar = false;
  bool eskiYukleniyor = false;

  /// Ekranda eski hâli var, yenileri alınıyor.
  bool get tazeleniyor => _yukleme != null && ogeler.isNotEmpty;

  /// Geçmiş baştan kuruldu (artar): ekran kaydırma ölçülerini sıfırlar.
  int kurulum = 0;

  /// O kurulumdan beri başa eklenen eski öğe sayısı.
  int basaEklenen = 0;

  /// Bağlantı koptu, arada olanlar bilinmiyor: açılınca tazelenir.
  bool eskidi = false;

  Future<void>? _yukleme;
  final _bekleyenCanli = <Map<String, dynamic>>[];

  /// Kartı daha eski bir bölümde kalan olaylar; o bölüm gelince işlenir.
  final _sahipsiz = <Map<String, dynamic>>[];

  /// Sohbetin başından beri değişen dosyalar ve çıktılar (sağ panel).
  List<Oge> _eskiDosyalar = const [];

  /// Dosya panelinde en son bakılan klasör ve sekme: telefonda çekmece her
  /// açılışta yeniden kurulur, kaldığı yerden açılsın diye burada tutulur.
  String? panelKlasoru;
  int panelSekmesi = 0;

  /// Geçmiş yüklenemediyse nedeni (sohbet ekranı "Yeniden dene" gösterir).
  String? yuklemeHatasi;

  /// Başlangıç ekranından gönderilip ulaşmayan ilk mesaj: yazma kutusuna
  /// geri konur ki kaybolmasın.
  ({String metin, String hata})? gonderilemedi;

  /// İlk mesaj ulaşmadı: ekran onu yazma kutusuna geri koyar.
  void ulasmadi(String metin, Object hata) {
    gonderilemedi = (metin: metin, hata: '$hata');
    notifyListeners();
  }

  String get id => _ozet['id'] as String;
  String get ajan => _ozet['ajan'] as String;
  String get cwd => _ozet['cwd'] as String;
  String get baslik => (_ozet['baslik'] as String?) ?? '';
  String? get sunucu => _ozet['sunucu'] as String?;
  String? get uzakKlasor => _ozet['uzak_klasor'] as String?;
  String get mod => (_ozet['mod'] as String?) ?? 'otomatik';
  String? get model => _ozet['model'] as String?;
  String? get effort => _ozet['effort'] as String?;
  bool get calisiyor => _ozet['durum'] == 'calisiyor';

  /// Kota açılınca iş kendiliğinden sürecekse o an.
  DateTime? get kotaBekleme => switch (_ozet['kota_bekle']) {
    {'zaman': final num sn} => DateTime.fromMillisecondsSinceEpoch(
      (sn * 1000).round(),
    ),
    _ => null,
  };

  /// Kotası dolduğu için işi bırakan asıl ajan (sohbeti şimdi başkası
  /// yürütüyor).
  KotaDurusu? get kotaOncesi => KotaDurusu.json(_ozet['kota_oncesi']);

  /// İş kotadan yarıda duruyor ve sonrasında bir şey olmadı: kart etkin.
  KotaDurusu? get kotaKartinda {
    if (calisiyor) return null;
    final son = sonDurak;
    if (son is! BittiOge) return null;
    // Kendiliğinden sürdürme ağ hatasıyla başlayamadıysa da bekleme görünür.
    if (kotaBekleme case final v?) {
      return son.kota ?? KotaDurusu(ajan, null, v);
    }
    return son.kota?.ajan == ajan ? son.kota : null;
  }

  /// Son mesaj, tur sonu ya da ajan değişimi.
  Oge? get sonDurak => ogeler.reversed
      .where((o) => o is BittiOge || o is KullaniciOge || o is GecisOge)
      .firstOrNull;

  /// Sohbet daha önce başka bir ajandaydı.
  bool get ajanDegisti => _ozet['ajan_gecmisi'] is List;

  /// O anda sohbeti yürüten ajan; şimdikiyse null.
  String? _oZamankiAjan(Object? zaman) {
    final l = _ozet['ajan_gecmisi'];
    if (l is! List || zaman is! num) return null;
    for (final x in l) {
      if (x is Map && x['bitis'] is num && zaman <= (x['bitis'] as num)) {
        return x['ajan'] as String?;
      }
    }
    return null;
  }

  /// Projeden bağımsız Asistan oturumu (Codex konuşur, ağır işi Claude yapar).
  bool get asistan => _ozet['asistan'] == true;

  /// Yankı modu: Codex konuşur ve yönetir, işi Claude yapar (Asistan hep böyle).
  bool get yanki => _ozet['yanki'] == true || asistan;

  /// Yankı'daki Claude'un modeli ve düşünme gücü (yoksa Opus, varsayılan güç).
  String? get claudeModel => _ozet['claude_model'] as String?;
  String? get claudeEffort => _ozet['claude_effort'] as String?;

  /// 'claude' ya da 'codex'.
  String get isci => (_ozet['isci'] as String?) ?? 'claude';

  /// Bu sohbetin Yankı seçimleri (ses ajanı oturumun kendi modelidir).
  YankiSecimi get yankiSecimi => YankiSecimi(
    ajanModel: model,
    ajanEffort: effort,
    isci: isci,
    claudeModel: claudeModel,
    claudeEffort: claudeEffort,
    yazili: (_ozet['yazili'] as String?) ?? 'codex',
    yaziliModel: _ozet['yazili_model'] as String?,
    yaziliEffort: _ozet['yazili_effort'] as String?,
    durumNotu: (_ozet['durum_notu'] as String?) ?? 'onemli',
  );

  /// Yankı seçimlerinden değişenleri köprüye yaz. İşi yapan değişince
  /// Codex yeniden başlar, sohbet sürer.
  Future<void> yankiDegistir(YankiSecimi yeni) async {
    final eski = yankiSecimi;
    if (yeni.ajanModel != eski.ajanModel ||
        yeni.ajanEffort != eski.ajanEffort) {
      await ayarla({'model': yeni.ajanModel, 'effort': yeni.ajanEffort});
    }
    final once = eski.kopruAlanlari();
    final fark = {
      for (final e in yeni.kopruAlanlari().entries)
        if (once[e.key] != e.value) e.key: e.value,
    };
    if (fark.isEmpty) return;
    final r = await istemci.iste('yanki_ayar', {'oturum': id, ...fark});
    _ozet = (r['oturum'] as Map).cast<String, dynamic>();
    notifyListeners();
  }

  /// Asistan'ın denetlediği kayıtlı sunucu; yoksa null.
  String? get cihaz => _ozet['cihaz'] as String?;

  /// Seçili cihazda bulunan LifeOS MCP'leri ('lifeos', 'folio').
  List<String> get cihazAraclari =>
      ((_ozet['cihaz_mcp'] as Map?) ?? const {}).keys.cast<String>().toList();

  bool cihazDegisiyor = false;

  /// Asistan'ın cihazını değiştir: köprü o makinede LifeOS ve Folio'yu arar,
  /// bulduklarını SSH üzerinden bağlar. Sesli konuşma açıksa kapanır.
  Future<List<String>> cihazSec(String? cihaz) async {
    cihazDegisiyor = true;
    notifyListeners();
    try {
      if (ses.acik) await ses.bitir();
      final r = await istemci.iste('asistan_cihaz', {
        'oturum': id,
        'cihaz': cihaz,
      });
      _ozet = (r['oturum'] as Map).cast<String, dynamic>();
      return ((r['araclar'] as List?) ?? const []).cast<String>();
    } finally {
      cihazDegisiyor = false;
      notifyListeners();
    }
  }

  /// Bu sohbetin sesli konuşması (Codex oturumlarında; uzak sunucuda da).
  SesliKonusma get ses => _ses ??= SesliKonusma(
    istemci,
    id,
    ajanCalisiyor: () => calisiyor,
    isVer: (istek) => gonder(istek, sesle: true),
    isiDurdur: durdur,
    bekleyenOnay: () {
      for (final o in ogeler.reversed) {
        if (o is OnayOge && !o.kapandi) return (rid: o.rid);
      }
      return null;
    },
    onayVer: (rid, karar) async {
      final o = _onaylar[rid];
      if (o != null && !o.kapandi) await onayla(o, karar);
    },
  );
  SesliKonusma? _ses;

  /// Ses bu sohbette açılabilir mi: Gemini her sohbette, Codex'in sesi
  /// yalnız Codex oturumlarında.
  bool sesDestekleniyor(String kaynak) => kaynak == 'gemini' || ajan == 'codex';

  /// Bu oturumda değişen ya da üretilen dosyalar, en yenisi önce.
  /// Sağ paneldeki Çıktılar: ajanın gönderdiği ve derlediği paketler, ürettiği
  /// resimler ve belgeler (en yenisi başta).
  List<Oge> get ciktilar {
    final gorulen = <String>{};
    return [
      for (final o in _panelOgeleri)
        if (o is TeslimOge) ...[
          if (gorulen.add('teslim ${o.id}')) o,
        ] else if (o is DosyaOge &&
            gorulen.add(o.yol) &&
            o.eylem != 'silindi' &&
            ciktiDosyasi(o.yol))
          o,
    ];
  }

  List<DosyaOge> get dosyalar {
    final gorulen = <String>{};
    return [
      for (final o in _panelOgeleri)
        if (o is DosyaOge && gorulen.add(o.yol) && o.eylem != 'silindi') o,
    ];
  }

  /// En yeniden eskiye; ekranda henüz olmayan bölümlerdekiler dahil.
  Iterable<Oge> get _panelOgeleri =>
      ogeler.reversed.followedBy(_eskiDosyalar.reversed);

  /// Sağ panel açılınca: sohbetin tamamındaki dosyalar ve çıktılar.
  Future<void> dosyalariGetir() {
    _dosyalarIstendi = true;
    return _dosyaIstegi ??= _dosyalariGetir().whenComplete(
      () => _dosyaIstegi = null,
    );
  }

  Future<void>? _dosyaIstegi;
  bool _dosyalarIstendi = false;
  int? _dosyaKurulumu; // liste bu kurulum için geldi

  Future<void> _dosyalariGetir() async {
    if (_yukleme case final y?) await y; // eskisi var mı, geçmişle belli olur
    if (!_eskiVar || _kapandi) return;
    try {
      final k = kurulum;
      final r = await istemci.iste('sohbet_dosyalari', {'oturum': id});
      if (_kapandi) return;
      if (k != kurulum) return await _dosyalariGetir(); // arada baştan kuruldu
      final b = Sohbet._bolum(istemci, _ozet);
      for (final e in (r['olaylar'] as List)) {
        b.isle((e as Map).cast<String, dynamic>(), bildir: false);
      }
      _eskiDosyalar = b.ogeler;
      _dosyaKurulumu = k;
      notifyListeners();
    } catch (_) {} // liste yüklenen bölümlerden görünür
  }

  /// Yanıttaki göreli yolun tam hali, henüz yüklenmemiş bölümlerde de aranır.
  Future<String?> yoluBul(String goreli) async {
    if (!_eskiVar) return null;
    try {
      final r = await istemci.iste('sohbette_yol', {
        'oturum': id,
        'goreli': goreli,
      });
      return r['yol'] as String?;
    } catch (_) {
      return null;
    }
  }

  void _canli(Map<String, dynamic> m) {
    if (_kapandi) return;
    if (_yukleme != null) {
      _bekleyenCanli.add(m); // geçmişin yanıtından sonra, sırasıyla
      return;
    }
    if (eskidi) {
      // Arada kaçan olaylar var: bu olay da onlarla birlikte kayıttan gelir.
      // Bellekte duran sohbet açılınca, ekrandaki şimdi (az önce alınamadıysa
      // birkaç saniye sonra) tazelenir.
      if (_arkada || _yenidenDene != null) return;
      _bekleyenCanli.add(m);
      unawaited(gecmisiYukle());
      return;
    }
    final yer = m['kayit_sonu'];
    if (yer is int) {
      if (_son case final s? when yer <= s) return; // geçmişle zaten geldi
      if (_son != null) _son = yer;
    }
    isle(m);
  }

  Timer? _yenidenDene;

  /// Geçmişi yükler. Elimizde bir bölüm varsa yalnız sonrasını ister.
  Future<void> gecmisiYukle() {
    _yenidenDene?.cancel();
    _yenidenDene = null;
    return _yukleme ??= _gecmisiYukle().whenComplete(_yuklemeBitti);
  }

  void _yuklemeBitti() {
    _yukleme = null;
    final bekleyen = [..._bekleyenCanli];
    _bekleyenCanli.clear();
    if (_kapandi) return;
    if (eskidi) {
      // Alınamadı. Bekleyenler işlenmez: araya boşluk girer, sonraki istek de
      // o boşluğu atlardı. Hepsi kayıtta, sonraki denemede gelir.
      if (!_arkada && ogeler.isNotEmpty) {
        _yenidenDene = Timer(const Duration(seconds: 5), () {
          _yenidenDene = null;
          if (!_arkada && !_kapandi) unawaited(gecmisiYukle());
        });
      }
    } else {
      bekleyen.forEach(_canli);
    }
    notifyListeners();
  }

  Future<void> _gecmisiYukle() async {
    // Yeniden bağlanınca sessizce yenilenir; yükleme göstergesi yalnız
    // sohbet boşken (ilk açılış) çıkar, kaydırma yeri korunur.
    yukleniyor = ogeler.isEmpty;
    yuklemeHatasi = null;
    eskidi = true; // yanıt gelene dek
    if (yukleniyor) scheduleMicrotask(_bildir);
    try {
      if (ogeler.isEmpty && onbellek != null) {
        final e = await onbellek!.oku(id);
        if (e != null && !_kapandi) {
          _bastanKur(e, ozetten: false);
          yukleniyor = ogeler.isEmpty;
          _bildir();
        }
      }
      final sonra = _son;
      final r = await istemci.iste('gecmis', {
        'oturum': id,
        'parca': true,
        'sonra': ?sonra,
      });
      if (_kapandi) return;
      _ozet = (r['oturum'] as Map).cast<String, dynamic>();
      if (r['devam'] == true) {
        for (final e in (r['olaylar'] as List)) {
          isle((e as Map).cast<String, dynamic>(), bildir: false);
        }
        _son = r['son'] as int;
        _onaylariEsitle(r);
        unawaited(onbellek?.ekle(id, sonra!, r));
      } else {
        _bastanKur(r);
        // Eski köprü olayların yerini söylemez: beklerken gelenler zaten
        // bu geçmişin içinde.
        if (_son == null) {
          _bekleyenCanli.clear();
        } else {
          unawaited(onbellek?.yaz(id, r));
        }
      }
      _anlikEsitle();
      eskidi = false;
      // İstek kopan bağlantıda kaybolduysa da yeniden istenir.
      if (_dosyalarIstendi && _dosyaKurulumu != kurulum) {
        unawaited(dosyalariGetir());
      }
    } catch (e) {
      yuklemeHatasi = '$e';
    } finally {
      yukleniyor = false;
    }
  }

  void _bildir() {
    if (!_kapandi) notifyListeners();
  }

  void _bastanKur(Map<String, dynamic> r, {bool ozetten = true}) {
    ogeler.clear();
    _metinler.clear();
    _dusunceler.clear();
    _araclar.clear();
    _onaylar.clear();
    _sahipsiz.clear();
    _biten.clear();
    _eskiDosyalar = const [];
    kurulum++;
    basaEklenen = 0;
    _bas = r['bas'] as int?;
    _son = r['son'] as int?;
    _eskiVar = r['eski'] == true;
    for (final e in (r['olaylar'] as List? ?? const [])) {
      isle((e as Map).cast<String, dynamic>(), bildir: false);
    }
    // Saklanan bölümdeki onaylar köprüye sorulana dek kapalı durur.
    _onaylariEsitle(ozetten ? r : const {});
  }

  /// Kayda yazılmayan (yalnız canlı gelen) durumlar sohbetin özetinden alınır:
  /// bağlantı yokken biten alt ajan sürüyor görünmesin, süren de bitmiş.
  void _anlikEsitle() {
    if (_ozet['baglam'] != null) _baglam = null;
    _altAjanlariEsitle();
  }

  void _altAjanlariEsitle() {
    // Yankı'nın işçisinin alt ajanları özette yer almaz.
    if (_ozet['ajan'] != 'claude') return;
    final suren = {
      for (final a in (_ozet['alt_ajanlar'] as List? ?? const []))
        if (a is Map) a['aid'],
    };
    for (final MapEntry(key: aid, value: o) in _araclar.entries) {
      if (suren.contains(aid)) {
        o.altDurum ??= 'ilerliyor';
      } else if (o.altDurum != null) {
        o.altDurum = 'bitti';
      }
    }
  }

  /// Geçmişte kalan, artık beklenmeyen onaylar kapalı görünsün.
  void _onaylariEsitle(Map<String, dynamic> r) {
    final bekleyen = ((r['bekleyen'] as List?) ?? const []).toSet();
    for (final o in _onaylar.values) {
      o.kapandi = !bekleyen.contains(o.rid);
    }
  }

  /// Bir önceki bölümü sohbetin başına ekler (yukarı kaydırınca).
  Future<void> eskileriYukle() async {
    if (!_eskiVar || eskiYukleniyor || _yukleme != null) return;
    eskiYukleniyor = true;
    eskiHatasi = null;
    final k = kurulum;
    scheduleMicrotask(_bildir);
    try {
      final r = await istemci.iste('gecmis', {
        'oturum': id,
        'parca': true,
        'once': _bas,
      });
      if (_kapandi || k != kurulum) return;
      final b = Sohbet._bolum(istemci, _ozet).._eskiVar = r['eski'] == true;
      for (final e in (r['olaylar'] as List)) {
        final m = (e as Map).cast<String, dynamic>();
        if (m['ev'] == 'onay' && _onaylar.containsKey(m['rid'])) continue;
        b.isle(m, bildir: false);
      }
      // Sonucu bizde, kartı bu bölümde olan adımlar.
      final bekleyen = [..._sahipsiz];
      _sahipsiz.clear();
      for (final m in bekleyen) {
        b.isle(m, bildir: false);
      }
      for (final o in b._onaylar.values) {
        o.kapandi = true;
      }
      b._dusunmeyiBitir();
      _sinirlariBirlestir(b);
      _sahipsiz.addAll(b._sahipsiz);
      _biten.addAll(b._biten);
      ogeler.insertAll(0, b.ogeler);
      basaEklenen += b.ogeler.length;
      b._metinler.forEach((a, o) => _metinler.putIfAbsent(a, () => o));
      b._dusunceler.forEach((a, o) => _dusunceler.putIfAbsent(a, () => o));
      b._araclar.forEach((a, o) => _araclar.putIfAbsent(a, () => o));
      b._onaylar.forEach((a, o) => _onaylar.putIfAbsent(a, () => o));
      for (final a in b._araclar.values) {
        _tamamlayiciKur(a);
      }
      for (final o in b.ogeler.whereType<KullaniciOge>()) {
        if (o._yer case final yer?) _iletiTamamla(o, yer);
      }
      _altAjanlariEsitle();
      _bas = r['bas'] as int?;
      _eskiVar = r['eski'] == true;
    } catch (e) {
      eskiHatasi = '$e';
    } finally {
      eskiYukleniyor = false;
      _bildir();
    }
  }

  /// Eski bölüm gelmediyse nedeni ("Yeniden dene" görünür).
  String? eskiHatasi;

  /// Bir bölümde başlayıp sonrakinde biten işler: eski bölümde yarım
  /// görünmesin, kartı iki kez çıkmasın.
  void _sinirlariBirlestir(Sohbet b) {
    // Bizdeki kart son hali taşır; eskisi (ör. "bekliyor" terminal) atılır.
    String? kimlik(Oge o) => switch (o) {
      TerminalIstekOge(:final tid) => 'terminal $tid',
      TeslimOge(:final id) => 'teslim $id',
      OnizlemeOge(:final id) => 'onizleme $id',
      IzlemeOge(:final id) => 'izleme $id',
      ZamanlamaOge(:final id) => 'zamanlama $id',
      TabloOge(:final id) => 'tablo $id',
      PlanOge(:final id) => 'plan $id',
      _ => null,
    };
    final bizde = {for (final o in ogeler) ?kimlik(o)};
    b.ogeler.removeWhere((o) => bizde.contains(kimlik(o)));

    final rapor = ogeler.whereType<IncelemeOge>().firstOrNull;
    final baslangic = b.ogeler.whereType<IncelemeOge>().lastOrNull;
    if (rapor != null && rapor.basiEski && baslangic != null) {
      if (baslangic.durum == 'basladi') {
        rapor
          ..plan = rapor.plan || baslangic.plan
          ..elle = baslangic.elle
          ..ust ??= baslangic.ust
          ..degerlendirme = baslangic.degerlendirme;
        b.ogeler.remove(baslangic);
      }
      rapor.basiEski = false;
    }

    // Sonuç bildirmeyen araç turuyla birlikte biter; tur bizde bitti.
    if (!calisiyor || ogeler.any((o) => o is BittiOge || o is KullaniciOge)) {
      for (final a in b._araclar.values) {
        a.bitti = true;
      }
    }
  }

  /// Tamamlanmış metin ve düşünceler: yolda kalmış bir parçaları sonradan
  /// gelirse eklenmez.
  final _biten = <String>{};

  void _tamamlayiciKur(AracOge a) {
    if (a._girdiYeri == null && a._ciktiYeri == null) return;
    a.tamamla = () async {
      final g = a._girdiYeri, c = a._ciktiYeri;
      final t = await _tamOlaylar([?g, ?c]);
      String tam(int yer, String ev, String alan) => switch (t['$yer']) {
        final Map e when e['ev'] == ev && e['aid'] == a.aid =>
          e[alan] as String,
        _ => throw StateError(tx('kayıt bulunamadı')),
      };
      if (g != null) {
        a
          ..girdi = tam(g, 'arac', 'girdi')
          .._girdiYeri = null;
      }
      if (c != null) {
        a
          ..cikti = tam(c, 'arac_sonuc', 'cikti')
          .._ciktiYeri = null;
      }
      a.tamamla = null;
      _bildir();
    };
  }

  void _iletiTamamla(KullaniciOge o, int yer) {
    o._yer = yer;
    o.tamamla = () async {
      final t = await _tamOlaylar([yer]);
      o.metin = switch (t['$yer']) {
        final Map e when e['ev'] == 'kullanici' => e['metin'] as String,
        _ => throw StateError(tx('kayıt bulunamadı')),
      };
      o._yer = null;
      o.tamamla = null;
      _bildir();
    };
  }

  Future<Map> _tamOlaylar(List<int> yerler) async {
    final r = await istemci.iste('gecmis_tam', {
      'oturum': id,
      'yerler': yerler,
    });
    return r['olaylar'] as Map;
  }

  void isle(Map<String, dynamic> e, {bool bildir = true}) {
    final once = ogeler.length;
    _isle(e);
    if (ogeler.length > once) {
      final kaynak = e['kaynak'] is String
          ? e['kaynak'] as String
          : _oZamankiAjan(e['zaman']);
      if (kaynak != null) {
        for (final o in ogeler.skip(once)) {
          o.kaynak = kaynak;
        }
      }
    }
    if (bildir) notifyListeners();
  }

  void _isle(Map<String, dynamic> e) {
    if (const {
      'parca',
      'metin',
      'arac',
      'arac_sonuc',
      'dusunce_parca',
      'bitti',
    }.contains(e['ev'])) {
      yeniden = null;
    }
    if (e['ev'] == 'kullanici' ||
        (e['ev'] == 'durum' && e['durum'] == 'calisiyor')) {
      oneri = null;
    }
    switch (e['ev']) {
      case 'oneri':
        oneri = e['metin'] as String?;
      case 'tur_kaydi':
        ogeler.add(
          TurKaydiOge(
            (e['tur_no'] as num?)?.toInt() ?? 0,
            (e['sayi'] as num?)?.toInt() ?? 0,
            ((e['dosyalar'] as List?) ?? const []).cast<String>(),
          ),
        );
      case 'tur_geri_alindi':
        var bulundu = false;
        for (final o in ogeler.whereType<TurKaydiOge>()) {
          if (o.no != e['tur_no']) continue;
          o.geriAlindi = e['ileri'] != true;
          bulundu = true;
        }
        if (!bulundu && _eskiVar) _sahipsiz.add(e);
      case 'baglam':
        _baglam = {
          for (final k in const ['kullanilan', 'ust', 'yuzde', 'sikistirma'])
            k: e[k],
        };
      case 'yeniden':
        yeniden = (
          (e['deneme'] as num?)?.toInt() ?? 1,
          (e['ust'] as num?)?.toInt(),
        );
      case 'kullanici':
        // bulgular yazana gitti: son inceleme kartı "iletildi"
        if (e['inceleme'] != null) {
          _incelemeIletildi();
        }
        final ileti = KullaniciOge(
          e['metin'] as String? ?? '',
          ((e['ekler'] as List?) ?? const []).cast<String>(),
          inceleme: (e['inceleme'] as Map?)?.cast<String, dynamic>(),
          mesaj: e['mesaj'] as String?,
        );
        if (e['kisa'] case final int yer) _iletiTamamla(ileti, yer);
        ogeler.add(ileti);
      case 'gonderilemedi':
        // Ajan mesajı almadı: metin yazma kutusuna döndü, sohbette kalmasın.
        final i = ogeler.lastIndexWhere(
          (o) => o is KullaniciOge && o.mesaj == e['mesaj'],
        );
        if (i >= 0) {
          ogeler.removeAt(i);
        } else if (_eskiVar) {
          _sahipsiz.add(e);
        }
      case 'inceleme':
        _incelemeIsle(e);
      case 'plan':
        final id = e['id'] as String? ?? '';
        if (ogeler.whereType<PlanOge>().any((x) => x.id == id)) break;
        ogeler.add(
          PlanOge(
            id: id,
            metin: e['metin'] as String? ?? '',
            planKaynagi: e['kaynak'] as String? ?? 'metin',
          ),
        );
      case 'teslim':
        final id = e['id'] as String? ?? '';
        if (ogeler.whereType<TeslimOge>().any((x) => x.id == id)) break;
        // Aynı turda aynı dosya iki kez gelmesin: ajanın gönderdiği APK tur
        // sonunda derleme çıktısı olarak da yakalanır (eski köprüler).
        final ad = e['ad'] as String? ?? 'dosya';
        final boyut = (e['boyut'] as num?)?.toInt() ?? 0;
        final anahtar = e['anahtar'] as String?;
        if (e['makine'] == null &&
            ogeler.reversed
                .takeWhile((x) => x is! KullaniciOge)
                .whereType<TeslimOge>()
                .any(
                  (x) =>
                      x.makine == null &&
                      x.ad == ad &&
                      x.boyut == boyut &&
                      // GitHub'daki iki ayrı derleme aynı ad ve boyda olabilir.
                      (anahtar == null || x.anahtar == anahtar),
                )) {
          break;
        }
        ogeler.add(
          TeslimOge(
            id: id,
            ad: ad,
            boyut: boyut,
            aciklama: e['aciklama'] as String? ?? '',
            yol: e['yol'] as String?,
            apk: e['apk'] == true,
            makine: e['makine'] as String?,
            hedef: e['hedef'] as String?,
            zaman: (e['zaman'] as num?)?.toDouble(),
            cikis: e['cikis'] as String?,
            goreli: e['goreli'] as String?,
            github: e['github'] == true,
            zip: e['zip'] as String?,
            anahtar: anahtar,
          ),
        );
      case 'onizleme':
        final id = e['id'] as String? ?? '';
        if (ogeler.whereType<OnizlemeOge>().any((x) => x.id == id)) break;
        final yollar = ((e['yollar'] as List?) ?? const []).cast<String>();
        if (yollar.isEmpty) break;
        ogeler.add(
          OnizlemeOge(
            id: id,
            baslik: e['baslik'] as String? ?? '',
            yollar: yollar,
            cihaz: e['cihaz'] as String?,
            tarayici: e['tur'] == 'tarayici',
            adim: (e['adim'] as num?)?.toInt() ?? 0,
            sorun: (e['sorun'] as num?)?.toInt() ?? 0,
          ),
        );
      case 'izleme':
        final id = e['id'] as String? ?? '';
        var o = ogeler
            .whereType<IzlemeOge>()
            .where((x) => x.id == id)
            .firstOrNull;
        if (o == null) {
          o = IzlemeOge(
            id: id,
            ad: e['ad'] as String? ?? '',
            komut: e['komut'] as String? ?? '',
            makine: e['makine'] as String?,
            basladi: (e['basladi'] as num?)?.toDouble() ?? 0,
          );
          ogeler.add(o);
        }
        o
          ..durum = e['durum'] as String? ?? o.durum
          ..kod = (e['kod'] as num?)?.toInt() ?? o.kod
          ..sure = (e['sure'] as num?)?.toDouble() ?? o.sure
          ..cikti = e['cikti'] as String? ?? o.cikti;
      case 'zamanlama':
        final id = e['id'] as String? ?? '';
        final is_ = ((e['is'] as Map?) ?? const {}).cast<String, dynamic>();
        final durum = e['durum'] as String? ?? 'acik';
        final o = ogeler
            .whereType<ZamanlamaOge>()
            .where((x) => x.id == id)
            .firstOrNull;
        if (o == null) {
          ogeler.add(ZamanlamaOge(id, is_, durum));
        } else {
          o
            ..is_ = is_
            ..durum = durum;
        }
      case 'tablo':
        final id = e['id'] as String? ?? '';
        if (ogeler.whereType<TabloOge>().any((x) => x.id == id)) break;
        ogeler.add(
          TabloOge(
            id: id,
            baslik: e['baslik'] as String? ?? '',
            sorgu: e['sorgu'] as String? ?? '',
            kolonlar: ((e['kolonlar'] as List?) ?? const []).cast<String>(),
            satirlar: [
              for (final x in (e['satirlar'] as List?) ?? const [])
                (x as List).cast<Object?>(),
            ],
            fazla: e['fazla'] == true,
          ),
        );
      case 'terminal_istek':
        final tid = e['tid'] as String? ?? '';
        var o = ogeler
            .whereType<TerminalIstekOge>()
            .where((x) => x.tid == tid)
            .firstOrNull;
        if (o == null) {
          o = TerminalIstekOge(
            tid,
            e['komut'] as String? ?? '',
            e['neden'] as String? ?? '',
            e['sunucu'] as String?,
          );
          ogeler.add(o);
        }
        o
          ..durum = e['durum'] as String? ?? o.durum
          ..kod = (e['kod'] as num?)?.toInt() ?? o.kod;
      case 'parca':
        _dusunmeyiBitir();
        final anahtar = e['anahtar'] as String? ?? '';
        if (_biten.contains(anahtar)) break;
        final var_ = _metinler[anahtar];
        if (var_ != null) {
          var_.metin += e['metin'] as String? ?? '';
        } else {
          final o = MetinOge(
            anahtar,
            e['metin'] as String? ?? '',
            akiyor: true,
          );
          _metinler[anahtar] = o;
          ogeler.add(o);
        }
      case 'metin':
        final anahtar = e['anahtar'] as String? ?? '';
        if (anahtar.isNotEmpty) _biten.add(anahtar);
        final var_ = _metinler[anahtar];
        if (var_ != null) {
          var_
            ..metin = e['metin'] as String? ?? ''
            ..akiyor = false;
        } else {
          final o = MetinOge(anahtar, e['metin'] as String? ?? '');
          _metinler[anahtar] = o;
          ogeler.add(o);
        }
      case 'dusunce_parca':
        final anahtar = e['anahtar'] as String? ?? '';
        if (_biten.contains(anahtar)) break;
        final var_ = _dusunceler[anahtar];
        if (var_ != null) {
          var_.metin += e['metin'] as String? ?? '';
        } else {
          final o = DusunceOge(
            anahtar,
            e['metin'] as String? ?? '',
            akiyor: true,
          );
          _dusunceler[anahtar] = o;
          ogeler.add(o);
        }
      case 'dusunce':
        final anahtar = e['anahtar'] as String? ?? '';
        if (anahtar.isNotEmpty) _biten.add(anahtar);
        final metin = (e['metin'] as String? ?? '').trim();
        final var_ = _dusunceler[anahtar];
        if (var_ != null) {
          var_
            ..metin = metin.isNotEmpty ? metin : var_.metin
            ..akiyor = false
            ..bitis ??= DateTime.now();
          if (var_.metin.trim().isEmpty) {
            ogeler.remove(var_);
            _dusunceler.remove(anahtar);
          }
        } else if (metin.isNotEmpty) {
          final o = DusunceOge(anahtar, metin);
          _dusunceler[anahtar] = o;
          ogeler.add(o);
        }
      case 'arac':
        // Alt ajanın adımı: kendi kartının altına, sohbete karışmadan.
        final ust = _araclar[e['alt']];
        if (ust == null && e['alt'] != null && _eskiVar) {
          _sahipsiz.add(e);
          break;
        }
        if (ust != null) {
          final a = AracOge(
            e['aid'] as String? ?? '',
            e['ad'] as String? ?? '?',
            e['ozet'] as String? ?? '',
            e['girdi'] as String? ?? '',
          );
          a._girdiYeri = e['kisa'] as int?;
          _tamamlayiciKur(a);
          _araclar[a.aid] = a;
          ust.altlar.add(a);
          break;
        }
        // araç başladıysa önceki düşünme bitmiştir
        _dusunmeyiBitir();
        final o = AracOge(
          e['aid'] as String? ?? '',
          e['ad'] as String? ?? '?',
          e['ozet'] as String? ?? '',
          e['girdi'] as String? ?? '',
        );
        o._girdiYeri = e['kisa'] as int?;
        _tamamlayiciKur(o);
        _araclar[o.aid] = o;
        ogeler.add(o);
      case 'arac_sonuc':
        final o = _araclar[e['aid']];
        if (o != null) {
          o
            ..cikti = e['cikti'] as String?
            ..hata = e['hata'] == true
            ..bitti = true
            .._ciktiYeri = e['kisa'] as int?;
          _tamamlayiciKur(o);
        } else if (_eskiVar) {
          _sahipsiz.add(e);
        }
      case 'alt_ajan':
        final o = _araclar[e['aid']];
        if (o != null) {
          o.altDurum = e['durum'] as String?;
          if (e['arka'] == true) o.arka = true;
        } else if (_eskiVar) {
          _sahipsiz.add(e);
        }
      case 'onay':
        final o = OnayOge(
          e['rid'] as String,
          e['arac'] as String? ?? '?',
          e['ozet'] as String? ?? '',
          e['girdi'] as String? ?? '',
          e['neden'] as String? ?? '',
          guven: e['tur'] == 'guven',
        );
        // Aynı onay yeniden geldiyse açık kartının yerini alır.
        if (_onaylar[o.rid] case final eski? when !eski.kapandi) {
          ogeler.remove(eski);
        }
        _onaylar[o.rid] = o;
        ogeler.add(o);
      case 'onay_kapandi':
        _onaylar[e['rid']]?.kapandi = true;
      case 'dosyalar':
        // Art arda gelen dosyalar tek olayda: [göreli, eylem] ya da
        // proje dışındaysa [yol, eylem, görünen].
        final kok = e['kok'] as String? ?? '';
        for (final d in (e['liste'] as List).cast<List>()) {
          final ic = d[0] as String;
          ogeler.add(
            d.length > 2
                ? DosyaOge(ic, d[2] as String, d[1] as String)
                : DosyaOge('$kok$ic', ic, d[1] as String),
          );
        }
      case 'dosya':
        ogeler.add(
          DosyaOge(
            e['yol'] as String,
            e['goreli'] as String? ?? e['yol'] as String,
            e['eylem'] as String? ?? 'degisti',
          ),
        );
      case 'bitti':
        for (final m in _metinler.values) {
          m.akiyor = false;
        }
        for (final a in _araclar.values) {
          a.bitti = true;
        }
        _dusunmeyiBitir();
        _dusunceler.removeWhere((_, d) {
          final bos = d.metin.trim().isEmpty;
          if (bos) ogeler.remove(d);
          return bos;
        });
        sikistiriliyor = false;
        final kota = KotaDurusu.json(e['kota']);
        if (kota != null) _kotaYazisiniKaldir(e['hata'] as String? ?? '');
        // Yalnız sıkıştırma turuysa "bitti" satırı eklenmez: özetleme satırı yeter.
        if (ogeler.lastOrNull is! SikistirmaOge || e['hata'] != null) {
          ogeler.add(
            BittiOge(
              e['hata'] as String?,
              (e['maliyet'] as num?)?.toDouble(),
              kota: kota,
            ),
          );
        }
      case 'ajan_degisti':
        final ajan = e['ajan'] as String, onceki = e['onceki'] as String;
        for (final o in ogeler) {
          o.kaynak ??= onceki;
        }
        // Arada iş yapılmadan yeniden değiştiyse tek çizgi (geri dönüldüyse
        // hiç) kalır.
        // Başlayamayan geçişin bıraktığı soru ve uyarılar iş sayılmaz.
        var ilk = onceki;
        for (var i = ogeler.length - 1; i >= 0; i--) {
          final o = ogeler[i];
          if (o is GecisOge) {
            ilk = o.onceki;
            ogeler.removeAt(i);
          } else if (o is! OnayOge && o is! UyariOge) {
            break;
          }
        }
        if (ilk != ajan) ogeler.add(GecisOge(ajan, ilk));
      case 'sikistiriliyor':
        sikistiriliyor = true;
      case 'sikistirildi':
        sikistiriliyor = false;
        ogeler.add(
          SikistirmaOge(
            elle: e['tetik'] == 'manual',
            once: (e['once'] as num?)?.toInt(),
            sonra: (e['sonra'] as num?)?.toInt(),
          ),
        );
      case 'uyari':
        ogeler.add(
          UyariOge(
            e['metin'] as String? ?? '',
            bilgi: e['bilgi'] == true,
            ssh: (e['ssh'] as Map?)?.cast<String, dynamic>(),
            kur: (e['kur'] as Map?)?.cast<String, dynamic>(),
          ),
        );
      case 'durum':
        if (e['durum'] == 'calisiyor' && !calisiyor) turBasi = DateTime.now();
        _ozet = {..._ozet, 'durum': e['durum']};
      case 'oturum':
        final onceki = ajan;
        _ozet = (e['ozet'] as Map).cast<String, dynamic>();
        if (ajan != onceki) {
          // Bunlar öteki ajanın konuşmasınındı.
          _baglam = null;
          oneri = null;
          elleInceleyen = null;
        }
        _altAjanlariEsitle();
      default:
        return;
    }
  }

  /// Ajan sınırı söyleyen yazıyı turun sonundan önce ayrıca yazar: kart
  /// aynı şeyi gösteriyor, ikinci kez görünmesin.
  void _kotaYazisiniKaldir(String hata) {
    final h = hata.trim();
    if (h.isEmpty) return;
    for (var i = ogeler.length - 1; i >= 0 && i >= ogeler.length - 6; i--) {
      final o = ogeler[i];
      if (o is KullaniciOge || o is BittiOge) return;
      final metin = switch (o) {
        UyariOge(:final metin) || MetinOge(:final metin) => metin.trim(),
        _ => '',
      };
      if (metin.isEmpty || metin != h && !h.endsWith(metin)) continue;
      ogeler.removeAt(i);
      if (o is MetinOge) _metinler.remove(o.anahtar);
    }
  }

  void _incelemeIletildi() {
    final son = ogeler.reversed.whereType<IncelemeOge>().firstOrNull;
    if (son == null && _eskiVar) {
      _sahipsiz.add({'ev': 'inceleme', 'durum': 'iletildi'});
    }
    son?.iletildi = true;
  }

  void _incelemeIsle(Map<String, dynamic> e) {
    final durum = e['durum'] as String?;
    if (durum == 'basladi') {
      ogeler.add(
        IncelemeOge(
          ajan: e['ajan'] as String? ?? 'claude',
          model: e['model'] as String?,
          sayi: (e['sayi'] as num?)?.toInt(),
          ust: (e['ust'] as num?)?.toInt(),
          elle: e['elle'] == true,
          degerlendirme: e['degerlendirme'] as String? ?? '',
          plan: e['plan'] == true,
        ),
      );
      return;
    }
    if (durum == 'iletildi') return _incelemeIletildi();
    if (durum == 'bitti') {
      // Tek incelemede onay: sonuç satırı gereksiz, kartın kendisi söyler.
      final son = ogeler.lastOrNull;
      if (e['karar'] == 'rapor') return; // yalnız rapor: kart yeter
      if (e['karar'] == 'onay' &&
          son is IncelemeOge &&
          son.karar == 'onay' &&
          (e['sayi'] as num?)?.toInt() == 1) {
        return;
      }
      ogeler.add(
        IncelemeSonucOge(
          karar: e['karar'] as String? ?? 'onay',
          acik: (e['acik'] as num?)?.toInt() ?? 0,
          notlar: (e['notlar'] as num?)?.toInt() ?? 0,
          ajan: e['ajan'] as String?,
          sayi: (e['sayi'] as num?)?.toInt(),
        ),
      );
      return;
    }
    // rapor ya da hata: açık (sürmekte olan) inceleme kartını güncelle.
    var kart = ogeler.reversed
        .whereType<IncelemeOge>()
        .where((o) => o.durum == 'basladi')
        .firstOrNull;
    if (kart == null) {
      kart = IncelemeOge(
        ajan: e['ajan'] as String? ?? 'claude',
        model: e['model'] as String?,
        sayi: (e['sayi'] as num?)?.toInt(),
        ust: (e['ust'] as num?)?.toInt(),
        basiEski: _eskiVar && !ogeler.any((o) => o is IncelemeOge),
      );
      ogeler.add(kart);
    }
    kart.durum = durum == 'hata' ? 'hata' : 'rapor';
    kart.hata = e['hata'] as String?;
    kart.karar = e['karar'] as String?;
    kart.rapor = e['rapor'] as String?;
    if (e['plan'] == true) kart.plan = true;
    kart.metin = e['metin'] as String? ?? '';
    kart.ozet = e['ozet'] as String? ?? '';
    kart.bulgular = [
      for (final b in (e['bulgular'] as List?) ?? const [])
        if (b is Map) Bulgu.json(b),
    ];
  }

  /// Bu sohbetin çapraz inceleme ayarı ({ajan, model, effort, bicim, tur});
  /// kapalıysa null.
  Map<String, dynamic>? get inceleme =>
      (_ozet['inceleme'] as Map?)?.cast<String, dynamic>();

  /// İnceleme sürüyor mu (yazan ajan boştayken de "inceliyor" gösterilir).
  bool get inceleniyor =>
      ogeler.reversed.whereType<IncelemeOge>().firstOrNull?.durum == 'basladi';

  Future<void> incelemeAyarla(Map<String, dynamic>? ayar) async {
    final r = await istemci.iste('inceleme_ayarla', {
      'oturum': id,
      'inceleme': ayar,
    });
    _ozet = (r['oturum'] as Map).cast<String, dynamic>();
    elleInceleyen = null;
    notifyListeners();
  }

  /// Bu sohbette düğmenin listesinden seçilen inceleyen; otomatik incelemenin
  /// ayarını değiştirmez.
  String? elleInceleyen;

  /// Son turun (yoksa commit edilmemiş farkın) tek seferlik incelemesi. [ajan]
  /// sohbetin ayarındaki değilse o ajanın varsayılan modeliyle inceler.
  Future<void> incelet(String ajan) => istemci.iste('incelet', {
    'oturum': id,
    if (inceleme?['ajan'] != ajan)
      'inceleme': {
        'ajan': ajan,
        'bicim': inceleme?['bicim'] ?? 'oto',
        'tur': inceleme?['tur'] ?? 3,
      },
  });

  /// Son incelemenin kartta görünen bütün bulgularını (notlar da) yazan ajana
  /// gönder: düzeltsin, düzeltme turu yeniden incelensin.
  Future<void> incelemeIlet(IncelemeOge kart) => istemci.iste('inceleme_ilet', {
    'oturum': id,
    'notlar': true,
    'rapor': ?kart.rapor,
  });

  void _dusunmeyiBitir() {
    for (final d in _dusunceler.values) {
      if (d.akiyor) {
        d
          ..akiyor = false
          ..bitis = DateTime.now();
      }
    }
  }

  /// Ajanın şu an ne yaptığı, kısa bir cümleyle; çalışmıyorsa null.
  ({String metin, String? ayrinti, bool onay})? get etkinlik {
    if (!calisiyor) return null;
    if (sikistiriliyor) {
      return (metin: tx('Bağlam özetleniyor'), ayrinti: null, onay: false);
    }
    final y = yeniden;
    if (y != null) {
      return (
        metin: tx('Yanıt alınamadı, yeniden deniyor'),
        ayrinti: '${y.$1}${y.$2 != null ? '/${y.$2}' : ''}',
        onay: false,
      );
    }
    for (final o in ogeler.reversed) {
      if (o is AracOge && o.altSuruyor) {
        final son = o.altlar.lastOrNull;
        return (
          metin: son == null
              ? tx('Alt ajan çalışıyor')
              : tx('Alt ajan · {eylem}', {
                  'eylem': aracEylemi(son.ad).toLowerCase(),
                }),
          ayrinti: son?.ozet ?? o.ozet,
          onay: false,
        );
      }
      switch (o) {
        case OnayOge(kapandi: false, :final ozet):
          return (metin: tx('Onayın bekleniyor'), ayrinti: ozet, onay: true);
        case AracOge(bitti: false, :final ad, :final ozet):
          return (metin: aracEylemi(ad), ayrinti: ozet, onay: false);
        case DusunceOge(akiyor: true):
          return (metin: tx('Düşünüyor'), ayrinti: null, onay: false);
        case MetinOge(akiyor: true):
          return (metin: tx('Yazıyor'), ayrinti: null, onay: false);
        case KullaniciOge():
          return (metin: tx('Başlıyor'), ayrinti: null, onay: false);
        default:
          return (
            metin: tx('Sıradaki adımı düşünüyor'),
            ayrinti: null,
            onay: false,
          );
      }
    }
    return (metin: tx('Çalışıyor'), ayrinti: null, onay: false);
  }

  /// [sesle]: işi Gemini sesi verdi; Yankı'da araya Codex girmeden doğrudan
  /// işi yapana gider.
  Future<void> gonder(
    String metin, {
    List<String> ekler = const [],
    bool sesle = false,
  }) async {
    final onceki = _ozet['durum'];
    turBasi = DateTime.now();
    _ozet = {..._ozet, 'durum': 'calisiyor'};
    notifyListeners();
    try {
      await istemci.mesajGonder({
        'oturum': id,
        'metin': metin,
        'ekler': ekler,
        if (sesle) 'sesle': true,
      });
    } catch (_) {
      // Ulaşmadı: "çalışıyor" göstergesi takılı kalmasın.
      _ozet = {..._ozet, 'durum': onceki};
      notifyListeners();
      rethrow;
    }
  }

  Future<void> durdur() => istemci.iste('durdur', {'oturum': id});

  /// İstek yoldayken kartın düğmeleri bekler.
  bool kotaIsleniyor = false;

  Future<void> _kotaIstegi(
    String op, [
    Map<String, Object?> m = const {},
  ]) async {
    if (kotaIsleniyor) return;
    kotaIsleniyor = true;
    _bildir();
    try {
      // Sonuç köprünün olaylarıyla gelir (sohbetin özeti, çalışma durumu).
      await istemci.iste(op, {'oturum': id, ...m});
    } finally {
      kotaIsleniyor = false;
      _bildir();
    }
  }

  /// Yarıda kalan işi [ajan] (yoksa şimdiki) kaldığı yerden sürdürür;
  /// [surdur] false ise yalnız ajan değişir ("Claude'a dön").
  Future<void> kotaSurdur(String? ajan, {bool surdur = true}) =>
      _kotaIstegi('kota_surdur', {'ajan': ?ajan, if (!surdur) 'surdur': false});

  /// Kota açılınca iş kendiliğinden sürsün ([acik]) ya da vazgeçildi.
  Future<void> kotayiBekle(bool acik) =>
      _kotaIstegi('kota_bekle', {'acik': acik});

  /// "Claude'a dön" şeridini kapatır.
  Future<void> kotaDonmeKapat() => _kotaIstegi('kota_donme');

  /// Plana geçmeden önceki kip (plan akışında "Uygula" buna döner).
  String? get planOncesi => _ozet['plan_oncesi'] as String?;

  /// Plan akışı: kipi plandan önceki hâline döndürür ve planı uygulatır.
  Future<void> planUygula(PlanOge p) async {
    p.sonuc = 'uygula';
    notifyListeners();
    try {
      await istemci.iste('plan_uygula', {'oturum': id});
    } catch (_) {
      p.sonuc = null;
      notifyListeners();
      rethrow;
    }
  }

  /// Planı projeye .atolye/plan.md olarak yazar (eskisi planlar/ altına).
  Future<String> planKaydet(PlanOge p) async {
    final r = await istemci.iste('plan_kaydet', {
      'oturum': id,
      'metin': p.metin,
    });
    p.kayit = r['yol'] as String? ?? '.atolye/plan.md';
    notifyListeners();
    return p.kayit!;
  }

  /// Bağlamı şimdi özetletir (Claude Code'un /compact'i).
  Future<void> sikistir() => istemci.iste('sikistir', {'oturum': id});

  /// Bir turun dosya değişikliklerini geri alır ([ileri]: geri almayı geri alır).
  Future<void> turGeriAl(int no, {bool ileri = false}) =>
      istemci.iste('tur_geri_al', {'oturum': id, 'tur_no': no, 'ileri': ileri});

  Future<void> onayla(OnayOge o, String karar) async {
    o
      ..karar = karar
      ..kapandi = true;
    notifyListeners();
    try {
      await istemci.iste('onay', {'oturum': id, 'rid': o.rid, 'karar': karar});
    } catch (_) {
      // Ulaşmadı: kart yeniden açılsın, ajan sonsuza dek beklemesin.
      o
        ..karar = null
        ..kapandi = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> modDegistir(String yeni) => ayarla({'mod': yeni});

  /// Model, effort ya da çalışma biçimini değiştirir; null değer CLI'ın
  /// varsayılanına döner. Ajan süreci yeni ayarla, oturum sürdürülerek açılır.
  Future<void> ayarla(Map<String, Object?> degisiklik) async {
    final r = await istemci.iste('ayar', {'oturum': id, ...degisiklik});
    _ozet = (r['oturum'] as Map).cast<String, dynamic>();
    notifyListeners();
  }

  Future<String> ekYukle(String ad, String base64Veri) async {
    final r = await istemci.iste('yukle', {
      'oturum': id,
      'ad': ad,
      'veri': base64Veri,
    });
    return r['yol'] as String;
  }

  @override
  void dispose() {
    _kapandi = true;
    _yenidenDene?.cancel();
    _bekleyenCanli.clear();
    _abone?.cancel();
    _ses?.dispose();
    super.dispose();
  }

  bool _kapandi = false;
  bool get kapandi => _kapandi;

  /// Başka sohbete geçildi: bu bellekte kalır (geri dönünce hemen açılır),
  /// sesli konuşması biter.
  void arkayaGec() {
    _arkada = true;
    _yenidenDene?.cancel();
    _yenidenDene = null;
    _ses?.dispose();
    _ses = null;
  }

  bool _arkada = false;

  /// Bellekteki sohbet yeniden açıldı.
  void oneGec(Map<String, dynamic> ozet) {
    _arkada = false;
    _ozet = ozet;
    if (eskidi || yuklemeHatasi != null) unawaited(gecmisiYukle());
  }
}

/// Araç adına göre "ne yapıyor" cümlesi.
String aracEylemi(String ad) => switch (ad) {
  'Bash' || 'Komut' => tx('Komut çalıştırıyor'),
  'Read' => tx('Dosya okuyor'),
  'Write' => tx('Dosya yazıyor'),
  'Edit' ||
  'MultiEdit' ||
  'Düzenle' ||
  'Dosya değişikliği' => tx('Dosya düzenliyor'),
  'NotebookEdit' => tx('Defteri düzenliyor'),
  'Glob' => tx('Dosya arıyor'),
  'Grep' => tx('Kodda arıyor'),
  'WebSearch' || 'webSearch' => tx('Web\'de arıyor'),
  'WebFetch' => tx('Sayfa okuyor'),
  'Task' || 'Agent' => tx('Alt görev yürütüyor'),
  'TodoWrite' => tx('Planı güncelliyor'),
  'mcpToolCall' || 'dynamicToolCall' => tx('Araç kullanıyor'),
  _ => tx('{ad} kullanıyor', {'ad': ad}),
};

/// Kullanıcıya "çıktı" sayılan dosyalar: resim, belge, tablo, ses, video,
/// arşiv ve paketler (kaynak kod değil).
bool ciktiDosyasi(String yol) {
  final i = yol.lastIndexOf('.');
  if (i < 0) return false;
  return const {
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'svg', 'bmp', 'heic', 'avif', //
    'pdf', 'docx', 'doc', 'odt', 'rtf', 'xlsx', 'xls', 'ods', 'csv',
    'pptx', 'ppt', 'odp', 'epub', 'mp3', 'wav', 'ogg', 'm4a', 'flac',
    'mp4', 'webm', 'mov', 'mkv', 'zip', 'apk', 'aab', 'deb', 'rpm',
    'exe', 'msi', 'dmg', 'ipa', 'appimage', 'whl',
  }.contains(yol.substring(i + 1).toLowerCase());
}
