import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../model/istemler.dart';
import 'kanit.dart';

/// Uygulamanın kendi ayarları: köprü erişim anahtarı, port, kurulumun durumu.
class Ayarlar {
  Ayarlar._(this._p);
  final SharedPreferences _p;

  static Future<Ayarlar> yukle() async =>
      Ayarlar._(await SharedPreferences.getInstance());

  /// Köprüye bağlanırken kullanılan anahtar. İlk açılışta üretilir ve
  /// kurulum komutuyla Termux'taki köprüye verilir.
  String get token {
    var t = _p.getString('token');
    if (t == null || t.isEmpty) {
      final r = Random.secure();
      const harfler =
          'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
      t =
          Kanit.onek +
          List.generate(32, (_) => harfler[r.nextInt(harfler.length)]).join();
      _p.setString('token', t);
    }
    return t;
  }

  set token(String v) => _p.setString('token', v);

  /// Köprüden yanıtı gelmeyen son mesajların kimlikleri (KopruIstemci yazar).
  String? get ulasmayanMesajlar => _p.getString('ulasmayanMesajlar');
  set ulasmayanMesajlar(String? v) => v == null
      ? _p.remove('ulasmayanMesajlar')
      : _p.setString('ulasmayanMesajlar', v);

  /// Kanıt verdiği görülen köprülerin izleri (Kanit yazar).
  List<String> get kanitliKopruler =>
      _p.getStringList('kanitliKopruler') ?? const [];
  set kanitliKopruler(List<String> v) => _p.setStringList('kanitliKopruler', v);

  /// Bu cihazdan başlatılan, henüz bitmemiş ajan girişi: {makine, ajan,
  /// sunucu, kimlik, zaman}. Tarayıcıdayken uygulama kapanırsa pencere bununla
  /// döner. Köprü girişi 15 dakika bekletir; daha eskisi yok sayılır.
  Map<String, dynamic>? get surenGiris {
    try {
      final v = _p.getString('surenGiris');
      if (v == null) return null;
      final m = (jsonDecode(v) as Map).cast<String, dynamic>();
      final gecen = DateTime.now().millisecondsSinceEpoch - (m['zaman'] as num);
      return gecen.abs() < 16 * 60 * 1000 ? m : null;
    } catch (_) {
      return null;
    }
  }

  set surenGiris(Map<String, dynamic>? v) => v == null
      ? _p.remove('surenGiris')
      : _p.setString('surenGiris', jsonEncode(v));

  /// Yazma kutusundaki "/" hazır istemleri.
  List<Istem> get istemler => istemleriCoz(_p.getString('istemler'));
  set istemler(List<Istem> v) => _p.setString('istemler', istemleriYaz(v));

  /// Başka makinelerdeki Atölye köprüleri (köprü profilleri): her biri
  /// {id, ad, sunucu, port, token, makine}. Bağlantı, bu cihazın köprüsünün
  /// o sunucuya açtığı SSH tüneliyle kurulur.
  List<Map<String, dynamic>> get kopruProfilleri {
    try {
      return [
        for (final x
            in jsonDecode(_p.getString('kopruProfilleri') ?? '[]') as List)
          (x as Map).cast<String, dynamic>(),
      ];
    } catch (_) {
      return [];
    }
  }

  set kopruProfilleri(List<Map<String, dynamic>> v) =>
      _p.setString('kopruProfilleri', jsonEncode(v));

  /// Etkin köprü profilinin kimliği; null: bu cihazın köprüsü.
  String? get etkinProfil => _p.getString('etkinProfil');
  set etkinProfil(String? v) =>
      v == null ? _p.remove('etkinProfil') : _p.setString('etkinProfil', v);

  /// Genel hafızanın bu cihazdaki kopyası: makineler arasında o taşınır.
  String get genelHafiza => _p.getString('genelHafiza') ?? '';
  set genelHafiza(String v) => _p.setString('genelHafiza', v);

  /// Makine (profil kimliği ya da 'yerel') → onunla son eşitlenen genel hafıza.
  Map<String, String> get genelHafizaTabanlari {
    try {
      return (jsonDecode(_p.getString('genelHafizaTabanlari') ?? '{}') as Map)
          .cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  set genelHafizaTabanlari(Map<String, String> v) =>
      _p.setString('genelHafizaTabanlari', jsonEncode(v));

  /// Linux: kapatınca pencere gizlenip sistem tepsisinde kalsın.
  /// Kenar çubuğundaki sohbetler: projeye göre gruplu (varsayılan) ya da tarihe göre.
  bool get projeyeGoreGrupla => _p.getBool('projeyeGoreGrupla') ?? true;
  set projeyeGoreGrupla(bool v) => _p.setBool('projeyeGoreGrupla', v);

  /// Kenar çubuğunda açılmış proje grupları (proje anahtarları); gruplar kapalı gelir.
  Set<String> get acikGruplar =>
      (_p.getStringList('acikGruplar') ?? const []).toSet();
  set acikGruplar(Set<String> v) => _p.setStringList('acikGruplar', v.toList());

  /// Kurulumu kendiliğinden başlatılmış teslimler: uygulama yeniden açılınca
  /// (ör. Atölye'nin kendi güncellemesinden sonra) aynı APK yeniden inmez.
  Set<String> get kendiligindenKurulanlar =>
      (_p.getStringList('kendiligindenKurulanlar') ?? const []).toSet();
  set kendiligindenKurulanlar(Set<String> v) => _p.setStringList(
    'kendiligindenKurulanlar',
    v.toList().sublist(v.length > 50 ? v.length - 50 : 0),
  );

  /// Proje gruplarına kullanıcının verdiği adlar: proje anahtarı → ad.
  Map<String, String> get grupAdlari {
    try {
      return (jsonDecode(_p.getString('grupAdlari') ?? '{}') as Map)
          .cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  set grupAdlari(Map<String, String> v) =>
      _p.setString('grupAdlari', jsonEncode(v));

  bool get tepsideKal => _p.getBool('tepsideKal') ?? false;
  set tepsideKal(bool v) => _p.setBool('tepsideKal', v);

  /// Bu cihazın köprüsünün portu; Termux'taki ile Atölye'nin içindekinin ayrı.
  int get port =>
      yerelMotor == 'linux' ? _p.getInt('linuxPort') ?? 8775 : termuxPort;
  int get termuxPort => _p.getInt('port') ?? 8765;
  set linuxPort(int v) => _p.setInt('linuxPort', v);
  set port(int v) => _p.setInt(yerelMotor == 'linux' ? 'linuxPort' : 'port', v);

  /// Android'de bu cihazın köprüsü nerede: 'termux', 'linux' (Atölye'nin
  /// içinde) ya da 'yok' (yalnız bilgisayarlara bağlanılıyor).
  String get yerelMotor => _p.getString('yerelMotor') ?? 'termux';
  bool get yerelMotorSecildi => _p.getString('yerelMotor') != null;
  set yerelMotor(String v) => _p.setString('yerelMotor', v);

  /// Termux'tan geçiş sayfası görülüp kapatıldı (ms): "Sonra" ya da geri
  /// tuşuyla. Artık sayfa kendiliğinden açılmaz, ana ekranda şerit durur.
  int get gecisErtelendi => _p.getInt('gecisErtelendi') ?? 0;
  set gecisErtelendi(int v) => _p.setInt('gecisErtelendi', v);

  /// Kurulumda Tailscale seçildi, girişi ya da bilgisayar seçimi kaldı.
  bool get bekleyenTailscale => _p.getBool('bekleyenTailscale') ?? false;
  set bekleyenTailscale(bool v) => _p.setBool('bekleyenTailscale', v);

  /// Şerit de kapatıldı: geçiş yalnız Ayarlar'dan yapılır.
  bool get gecisKapali => _p.getBool('gecisKapali') ?? false;
  set gecisKapali(bool v) => _p.setBool('gecisKapali', v);

  /// Bu cihazdaki Linux kurulurken seçilen ajanlar; kuruldukça çıkarılır.
  List<String> get kurulacakAjanlar =>
      _p.getStringList('kurulacakAjanlar') ?? const [];
  set kurulacakAjanlar(List<String> v) =>
      _p.setStringList('kurulacakAjanlar', v);

  /// Kurulumda bu cihaza verilen ad: köprü açılınca ona yazılır.
  String? get bekleyenAd => _p.getString('bekleyenAd');
  set bekleyenAd(String? v) =>
      v == null ? _p.remove('bekleyenAd') : _p.setString('bekleyenAd', v);

  /// Uygulama dili: 'sistem' (cihazın dili), 'tr' ya da 'en'.
  String get dil => _p.getString('dil') ?? 'sistem';
  set dil(String v) => _p.setString('dil', v);

  /// Sohbet yazısının boyutu (1: uygulamanın kendi boyutu).
  double get sohbetYazisi => _p.getDouble('sohbetYazisi') ?? 1;
  set sohbetYazisi(double v) => _p.setDouble('sohbetYazisi', v);

  /// Çalışma alanının animasyonu: agac, fabrika, ebru, sehir ya da akis.
  String get sahne => _p.getString('sahne') ?? 'agac';

  /// "Kime incelettirelim?" listesinde en son seçilen ajan.
  String? get sonInceleyen => _p.getString('sonInceleyen');
  set sonInceleyen(String? v) =>
      v == null ? _p.remove('sonInceleyen') : _p.setString('sonInceleyen', v);
  set sahne(String v) => _p.setString('sahne', v);

  /// 'sistem', 'acik' ya da 'koyu'.
  String get tema => _p.getString('tema') ?? 'sistem';
  set tema(String v) => _p.setString('tema', v);

  /// Sohbette ajanın düşünceleri hep açık durur; kapalıyken bitince tek
  /// satıra katlanır.
  bool get dusunceAcik => _p.getBool('dusunceAcik') ?? true;
  set dusunceAcik(bool v) => _p.setBool('dusunceAcik', v);

  /// Mica: zemin duvar kâğıdından renk alır.
  bool get mica => _p.getBool('mica') ?? true;
  set mica(bool v) => _p.setBool('mica', v);

  /// Micanın rengi (0xRRGGBB); null: duvar kâğıdından.
  int? get micaRengi => _p.getInt('micaRengi');
  set micaRengi(int? v) =>
      v == null ? _p.remove('micaRengi') : _p.setInt('micaRengi', v);

  /// Micanın saydamlığı, yüzde (5–100).
  int get saydamlik => (_p.getInt('saydamlik') ?? 60).clamp(5, 100);
  set saydamlik(int v) => _p.setInt('saydamlik', v.clamp(5, 100));

  /// Bildirim izni bir kez soruldu mu (Android 13+; reddedilirse tekrar sorulmaz).
  bool get bildirimIzniSoruldu => _p.getBool('bildirimIzniSoruldu') ?? false;
  set bildirimIzniSoruldu(bool v) => _p.setBool('bildirimIzniSoruldu', v);

  /// Geniş ekranlarda (tablet, açık katlanır) yan panellerin açık/kapalı hali.
  bool get kenarCubugu => _p.getBool('kenarCubugu') ?? true;
  set kenarCubugu(bool v) => _p.setBool('kenarCubugu', v);
  bool get dosyaPaneli => _p.getBool('dosyaPaneli') ?? true;
  set dosyaPaneli(bool v) => _p.setBool('dosyaPaneli', v);

  /// Codex sesli konuşma: ses (boşsa Codex'in varsayılanı), dil ('tr', 'en'
  /// ya da '' = kullanıcının dili), realtime modeli (boşsa Codex'in ayarı).
  String get sesSesi => _p.getString('sesSesi') ?? '';
  set sesSesi(String v) => _p.setString('sesSesi', v);
  String get sesDili => _p.getString('sesDili') ?? 'tr';
  set sesDili(String v) => _p.setString('sesDili', v);

  /// Sesli konuşmanın görünümü: 'sade' ya da Yankı'nın figürleri
  /// ('yanki', 'ag', 'dalga').
  String get sesGorunumu => _p.getString('sesGorunumu') ?? 'kure';
  set sesGorunumu(String v) => _p.setString('sesGorunumu', v);

  /// Yankı modu son seçimleri: yeni Yankı ve Asistan oturumları bunlarla
  /// başlar. İşi yapan 'claude', 'codex', 'opencode' ya da 'agy'.
  /// Sesli konuşmada bekleyen onay "onayla / hep onayla / reddet" diye verilebilir.
  bool get sesleOnay => _p.getBool('sesleOnay') ?? true;
  set sesleOnay(bool v) => _p.setBool('sesleOnay', v);

  /// Bu telefon, bağlı olunan makinedeki (ofis, ev) ajanlara açık: oradaki
  /// Claude/Codex telefonu kullanabilir (ör. sesle "WhatsApp'ı aç").
  bool get telefonuAjanlaraAc => _p.getBool('telefonuAjanlaraAc') ?? false;
  set telefonuAjanlaraAc(bool v) => _p.setBool('telefonuAjanlaraAc', v);

  /// Telefonun adb'siyle hep açık tutulacağı makine (köprü profilinin kimliği):
  /// Wi-Fi ya da köprü kopsa da Atölye bağlantıyı kendisi geri kurar. null: kapalı.
  String? get adbHedef => _p.getString('adbHedef');
  set adbHedef(String? v) =>
      v == null ? _p.remove('adbHedef') : _p.setString('adbHedef', v);

  bool get yanki => _p.getBool('yanki') ?? false;
  set yanki(bool v) => _p.setBool('yanki', v);
  String get yankiIsci => _p.getString('yankiIsci') ?? 'codex';
  set yankiIsci(String v) => _p.setString('yankiIsci', v);
  String? get yankiClaudeModel => _bos(_p.getString('yankiClaudeModel'));
  set yankiClaudeModel(String? v) => _p.setString('yankiClaudeModel', v ?? '');
  String? get yankiClaudeEffort => _bos(_p.getString('yankiClaudeEffort'));
  set yankiClaudeEffort(String? v) =>
      _p.setString('yankiClaudeEffort', v ?? '');
  String? get yankiCodexModel => _bos(_p.getString('yankiCodexModel'));
  set yankiCodexModel(String? v) => _p.setString('yankiCodexModel', v ?? '');
  String? get yankiCodexEffort => _bos(_p.getString('yankiCodexEffort'));
  set yankiCodexEffort(String? v) => _p.setString('yankiCodexEffort', v ?? '');

  /// Yazılı mesajları kim yanıtlar ('codex' ya da 'claude') ve modeli.
  String get yankiYazili => _p.getString('yankiYazili') ?? 'codex';
  set yankiYazili(String v) => _p.setString('yankiYazili', v);
  String? get yankiYaziliModel => _bos(_p.getString('yankiYaziliModel'));
  set yankiYaziliModel(String? v) => _p.setString('yankiYaziliModel', v ?? '');
  String? get yankiYaziliEffort => _bos(_p.getString('yankiYaziliEffort'));
  set yankiYaziliEffort(String? v) =>
      _p.setString('yankiYaziliEffort', v ?? '');

  /// Ses açıkken Claude'un durumu sese: 'kapali', 'onemli', 'hepsi'.
  String get yankiDurumNotu => _p.getString('yankiDurumNotu') ?? 'onemli';
  set yankiDurumNotu(String v) => _p.setString('yankiDurumNotu', v);

  /// Yankı ve Asistan'ın son seçilen cihazı (kayıtlı sunucu adı).
  String? get yankiCihaz => _bos(_p.getString('yankiCihaz'));
  set yankiCihaz(String? v) => _p.setString('yankiCihaz', v ?? '');

  /// Her sunucuda en son seçilen klasör (yeni oturumların varsayılanı).
  String? sonUzakKlasor(String sunucu) =>
      _bos(_p.getString('uzakKlasor:$sunucu'));
  void sonUzakKlasorYaz(String sunucu, String yol) =>
      _p.setString('uzakKlasor:$sunucu', yol);

  /// Atölye açıkken bildirim alanında küçük bir servis dursun; Android arka
  /// plandaki uygulamayı öldürmesin.
  bool get arkaPlandaAcik => _p.getBool('arkaPlandaAcik') ?? true;
  set arkaPlandaAcik(bool v) => _p.setBool('arkaPlandaAcik', v);

  static String? _bos(String? v) => v == null || v.isEmpty ? null : v;

  /// Uygulama genelinde tam ekran: sistem çubukları gizli.
  bool get tamEkran => _p.getBool('tamEkran') ?? false;
  set tamEkran(bool v) => _p.setBool('tamEkran', v);

  /// Sesli konuşma (Yankı görünümünde) doğrudan tam ekran açılsın mı.
  bool get sesTamEkran => _p.getBool('sesTamEkran') ?? true;
  set sesTamEkran(bool v) => _p.setBool('sesTamEkran', v);

  String get sesModeli => _p.getString('sesModeli') ?? '';
  set sesModeli(String v) => _p.setString('sesModeli', v);

  /// Sesi taşıyan: 'codex' (Codex'in realtime sesi, ChatGPT aboneliği) ya da
  /// 'gemini' (Gemini Live; anahtar köprüde, ücretsiz katmanı var). Gemini
  /// her sohbette çalışır, işi sohbetin ajanına verir.
  String get sesKaynagi => _p.getString('sesKaynagi') ?? 'codex';
  set sesKaynagi(String v) => _p.setString('sesKaynagi', v);

  /// Gemini'nin hazır seslerinden biri (boşsa Gemini'nin varsayılanı) ve
  /// Live modeli (boşsa köprünün varsayılanı).
  String get geminiSesi => _p.getString('geminiSesi') ?? '';
  set geminiSesi(String v) => _p.setString('geminiSesi', v);
  String get geminiModeli => _p.getString('geminiModeli') ?? '';
  set geminiModeli(String v) => _p.setString('geminiModeli', v);

  /// Yankı'nın sesi gelenden kaç kat yüksek çalınsın (1, 2, 3); Codex'in sesi
  /// müziğe göre belirgin alçak gelir.
  double get sesKazanci =>
      (_p.getDouble('sesKazanci') ?? 1).clamp(1, 3).toDouble();
  set sesKazanci(double v) => _p.setDouble('sesKazanci', v);

  /// Gemini sesinin düşünmesi ('' en hızlısı), mikrofon duyarlılığı,
  /// konuşurken sözünün kesilebilmesi ve kulaklık (ses ayıklanmaz).
  String get geminiDusunme => _p.getString('geminiDusunme') ?? '';
  set geminiDusunme(String v) => _p.setString('geminiDusunme', v);
  bool get geminiHassas => _p.getBool('geminiHassas') ?? false;
  set geminiHassas(bool v) => _p.setBool('geminiHassas', v);
  bool get geminiKulaklik => _p.getBool('geminiKulaklik') ?? false;
  set geminiKulaklik(bool v) => _p.setBool('geminiKulaklik', v);
  bool get geminiKesme => _p.getBool('geminiKesme') ?? true;
  set geminiKesme(bool v) => _p.setBool('geminiKesme', v);

  /// Son otomatik güncelleme denetimi (ms, epoch); 0: hiç.
  int get sonGuncellemeDenetimi => _p.getInt('sonGuncellemeDenetimi') ?? 0;
  set sonGuncellemeDenetimi(int v) => _p.setInt('sonGuncellemeDenetimi', v);

  /// Açılışta GitHub'da yeni sürüm aransın mı.
  /// Bu kurulumun kimliği: bağlandığı makinelerdeki cihaz listesinde bununla
  /// tanınır (gizli değildir; anahtarı makine verir).
  String get cihazKimligi {
    var k = _p.getString('cihazKimligi');
    if (k == null) {
      final r = Random.secure();
      k = List.generate(32, (_) => r.nextInt(16).toRadixString(16)).join();
      _p.setString('cihazKimligi', k);
    }
    return k;
  }

  /// Uzak masaüstünün görüntüsü: 'oto', 'net' ya da 'tasarruf'.
  String get uzakKalite => _p.getString('uzakKalite') ?? 'oto';
  set uzakKalite(String v) => _p.setString('uzakKalite', v);

  /// Dosyalar sayfası: ızgara mı liste mi, sıralama, gizli dosyalar.
  bool get dosyaIzgara => _p.getBool('dosyaIzgara') ?? false;
  set dosyaIzgara(bool v) => _p.setBool('dosyaIzgara', v);
  String get dosyaSirala => _p.getString('dosyaSirala') ?? 'yeni';
  set dosyaSirala(String v) => _p.setString('dosyaSirala', v);
  bool get dosyaGizliler => _p.getBool('dosyaGizliler') ?? false;
  set dosyaGizliler(bool v) => _p.setBool('dosyaGizliler', v);

  /// İlk açılıştaki hareket ipucu gösterilsin mi.
  bool get uzakIpucu => _p.getBool('uzakIpucu') ?? true;
  set uzakIpucu(bool v) => _p.setBool('uzakIpucu', v);

  /// Uzak masaüstünde bilgisayarın sesi telefonda duyulsun mu.
  bool get uzakSes => _p.getBool('uzakSes') ?? false;
  set uzakSes(bool v) => _p.setBool('uzakSes', v);

  /// Uygulama kilidi (telefonun kendi kilidiyle). null: henüz sorulmadı.
  bool? get uygulamaKilidi => _p.getBool('uygulamaKilidi');
  set uygulamaKilidi(bool? v) =>
      v == null ? _p.remove('uygulamaKilidi') : _p.setBool('uygulamaKilidi', v);

  /// Kapalıysa kilit yalnız ekran PIN'iyle, deseniyle ya da şifresiyle açılır.
  /// Android tarafı (Kilit.kt) aynı kaydı okur.
  bool get kilitParmakIzi => _p.getBool('kilitParmakIzi') ?? true;
  set kilitParmakIzi(bool v) => _p.setBool('kilitParmakIzi', v);

  /// Arka planda kaç dakika kalınca kilitlensin (0: hemen).
  /// LifeOS Launcher sayfasında seçilen sohbet.
  String? get launcherOturum => _bos(_p.getString('launcherOturum'));
  set launcherOturum(String? v) => _p.setString('launcherOturum', v ?? '');

  /// İşi yapan her ajanın son seçilen modeli ve düşünme gücü.
  (String?, String?) yankiSonModel(String ajan) {
    final l = _p.getStringList('yankiSon_$ajan');
    return l == null || l.length != 2 ? (null, null) : (_bos(l[0]), _bos(l[1]));
  }

  void yankiSonModelYaz(String ajan, String? model, String? effort) =>
      _p.setStringList('yankiSon_$ajan', [model ?? '', effort ?? '']);

  int get kilitDakika => _p.getInt('kilitDakika') ?? 5;
  set kilitDakika(int v) => _p.setInt('kilitDakika', v);

  bool get guncellemeDenetle => _p.getBool('guncellemeDenetle') ?? true;
  set guncellemeDenetle(bool v) => _p.setBool('guncellemeDenetle', v);

  /// Ana ekran widget'larının ayarları: 'genel' ve kendi ayarı olanlar
  /// (widget kimliği). Verilmeyen değer widget'ın türüne göredir
  /// (AtolyeWidget.kt, Ayar).
  Map<String, Map<String, dynamic>> get widgetAyarlari {
    final ham = _p.getString('widgetAyarlari');
    if (ham != null) {
      try {
        return {
          for (final e in (jsonDecode(ham) as Map).entries)
            '${e.key}': (e.value as Map).cast<String, dynamic>(),
        };
      } catch (_) {} // bozuk kayıt: varsayılanlar
    }
    // Bütün widget'ların tek ayarı olduğu sürümden (129 ve öncesi).
    return {
      'genel': {
        'saydamlik': _p.getInt('widgetSaydamlik') ?? 28,
        'kose': _p.getInt('widgetKose') ?? 20,
        'tema': _p.getString('widgetTema') ?? 'koyu',
        'oturum': _p.getInt('widgetOturum') ?? 0,
        'haric': [
          if (_p.getBool('widgetOnay') == false) 'onay',
          if (_p.getBool('widgetKota') == false) 'kota',
        ],
      },
    };
  }

  set widgetAyarlari(Map<String, Map<String, dynamic>> v) =>
      _p.setString('widgetAyarlari', jsonEncode(v));

  /// Kullanıcının bu cihaza verdiği ad (aslı köprüde); vermediyse null.
  String? get cihazAdi => _p.getString('cihazAdi');
  set cihazAdi(String? v) =>
      v == null ? _p.remove('cihazAdi') : _p.setString('cihazAdi', v);

  bool get kurulumBitti => _p.getBool('kurulumBitti') ?? false;
  set kurulumBitti(bool v) => _p.setBool('kurulumBitti', v);

  List<String> get ajanlar => _p.getStringList('ajanlar') ?? const ['claude'];
  set ajanlar(List<String> v) => _p.setStringList('ajanlar', v);
}
