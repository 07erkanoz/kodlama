import 'dart:async';

import 'package:flutter/foundation.dart';

import '../servis/kopru_istemci.dart';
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
  KullaniciOge(this.metin, this.ekler, {this.inceleme});
  final String metin;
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
    this.elle = false,
    this.degerlendirme = '',
    this.plan = false,
  });
  final String ajan;

  /// Kod değil plan incelemesi (plan akışı).
  final bool plan;
  final String? model;
  final int? sayi;
  final int? ust;
  final bool elle;

  /// Yazan ajanın önceki bulgulara yanıtı (doğruladığı, düzelttiği, itiraz
  /// ettiği); bu inceleme onu da görerek yapıldı.
  final String degerlendirme;

  /// 'basladi' (inceliyor), 'rapor' ya da 'hata'.
  String durum = 'basladi';
  String? karar; // 'onay' | 'duzelt'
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
  });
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
}

/// Ajan tasarımlarını (HTML mockup'lar, görseller) önizlemeye koydu
/// (tasarim_goster): kart dokununca cihaz çerçevesinde açılır.
class OnizlemeOge extends Oge {
  OnizlemeOge({
    required this.id,
    required this.baslik,
    required this.yollar,
    this.cihaz,
  });
  final String id;
  final String baslik;
  final List<String> yollar;
  final String? cihaz;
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
}

class AracOge extends Oge {
  AracOge(this.aid, this.ad, this.ozet, this.girdi);
  final String aid;
  final String ad;
  final String ozet;
  final String girdi;
  String? cikti;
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
  OnayOge(this.rid, this.arac, this.ozet, this.girdi, this.neden);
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
  BittiOge(this.hata, this.maliyet);
  final String? hata;
  final double? maliyet;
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
  Sohbet(this.istemci, Map<String, dynamic> ozet) : _ozet = ozet {
    _abone = istemci.olaylar.listen((m) {
      if (m['oturum'] == id) isle(m);
    });
  }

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

  /// Dosya panelinde en son bakılan klasör ve sekme: telefonda çekmece her
  /// açılışta yeniden kurulur, kaldığı yerden açılsın diye burada tutulur.
  String? panelKlasoru;
  int panelSekmesi = 0;

  /// Geçmiş yüklenemediyse nedeni (sohbet ekranı "Yeniden dene" gösterir).
  String? yuklemeHatasi;

  /// Başlangıç ekranından gönderilip ulaşmayan ilk mesaj: yazma kutusuna
  /// geri konur ki kaybolmasın.
  ({String metin, String hata})? gonderilemedi;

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
      for (final o in ogeler.reversed)
        if (o is TeslimOge)
          o
        else if (o is DosyaOge &&
            o.eylem != 'silindi' &&
            ciktiDosyasi(o.yol) &&
            gorulen.add(o.yol))
          o,
    ];
  }

  List<DosyaOge> get dosyalar {
    final gorulen = <String>{};
    return [
      for (final o in ogeler.reversed)
        if (o is DosyaOge && o.eylem != 'silindi' && gorulen.add(o.yol)) o,
    ];
  }

  Future<void> gecmisiYukle() async {
    // Yeniden bağlanınca sessizce yenilenir; yükleme göstergesi yalnız
    // sohbet boşken (ilk açılış) çıkar, kaydırma yeri korunur.
    yukleniyor = ogeler.isEmpty;
    yuklemeHatasi = null;
    notifyListeners();
    try {
      final r = await istemci.iste('gecmis', {'oturum': id});
      _ozet = (r['oturum'] as Map).cast<String, dynamic>();
      ogeler.clear();
      _metinler.clear();
      _dusunceler.clear();
      _araclar.clear();
      _onaylar.clear();
      final bekleyen = ((r['bekleyen'] as List?) ?? const []).toSet();
      for (final e in (r['olaylar'] as List? ?? const [])) {
        isle((e as Map).cast<String, dynamic>(), bildir: false);
      }
      // geçmişte kalan, artık beklenmeyen onaylar kapalı görünsün
      for (final o in _onaylar.values) {
        if (!bekleyen.contains(o.rid)) o.kapandi = true;
      }
    } catch (e) {
      yuklemeHatasi = '$e';
    } finally {
      yukleniyor = false;
      notifyListeners();
    }
  }

  void isle(Map<String, dynamic> e, {bool bildir = true}) {
    final once = ogeler.length;
    _isle(e);
    if (ogeler.length > once && e['kaynak'] is String) {
      for (final o in ogeler.skip(once)) {
        o.kaynak = e['kaynak'] as String;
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
        for (final o in ogeler.whereType<TurKaydiOge>()) {
          if (o.no == e['tur_no']) o.geriAlindi = e['ileri'] != true;
        }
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
          ogeler.reversed.whereType<IncelemeOge>().firstOrNull?.iletildi = true;
        }
        ogeler.add(
          KullaniciOge(
            e['metin'] as String? ?? '',
            ((e['ekler'] as List?) ?? const []).cast<String>(),
            inceleme: (e['inceleme'] as Map?)?.cast<String, dynamic>(),
          ),
        );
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
        if (e['makine'] == null &&
            ogeler.reversed
                .takeWhile((x) => x is! KullaniciOge)
                .whereType<TeslimOge>()
                .any(
                  (x) => x.makine == null && x.ad == ad && x.boyut == boyut,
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
        if (ust != null) {
          final a = AracOge(
            e['aid'] as String? ?? '',
            e['ad'] as String? ?? '?',
            e['ozet'] as String? ?? '',
            e['girdi'] as String? ?? '',
          );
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
        _araclar[o.aid] = o;
        ogeler.add(o);
      case 'arac_sonuc':
        final o = _araclar[e['aid']];
        if (o != null) {
          o
            ..cikti = e['cikti'] as String?
            ..hata = e['hata'] == true
            ..bitti = true;
        }
      case 'alt_ajan':
        final o = _araclar[e['aid']];
        if (o != null) {
          o.altDurum = e['durum'] as String?;
          if (e['arka'] == true) o.arka = true;
        }
      case 'onay':
        final o = OnayOge(
          e['rid'] as String,
          e['arac'] as String? ?? '?',
          e['ozet'] as String? ?? '',
          e['girdi'] as String? ?? '',
          e['neden'] as String? ?? '',
        );
        _onaylar[o.rid] = o;
        ogeler.add(o);
      case 'onay_kapandi':
        _onaylar[e['rid']]?.kapandi = true;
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
        // Yalnız sıkıştırma turuysa "bitti" satırı eklenmez: özetleme satırı yeter.
        if (ogeler.lastOrNull is! SikistirmaOge || e['hata'] != null) {
          ogeler.add(
            BittiOge(e['hata'] as String?, (e['maliyet'] as num?)?.toDouble()),
          );
        }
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
        _ozet = (e['ozet'] as Map).cast<String, dynamic>();
      default:
        return;
    }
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
    if (durum == 'iletildi') {
      ogeler.reversed.whereType<IncelemeOge>().firstOrNull?.iletildi = true;
      return;
    }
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
      );
      ogeler.add(kart);
    }
    kart.durum = durum == 'hata' ? 'hata' : 'rapor';
    kart.hata = e['hata'] as String?;
    kart.karar = e['karar'] as String?;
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
    notifyListeners();
  }

  /// Son turun (yoksa commit edilmemiş farkın) tek seferlik incelemesi.
  Future<void> incelet() => istemci.iste('incelet', {'oturum': id});

  /// Son incelemenin bulgularını yazan ajana gönder: düzeltsin, düzeltme
  /// turu yeniden incelensin.
  Future<void> incelemeIlet({bool notlar = false}) =>
      istemci.iste('inceleme_ilet', {'oturum': id, 'notlar': notlar});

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
      await istemci.iste('gonder', {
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
    _abone?.cancel();
    _ses?.dispose();
    super.dispose();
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
