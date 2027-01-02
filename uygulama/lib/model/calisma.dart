import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;
import 'dart:io' show HttpClient, Platform, Socket, SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException, rootBundle;

import '../servis/ayarlar.dart';
import '../servis/bildirim.dart';
import '../servis/indirme_durumu.dart' show DosyaAdresi;
import '../servis/kopru_istemci.dart';
import '../servis/masaustu_kopru.dart';
import 'yanki_secimi.dart';
import '../servis/kurulum_sunucusu.dart';
import '../servis/paylasim.dart';
import '../servis/sohbet_onbellegi.dart';
import '../servis/tailnet.dart';
import '../servis/termux.dart';
import '../servis/yerel_motor.dart';
import '../servis/yerel_dosya.dart';
import 'kurulum.dart';
import 'komsuluk.dart';
import 'makine.dart';
import '../arayuz/ortak.dart' show ajanAdi;
import '../arayuz/pencere.dart' show tepsiDiliniAyarla;
import 'sesli_konusma.dart';
import 'kota.dart';
import 'sohbet.dart';
import 'aktarim.dart';
import 'telefon_adb.dart';
import 'terminal_oturumu.dart';
import '../dil/dil.dart';
import '../servis/ekran_hizmeti.dart';
import '../servis/telefon_araclari.dart';

enum ThemeModeSecimi { sistem, acik, koyu }

/// Bağlanmak isteyen uygulama; [yanit] bir kez çağrılır ([secim]: kartta
/// değiştirilen model, yoksa null).
typedef UygulamaIzniIstegi = ({
  Map<String, dynamic> istek,
  void Function(bool izin, Map<String, dynamic>? secim) yanit,
});

/// Uygulamanın tamamının durumu: köprü bağlantısı, oturumlar, seçili sohbet
/// ve önizlenen dosya. Ekran katlanıp açıldığında ya da döndüğünde düzen
/// değişir ama bu nesne aynı kalır; sohbet yarıda kesilmez.
class Calisma extends ChangeNotifier {
  Calisma(this.ayarlar)
    : _ana = null,
      _sabitMakine = null,
      istemci = KopruIstemci(
        port: ayarlar.port,
        token: ayarlar.token,
        cihazEkran: EkranHizmeti.destekleniyor,
      ) {
    istemci.durum.addListener(_durumDegisti);
    _olayAbone = istemci.olaylar.listen(_olay);
    addListener(() => komsuluk?.bak());
    // Telefon kontrolü şeridinde "Durdur": ekranı kullanan ajanlar durur, izinler
    // geri alınır (istemci değişse de o anki istemciye gider).
    EkranHizmeti.durdurulunca(() async {
      try {
        await istemci.iste('ekran_durdur');
      } catch (_) {}
    });
    if (Termux.destekleniyor) yerelMotor.addListener(_yerelDegisti);
    // Telefon bir makineye açık tutuluyorsa bağlantıyı denetlemeye başlasın.
    if (EkranHizmeti.destekleniyor) telefonAdb;
  }

  /// Ayarların başka bir makineyi göstermesi için: [_sabitMakine]'ye bağlı ayrı
  /// bir çalışma. Etkin makine, sohbetler ve bildirimler yerinde kalır.
  Calisma._hedef(Calisma ana, String makine)
    : _ana = ana,
      _sabitMakine = makine,
      ayarlar = ana.ayarlar,
      istemci = KopruIstemci(port: ana.ayarlar.port, token: ana.ayarlar.token) {
    istemci.durum.addListener(_durumDegisti);
    _olayAbone = istemci.olaylar.listen(_olay);
  }

  bool _bitti = false;
  bool get bitti => _bitti;

  /// Ayarlardan çıkılınca öteki makinenin çalışması bırakılır; o sırada süren
  /// bir istek sonradan dönebilir: artık dinleyen yok.
  @override
  void notifyListeners() {
    if (!_bitti) super.notifyListeners();
  }

  final Calisma? _ana;
  final String? _sabitMakine;

  /// Uygulamanın kendi çalışması (sohbetlerin makinesi).
  Calisma get ana => _ana ?? this;

  final _hedefler = <String, Calisma>{};

  /// Gönderilmemiş yazılar: sohbet kimliği ('' başlangıç ekranı) → yazı ve
  /// ekler. Telefon katlanınca ekran baştan kurulur, başka sohbete geçilir:
  /// yazılan kaybolmasın.
  final taslaklar = <String, ({String metin, List<String> ekler})>{};

  void taslakYaz(String oturum, String metin, [List<String> ekler = const []]) {
    if (metin.isEmpty && ekler.isEmpty) {
      taslaklar.remove(oturum);
    } else {
      taslaklar[oturum] = (metin: metin, ekler: List.of(ekler));
    }
  }

  /// Bağlantı kopuk kaldı: istemci aynı adresi dener, ama yol değişmiş olabilir
  /// (tünelin portu, kapanan Termux köprüsü). Aralıklarla baştan kurulur.
  Timer? _toparlama;
  int _toparlamaSayisi = 0;
  bool _basladi = false;
  bool get basladi => _basladi;

  /// Testler için: baslat() çağrılmış gibi (o, makinenin gerçek köprüsüne dokunur).
  @visibleForTesting
  void basladiSay() {
    _basladi = true;
    notifyListeners();
  }

  /// Yol yeniden kurulunca açık sohbet kapanmasın: bağlanınca geri açılır.
  String? _geriAc;

  void _toparlamayiKur() {
    _toparlama?.cancel();
    _toparlama = null;
    if (_bitti || !_basladi || baglanti == BaglantiDurumu.bagli) return;
    if (profil == null && !yerelVar) return;
    // İlk deneme erken: ağ değişince (Wi-Fi'dan mobile) tünelin yenilenmesi
    // gerekir, uygulamanın kendi yeniden bağlanması yetmez.
    final sn = const [6, 20, 40, 80, 160][_toparlamaSayisi.clamp(0, 4)];
    _toparlama = Timer(Duration(seconds: sn), () async {
      if (_bitti || baglanti == BaglantiDurumu.bagli) return;
      _toparlamaSayisi++;
      await yenidenBaglan();
      if (baglanti != BaglantiDurumu.bagli) _toparlamayiKur();
    });
  }

  /// Köprüye giden yolu baştan kurar ("Yeniden dene").
  Future<void> yenidenBaglan() async {
    _geriAc ??= secili?.id;
    await baslat();
  }

  /// Uygulama öne geldi.
  void oneGeldi() {
    if (!_basladi) return;
    aktarimlar.durtukle();
    unawaited(istemci.yokla());
    for (final m in arkaMakineler.values) {
      unawaited(m.istemci?.yokla());
    }
    if (baglanti != BaglantiDurumu.bagli) {
      _toparlamaSayisi = 0;
      _toparlamayiKur();
    }
  }

  /// Ayarların düzenlediği makine; null: etkin makine.
  String? _ayarHedefi;
  String get ayarHedefi {
    final h = _ayarHedefi;
    return h != null && makineListesi.any((m) => m.$1 == h) ? h : etkinMakine;
  }

  set ayarHedefi(String? v) {
    if (_ayarHedefi == v) return;
    _ayarHedefi = v;
    notifyListeners();
  }

  /// [makine]nin ayarlarını yapmak için çalışma: etkin makineyse bu, değilse
  /// oraya ayrı bir bağlantı ([hedefleriKapat] kapatır).
  Calisma hedefCalismasi(String makine) {
    if (makine == etkinMakine) return this;
    return _hedefler.putIfAbsent(makine, () {
      final h = Calisma._hedef(this, makine);
      unawaited(h.baslat());
      return h;
    });
  }

  /// [makine]de yarım kalan girişe dönmek için kısa ömürlü ayrı bağlantı;
  /// kullanan bırakır (dispose).
  Calisma ayriHedef(String makine) {
    final h = Calisma._hedef(this, makine);
    unawaited(h.baslat());
    return h;
  }

  void hedefleriKapat() {
    _ayarHedefi = null;
    for (final h in _hedefler.values) {
      h.dispose();
    }
    _hedefler.clear();
  }

  final Ayarlar ayarlar;
  KopruIstemci istemci;
  StreamSubscription? _olayAbone;

  List<Map<String, dynamic>> oturumlar = [];
  List<Map<String, dynamic>> ajanlar = [];

  /// Kayıtlı sunuculardaki ajanlar, son bakıldığında (sunucu adı → ajanlar).
  final _sunucuAjanlari = <String, List<Map<String, dynamic>>>{};

  /// [sunucu]daki, verilmezse köprünün makinesindeki ajanlar; sunucuya daha
  /// bakılmadıysa boş.
  List<Map<String, dynamic>> ajanlarBurada(String? sunucu) =>
      sunucu == null ? ajanlar : _sunucuAjanlari[sunucu] ?? const [];

  /// Sunucuya bağlanıp ajanlarına bakar; bir kez bakıldıysa [yenile]
  /// istenmedikçe yeniden bakılmaz. Ulaşılamazsa bilinen kalır.
  Future<void> sunucuAjanlariGetir(String sunucu, {bool yenile = false}) async {
    if (!yenile && _sunucuAjanlari.containsKey(sunucu)) return;
    final baglanti = istemci;
    try {
      final r = await baglanti.iste('sunucu_dene', {'ad': sunucu});
      if (r['ajanlar'] case final List l when identical(baglanti, istemci)) {
        _sunucuAjanlari[sunucu] = [
          for (final m in l) (m as Map).cast<String, dynamic>(),
        ];
        notifyListeners();
      }
    } catch (_) {} // sunucuya ulaşılamıyor: inceleme başlarken görünür
  }

  /// Başka bir ajan bu ajana iş verdiğinde (yan oturum) kullanılacak model ve
  /// effort: ajan → {model, effort}. Köprüde saklanır.
  Map<String, Map<String, dynamic>> gorevVarsayilanlari = {};
  List<Map<String, dynamic>> projeler = [];

  /// Bu uygulamanın beklediği en düşük köprü sürümü: uygulamayla gelen
  /// köprünün sürümü (kopru_surumu_test bunu denetler). Telefondaki köprü daha
  /// eskiyse kendiliğinden güncellenir; uzak köprü de oradan kopyalanır.
  static const gerekenKopruSurumu = '0.80.0';

  /// "Atölye Deneme": kurulu Atölye'nin yanındaki ayrı uygulama. Denenmemiş
  /// köprüsünü bilgisayarlara kendiliğinden göndermez, yayındakiyle çalışır.
  static bool denemeSurumu = const bool.fromEnvironment('ATOLYE_DENEME');
  String? kopruSurumu;
  bool kopruGuncelleniyor = false;
  KurulumSunucusu? _kurulumSunucusu;

  /// Köprünün söylediği yetenekler ('kur', 'giris', 'kopru_guncelle'…). Eski
  /// köprüde liste yoktur: uygulama o zaman eski yola (Termux penceresi) düşer.
  Set<String> kopruYetenekleri = {};
  bool yetenek(String ad) => kopruYetenekleri.contains(ad);

  /// Bağlı köprü bu telefonun kendisinde.
  bool get kopruBuTelefonda => Platform.isAndroid && etkinMakine == 'yerel';

  /// Bu cihazın köprüsü Termux'ta.
  bool get termuxta => Termux.destekleniyor && ayarlar.yerelMotor == 'termux';

  /// Bağlı köprü bu telefonun Termux'unda.
  bool get termuxKoprusu => termuxta && etkinMakine == 'yerel';

  /// Bu cihazın köprüsü Atölye'nin içindeki Linux'ta.
  bool get linuxta => Termux.destekleniyor && ayarlar.yerelMotor == 'linux';

  /// Bu cihazda köprü var; yoksa telefon yalnız bilgisayarlara bağlanır ve
  /// makine listelerinde görünmez.
  bool get yerelVar => !Termux.destekleniyor || ayarlar.yerelMotor != 'yok';

  /// Ne bu cihazda köprü ne bağlı bilgisayar var: ilk kurulum sorulur.
  bool get makinesiz => !yerelVar && ayarlar.kopruProfilleri.isEmpty;

  YerelMotor get yerelMotor => YerelMotor.ornek;

  /// Bu cihazın köprüsünün yeri değişti ('termux', 'linux', 'yok').
  Future<void> yerelMotorSec(String v) async {
    if (ayarlar.yerelMotor == v) return;
    if (v == 'linux' && termuxta) {
      unawaited(Termux.kopruyuDurdur().catchError((_) {}));
    }
    ayarlar.yerelMotor = v;
    _yerelDenetlendi = false;
    _linuxDenetlendi = true;
    if (v == 'linux') yerelMotor.durduruldu = false;
    unawaited(aktarimlar.kopruDegisti('yerel'));
    await _arkaAbone.remove('yerel')?.cancel();
    arkaMakineler.remove('yerel')?.dispose();
    if (profil == null) {
      _durumuSifirla();
      oturumlar = [];
      kotalar = {};
    }
    notifyListeners();
  }

  /// Plan akışı (köprüde saklı, varsayılanı kapalı): plan kipinde biten turun
  /// altına plan kartı gelir (Uygula, Kaydet, Kuyruğa böl). Kapalıyken plan
  /// kipi eskisi gibi çalışır.
  bool planAkisi = false;

  Future<void> planAkisiAyarla(bool acik) async {
    final d = await istemci.iste('plan_akisi', {'acik': acik});
    planAkisi = d['acik'] == true;
    notifyListeners();
  }

  /// Köprüde çalışan kurulum betiği ve ajan girişi: canlı olaylarla güncellenir.
  final kurulum = KurulumDurumu();

  /// Sunucuya SSH ile ajan kurulumları (sunucu adı → durum).
  final sunucuKurulum = <String, KurulumDurumu>{};

  /// Sunucuya bağlantının şu anki yolu ('tailscale' ya da 'internet'); köprü
  /// Tailscale adresine ulaşabildikçe onu kullanır, yol değişince olay gelir.
  final sunucuYol = <String, String>{};

  /// Köprünün bütün olayları; istemci yeniden kurulsa da aynı akış.
  final _olayAkisi = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get olaylar => _olayAkisi.stream;
  bool _baglanmisti = false;
  final giris = GirisDurumu();

  bool get kopruEski {
    final s = kopruSurumu;
    if (s == null) return false;
    return surumEski(s);
  }

  /// [s] sürümü bu uygulamanın istediğinden eski mi.
  static bool surumEski(String s) {
    List<int> p(String v) =>
        v.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final a = p(s), b = p(denemeSurumu ? '0.79.0' : gerekenKopruSurumu);
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x < y;
    }
    return false;
  }

  List<Map<String, dynamic>> sunucular = [];

  /// "Uygulamanı bağla"nın açtığı sohbette, izin bekleyen uygulamanın isteği
  /// ve yanıtı. Ekrandaki sohbet onunkiyse kart orada çıkar.
  final uygulamaIzni = ValueNotifier<UygulamaIzniIstegi?>(null);

  /// Ajana göre seçilebilecek modeller (köprüden; her bağlanışta tazelenir:
  /// köprü güncellenmiş ya da başka bir makinenin köprüsüne geçilmiş olabilir).
  final modeller = <String, List<Map<String, dynamic>>>{};
  Map<String, String> effortAdlari = const {};
  final _modelYukleniyor = <String>{};
  final _modelHatasi = <String, DateTime>{};
  Map<String, List<dynamic>> kotalar = {};

  /// Ekranda gösterilen kotalar: aynı hesap başka bir makinede daha yeni
  /// okunduysa o değer. Kotayı gösteren her yer bunu kullanır.
  Kotalar get guncelKotalar =>
      guncelKota(kotalar, arkaMakineler.values.map((m) => m.kotalar));

  /// "Yenile"ye basıldı, sınırlar okunuyor.
  bool kotaOkunuyor = false;
  String? kok;
  Sohbet? secili;

  /// Açılmış sohbetler bellekte kalır (en son açılan sonda): geri dönünce
  /// köprüden yeniden yüklenmez, canlı olayları almayı sürdürür.
  final _acikSohbetler = <String, Sohbet>{};
  static const _acikEnCok = 8;

  /// Son bölümler cihazda da durur; köprü aynı makinedeyse gerekmez.
  SohbetOnbellegi? get onbellek {
    final id = profil?['id'] as String?;
    if (id == null && !Platform.isAndroid) return null;
    final ad = id ?? (linuxta ? 'yerel-linux' : 'yerel');
    return _onbellekler[ad] ??= SohbetOnbellegi(kopru: ad);
  }

  final _onbellekler = <String, SohbetOnbellegi>{};

  void _acikSohbetleriKapat() {
    for (final s in _acikSohbetler.values) {
      s.dispose();
    }
    _acikSohbetler.clear();
    if (secili case final s? when !s.kapandi) s.dispose();
    secili = null;
  }

  /// Paylaş menüsünden gelip hedefi seçilmiş, henüz yazma kutusuna alınmamış
  /// içerik: açık sohbet ya da başlangıç ekranı alır ve boşaltır.
  final paylasim = ValueNotifier<Paylasim?>(null);
  String? onizlenen;

  /// Geniş ekranda sağdaki dosya paneli açık mı.
  late bool dosyaPaneli = ayarlar.dosyaPaneli;

  /// Orta ve geniş ekranda soldaki oturum listesi açık mı.
  late bool kenarCubugu = ayarlar.kenarCubugu;
  String? hata;

  BaglantiDurumu get baglanti => istemci.durum.value;

  /// Bağlantı ayarları değişti (elle bağlanma ekranı): istemciyi yenile.
  Future<void> yenidenKur() async {
    _istemciKur(ayarlar.port, ayarlar.token);
    await baslat();
  }

  /// Etkin istemciyi kapatıp verilen köprüye yeni bir istemci kurar.
  void _istemciKur(int port, String token, {String host = '127.0.0.1'}) {
    unawaited(istemci.kapat());
    istemci.durum.removeListener(_durumDegisti);
    unawaited(_olayAbone?.cancel());
    _acikSohbetleriKapat();
    // Terminaller açıldıkları köprüye bağlı: yeni köprüde yeniden açılsınlar. Açık bir
    // terminal sayfası varsa kendi oturumunu tutmaya devam eder (dispose edilmez).
    _terminaller.clear();
    // Başka makinenin köprüsü: onun modelleri (eskisininkiler gösterilmez).
    modeller.clear();
    _modelHatasi.clear();
    istemci = KopruIstemci(
      port: port,
      token: token,
      host: host,
      // Yalnız bu telefonun kendi köprüsü telefon kontrolü ister (tünelli profil değil).
      cihazEkran:
          _ana == null &&
          EkranHizmeti.destekleniyor &&
          port == ayarlar.port &&
          host == '127.0.0.1',
      // Bilgisayardaki köprüye (profil): kullanıcı telefonu oradaki ajanlara açtıysa.
      cihazTelefon:
          _ana == null &&
          EkranHizmeti.destekleniyor &&
          ayarlar.telefonuAjanlaraAc &&
          !(port == ayarlar.port && host == '127.0.0.1'),
    );
    istemci.durum.addListener(_durumDegisti);
    _olayAbone = istemci.olaylar.listen(_olay);
    // Ekranlar eski köprünün verisini hemen bıraksın (Ayarlar istemciye bakar).
    notifyListeners();
  }

  // --- köprü profilleri: başka makinedeki köprüye SSH tüneliyle bağlanmak

  /// Etkin köprü profili; null: bu cihazın köprüsü.
  Map<String, dynamic>? get profil {
    final id = _ana == null
        ? ayarlar.etkinProfil
        : (_sabitMakine == 'yerel' ? null : _sabitMakine);
    if (id == null) return null;
    return ayarlar.kopruProfilleri.where((p) => p['id'] == id).firstOrNull;
  }

  String get profilAdi => profil?['ad'] as String? ?? buCihazAdi;

  /// Bu cihazın listelerdeki adı: kullanıcının verdiği, yoksa "Bu cihaz".
  String get buCihazAdi => ayarlar.cihazAdi ?? tx('Bu cihaz');

  /// Bağlı köprünün makine adı (verilmediyse model ya da bilgisayar adı).
  String? kopruMakineAdi;

  /// Bağlı köprü Windows'ta: ajanları ve araçları kendisi kurar.
  bool kopruWindows = false;

  /// Köprünün bildirdiği ad: [id] makinesinin adı başka bir cihazdan
  /// değiştirildiyse burada da değişir. Kullanıcının yalnız bu cihazda başka
  /// ad verdiği profil (adı makineninkinden farklı) olduğu gibi kalır.
  void _adiIsle(String id, Map<String, dynamic> d) {
    _adiYaz(id, d);
    arkaMakineler[id]?.ad = makineAdi(id);
  }

  void _adiYaz(String id, Map<String, dynamic> d) {
    final ad = d['makine'];
    if (ad is! String || ad.isEmpty || d['adi_verildi'] is! bool) return;
    if (id == etkinMakine) kopruMakineAdi = ad;
    if (id == 'yerel') {
      if (ayarlar.bekleyenAd case final b?) {
        ayarlar.bekleyenAd = null;
        unawaited(makineyeAdVer('yerel', b).catchError((_) {}));
        return;
      }
      ayarlar.cihazAdi = d['adi_verildi'] == true ? ad : null;
      return;
    }
    final p = ayarlar.kopruProfilleri.where((x) => x['id'] == id).firstOrNull;
    if (p == null || p['makine'] == ad) return;
    _profilGuncelle(id, {'makine': ad, if (p['ad'] == p['makine']) 'ad': ad});
  }

  /// [id] makinesine ('yerel': bu cihaz) ad verir. Ad makinenin kendisinde
  /// durur: öteki cihazlarda da görünür. Ulaşılamayan ya da eski köprülü
  /// profilin adı yalnız burada değişir. Boş ad, kendi adına döndürür.
  Future<void> makineyeAdVer(String id, String ad) async {
    ad = ad.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (id == 'yerel') {
      final r = await yereldeIste('cihaz_adi_yaz', {'ad': ad});
      _adiIsle(id, {'makine': r['ad'], 'adi_verildi': r['verildi']});
      _kaydedilen.clear(); // öteki makineler yeni adı sonraki bağlanışta alır
    } else {
      try {
        final r = await makineIste(id, 'cihaz_adi_yaz', {'ad': ad});
        _profilGuncelle(id, {'ad': r['ad'], 'makine': r['ad']});
      } on KopruHatasi {
        if (ad.isEmpty) rethrow;
        _profilGuncelle(id, {'ad': ad});
      }
      arkaMakineler[id]?.ad = makineAdi(id);
    }
    notifyListeners();
  }

  /// Ayarlarda ve giriş penceresinde: işlemin hangi makinede yapılacağı.
  /// "ofis köprüsü · erkan-ofis" ya da "Bu cihaz".
  String get kopruEtiketi {
    final p = profil;
    if (p == null) return buCihazAdi;
    final makine = p['makine'] as String?;
    return makine == null || makine == p['ad']
        ? tx('{ad} köprüsü', {'ad': p['ad']})
        : tx('{ad} köprüsü · {makine}', {'ad': p['ad'], 'makine': makine});
  }

  /// Profile bağlanılamadıysa nedeni (tünel açılamadı gibi).
  String? profilHatasi;

  /// Masaüstünde makinenin köprüsü başka bir portta (systemd servisi) çıktıysa
  /// uygulama ona bağlanır; ikinci köprü açılmaz.
  void _masaustuPortu() {
    final p = MasaustuKopru.sonPort;
    if (p != null && p != ayarlar.port) ayarlar.port = p;
  }

  /// Bu cihazın köprüsünü başlatır (Termux ya da masaüstü); açıksa bir şey yapmaz.
  Future<void> _yerelKopruyuBaslat() async {
    if (_ana != null) return; // köprüyü uygulamanın kendi çalışması başlatır
    if (!yerelVar) return;
    if (linuxta) {
      // Bilgisayarda çalışılıyorsa onun bağlantısı Linux'un açılmasını beklemez.
      final is_ = _linuxuBaslat();
      if (profil == null) await is_;
      return;
    }
    if (Termux.destekleniyor && await Termux.kurulu()) {
      try {
        if (await Termux.komutIzniVar()) await Termux.kopruyuBaslat();
      } catch (_) {}
      _kopruDenetimi ??= _kopruyuDenetle().whenComplete(
        () => _kopruDenetimi = null,
      );
    } else if (MasaustuKopru.destekleniyor) {
      try {
        final anahtar = await MasaustuKopru.baslat(port: ayarlar.port);
        if (anahtar != null) ayarlar.token = anahtar;
        _masaustuPortu();
      } catch (e) {
        hata = '$e';
      }
    }
  }

  Future<void> _linuxuBaslat() async {
    if (yerelMotor.durduruldu) return;
    try {
      // Durum değişiklikleri ekran açılmadan da dinlenir.
      if (!await yerelMotor.destekleniyor()) return;
      await yerelMotor.yenile();
      // Kurulum ya da güncelleme sürüyorsa köprüyü o açar.
      final d = yerelMotor.durum;
      if (d.iss != null) return;
      // Kaldırılırken Atölye kapanmış: artık olmayan Linux seçili kalmasın.
      final ilk = !_linuxDenetlendi;
      _linuxDenetlendi = true;
      if (ilk && !d.kurulu && !d.yarim) return await _linuxYok();
      if (d.yarim) {
        return await yerelMotor.kur(anahtar: ayarlar.token, alanlar: d.alanlar);
      }
      if (!d.kurulu) return;
      final port = await yerelMotor.baslat(anahtar: ayarlar.token);
      if (port > 0) ayarlar.linuxPort = port;
      await yerelMotor.yenile();
    } catch (e) {
      if (profil == null) hata = '$e';
    }
  }

  bool _linuxDenetlendi = false;

  /// Linux kaldırıldı: bu cihazda köprü yok, çalışma ilk bilgisayara geçer.
  Future<void> _linuxYok() async {
    ayarlar.kurulacakAjanlar = const [];
    await yerelMotorSec('yok');
    final ilk = ayarlar.kopruProfilleri.firstOrNull?['id'] as String?;
    if (profil == null && ilk != null) await profilSec(ilk);
  }

  String _sonKopru = '';
  String? _sonYerelIs;
  void _yerelDegisti() {
    final d = yerelMotor.durum;
    final kaldirildi =
        _sonYerelIs == 'silme' && d.iss == null && d.hata == null && !d.kurulu;
    _sonYerelIs = d.iss;
    if (kaldirildi && linuxta && !_bitti) unawaited(_linuxYok());
    final k = yerelMotor.durum.kopru;
    final acildi = k == 'acik' && _sonKopru != k;
    _sonKopru = k;
    if (acildi && linuxta && !_bitti) unawaited(_linuxAcildi());
    notifyListeners();
  }

  /// Bu cihazdaki Linux açıldı: etkin makine oysa hemen bağlanılır, seçilmiş
  /// ajanlar kurulur.
  Future<void> _linuxAcildi() async {
    final port = yerelMotor.durum.port;
    if (port > 0) ayarlar.linuxPort = port;
    if (profil == null) {
      if (baglanti != BaglantiDurumu.bagli || istemci.port != port) {
        await baslat();
      }
    } else {
      await _yerelCalisma?.baslat();
      await makineleriKur();
    }
    await ajanlariKur();
  }

  Calisma? _yerelCalisma;

  /// Bu cihazın köprüsüne bağlı çalışma: etkin makine oysa kendisi, değilse
  /// ayrı bir bağlantı ([yereliBirak] kapatır).
  Calisma get yerelCalisma {
    if (_ana case final a?) return a.yerelCalisma;
    if (profil == null) return this;
    return _yerelCalisma ??= ayriHedef('yerel');
  }

  void yereliBirak() {
    if (_ana case final a?) return a.yereliBirak();
    if (_ajanKurulumu) return; // kurulum bitince bırakılır
    _yerelCalisma?.dispose();
    _yerelCalisma = null;
  }

  bool _ajanKurulumu = false;

  /// Bu cihazdaki Linux'a şu an kurulan ajan.
  String? kurulanAjan;

  /// Kurulamayan ajanlar ve nedenleri.
  final ajanHatalari = <String, String>{};

  /// Seçilen ajanları bu cihazdaki Linux'a sırayla kurar. Uygulama arada
  /// kapanırsa köprü yeniden açılınca kaldığı ajandan sürer.
  Future<void> ajanlariKur([List<String> ajanlar = const []]) async {
    if (_ana case final a?) return a.ajanlariKur(ajanlar);
    ayarlar.kurulacakAjanlar = {
      ...ayarlar.kurulacakAjanlar,
      ...ajanlar,
    }.toList();
    ajanlar.forEach(ajanHatalari.remove);
    if (_ajanKurulumu || !linuxta || !yerelMotor.durum.kopruAcik) return;
    _ajanKurulumu = true;
    try {
      while (!_bitti && linuxta) {
        final ad = ayarlar.kurulacakAjanlar
            .where((a) => !ajanHatalari.containsKey(a))
            .firstOrNull;
        if (ad == null) break;
        kurulanAjan = ad;
        notifyListeners();
        final hata = await _ajaniKur(ad);
        if (hata == null) {
          ayarlar.kurulacakAjanlar = ayarlar.kurulacakAjanlar.toList()
            ..remove(ad);
        } else {
          ajanHatalari[ad] = hata;
        }
      }
    } on _KopruKapandi {
      // Köprü açılınca _linuxAcildi yeniden çağırır.
    } finally {
      kurulanAjan = null;
      _ajanKurulumu = false;
      if (profil == null) yereliBirak();
      notifyListeners();
    }
  }

  /// null: kuruldu; değilse nedeni. Köprü kapanırsa [_KopruKapandi]: ajan
  /// kuyrukta kalır, köprü açılınca sürer.
  Future<String?> _ajaniKur(String ad) async {
    bool kurulu(Calisma y) =>
        y.ajanlar.any((a) => a['ad'] == ad && a['kurulu'] == true);
    var istendi = false;
    var kopuk = 0;
    var yeniden = 0;
    // Köprü arada yeniden açıldıysa kurulum onunla gitmiştir: baştan istenir.
    bool birDaha() {
      if (++yeniden > 2) return false;
      istendi = false;
      return true;
    }

    for (var i = 0; !_bitti && linuxta; i++) {
      if (i > 0) await Future<void>.delayed(const Duration(seconds: 1));
      if (!yerelMotor.durum.kopruAcik) throw const _KopruKapandi();
      final y = yerelCalisma;
      final ist = y.istemci;
      // Makine değişirken [y] bilgisayarın köprüsüne bağlı olabilir: istek
      // yalnız bu cihazın köprüsüne gider.
      if (y.baglanti != BaglantiDurumu.bagli ||
          ist.host != '127.0.0.1' ||
          ist.port != ayarlar.port ||
          ist.token != ayarlar.token) {
        if (++kopuk < 120) continue;
        return tx('bu cihazın köprüsüne ulaşılamadı');
      }
      kopuk = 0;
      bool ayni() => identical(y, yerelCalisma) && identical(ist, y.istemci);
      if (!istendi) {
        await y.yenile();
        if (!ayni()) continue;
        if (kurulu(y)) return null;
        istendi = true;
        await y.sunucuyaKur('', [ad]);
        continue;
      }
      final d = y.sunucuKurulum[''];
      if (d != null && d.bitti) {
        await y.yenile();
        if (!ayni()) continue;
        if (kurulu(y)) return null;
        // Biten, önceden sürmekte olan başka bir kurulumdu: sıra bunda.
        if (d.ajanlar.isNotEmpty && !d.ajanlar.contains(ad)) {
          istendi = false;
          continue;
        }
        if (d.kod == -1 && birDaha()) continue;
        return d.hata ?? d.satirlar.lastOrNull?.metin ?? tx('Kurulamadı.');
      }
      if (i % 5 != 0) continue;
      // Bağlantı koptuysa bitiş olayı kaçmış olabilir.
      try {
        final r = await ist.iste('sunucu_kur_durum', {'ad': ''});
        if (!ayni()) continue;
        if (r['var'] != true) {
          if (birDaha()) continue;
          return tx('Kurulum yarıda kesildi.');
        }
        if (r['bitti'] == true || d == null) {
          y.sunucuKurulum.putIfAbsent('', KurulumDurumu.new).yukle(r);
        }
      } catch (_) {}
    }
    return tx('Kurulum yarıda kesildi.');
  }

  /// Köprü başlatıldı ama açılmadı: cihaz, Termux'un arka planda
  /// başlatılmasını engelliyor (Huawei). Ekranda açıklaması ve düğmesi çıkar.
  bool kopruUyanmadi = false;
  bool kopruBaslatiliyor = false;
  Future<void>? _kopruDenetimi;
  bool _termuxEkrana = false;

  /// "huawei", "honor" ya da boş.
  String cihazMarkasi = '';

  Future<bool> _kopruAcildi(int sn) async {
    for (var i = 0; i < sn && !_bitti; i++) {
      if (await _ulasiliyor('127.0.0.1', ayarlar.port, sure: 2)) {
        if (kopruUyanmadi) {
          kopruUyanmadi = false;
          notifyListeners();
        }
        return true;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return false;
  }

  /// Android, engellenen başlatma için hata vermez: köprü gerçekten açıldı mı
  /// diye bakılır. Huawei'de bir kez kendiliğinden ekranda başlatılır.
  Future<void> _kopruyuDenetle() async {
    cihazMarkasi = await Termux.marka();
    if (await _kopruAcildi(cihazMarkasi.isEmpty ? 15 : 10) || _bitti) return;
    kopruUyanmadi = true;
    notifyListeners();
    if (cihazMarkasi.isEmpty ||
        _termuxEkrana ||
        baglanti == BaglantiDurumu.bagli || // başka makinede çalışılıyor
        !await Termux.komutIzniVar() ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    await kopruyuEkrandaBaslat();
  }

  /// Termux'u ekrana getirip köprüyü başlatır, açılınca Atölye'ye döner.
  /// Açılmadıysa başlatma komutunu panoya koyar ve false döner.
  Future<bool> kopruyuEkrandaBaslat() async {
    if (kopruBaslatiliyor || _bitti) return true;
    _termuxEkrana = kopruBaslatiliyor = true;
    notifyListeners();
    try {
      if (!await Termux.komutIzniVar() && !await Termux.komutIzniIste()) {
        await Termux.terminaldeAc('atolye-kopru');
        return false;
      }
      await Termux.kopruyuEkrandaBaslat(ayarlar.port);
      if (await _kopruAcildi(25)) {
        await Bildirim.oneGetir();
        unawaited(yenidenBaglan());
        return true;
      }
    } catch (_) {
    } finally {
      kopruBaslatiliyor = false;
      if (!_bitti) notifyListeners();
    }
    await Clipboard.setData(const ClipboardData(text: 'atolye-kopru'));
    return false;
  }

  /// Bu cihazın köprüsüyle iş yapar: etkin profil başka bir makinedeyken
  /// kısa bir bağlantı kurulur (tünel işleri için).
  Future<T> _yerelde<T>(Future<T> Function(KopruIstemci) islem) async {
    if (_ana case final a? when profil != null) return a._yerelde(islem);
    if (profil == null) return islem(istemci);
    if (!yerelVar) throw KopruHatasi(tx('Bu cihazda köprü yok'));
    // Bu cihazın köprüsüne arka planda zaten bağlıyız: yeni bağlantı kurma.
    final acik = arkaMakineler['yerel']?.istemci;
    if (acik != null && acik.durum.value == BaglantiDurumu.bagli) {
      return islem(acik);
    }
    return _kisaBaglanti(ayarlar.port, islem);
  }

  /// Termux'taki köprüden Atölye'nin içindekine geçilmiş cihazda eskisi durur;
  /// bilgisayarların SSH kayıtları ve Tailscale girişi onda olabilir.
  /// [uyandir]: kapalıysa başlatılır.
  Future<T> _eskiTermuxta<T>(
    Future<T> Function(KopruIstemci) islem, {
    bool uyandir = false,
  }) async {
    final port = ayarlar.termuxPort;
    var acik = false;
    if (!termuxta && await Termux.kurulu()) {
      acik = await _ulasiliyor('127.0.0.1', port);
      // Kayıtları getirilirken Termux'taki köprü kapalı kalmalı.
      bool geliyor() =>
          yerelMotor.durum.iss == 'tasima' || yerelMotor.durum.adim == 'termux';
      if (!acik && uyandir && await Termux.komutIzniVar() && !geliyor()) {
        await Termux.kopruyuBaslat();
        for (var i = 0; i < 15 && !acik && !_bitti; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          acik = await _ulasiliyor('127.0.0.1', port, sure: 2);
        }
      }
    }
    if (!acik) throw KopruHatasi(tx('Bu cihazda köprü yok'));
    return _kisaBaglanti(port, islem);
  }

  Future<T> _kisaBaglanti<T>(
    int port,
    Future<T> Function(KopruIstemci) islem,
  ) async {
    final y = KopruIstemci(port: port, token: ayarlar.token);
    try {
      await y.baglan();
      if (y.durum.value != BaglantiDurumu.bagli) {
        throw KopruHatasi(tx('bu cihazın köprüsüne ulaşılamadı'));
      }
      return await islem(y);
    } finally {
      await y.kapat();
    }
  }

  /// Bu cihazın köprüsüne bir istek (etkin profil başka makinedeyken de).
  Future<Map<String, dynamic>> yereldeIste(
    String op, [
    Map<String, dynamic> arg = const {},
  ]) => _yerelde((y) => y.iste(op, arg));

  /// Her [baslat] çağrısının numarası: beklerken başka bir profil seçilirse
  /// (yeni bir baslat) eskisi yarıda bırakılır, eski tünelin istemcisi kurulmaz.
  int _nesil = 0;

  Future<void> baslat() async {
    final nesil = ++_nesil;
    _basladi = true;
    _toparlamayiKur();
    if (await _termuxYok()) return;
    await _yerelKopruyuBaslat();
    if (nesil != _nesil) return;
    final p = profil;
    if (p == null && !yerelVar) return;
    if (p == null) {
      if (istemci.port != ayarlar.port || istemci.token != ayarlar.token) {
        _istemciKur(ayarlar.port, ayarlar.token);
      }
      await istemci.baglan();
      // Öteki makinelere tünel bu cihazın köprüsünden açılır: bağlandıktan sonra.
      unawaited(makineleriKur());
      return;
    }
    unawaited(makineleriKur());
    // Başka makinedeki köprü: Tailscale'den doğrudan (açıksa ve ulaşılıyorsa),
    // yoksa bu cihazın köprüsünün açtığı SSH tünelinin ucuna, o köprünün
    // anahtarıyla bağlanılır.
    try {
      final y = await _profilYolu(p);
      if (nesil != _nesil || profil?['id'] != p['id']) return;
      if (istemci.port != y.port ||
          istemci.token != y.token ||
          istemci.host != y.host) {
        _istemciKur(y.port, y.token, host: y.host);
      }
      profilHatasi = null;
    } catch (e) {
      if (nesil != _nesil || profil?['id'] != p['id']) return;
      profilHatasi = '${p['ad']}: $e';
      notifyListeners();
      return;
    }
    await istemci.baglan();
  }

  /// Bu cihazın köprüsü hâlâ Termux'ta ve Atölye'nin içine alınabilir.
  Future<bool> gecisGerekli() async =>
      _ana == null &&
      termuxta &&
      await Termux.kurulu() &&
      await yerelMotor.destekleniyor().catchError((_) => false);

  /// Geçiş sayfası geçilmeden kapandı; ana ekrandaki şerit hatırlatır
  /// ([kapat]: o da istenmiyor).
  void gecisErtele({bool kapat = false}) {
    if (termuxta) {
      ayarlar.gecisErtelendi = DateTime.now().millisecondsSinceEpoch;
    }
    if (kapat) {
      ayarlar
        ..gecisKapali = true
        ..bekleyenTailscale = false;
    }
    notifyListeners();
  }

  /// Kurulumun Tailscale adımı bekliyor ([v]) ya da bitti.
  void tailscaleBeklet(bool v) {
    if (ayarlar.bekleyenTailscale == v) return;
    ayarlar.bekleyenTailscale = v;
    notifyListeners();
  }

  /// Termux'u olmayan telefon: makine listelerinde çalışmayan bir "bu cihaz"
  /// durmasın. Başka makine de yoksa ilk kurulum sorulur.
  Future<bool> _termuxYok() async {
    if (_ana != null ||
        !Platform.isAndroid ||
        !termuxta ||
        await Termux.kurulu()) {
      return false;
    }
    ayarlar.yerelMotor = 'yok';
    if (profil != null) return false;
    if (ayarlar.kopruProfilleri.isEmpty) {
      notifyListeners();
      return true;
    }
    await profilSec(ayarlar.kopruProfilleri.first['id'] as String?);
    return true;
  }

  /// Profilin köprüsüne nasıl gidileceği. Tailscale'den doğrudan bağlantı
  /// açıksa önce o denenir (sağlık yoklaması, 4 sn); ulaşılamazsa ve profilin
  /// SSH sunucusu varsa tünele dönülür.
  Future<({String host, int port, String token})> _profilYolu(
    Map<String, dynamic> p, {
    bool buyuk = false,
  }) async {
    final token = p['token'] as String;
    final ts = p['ts_adres'] as String?;
    if (ts != null) {
      final port = (p['ts_port'] as num?)?.toInt() ?? 8765;
      if (await _tsYolu(ts, port) case final y?) {
        return (host: y.host, port: y.port, token: token);
      }
      if (p['sunucu'] == null) {
        throw KopruHatasi(
          tx(
            "{ad} makinesine Tailscale'den ulaşılamadı: bu cihazda Tailscale'e "
            'girilmiş mi, makine açık mı?',
            {'ad': p['ad']},
          ),
        );
      }
    }
    final port = await _tunelAc(p, buyuk: buyuk);
    return (host: '127.0.0.1', port: port, token: token);
  }

  /// Tailscale'deki bir köprüye giden yol: Atölye'nin ([ic]) ya da Termux
  /// köprüsünün kendi Tailscale'inin açtığı yerel kapı, girilmemişse doğrudan (cihazda Tailscale
  /// VPN olarak açıktır). İkisi de yoksa null.
  Future<({String host, int port, bool ic})?> _tsYolu(
    String adres,
    int port,
  ) async {
    Future<({String host, int port, bool ic})?> dogrudan() async =>
        await _ulasiliyor(adres, port)
        ? (host: adres, port: port, ic: false)
        : null;
    if (!Platform.isAndroid && !tsIcDene) return dogrudan();
    try {
      if ((await yerelMotor.tsDurum())?['girildi'] == true) {
        final kapi = await yerelMotor.tsKapi(adres, port);
        if (kapi != null && await _ulasiliyor('127.0.0.1', kapi, sure: 20)) {
          return (host: '127.0.0.1', port: kapi, ic: true);
        }
      }
    } catch (_) {} // ağ yok ya da makine kapalı
    try {
      final arg = {'adres': adres, 'port': port};
      final r = termuxta
          ? await yereldeIste('ts_ic_kapi', arg)
          : await _eskiTermuxta(
              (y) => y.iste('ts_ic_kapi', arg),
              uyandir: yerelMotor.durum.tasima != 'oldu',
            );
      final kapi = (r['port'] as num).toInt();
      if (await _ulasiliyor('127.0.0.1', kapi, sure: 20)) {
        return (host: '127.0.0.1', port: kapi, ic: false);
      }
    } catch (_) {} // köprünün Tailscale'ine girilmemiş ya da makine kapalı
    return dogrudan();
  }

  /// Testler Android'deki yolu masaüstünde dener.
  @visibleForTesting
  static bool tsIcDene = false;

  /// Bu cihazın kendi Tailscale'i: {kurulu, bagli, suruyor, yuzde, url, hata,
  /// ad}. Atölye'nin içindeki; Termux'taki köprüden girilmişse o. İkisi de
  /// yoksa (PC) null. Çıkılamazsa hata verir.
  Future<Map<String, dynamic>?> tsIc([String op = 'durum']) async {
    final ic = Platform.isAndroid || tsIcDene ? await _tsMotor() : null;
    if (ic != null) {
      try {
        switch (op) {
          case 'gir':
            await yerelMotor.tsGir(
              (await _cihazTanitimi())['ad'] as String? ?? '',
            );
          case 'iptal':
            await yerelMotor.tsIptal();
          case 'cik':
            await yerelMotor.tsCik();
          default:
            return ic;
        }
        return await yerelMotor.tsDurum();
      } catch (_) {
        if (op == 'cik') rethrow;
        return ic;
      }
    }
    try {
      return await yereldeIste('ts_ic_$op', {
        if (op == 'gir') 'ad': (await _cihazTanitimi())['ad'],
      });
    } catch (_) {
      if (op == 'cik') rethrow;
      return null;
    }
  }

  /// Atölye'nin içindeki Tailscale'in durumu; bu cihazda çalışamıyorsa ya da
  /// kullanıcı Termux köprüsünden girdiyse (o sürer) null.
  Future<Map<String, dynamic>?> _tsMotor() async {
    Map<String, dynamic>? d;
    try {
      d = await yerelMotor.tsDurum();
    } catch (_) {}
    if (d == null || d['girildi'] == true || d['suruyor'] == true) return d;
    if (!termuxta) return d;
    try {
      final t = await yereldeIste('ts_ic_durum');
      if (t['bagli'] == true) return null;
    } catch (_) {} // Termux'ta köprü yok
    return d;
  }

  /// [buyuk]: çok veri taşıyan işlerin (dosya, telefonun adb'si) ayrı tüneli.
  Future<int> _tunelAc(Map<String, dynamic> p, {bool buyuk = false}) async {
    Future<Map<String, dynamic>> ac(KopruIstemci y, Object? s) => y.iste(
      'tunel_ac',
      {'sunucu': s, 'port': p['port'], if (buyuk) 'buyuk': true},
    );
    final r = await _profilinKoprusunde(p, ac);
    return (r['port'] as num).toInt();
  }

  /// SSH kaydı profilin eklendiği köprüdedir; Termux'takiler Atölye'nin içine
  /// getirildiyse orada da vardır.
  Future<Map<String, dynamic>> _profilinKoprusunde(
    Map<String, dynamic> p,
    Future<Map<String, dynamic>> Function(KopruIstemci, Object? sunucu) is_,
  ) async {
    final ad = p['sunucu'];
    Future<Map<String, dynamic>> islem(KopruIstemci y) => is_(y, ad);
    // Aynı ad öteki köprüde başka bir bilgisayar olabilir: orada aranmaz.
    final motor = p['motor'] ?? 'termux';
    if (Termux.destekleniyor && termuxta && motor == 'linux') {
      throw KopruHatasi(
        tx(
          'Bu bilgisayar Atölye\'nin içindeki Linux\'ta kayıtlı. Ona geç ya da '
          'bilgisayarı yeniden ekle.',
        ),
      );
    }
    if (!Termux.destekleniyor || termuxta || motor != 'termux') {
      return _yerelde(islem);
    }
    if (yerelMotor.durum.tasima == 'oldu') {
      // Termux'taki köprü uyandırılmaz: zamanlanmış işler ikinci kez çalışırdı.
      final yeni = yerelMotor.durum.sunucuAdlari[ad] ?? ad;
      return _yerelde((y) => is_(y, yeni));
    }
    if (!await Termux.kurulu()) {
      throw KopruHatasi(
        tx('Bu bilgisayar Termux\'ta kayıtlıydı. Yeniden ekle.'),
      );
    }
    return _eskiTermuxta(islem, uyandir: true);
  }

  /// Bir makinenin köprüsüne bu cihazdan giden yol ([id]: köprü profili).
  Future<({String host, int port, String token})> makineYolu(
    String id, {
    bool buyuk = false,
  }) async {
    final p = ayarlar.kopruProfilleri.where((x) => x['id'] == id).firstOrNull;
    if (p == null) throw KopruHatasi(tx('Makine bulunamadı'));
    return _profilYolu(p, buyuk: buyuk);
  }

  /// Bu cihazla bilgisayarlar arasındaki dosya aktarımları.
  late final Aktarimlar aktarimlar =
      _ana?.aktarimlar ??
      (Aktarimlar(yol: _dosyaYolu, iste: makineIste)..yukle());

  /// Makineye dosya taşıyan yol: sohbeti yavaşlatmayan ayrı tünel, o
  /// açılamazsa sohbetinki.
  Future<({String host, int port, String token})> _dosyaYolu(String id) async {
    if (id == 'yerel') {
      if (!yerelVar) throw KopruHatasi(tx('Bu cihazda köprü yok'));
      return (host: '127.0.0.1', port: ayarlar.port, token: ayarlar.token);
    }
    try {
      return await makineYolu(
        id,
        buyuk: true,
      ).timeout(const Duration(seconds: 30));
    } catch (_) {
      return makineYolu(id);
    }
  }

  /// Makinenin açık bağlantısı.
  KopruIstemci? makineIstemcisi(String id) =>
      id == etkinMakine ? istemci : arkaMakineler[id]?.istemci;

  Future<Map<String, dynamic>> makineIste(
    String id,
    String op, [
    Map<String, dynamic> arg = const {},
  ]) async {
    final i = makineIstemcisi(id);
    if (i == null) throw KopruHatasi(tx('bağlı değil'));
    return i.iste(op, arg);
  }

  /// [ozellik]i olan bağlı makineler, (kimlik, ad).
  List<(String, String)> yetenekliMakineler(String ozellik) => [
    if (baglanti == BaglantiDurumu.bagli && yetenek(ozellik))
      (etkinMakine, makineAdi(etkinMakine)),
    for (final m in arkaMakineler.values)
      if (m.baglanti == BaglantiDurumu.bagli && m.yetenekler.contains(ozellik))
        (m.id, makineAdi(m.id)),
  ];

  /// Telefonun adb bağlantısı (yalnız Android): Atölye açık kaldıkça kendisi toparlar.
  late final TelefonAdb telefonAdb = _ana?.telefonAdb ?? TelefonAdb(this);

  /// Testler için: profilin yolu (baslat() bu makinenin köprüsüne dokunur).
  @visibleForTesting
  Future<({String host, int port, String token})> profilYoluBul(
    Map<String, dynamic> p,
  ) => _profilYolu(p);

  static Future<bool> _ulasiliyor(String host, int port, {int sure = 4}) async {
    final h = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final istek = await h.get(host, port, '/saglik');
      final yanit = await istek.close().timeout(Duration(seconds: sure));
      final govde = await utf8.decodeStream(yanit);
      return yanit.statusCode == 200 && govde.startsWith('atolye');
    } catch (_) {
      return false;
    } finally {
      h.close(force: true);
    }
  }

  /// Tailscale adresindeki köprüye neden ulaşılamadığı (ulaşılıyorsa null):
  /// "No route to host" güvenlik duvarının reddidir, "refused" köprünün o
  /// adreste dinlemediğini, zaman aşımı telefonun Tailscale'e bağlı
  /// olmadığını gösterir.
  static Future<String?> tsUlasimNedeni(String host, int port) async {
    try {
      final s = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 5),
      );
      s.destroy();
      return null;
    } on SocketException catch (e) {
      final kod = e.osError?.errorCode;
      final m = '${e.osError?.message ?? ''} ${e.message}'.toLowerCase();
      if (kod == 113 || kod == 65 || m.contains('no route')) {
        return tx(
          "{a} makinesine ulaşılıyor ama güvenlik duvarı {p} portunu "
          "engelliyor. O makinede Atölye › Ayarlar › Tailscale bölümünde "
          "\"Duvarda aç\"a dokun ya da orada şunu çalıştır:\n"
          "sudo firewall-cmd --permanent --zone=public --add-rich-rule="
          "'rule family=ipv4 source address=100.64.0.0/10 port port={p} "
          "protocol=tcp accept' && sudo firewall-cmd --reload",
          {'a': host.split('.').first, 'p': port},
        );
      }
      if (kod == 111 || kod == 61 || m.contains('refused')) {
        return tx(
          "{a} makinesine ulaşılıyor ama Atölye yanıt vermiyor. O makinede "
          "Atölye'yi aç ve güncelle.",
          {'a': host.split('.').first},
        );
      }
      if (m.contains('lookup') || m.contains('host')) {
        return tx("{a} adı bulunamadı: bu cihazda Tailscale'e girilmiş mi?", {
          'a': host,
        });
      }
      return tx(
        "{a} makinesine ulaşılamadı: bu cihazda Tailscale'e girilmiş mi, "
        "makine açık mı?",
        {'a': host.split('.').first},
      );
    } catch (_) {
      return null;
    }
  }

  /// Köprünün makinesinde güvenlik duvarını Tailscale ağına açar; sudo
  /// parolası gerekirse [parolaSor] ile sorulur (yanlışsa yeniden).
  Future<Map<String, dynamic>> tsDuvarAc(
    Future<String?> Function(bool yanlis) parolaSor,
  ) async {
    String? parola;
    while (true) {
      try {
        return await istemci.iste('ts_duvar_ac', {'parola': ?parola});
      } on KopruHatasi catch (e) {
        final p = e.ayrinti?['parola'];
        if (p == null) rethrow;
        parola = await parolaSor(p == 'yanlis');
        if (parola == null || parola.isEmpty) {
          throw KopruHatasi(tx('Güvenlik duvarı açılmadı.'));
        }
      }
    }
  }

  /// Etkin profili Tailscale'den doğrudan bağlantıya geçirir: o makinedeki
  /// köprü (şu anki bağlantı üzerinden) Tailscale adresinde dinlemeye başlar,
  /// adresi profile yazılır. SSH yolu yedek olarak kalır. Makinenin güvenlik
  /// duvarı portu engelliyorsa önce o açılır.
  Future<void> tailscaleDogrudanAc({
    Future<String?> Function(bool yanlis)? parolaSor,
  }) async {
    final p = profil;
    if (p == null) return;
    var r = await istemci.iste('ts_dinle_ayar', {'acik': true});
    if ((r['duvar'] as Map?)?['engelli'] == true && parolaSor != null) {
      r = await tsDuvarAc(parolaSor);
    }
    final adres = r['adres'] as String?;
    if (adres == null) {
      throw KopruHatasi(
        tx("Makinenin Tailscale adı alınamadı (MagicDNS açık mı?)"),
      );
    }
    if (await _tsYolu(adres, (r['port'] as num).toInt()) == null) {
      throw KopruHatasi(
        await tsUlasimNedeni(adres, (r['port'] as num).toInt()) ??
            tx(
              "Köprü Tailscale'de dinliyor ama bu telefondan ulaşılamadı: "
              "bu cihazda Tailscale'e girilmiş mi?",
            ),
      );
    }
    _profilGuncelle(p['id'] as String, {
      'ts_adres': adres,
      'ts_port': r['port'],
    });
    _durumuSifirla();
    await yenidenKur();
  }

  /// Doğrudan bağlantıyı bırakır; SSH tüneli olan profil onunla sürer.
  Future<void> tailscaleDogrudanKapat() async {
    final p = profil;
    if (p == null) return;
    if (p['sunucu'] == null) {
      throw KopruHatasi(
        tx(
          "Bu profil yalnız Tailscale'den bağlanıyor; kapatmak yerine profili sil.",
        ),
      );
    }
    try {
      await istemci.iste('ts_dinle_ayar', {'acik': false});
    } catch (_) {}
    _profilGuncelle(p['id'] as String, {'ts_adres': null, 'ts_port': null});
    _durumuSifirla();
    await yenidenKur();
  }

  Future<Map<String, dynamic>> _cihazTanitimi() async {
    var ben = const <String, dynamic>{};
    try {
      ben = await yereldeIste('cihaz_anahtarlari');
    } catch (_) {} // yerel köprü yok ya da eski: anahtarsız tanıtılır
    return {
      'kimlik': ayarlar.cihazKimligi,
      'ad':
          ben['ad'] ??
          ayarlar.bekleyenAd ??
          ayarlar.cihazAdi ??
          yerelMotor.durum.cihaz ??
          defaultTargetPlatform.name,
      'tur': defaultTargetPlatform.name,
      'ssh': ben['ssh'] ?? const [],
    };
  }

  final _kaydedilen = <String>{};

  /// Bu cihaz bağlandığı makinede kendi anahtarını alır (köprü 0.60+): makinenin
  /// ortak anahtarı telefonda durmaz, telefon kaybolursa yalnız o kaldırılır.
  /// Açılışta bir kez yinelenir ki ad ve SSH anahtarları güncel kalsın.
  Future<void> cihaziKaydet(
    String profilId,
    KopruIstemci i,
    Set<String> yetenekler,
  ) async {
    if (!yetenekler.contains('cihaz_anahtari')) return;
    if (!_kaydedilen.add(profilId)) return;
    try {
      final r = await i.iste('cihaz_kaydet', await _cihazTanitimi());
      final yeni = r['token'] as String, eski = i.token;
      // Aynı makineye çıkan bütün profiller (Tailscale ve SSH) aynı anahtarı kullanır.
      ayarlar.kopruProfilleri = [
        for (final p in ayarlar.kopruProfilleri)
          if (p['id'] == profilId || p['token'] == eski)
            {...p, 'token': yeni, 'cihaz': true}
          else
            p,
      ];
      i.token = yeni;
    } catch (_) {
      _kaydedilen.remove(profilId); // sonraki bağlanışta yeniden
    }
  }

  void _profilGuncelle(String id, Map<String, dynamic> degis) {
    ayarlar.kopruProfilleri = [
      for (final x in ayarlar.kopruProfilleri)
        if (x['id'] == id)
          {
            for (final e in {...x, ...degis}.entries)
              if (e.value != null) e.key: e.value,
          }
        else
          x,
    ];
  }

  /// Tailscale ağındaki bilgisayarlar: Tailscale'i olan bir köprüden (etkin
  /// makine ya da arka plandakiler) okunur; telefonda Tailscale'in komutu yok.
  Future<List<Map<String, dynamic>>> tailscaleMakineleri() async {
    // Bu cihaz kendisi girdiyse onun ağı: başka makine ayrı hesapta olabilir.
    if ((Platform.isAndroid || tsIcDene) &&
        (await _tsMotor())?['bagli'] == true) {
      return yerelMotor.tsMakineler();
    }
    if ((Platform.isAndroid || tsIcDene) && (await tsIc())?['bagli'] == true) {
      final r = await yereldeIste('tailscale_makineler');
      return [
        for (final x in (r['makineler'] as List? ?? const []))
          (x as Map).cast<String, dynamic>(),
      ];
    }
    final adaylar = [
      if (yetenek('ts_dogrudan')) istemci,
      for (final m in arkaMakineler.values)
        if (m.istemci != null) m.istemci!,
    ];
    Object? son;
    for (final i in adaylar) {
      try {
        final r = await i.iste('tailscale_makineler');
        return [
          for (final x in (r['makineler'] as List? ?? const []))
            (x as Map).cast<String, dynamic>(),
        ];
      } catch (e) {
        son = e;
      }
    }
    if (profil != null) {
      try {
        final r = await yereldeIste('tailscale_makineler');
        return [
          for (final x in (r['makineler'] as List? ?? const []))
            (x as Map).cast<String, dynamic>(),
        ];
      } catch (_) {}
    }
    throw KopruHatasi(
      son == null
          ? tx("Tailscale'i olan bir makineye bağlı değilsin; adresi elle yaz.")
          : '$son',
    );
  }

  /// Tailscale'deki bir makinenin köprüsüne SSH'sız profil: köprüden anahtar
  /// istenir (yalnız aynı Tailscale hesabındaki cihaza verilir), profil
  /// kaydedilip ona geçilir. Aynı köprünün profili varsa ona eklenir.
  /// [vazgecildi] true dönerse hiçbir şey kaydedilmez.
  Future<void> tailscaleProfilEkle(
    String adres, {
    int port = 8765,
    bool Function()? vazgecildi,
  }) async {
    adres = adres.trim().replaceAll(RegExp(r'\.$'), '');
    Map<String, dynamic> r;
    final istenen = adres;
    var yol = await _tsYolu(adres, port);
    if (yol?.host != '127.0.0.1' && (await tsIc())?['bagli'] == true) {
      throw KopruHatasi(
        tx(
          "{a} makinesindeki Atölye'ye ulaşılamadı. O makinede Atölye açık ve "
          'güncel olmalı.',
          {'a': istenen.split('.').first},
        ),
      );
    }
    if (yol == null) {
      // Ad bu cihazda çözülmüyor olabilir: Tailscale'in ad sunucusundan.
      adres = await Tailnet.yol(adres);
      if (adres != istenen) yol = await _tsYolu(adres, port);
    }
    // Anahtar yalnız Tailscale üzerinden istenir: cihaz ağda değilken o adla
    // yanıt veren, bağlı olunan Wi-Fi'daki başka biri olabilir.
    // Bu yüzden ada değil, çözüldüğü Tailscale IP'sine gidilir (VPN'in yolu).
    String? ip;
    if (yol?.host != '127.0.0.1') {
      ip = await Tailnet.vpn() ? await Tailnet.ipsi(adres) : null;
      if (ip == null) {
        throw KopruHatasi(
          await _tailnetNedeni(istenen) ??
              tx("{a} bu cihazın Tailscale ağında bulunamadı.", {'a': istenen}),
        );
      }
    }
    if (vazgecildi?.call() ?? false) return;
    final y = KopruIstemci(
      port: yol?.port ?? port,
      token: '',
      host: ip ?? yol!.host,
    );
    try {
      if (yol?.host == '127.0.0.1') {
        // Anahtarı Tailscale'in kendisi ister, yerel kapıdan verilmez.
        final cihaz = await _cihazTanitimi();
        r = yol!.ic
            ? await yerelMotor.tsEsles(adres, port, cihaz)
            : await yereldeIste('ts_ic_esles', {
                'adres': adres,
                'port': port,
                'cihaz': cihaz,
              });
        if (r['token'] is! String) {
          throw KopruHatasi(tx('Köprü eşleşmeyi tanımadı: köprüyü güncelle.'));
        }
      } else {
        final e = await y.eslesTailscale(await _cihazTanitimi(), vazgecildi);
        if (e == null) return;
        r = e;
      }
    } on KopruHatasi catch (e) {
      if (e.ayrinti?['ulasilamadi'] != true) rethrow;
      throw KopruHatasi(
        await _tailnetNedeni(istenen) ??
            await tsUlasimNedeni(adres, port) ??
            e.mesaj,
      );
    } finally {
      await y.kapat();
    }
    if (vazgecildi?.call() ?? false) return;
    final token = r['token'] as String;
    final varolan = ayarlar.kopruProfilleri
        .where((x) => x['token'] == token)
        .firstOrNull;
    if (varolan != null) {
      _profilGuncelle(varolan['id'] as String, {
        'ts_adres': adres,
        'ts_port': r['port'] ?? port,
      });
      _durumuSifirla();
      await profilSec(varolan['id'] as String);
      if (ayarlar.etkinProfil == varolan['id']) await yenidenKur();
      return;
    }
    final makine = r['makine'] as String? ?? adres.split('.').first;
    final p = <String, dynamic>{
      'id': 'p${DateTime.now().millisecondsSinceEpoch}',
      'ad': makine,
      'ts_adres': adres,
      'ts_port': r['port'] ?? port,
      'token': token,
      'makine': makine,
      if (r['cihaz'] == true) 'cihaz': true,
    };
    ayarlar.kopruProfilleri = [...ayarlar.kopruProfilleri, p];
    await profilSec(p['id'] as String);
  }

  /// Bu cihazın Tailscale'inden kaynaklanan neden: bağlı değil ya da makine
  /// bu ağda yok (iki cihaz ayrı hesaplarla girmiş).
  static Future<String?> _tailnetNedeni(String adres) async {
    final d = await Tailnet.durum();
    if (d.ad == null && d.ip == null) {
      return tx("Bu cihazda Tailscale'e girilmemiş. Girip yeniden dene.");
    }
    if (!adres.endsWith('.ts.net') || await Tailnet.agdaVar(adres) != false) {
      return null;
    }
    return tx(
      "{a} bu cihazın Tailscale ağında yok (bu cihaz: {b}). Adı doğruysa iki "
      "cihaz ayrı Tailscale hesabıyla girmiştir; Tailscale'de aynı hesapla gir.",
      {'a': adres, 'b': d.ad ?? d.ip},
    );
  }

  /// Köprünün bilgileri bırakılır; sohbet listesi ve sınırlar kalır, bağlanınca
  /// yenilenir (kenar çubuğu boşalıp yeniden dolmasın). Makine değişince
  /// [profilSec] yeni makineninkileri koyar.
  void _durumuSifirla() {
    ajanlar = [];
    _sunucuAjanlari.clear();
    projeler = [];
    sunucular = [];
    kopruSurumu = null;
    kopruMakineAdi = null;
    kopruWindows = false;
    kopruYetenekleri = {};
    _baglanmisti = false;
    profilHatasi = null;
    // Sunucu kurulumları ve yolları köprüye özgü: öbür makinenin durumu kalmasın.
    sunucuKurulum.clear();
    sunucuYol.clear();
  }

  DateTime? _gecis;

  /// Az önce başka makineye geçildi, bağlantılar kuruluyor: kenar çubuğu o
  /// arada "bağlı değil" görünümüne girip çıkmasın.
  bool get geciyor =>
      _gecis != null &&
      DateTime.now().difference(_gecis!) < const Duration(seconds: 8);

  /// Başka bir köprüye geç (null: bu cihaz).
  Future<void> profilSec(String? id) async {
    if (_ana case final a?) return a.profilSec(id);
    // Bu cihazda köprü yokken bilgisayardan "bu cihaz"a geçilmez.
    if (id == null && !yerelVar && profil != null) return;
    if (id == ayarlar.etkinProfil) {
      // Zaten seçili: hiçbir şeyi sıfırlama; kopuksa yalnız yeniden bağlan.
      if (baglanti == BaglantiDurumu.kapali) await baslat();
      return;
    }
    // İki makinenin sohbetleri de ekranda kalsın: geçilen makineninkiler arka
    // plandaki bağlantısından, bırakılanınkiler bu bağlantıdan devralınır.
    final eskiId = etkinMakine;
    final eski = (oturumlar, kotalar, kopruYetenekleri);
    ayarlar.etkinProfil = id;
    _geriAc = null;
    acilan = null; // makine elle değişti: bekleyen sohbet açılmaz
    _gecis = DateTime.now();
    final yeni = arkaMakineler.remove(etkinMakine);
    unawaited(_arkaAbone.remove(etkinMakine)?.cancel());
    oturumlar = [...?yeni?.oturumlar];
    kotalar = {...?yeni?.kotalar};
    yeni?.dispose();
    for (final m in makineListesi) {
      if (m.$1 == eskiId && !arkaMakineler.containsKey(eskiId)) {
        _makineEkle(eskiId, m.$2)
          ..oturumlar = [...eski.$1]
          ..kotalar = eski.$2
          ..yetenekler = eski.$3;
      }
    }
    _durumuSifirla();
    notifyListeners();
    await yenidenKur();
  }

  /// [sunucu] kaydındaki makinede köprüyü hazırlar (yoksa kurar ve başlatır),
  /// tünel anahtarını orada kısıtlı ekler, profili kaydeder ve ona geçer.
  /// Sunucu kayıtları bu cihazın köprüsünde olduğu için yalnız "Bu cihaz"
  /// etkinken yapılır.
  Future<Map<String, dynamic>> profilOlustur(String sunucu) async {
    if (profil != null) {
      throw KopruHatasi(tx('Profil yalnız "Bu cihaz" seçiliyken eklenir'));
    }
    final r = await istemci.iste('uzak_kopru_hazirla', {'sunucu': sunucu});
    // Başka bir profille aynı köprü: sunucu kaydının adresi o makineye çıkıyor.
    final ayni = ayarlar.kopruProfilleri
        .where((x) => x['sunucu'] != sunucu && x['token'] == r['token'])
        .firstOrNull;
    if (ayni != null) {
      throw KopruHatasi(
        tx(
          '"{sunucu}" kaydı aslında {ad} makinesine ({makine}) '
          'bağlanıyor; ayrı bir makine değil. Sunucunun adresini ve "üzerinden" '
          'seçimini kontrol et.',
          {
            'sunucu': sunucu,
            'ad': ayni['ad'],
            'makine': r['ad'] ?? ayni['makine'] ?? '?',
          },
        ),
      );
    }
    final liste = ayarlar.kopruProfilleri
      ..removeWhere((x) => x['sunucu'] == sunucu);
    final p = <String, dynamic>{
      'id': 'p${DateTime.now().millisecondsSinceEpoch}',
      'ad': sunucu,
      'sunucu': sunucu,
      'port': r['port'] ?? 8765,
      'token': r['token'],
      'makine': r['ad'],
      if (Termux.destekleniyor) 'motor': ayarlar.yerelMotor,
    };
    ayarlar.kopruProfilleri = [...liste, p];
    await profilSec(p['id'] as String);
    return r;
  }

  /// Profili siler; etkinse bu cihaza dönülür, tüneli kapatılır.
  Future<void> profilSil(String id) async {
    final p = ayarlar.kopruProfilleri.where((x) => x['id'] == id).firstOrNull;
    ayarlar.kopruProfilleri = ayarlar.kopruProfilleri
      ..removeWhere((x) => x['id'] == id);
    if (ayarlar.etkinProfil == id) {
      await profilSec(
        yerelVar ? null : ayarlar.kopruProfilleri.firstOrNull?['id'] as String?,
      );
    }
    unawaited((_onbellekler.remove(id) ?? SohbetOnbellegi(kopru: id)).bosalt());
    if (p != null && p['sunucu'] != null) {
      try {
        await _profilinKoprusunde(
          p,
          (y, s) => y.iste('tunel_kapat', {'sunucu': s}),
        );
      } catch (_) {}
    }
    await makineleriKur();
    notifyListeners();
  }

  /// Etkin profildeki köprü eskiyse onu bu cihazdaki sürümle değiştirir.
  /// Aynı anda tek güncelleme: başlangıçtaki otomatik güncelleme ile
  /// "Güncelle" düğmesi üst üste binmesin (yarım dosya bırakıyordu).
  Future<void> uzakKopruyuGuncelle() async {
    final p = profil;
    if (p == null || kopruGuncelleniyor) return;
    kopruGuncelleniyor = true;
    notifyListeners();
    try {
      if (p['sunucu'] == null) {
        // Yalnız Tailscale'den bağlanan makine: SSH yok, köprü kendini
        // uygulamayla gelen sürümle değiştirir.
        await istemci.iste('kopru_guncelle', {
          'kopru': await rootBundle.loadString(
            'assets/kurulum/atolye_kopru.py',
          ),
          'rehber': await rootBundle.loadString(
            'assets/kurulum/termux_rehberi.md',
          ),
        });
        await Future<void>.delayed(const Duration(seconds: 4));
        return;
      }
      // Önce bu cihazın köprüsü: uzak güncellemeyi o yapar, eskiyse eski
      // betikle yapar.
      await _yerelKopruyuDenetle();
      await _profilinKoprusunde(
        p,
        (y, s) => y.iste('uzak_kopru_hazirla', {
          'sunucu': s,
          'port': p['port'],
          'yenile': true,
        }),
      );
    } finally {
      kopruGuncelleniyor = false;
      notifyListeners();
    }
    _durumuSifirla();
    await yenidenKur();
  }

  /// Etkin profil başka bir makinedeyken bu cihazın köprüsü de (Termux) güncel
  /// tutulur: sunuculara bağlanan, tünel açan odur. Uygulama açıkken bir kez.
  bool _yerelDenetlendi = false;
  Future<void>? _yerelDenetim;
  Future<void> _yerelKopruyuDenetle() {
    // Sürüyorsa aynı işi bekle: iki güncelleme üst üste binmesin.
    final suren = _yerelDenetim;
    if (suren != null) return suren;
    if (profil == null || _yerelDenetlendi || !yerelVar || linuxta) {
      return Future.value(); // Atölye'nin içindeki, açılırken yenilenir
    }
    return _yerelDenetim = _yerelDenetle().whenComplete(
      () => _yerelDenetim = null,
    );
  }

  Future<void> _yerelDenetle() async {
    _yerelDenetlendi = true;
    try {
      await _yerelde((y) async {
        final d = await y.iste('durum');
        final surum = d['surum'] as String?;
        final yet = ((d['yetenekler'] as List?) ?? const []).cast<String>();
        if (surum == null || !surumEski(surum)) return;
        if (!yet.contains('kopru_guncelle')) return;
        final kopru = await rootBundle.loadString(
          'assets/kurulum/atolye_kopru.py',
        );
        final rehber = await rootBundle.loadString(
          'assets/kurulum/termux_rehberi.md',
        );
        await y.iste('kopru_guncelle', {'kopru': kopru, 'rehber': rehber});
        // köprü kendini yeniden başlatır: uzak işler için hazır olmasını bekle
        await Future<void>.delayed(const Duration(seconds: 4));
      });
    } catch (_) {
      _yerelDenetlendi = false; // sonra yeniden denensin
    }
  }

  void _durumDegisti() {
    if (baglanti == BaglantiDurumu.bagli) {
      if (profil == null) kopruUyanmadi = _termuxEkrana = false;
      if (_ana == null) aktarimlar.durtukle();
      _toparlama?.cancel();
      _toparlama = null;
      _toparlamaSayisi = 0;
    } else if (_toparlama == null) {
      _toparlamayiKur();
    }
    if (baglanti == BaglantiDurumu.bagli) {
      // Köprüde bekleyen onaylar: uygulama yeniden açıldıysa ya da bağlantı
      // koptuysa bildirim ve widget bu listeyle tazelenir.
      final onaylar = istemci.acikOnaylar;
      if (onaylar != null) {
        _olayAkisi.add({'ev': 'onaylar_esitle', 'onaylar': onaylar});
      }
      unawaited(yenile().then((_) => _onceHazirla()));
      unawaited(girisiYokla());
      // Köprü güncellenmiş ya da yeniden başlamış olabilir: model adları
      // (sürüm numaralarıyla) yeniden alınır.
      _modelHatasi.clear();
      for (final ajan in modeller.keys.toList()) {
        unawaited(modelleriYukle(ajan, tazele: true));
      }
      // Bağlantı koptuysa (telefon uyudu, köprü yeniden başladı) arada kaçan
      // olaylar köprüden gelir; gelemediyse açık sohbet geçmişten yüklenir.
      if (_baglanmisti && !istemci.devam) {
        for (final s in _acikSohbetler.values) {
          s.eskidi = true;
        }
        secili?.gecmisiYukle();
      } else if (secili case final s? when s.eskidi) {
        unawaited(s.gecmisiYukle()); // bağlantı yokken alınamamıştı
      }
      _baglanmisti = true;
    }
    notifyListeners();
  }

  /// Testler için: elle verilen istemcinin olayları.
  @visibleForTesting
  void olaylariDinle() {
    _olayAbone?.cancel();
    _olayAbone = istemci.olaylar.listen(_olay);
  }

  void _olay(Map<String, dynamic> e) {
    if (e['ev'] == 'cihaz_istek') {
      unawaited(_cihazIstegi(e));
      return;
    }
    if (e['ev'] == 'cihaz_iptal') {
      unawaited(TelefonAraclari.iptal('${e['rid']}').catchError((_) {}));
      return;
    }
    if (e['ev'] == 'komsu_tasi') {
      unawaited(komsuluk?.tasi(istemci, e));
      return;
    }
    _olayAkisi.add(e);
    // Başka yerden (zamanlayıcı, başka istemci) açılmış bir oturumdan olay:
    // listeyi tazele ki widget ve bildirimler adını, durumunu bilsin.
    final oid = e['oturum'];
    if (oid is String &&
        e['ev'] != 'oturum' &&
        !oturumlar.any((o) => o['id'] == oid)) {
      _bilinmeyenOturum();
    }
    switch (e['ev']) {
      case 'kota':
        kotalar = {...kotalar, e['ajan'] as String: e['pencereler'] as List};
        notifyListeners();
      case 'genel_hafiza':
        // Ajan ya da başka bir cihaz yazdı. Bu cihazda o makineye henüz
        // gitmemiş değişiklik varsa üstüne yazılmaz, birleştirilir.
        if (e['metin'] case final String metin) {
          if (ayarlar.genelHafiza ==
              ayarlar.genelHafizaTabanlari[_hafizaMakinesi]) {
            _genelHafizaSakla(_hafizaMakinesi, metin);
          } else {
            unawaited(genelHafizaEsitle());
          }
        }
      case 'kurulum':
        kurulum.isle(e);
        // Kurulum bitince ajanların kurulu/sürüm bilgisi değişmiştir.
        // Windows'ta biten ajana, ötekiler sürerken de giriş yapılabilir.
        if (e['tur'] == 'bitti' ||
            e['tur'] == 'is' &&
                e['durum'] == 'tamam' &&
                ajanlar.any((a) => a['ad'] == e['kimlik'])) {
          yenile();
        }
      case 'cihaz_adi':
        _adiIsle(etkinMakine, {'makine': e['ad'], 'adi_verildi': e['verildi']});
        notifyListeners();
      case 'sunucu_yol':
        final ad = e['sunucu'];
        if (ad is String) {
          sunucuYol[ad] = e['yol'] as String? ?? 'internet';
          notifyListeners();
        }
      case 'sunucu_kurulum':
        final ad = e['sunucu'];
        if (ad is String) {
          sunucuKurulum.putIfAbsent(ad, KurulumDurumu.new).isle(e);
          notifyListeners();
        }
      case 'giris':
        giris.isle(e);
        if (e['tur'] == 'bitti') {
          // Başarısız görünen, yerine yenisi başlatılmış eski giriş olabilir:
          // köprüye sorulur.
          unawaited(girisiYokla());
          yenile();
        }
      case 'oturum':
        final i = oturumlar.indexWhere((o) => o['id'] == e['oturum']);
        if (i >= 0) {
          oturumlar[i] = (e['ozet'] as Map).cast<String, dynamic>();
          notifyListeners();
        } else if (e['yeni'] == true && e['ozet'] is Map) {
          // Köprünün kendi açtığı oturum (zamanlanmış iş): listenin başına.
          oturumlar = [
            (e['ozet'] as Map).cast<String, dynamic>(),
            ...oturumlar,
          ];
          notifyListeners();
        }
      case 'durum':
        final i = oturumlar.indexWhere((o) => o['id'] == e['oturum']);
        if (i >= 0) {
          oturumlar[i] = {...oturumlar[i], 'durum': e['durum']};
          notifyListeners();
          // Köprü güncellemesi çalışan işi beklediyse şimdi yapılır.
          if (e['durum'] != 'calisiyor') _eskiyseGuncelle();
        }
    }
  }

  DateTime _sonTazeleme = DateTime(0);

  /// Tanınmayan oturumdan gelen olaylarda en çok 5 saniyede bir yenile.
  void _bilinmeyenOturum() {
    final simdi = DateTime.now();
    if (simdi.difference(_sonTazeleme) < const Duration(seconds: 5)) return;
    _sonTazeleme = simdi;
    unawaited(yenile());
  }

  Future<void> yenile() async {
    try {
      // Dördü birlikte istenir: uzak hatta her biri ayrı ayrı beklenmesin.
      final i = istemci;
      final istekler = [
        for (final op in const ['durum', 'projeler', 'ssh_durum', 'oturumlar'])
          i.iste(op),
      ];
      for (final x in istekler) {
        x.ignore(); // hata beklenen yerde görülür
      }
      final d = await istekler[0];
      // Beklerken başka makineye geçildi: bu yanıt artık onun değil.
      if (!identical(i, istemci)) return;
      kopruSurumu = d['surum'] as String?;
      kopruYetenekleri = ((d['yetenekler'] as List?) ?? const [])
          .cast<String>()
          .toSet();
      planAkisi = d['plan_akisi'] == true;
      kopruWindows = d['windows'] == true;
      _adiIsle(etkinMakine, d);
      if (yetenek('gorev_varsayilani'))
        unawaited(_gorevVarsayilanlariniGetir());
      if (yetenek('genel_hafiza')) unawaited(genelHafizaEsitle());
      ajanlar = ((d['ajanlar'] as List?) ?? const [])
          .cast<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      kotalar = ((d['kotalar'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k as String, v as List),
      );
      kok = d['kok'] as String?;
      final p = await istekler[1];
      projeler = ((p['projeler'] as List?) ?? const [])
          .cast<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      try {
        final ssh = await istekler[2];
        sunucular = ((ssh['sunucular'] as List?) ?? const [])
            .cast<Map>()
            .map((m) => m.cast<String, dynamic>())
            .toList();
      } catch (_) {}
      final o = await istekler[3];
      oturumlar = ((o['oturumlar'] as List?) ?? const [])
          .cast<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      hata = null;
      if (profil?['id'] case final String pid) {
        unawaited(cihaziKaydet(pid, istemci, kopruYetenekleri));
      }
      if (_geriAc case final id?) {
        _geriAc = null;
        final o = oturumlar.where((x) => x['id'] == id).firstOrNull;
        if (secili == null && o != null) unawaited(sec(o));
      }
      _eskiyseGuncelle();
    } catch (e) {
      hata = e.toString();
    }
    notifyListeners();
  }

  /// Uygulama güncellendi ama köprü eski kaldıysa (Termux, masaüstü ya da profildeki
  /// makine) kullanıcıyı beklemeden günceller. Çalışan bir iş varsa onu kesmemek için
  /// bekler (sonraki tazelemede yeniden bakılır); aynı sürüm için bir kez dener, olmazsa
  /// başlangıçtaki "Güncelle" kartı kalır.
  final Set<String> _otomatikGuncellenen = {};
  void _eskiyseGuncelle() {
    if (!kopruEski && profil != null && !kopruGuncelleniyor) {
      unawaited(_yerelKopruyuDenetle());
    }
    if (!kopruEski || kopruGuncelleniyor) return;
    if (denemeSurumu && profil != null) return;
    if (oturumlar.any((o) => o['durum'] == 'calisiyor')) return;
    // Termux'ta yalnız köprünün kendini güncelleyebildiği durumda (terminal açtırmadan).
    if (profil == null &&
        !MasaustuKopru.destekleniyor &&
        !yetenek('kopru_guncelle')) {
      return;
    }
    final deneme = '${profil?['id'] ?? 'yerel'}:$kopruSurumu';
    if (!_otomatikGuncellenen.add(deneme)) return;
    unawaited(() async {
      try {
        if (profil != null) {
          await uzakKopruyuGuncelle();
        } else {
          await kopruyuGuncelle();
        }
      } catch (_) {
        // O sırada bir ajan başladıysa ya da ağ koptuysa: iki dakika sonra ilk
        // tazelemede ya da iş bitince yeniden denenir (bütün gün eski kalmasın).
        Timer(
          const Duration(minutes: 2),
          () => _otomatikGuncellenen.remove(deneme),
        );
      }
    }());
  }

  /// Arka plandaki makinenin köprüsü de güncel tutulur: yoksa yalnız o makineye
  /// geçilince güncellenir, düzeltmeler ona ulaşmaz. Bu cihazınki ayrı
  /// ([_yerelKopruyuDenetle]). Çalışan iş varsa bitmesi beklenir.
  Future<void> _arkaKopruyuGuncelle(Makine m) async {
    final s = m.surum, i = m.istemci;
    if (denemeSurumu ||
        m.id == 'yerel' ||
        s == null ||
        i == null ||
        !surumEski(s) ||
        m.baglanti != BaglantiDurumu.bagli ||
        m.calisiyor ||
        !m.yetenekler.contains('kopru_guncelle')) {
      return;
    }
    final deneme = '${m.id}:$s';
    if (!_otomatikGuncellenen.add(deneme)) return;
    try {
      final kopru = await rootBundle.loadString(
        'assets/kurulum/atolye_kopru.py',
      );
      final rehber = await rootBundle.loadString(
        'assets/kurulum/termux_rehberi.md',
      );
      // Dosyalar okunurken kopup yeniden bağlandıysa yeniden bakılsın.
      if (!identical(m.istemci, i) || m.surum != s || m.calisiyor) {
        _otomatikGuncellenen.remove(deneme);
        return;
      }
      await i.iste('kopru_guncelle', {'kopru': kopru, 'rehber': rehber});
    } catch (_) {
      // O sırada bir iş başladı ya da hat koptu: sonra yeniden denenir.
      Timer(const Duration(minutes: 2), () {
        _otomatikGuncellenen.remove(deneme);
        if (!_bitti && identical(arkaMakineler[m.id], m)) {
          unawaited(_arkaKopruyuGuncelle(m));
        }
      });
    }
  }

  /// Kimliği bilinen oturumu aç (bildirime dokununca); listede yoksa önce tazele.
  Future<void> oturumuAc(String id) async {
    var ozet = oturumlar.where((o) => o['id'] == id).firstOrNull;
    if (ozet == null) {
      // Başka bir makinedeki sohbet (arka plandan gelen bildirim): o makineye geç.
      for (final m in arkaMakineler.values) {
        final o = m.oturumlar.where((x) => x['id'] == id).firstOrNull;
        if (o != null) return makinedeAc(m.id, o);
      }
      await yenile();
      ozet = oturumlar.where((o) => o['id'] == id).firstOrNull;
    }
    if (ozet != null) await sec(ozet);
  }

  Future<void> sec(Map<String, dynamic> ozet) async {
    acilan = null;
    if (secili?.id == ozet['id']) {
      // Aynı oturum: geçmiş yüklenememişse yeniden dene.
      if (secili!.yuklemeHatasi != null) await secili!.gecmisiYukle();
      return;
    }
    secili?.arkayaGec();
    final id = ozet['id'] as String;
    final acik = _acikSohbetler.remove(id);
    final s = acik ?? Sohbet(istemci, ozet, onbellek: onbellek);
    _acikSohbetler[id] = s;
    secili = s;
    onizlenen = null;
    while (_acikSohbetler.length > _acikEnCok) {
      _acikSohbetler.remove(_acikSohbetler.keys.first)!.dispose();
    }
    acik?.oneGec(ozet);
    notifyListeners();
    if (acik == null) await s.gecmisiYukle();
  }

  DateTime _sonHazirlik = DateTime(0);

  /// En son kullanılan sohbetlerin son bölümü, dokunulmadan önce cihaza alınır
  /// (sohbet başına ~20 KB): açılınca beklenmez.
  Future<void> _onceHazirla() async {
    final onbellek = this.onbellek;
    final simdi = DateTime.now();
    if (onbellek == null ||
        !yetenek('gecmis_parca') ||
        simdi.difference(_sonHazirlik) < const Duration(minutes: 1)) {
      return;
    }
    _sonHazirlik = simdi;
    final i = istemci;
    for (final o in oturumlar.take(4).toList()) {
      final id = o['id'] as String;
      if (_acikSohbetler.containsKey(id)) continue;
      final eski = await onbellek.oku(id);
      if ((eski?['oturum'] as Map?)?['guncelleme'] == o['guncelleme']) continue;
      if (_bitti || !identical(i, istemci)) return;
      try {
        await onbellek.yaz(
          id,
          await i.iste('gecmis', {'oturum': id, 'parca': true}),
        );
      } catch (_) {
        return; // bağlantı koptu: açılınca yüklenir
      }
    }
  }

  /// Açılan sohbeti döndürür: geçmişi yüklenirken kullanıcı başka bir sohbete
  /// geçebilir, [secili] o olmayabilir.
  Future<Sohbet> yeniOturum({
    required String ajan,
    required String cwd,
    String mod = 'otomatik',
    String? sunucu,
    String? uzakKlasor,
    String? model,
    String? effort,
    bool yanki = false,
    bool hatirla = false,
  }) async {
    final r = await istemci.iste('oturum_ac', {
      // Seçilen izin kipi projenin kipi olarak hatırlansın.
      if (hatirla && yetenek('proje_izni')) 'hatirla': true,
      'model': ?model,
      'effort': ?effort,
      if (yanki) 'yanki': true,
      if (yanki) ...YankiSecimi.varsayilan(ayarlar).kopruAlanlari(),
      'ajan': ajan,
      'cwd': cwd,
      'mod': mod,
      'sunucu': ?sunucu,
      'uzak_klasor': ?uzakKlasor,
    });
    final ozet = (r['oturum'] as Map).cast<String, dynamic>();
    oturumlar = [ozet, ...oturumlar];
    final acilis = sec(ozet);
    final s = secili!;
    await acilis;
    if (yanki) await _yankiCihaziBagla();
    return s;
  }

  /// [s]'de yapılan işi [hedef] ajana aynı klasörde inceletir: yeni bir oturum
  /// açılır ve inceleme isteği gönderilir.
  Future<void> inceletme(Sohbet s, String ozet, String hedef) async {
    final kim = ajanAdi(s.ajan);
    final kisa = ozet.length > 6000 ? '${ozet.substring(0, 6000)}…' : ozet;
    final inceleyen = await yeniOturum(
      ajan: hedef,
      cwd: s.cwd,
      mod: 'sor', // inceleyen okur; değiştireceği bir şey olursa sorar
      sunucu: s.sunucu,
      uzakKlasor: s.uzakKlasor,
    );
    final istek =
        tx(
          'Bu projede {kim} az önce bir iş yaptı. Yaptığı değişiklikleri bağımsız '
          'olarak incele: önce `git status` ve `git diff` ile neyin değiştiğine bak, '
          'gerekirse dosyaları oku. Hataları, eksik kalan yerleri, güvenlik '
          'sorunlarını ve test edilmemiş durumları önem sırasıyla, dosya ve satır '
          'vererek listele. Kod değiştirme; yalnız bulguları yaz.',
          {'kim': kim},
        ) +
        (kisa.trim().isEmpty
            ? ''
            : tx('\n\n{kim} yaptığını şöyle özetledi:\n{ozet}', {
                'kim': kim,
                'ozet': kisa,
              }));
    try {
      await inceleyen.gonder(istek);
    } catch (e) {
      // İnceleyenin sohbeti açıldı ama istek ulaşmadı: yazma kutusunda kalsın.
      inceleyen.ulasmadi(istek, e);
    }
  }

  /// Asistan'ı aç: varsa en son Asistan oturumu, yoksa yenisi (Codex).
  /// Asistan oturumları, en yenisi önce (başlangıçtaki geçmiş listesi).
  List<Map<String, dynamic>> get asistanOturumlari => [
    for (final o in oturumlar)
      if (o['asistan'] == true) o,
  ];

  /// Her dokunuşta yeni bir Asistan oturumu açar; eskileri geçmişten açılır.
  Future<void> asistanAc() async {
    final y = YankiSecimi.varsayilan(ayarlar);
    final r = await istemci.iste('oturum_ac', {
      'ajan': 'codex',
      'asistan': true,
      ...y.kopruAlanlari(),
      'model': ?y.ajanModel,
      'effort': ?y.ajanEffort,
    });
    final ozet = (r['oturum'] as Map).cast<String, dynamic>();
    oturumlar = [ozet, ...oturumlar];
    await sec(ozet);
    await _yankiCihaziBagla();
  }

  /// Yeni bir Yankı/Asistan oturumuna son seçilen cihazı bağla. Bağlanamazsa
  /// oturum cihazsız kalır; çip "Cihaz yok" gösterir, ajan da bunu bilir.
  Future<void> _yankiCihaziBagla() async {
    final s = secili;
    final d = ayarlar.yankiCihaz;
    if (s == null || !s.yanki || s.cihaz != null || d == null) return;
    if (!sunucular.any((x) => x['ad'] == d)) return;
    try {
      await s.cihazSec(d);
    } catch (_) {}
  }

  Future<void> modelleriYukle(String ajan, {bool tazele = false}) async {
    if (modeller.containsKey(ajan) && !tazele) return;
    final hata = _modelHatasi[ajan];
    if (hata != null && DateTime.now().difference(hata).inSeconds < 60) return;
    if (!_modelYukleniyor.add(ajan)) return;
    try {
      final r = await istemci.iste('modeller', {'ajan': ajan});
      modeller[ajan] = ((r['modeller'] as List?) ?? const [])
          .cast<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      effortAdlari = ((r['effort_adlari'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k as String, v as String),
      );
      notifyListeners();
    } catch (_) {
      // eski köprü ya da bağlantı yok: yerleşik liste kullanılır, bir dakika
      // sonra yeniden denenir
      _modelHatasi[ajan] = DateTime.now();
    } finally {
      _modelYukleniyor.remove(ajan);
    }
  }

  Future<KurulumSunucusu> _sunucu() async {
    final s = _kurulumSunucusu ??= KurulumSunucusu();
    s
      ..token = ayarlar.token
      ..ajanlar = ayarlar.ajanlar;
    await s.baslat();
    return s;
  }

  /// Sihirbazın kullandığı, kurulum betiğini ve köprü dosyasını sunan yerel sunucu.
  Future<KurulumSunucusu> kurulumSunucusu() {
    _kurulumAcik(true);
    return _sunucu();
  }

  Future<void> kurulumSunucusunuDurdur() async {
    _kurulumAcik(false);
    await _kurulumSunucusu?.durdur();
  }

  /// Termux köprü dosyalarını bu uygulamadan indiriyor: uygulama arka
  /// plandayken de yanıt versin diye servis açık tutulur.
  bool kurulumAcik = false;
  void _kurulumAcik(bool v) {
    if (kurulumAcik == v) return;
    kurulumAcik = v;
    scheduleMicrotask(() => _bitti ? null : notifyListeners());
  }

  /// Telefondaki köprüyü bu uygulamanın içindeki sürümle değiştirip yeniden
  /// başlatır. Köprü yeniyse (`kopru_guncelle` yeteneği) bunu köprünün kendisi
  /// yapar; eskiyse Termux'a komut gönderilir (izin yoksa kopyala-yapıştır).
  /// Yeni köprüye bağlanınca true döner.
  Future<bool> kopruyuGuncelle() async {
    if (profil != null) {
      // Başka makinedeki köprü tek yoldan güncellenir (SSH ile, kilitli).
      try {
        await uzakKopruyuGuncelle();
        // Köprü kapanıp açılır; yeni sürüm bildirilene dek beklenir (yoksa
        // güncellenen köprüye "güncellenemedi" deniyordu).
        for (var i = 0; i < 30; i++) {
          if (baglanti == BaglantiDurumu.bagli) {
            await yenile();
            if (!kopruEski && kopruSurumu != null) return true;
          }
          await Future<void>.delayed(const Duration(seconds: 2));
        }
        return false;
      } catch (e) {
        hata = '$e';
        return false;
      }
    }
    if (kopruGuncelleniyor) return false;
    kopruGuncelleniyor = true;
    notifyListeners();
    try {
      if (profil == null && MasaustuKopru.destekleniyor) {
        // Masaüstü: köprü uygulamanın içinden gelir; eskisi kapatılıp bu sürüm başlatılır.
        final anahtar = await MasaustuKopru.yenidenBaslat(port: ayarlar.port);
        if (anahtar != null) ayarlar.token = anahtar;
        _masaustuPortu();
        if (istemci.port != ayarlar.port || istemci.token != ayarlar.token) {
          _istemciKur(ayarlar.port, ayarlar.token);
          unawaited(istemci.baglan());
        }
      } else if (linuxta) {
        // Köprü her açılışta uygulamayla gelen sürümle açılır.
        await yerelMotor.durdur();
        final port = await yerelMotor.baslat(anahtar: ayarlar.token);
        if (port > 0 && port != ayarlar.port) ayarlar.port = port;
        await baslat();
      } else if (yetenek('kopru_guncelle')) {
        final kopru = await rootBundle.loadString(
          'assets/kurulum/atolye_kopru.py',
        );
        final rehber = await rootBundle.loadString(
          'assets/kurulum/termux_rehberi.md',
        );
        await istemci.iste('kopru_guncelle', {
          'kopru': kopru,
          'rehber': rehber,
        });
      } else if (termuxta) {
        final komut = (await _sunucu()).guncellemeKomutu();
        if (await Termux.komutIzniVar()) {
          await Termux.calistir(
            '${Termux.prefix}/bin/bash',
            args: ['-lc', komut],
          );
        } else {
          await Termux.terminaldeAc(komut);
        }
      } else {
        return false;
      }
      // köprü kapanıp açılır; istemci kendiliğinden yeniden bağlanır
      for (var i = 0; i < 90; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (baglanti == BaglantiDurumu.bagli) {
          await yenile();
          if (!kopruEski) {
            modeller.clear();
            _modelHatasi.clear();
            return true;
          }
        }
      }
      return false;
    } catch (e) {
      hata = '$e';
      return false;
    } finally {
      kopruGuncelleniyor = false;
      notifyListeners();
    }
  }

  /// Termux'ta kurulum komutunu açar (eski yol: köprü yenisi değilse ya da
  /// uygulama içi kurulum çalışmazsa). [ajanlar] verilirse yalnız onlar.
  Future<bool> kurulumuYenile({List<String>? ajanlar}) async {
    final secilen = ajanlar ?? ayarlar.ajanlar;
    ayarlar.ajanlar = {...ayarlar.ajanlar, ...secilen}.toList();
    final komut = (await _sunucu()).komut(
      token: ayarlar.token,
      ajanlar: secilen,
    );
    return Termux.terminaldeAc(komut);
  }

  /// Geliştirme araçlarını ve [ajanlar]ı köprü üzerinden kurar; çıktı
  /// [kurulum]da canlı akar, Termux açılmaz. Köprü eskiyse (`kur` yeteneği
  /// yok) Termux penceresine düşer ve false döner. [araclar] yalnız
  /// Windows'ta: kurulacak geliştirme araçları ('flutter', 'tailscale'…).
  Future<bool> kurulumuBaslat({
    required List<String> ajanlar,
    List<String> araclar = const [],
    String asama = 'paketler',
  }) async {
    if (!yetenek('kur')) {
      await kurulumuYenile(ajanlar: ajanlar);
      return false;
    }
    ayarlar.ajanlar = {...ayarlar.ajanlar, ...ajanlar}.toList();
    final betik = await rootBundle.loadString('assets/kurulum/kur.sh');
    kurulum.sifirla();
    try {
      await istemci.iste('kur', {
        'betik': betik,
        'ajanlar': ajanlar,
        'asama': asama,
        if (araclar.isNotEmpty) 'araclar': araclar,
      });
    } catch (e) {
      // Köprüde bir kurulum zaten sürüyorsa onun canlı durumuna bağlan.
      if (_zatenSuruyor(e)) {
        await kurulumDurumunuYukle();
        return true;
      }
      // Panel "başlatılıyor"da takılı kalmasın: hata ile bitmiş say.
      kurulum.isle({'tur': 'bitti', 'kod': -1, 'hata': '$e'});
      rethrow;
    }
    return true;
  }

  /// Köprünün "bir kurulum zaten sürüyor" hatası mı (Türkçe ya da İngilizce).
  static bool _zatenSuruyor(Object e) {
    final m = '$e';
    return m.contains('zaten sürüyor') || m.contains('already running');
  }

  Future<void> kurulumuIptalEt() async {
    try {
      await istemci.iste('kur_iptal');
    } catch (_) {}
  }

  /// Ekran sonradan açıldıysa köprüdeki kurulumun şu anki durumunu al.
  Future<void> kurulumDurumunuYukle() async {
    if (!yetenek('kur')) return;
    try {
      kurulum.yukle(await istemci.iste('kur_durum'));
    } catch (_) {}
  }

  /// Ajanın hesap girişini köprüde başlatır; adres ve kod [giris]e gelir.
  /// [sunucu] verilirse giriş SSH ile o sunucuda yapılır.
  Future<void> girisBaslat(String ajan, {String? sunucu}) async {
    final kimlik =
        '${DateTime.now().microsecondsSinceEpoch}-'
        '${Random().nextInt(1 << 32)}';
    giris.baslat(ajan, sunucu: sunucu, kimlik: kimlik);
    if (baglanti != BaglantiDurumu.bagli) {
      ayarlar.surenGiris = null;
      giris.basarisiz(tx('köprüye bağlı değil'));
      return;
    }
    ayarlar.surenGiris = {
      'makine': etkinMakine,
      'ajan': ajan,
      'sunucu': sunucu,
      'kimlik': kimlik,
      'zaman': DateTime.now().millisecondsSinceEpoch,
    };
    Object? hata;
    _girisUcusta = _girisBuSurecte = kimlik;
    try {
      await istemci.iste('giris_baslat', {
        'ajan': ajan,
        'sunucu': ?sunucu,
        'kimlik': kimlik,
      });
    } catch (e) {
      hata = e;
    }
    if (_girisUcusta == kimlik) _girisUcusta = null;
    if (giris.kimlik != kimlik) return; // bu arada vazgeçildi, yenisi başladı
    if (hata is KopruHatasi && hata.ulasmadi) {
      // Yanıtı gelmedi ama köprü başlatmış olabilir: bağlanınca yine sorulur.
      await _girisBaglantisi();
      await girisiYokla();
    } else if (hata != null) {
      ayarlar.surenGiris = null;
      giris.basarisiz('$hata');
    } else if (!giris.calisiyor) {
      await girisiYokla();
    }
  }

  /// Başlatma isteği yolda olan deneme: köprüye sorulmaz (henüz "yok" derdi).
  String? _girisUcusta;

  /// Uygulama açıldığından beri başlatılan son deneme.
  String? _girisBuSurecte;

  /// Bu cihazdan başlatılan giriş köprüde ne durumda; [giris] onunla
  /// tazelenir. Pencere, tarayıcıdayken uygulama kapansa da bağlantı kopsa da
  /// böylece kaldığı yerden döner.
  Future<GirisYoklama> girisiYokla() async {
    final k = ayarlar.surenGiris;
    if (k == null || k['makine'] != etkinMakine) {
      // Uzun süre dönülmedi: köprü girişi bıraktı, pencere takılı kalmasın.
      if (k == null && giris.calisiyor && giris.kimlik != null) {
        giris.basarisiz(tx('Süre doldu. Yeniden dene.'));
      }
      return GirisYoklama.yok;
    }
    final kimlik = k['kimlik'] as String?;
    final sunucu = k['sunucu'] as String?;
    if (_girisUcusta == kimlik) return GirisYoklama.bilinmiyor;
    if (giris.ajan == null || giris.kimlik != kimlik) {
      // Uygulama yeniden açıldı ya da giriş başka bir bağlantıdan başlatıldı.
      giris.baslat(k['ajan'] as String, sunucu: sunucu, kimlik: kimlik);
    }
    final Map<String, dynamic> r;
    try {
      r = await istemci.iste('giris_durum');
    } catch (_) {
      return GirisYoklama.bilinmiyor;
    }
    // Beklerken vazgeçildi ya da yenisi başladı.
    if (ayarlar.surenGiris?['kimlik'] != kimlik || giris.kimlik != kimlik) {
      return GirisYoklama.bilinmiyor;
    }
    final baskasi =
        r['var'] != true ||
        r['ajan'] != k['ajan'] ||
        // Eski köprü kimlik bilmez: bu açılışta başlatılan ve adresi
        // değişmemiş olan bizimdir (adres her girişte ayrıdır).
        (r.containsKey('kimlik')
            ? r['kimlik'] != kimlik
            : _girisBuSurecte != kimlik ||
                  giris.url != null && r['url'] != giris.url);
    if (baskasi || r['calisiyor'] != true) ayarlar.surenGiris = null;
    if (baskasi) {
      if (giris.calisiyor) {
        giris.basarisiz(tx('Giriş yarıda kesildi. Yeniden dene.'));
      }
      return GirisYoklama.yok;
    }
    giris.yukle(r, sunucu: sunucu, kimlik: kimlik);
    return giris.calisiyor ? GirisYoklama.suruyor : GirisYoklama.yok;
  }

  /// Tarayıcıdan dönünce bağlantı birkaç saniyede toparlanır.
  Future<bool> _girisBaglantisi() async {
    for (var i = 0; i < 60 && baglanti != BaglantiDurumu.bagli; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return baglanti == BaglantiDurumu.bagli;
  }

  /// Sunucuya ajan kurulumunu başlatır; ilerleme [sunucuKurulum]'a gelir.
  /// [sunucu] boşsa köprünün kendi makinesi. sudo gerekirse kurulum
  /// `parola: true` ile biter; ekran sorup [parola] ile yeniden çağırır.
  Future<void> sunucuyaKur(
    String sunucu,
    List<String> ajanlar, {
    String? parola,
  }) async {
    final d = sunucuKurulum.putIfAbsent(sunucu, KurulumDurumu.new);
    d.isle({'tur': 'basladi', 'ajanlar': ajanlar});
    notifyListeners();
    try {
      await istemci.iste('sunucu_kur', {
        'ad': sunucu,
        'ajanlar': ajanlar,
        'parola': ?parola,
      });
    } catch (e) {
      if (_zatenSuruyor(e)) {
        await sunucuKurulumDurumunuYukle(sunucu);
        return;
      }
      d.isle({'tur': 'bitti', 'kod': -1, 'hata': '$e'});
      notifyListeners();
    }
  }

  /// Sunucudaki kurulumun köprüdeki şu anki durumu (sayfa sonradan açıldıysa
  /// ya da kurulum zaten sürüyorsa). Kurulum yoksa bir şey yapmaz.
  Future<void> sunucuKurulumDurumunuYukle(String sunucu) async {
    try {
      final r = await istemci.iste('sunucu_kur_durum', {'ad': sunucu});
      if (r['var'] != true) return;
      sunucuKurulum.putIfAbsent(sunucu, KurulumDurumu.new).yukle(r);
      notifyListeners();
    } catch (_) {}
  }

  /// Sunucuda süren kurulumu durdurur; bitiş olayı köprüden gelir.
  Future<void> sunucuKurulumunuIptalEt(String sunucu) async {
    try {
      await istemci.iste('sunucu_kur_iptal', {'ad': sunucu});
    } catch (_) {}
  }

  /// Sunucuya Tailscale kurup tailnet'e bağlar; ilerleme ve giriş adresi
  /// [sunucuKurulum]'a gelir. sudo parolası gerekirse durum `parola` olur.
  /// [sunucu] boşsa köprünün kendi makinesine kurulur (SSH'sız).
  Future<void> sunucuyaTailscale(String sunucu, {String? parola}) async {
    final d = sunucuKurulum.putIfAbsent(sunucu, KurulumDurumu.new);
    d.isle({'tur': 'basladi', 'is': 'tailscale'});
    notifyListeners();
    try {
      await istemci.iste(
        sunucu.isEmpty ? 'kopru_tailscale' : 'sunucu_tailscale',
        {'ad': sunucu, 'parola': ?parola},
      );
    } catch (e) {
      if (_zatenSuruyor(e)) {
        await sunucuKurulumDurumunuYukle(sunucu);
        return;
      }
      d.isle({'tur': 'bitti', 'kod': -1, 'hata': '$e'});
      notifyListeners();
    }
  }

  /// Tarayıcının verdiği kodu köprüye verir. Ulaşmadıysa nedeni döner; giriş
  /// ve kod yerinde kalır, yeniden gönderilebilir.
  Future<String?> girisKodGonder(String kod) async {
    final kimlik = giris.kimlik;
    final bagli = await _girisBaglantisi();
    // Vazgeçildi ya da yenisi başladı: kod onun değil.
    if (giris.kimlik != kimlik) return null;
    final k = ayarlar.surenGiris;
    if (k == null || k['kimlik'] != kimlik) {
      if (giris.calisiyor) {
        giris.basarisiz(tx('Giriş yarıda kesildi. Yeniden dene.'));
      }
      return null;
    }
    // Bu arada başka makineye geçildi: kod oraya gitmesin.
    if (k['makine'] != etkinMakine) {
      return tx('Başka makineye geçildi; girişin makinesine dönüp gönder.');
    }
    if (!bagli) return tx('Bağlantı yok; kod gönderilemedi. Yeniden gönder.');
    try {
      await istemci.iste('giris_kod', {'kod': kod, 'kimlik': ?kimlik});
      return null;
    } catch (e) {
      if (giris.kimlik != kimlik) return null;
      if (e is KopruHatasi && e.ulasmadi) {
        return tx('Bağlantı koptu; kod gönderilemedi. Yeniden gönder.');
      }
      if (await girisiYokla() != GirisYoklama.yok) return '$e';
      if (giris.calisiyor) giris.basarisiz('$e');
      return null;
    }
  }

  Future<void> girisIptalEt() async {
    final kimlik = giris.kimlik;
    ayarlar.surenGiris = null;
    giris.birak(); // bekleyen kod da gitmesin
    try {
      await istemci.iste('giris_iptal', {'kimlik': ?kimlik});
    } catch (_) {}
  }

  /// Başlangıç ekranında seçilmesi istenen proje (kenar çubuğundaki grubun
  /// "Bu projede yeni oturum"u): yerel yol ya da sunucu ve uzak klasör.
  ({String? cwd, String? sunucu, String? uzakKlasor})? istenenProje;

  /// Seçili oturumdan çık: başlangıç ekranına dön.
  void baslangica({String? cwd, String? sunucu, String? uzakKlasor}) {
    if (cwd != null || sunucu != null) {
      istenenProje = (cwd: cwd, sunucu: sunucu, uzakKlasor: uzakKlasor);
    }
    acilan = null;
    secili?.arkayaGec();
    secili = null;
    onizlenen = null;
    notifyListeners();
  }

  /// Başlangıç ekranından tek adımda: oturumu aç ve ilk mesajı gönder.
  Future<void> hizliBaslat({
    required String ajan,
    required String cwd,
    required String metin,
    String mod = 'otomatik',
    String? sunucu,
    String? uzakKlasor,
    String? model,
    String? effort,
    bool yanki = false,
    bool hatirla = false,
    List<({String ad, String yol, int boyut})> yerelEkler = const [],
  }) async {
    final s = await yeniOturum(
      hatirla: hatirla,
      model: model,
      effort: effort,
      yanki: yanki,
      ajan: ajan,
      cwd: cwd,
      mod: mod,
      sunucu: sunucu,
      uzakKlasor: uzakKlasor,
    );
    try {
      final ekler = <String>[];
      for (final e in yerelEkler) {
        ekler.add(
          await s.ekYukle(e.ad, base64Encode(await yerelDosyaOku(e.yol))),
        );
      }
      await s.gonder(metin, ekler: ekler);
    } catch (e) {
      // Oturum açıldı ama mesaj ulaşmadı: başlangıç ekranı kapandığı için
      // hata orada gösterilemez; metin sohbetin yazma kutusuna geri konur.
      s.ulasmadi(metin, e);
    }
  }

  Future<String> projeOlustur(String ad) async {
    final r = await istemci.iste('proje_ac', {'ad': ad});
    await yenile();
    return r['yol'] as String;
  }

  ThemeModeSecimi get tema => ThemeModeSecimi.values.firstWhere(
    (t) => t.name == ayarlar.tema,
    orElse: () => ThemeModeSecimi.sistem,
  );

  /// Köprünün telefon kontrolü isteği: erişilebilirlik hizmetine iletilir,
  /// sonuç (ya da hata) "cihaz_yanit" ile döner. Onayı köprü zaten aldı.
  Future<void> _cihazIstegi(Map<String, dynamic> e) async {
    final kopru = istemci;
    final rid = e['rid'];
    final islem = e['islem'] as String? ?? '';
    final arg = (e['arg'] as Map?)?.cast<String, dynamic>() ?? const {};
    Map<String, dynamic> yanit;
    try {
      final s = islem == 'arac'
          ? await TelefonAraclari.yap(
              arg,
              rid: rid as String?,
              sure: (e['sure'] as num?)?.toInt(),
            )
          : await EkranHizmeti.cagir(islem, arg);
      yanit = {'rid': rid, 'sonuc': s is Map ? s.cast<String, dynamic>() : s};
    } on PlatformException catch (x) {
      yanit = {'rid': rid, 'hata': x.message ?? x.code};
    } catch (x) {
      yanit = {'rid': rid, 'hata': '$x'};
    }
    // Bağlantı o sırada koptuysa (Atölye arkaya düştü) gelince iletilir:
    // gönderilen mesajın sonucu kaybolursa ajan yeniden göndermek ister.
    for (var i = 0; i < 60 && identical(kopru, istemci); i++) {
      try {
        await kopru.iste('cihaz_yanit', yanit);
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  /// Dil seçimi ('sistem', 'tr', 'en'): ekranlar yeniden çizilir, köprüler
  /// ajan notlarını ve iletilerini yeni dilde yazar.
  void dilDegistir(String secim) {
    ayarlar.dil = secim;
    if (Dil.ayarla(secim)) dilKopruyeBildir();
    tepsiDiliniAyarla();
    notifyListeners();
    Dil.hepsiniYenile();
  }

  void dilKopruyeBildir() {
    for (final i in [
      istemci,
      for (final m in arkaMakineler.values) m.istemci,
    ]) {
      i?.iste('dil', {'dil': Dil.kod}).catchError((_) => <String, dynamic>{});
    }
  }

  void sohbetYazisiDegistir(double v) {
    ayarlar.sohbetYazisi = v;
    notifyListeners();
  }

  void sahneDegistir(String ad) {
    ayarlar.sahne = ad;
    notifyListeners();
  }

  void temaDegistir(ThemeModeSecimi t) {
    ayarlar.tema = t.name;
    notifyListeners();
  }

  void dusunceAcikDegistir(bool acik) {
    ayarlar.dusunceAcik = acik;
    notifyListeners();
  }

  void micaDegistir(bool acik) {
    ayarlar.mica = acik;
    notifyListeners();
  }

  /// [kaydet] false: kaydırma çubuğu sürüklenirken yalnız ekranda görünür.
  /// Zeminin rengi (0xRRGGBB); null: duvar kâğıdından.
  void micaRengiDegistir(int? renk) {
    ayarlar.micaRengi = renk;
    notifyListeners();
  }

  void saydamlikDegistir(int yuzde, {bool kaydet = true}) {
    _saydamlik = kaydet ? null : yuzde;
    if (kaydet) ayarlar.saydamlik = yuzde;
    notifyListeners();
  }

  int? _saydamlik;
  int get saydamlik => _saydamlik ?? ayarlar.saydamlik;

  /// Temaya verilen saydamlık: mica kapalıyken 0.
  double get zeminSaydamligi => ayarlar.mica ? saydamlik / 100 : 0;

  /// Sohbetin adını ve sabitlenmesini değiştirebilen köprüler (0.78.0+).
  bool sohbetDuzenlenir(String makine) => makine == etkinMakine
      ? yetenek('sohbet_duzeni')
      : arkaMakineler[makine]?.yetenekler.contains('sohbet_duzeni') ?? false;

  /// Sohbetin adı ya da sabitlenmesi: sohbet hangi makinedeyse onun
  /// köprüsünde saklanır, bağlanan her cihazda aynı görünür.
  Future<void> sohbetDuzenle(
    String makine,
    String id, {
    String? baslik,
    bool? sabit,
  }) async {
    final y = await _makineKoprusu(makine).iste('oturum_duzenle', {
      'oturum': id,
      'baslik': ?baslik,
      'sabit': ?sabit,
    });
    final ozet = (y['oturum'] as Map).cast<String, dynamic>();
    final liste = makine == etkinMakine
        ? oturumlar
        : arkaMakineler[makine]?.oturumlar;
    final i = liste?.indexWhere((o) => o['id'] == id) ?? -1;
    if (i >= 0) liste![i] = ozet;
    notifyListeners();
  }

  KopruIstemci _makineKoprusu(String makine) => makine == etkinMakine
      ? istemci
      : arkaMakineler[makine]?.istemci ??
            (throw StateError(
              tx('{ad}: bağlı değil', {'ad': makineAdi(makine)}),
            ));

  Future<void> oturumSil(String id, {String? makine}) async {
    if (makine != null && makine != etkinMakine) {
      await _makineKoprusu(makine).iste('oturum_sil', {'oturum': id});
      arkaMakineler[makine]?.oturumlar.removeWhere((o) => o['id'] == id);
      notifyListeners();
      return;
    }
    await istemci.iste('oturum_sil', {'oturum': id});
    oturumlar.removeWhere((o) => o['id'] == id);
    if (secili?.id == id) secili = null;
    _acikSohbetler.remove(id)?.dispose();
    unawaited(onbellek?.sil(id));
    notifyListeners();
  }

  void dosyaPaneliDegistir() {
    dosyaPaneli = !dosyaPaneli;
    ayarlar.dosyaPaneli = dosyaPaneli;
    if (!dosyaPaneli) onizlenen = null;
    notifyListeners();
  }

  /// Köprüdeki dosyanın adresini her sorulduğunda yeniden verir: indirme
  /// sürerken bağlantı yenilenirse (tünelin portu, anahtar değişir) kaldığı
  /// yerden süren istek yeni adrese gider. Başka makineye geçilse de dosya
  /// kendi makinesinden istenir.
  ///
  /// Büyük dosya ([boyut]undan, bilinmiyorsa türünden) sohbetin tünelinden değil, ayrı
  /// bir SSH bağlantısından iner: aynı bağlantıda sohbet dosyanın arkasında
  /// bekliyordu.
  DosyaAdresi dosyaAdresi(String yol, {int? boyut, String? makineId}) {
    final makine = makineId ?? etkinMakine;
    var ist = istemci;
    Uri simdiki() {
      ist = makine == etkinMakine
          ? istemci
          : arkaMakineler[makine]?.istemci ?? ist;
      return ist.dosyaAdresi(yol);
    }

    // Künyesi olan dosya köprüden değil, doğrudan GitHub'dan iner.
    if (yol.endsWith('.atolye-github') ||
        !(boyut == null ? _buyukTur.hasMatch(yol) : boyut >= _buyukDosya)) {
      return simdiki;
    }
    return () async {
      final p = ayarlar.kopruProfilleri
          .where((x) => x['id'] == makine)
          .firstOrNull;
      final u = simdiki();
      if (p?['sunucu'] == null || u.host != '127.0.0.1') return u;
      try {
        final port = await _tunelAc(
          p!,
          buyuk: true,
        ).timeout(const Duration(seconds: 40));
        return simdiki().replace(port: port);
      } catch (_) {
        return simdiki(); // ikinci bağlantı açılamadı: sohbetinkinden iner
      }
    };
  }

  static const _buyukDosya = 4 * 1048576;
  static final _buyukTur = RegExp(
    r'\.(apks?|aab|ipa|zip|7z|rar|tar|t?gz|t?xz|zst|bz2|iso|img|exe|msi|dmg|'
    r'deb|rpm|appimage|pck|mp4|mkv|mov|webm|avi|flac|wav|gguf|safetensors)$',
    caseSensitive: false,
  );

  /// O dosyanın bu cihazdaki kopyasının anahtarı.
  String dosyaAnahtari(String yol) => '$etkinMakine|$yol';

  /// Proje klasörü başına bir terminal; sayfa kapanınca da yaşar.
  final _terminaller = <String, TerminalOturumu>{};
  TerminalOturumu terminal(String cwd) =>
      _terminaller[cwd] ??= TerminalOturumu(istemci, cwd);

  /// Bir makinenin çalışma klasöründe kabuk (projesiz). Bağlantı değiştiyse
  /// (makine yeniden eklendi) eskisi bırakılır.
  TerminalOturumu makineTerminali(String makine) {
    final i = makine == etkinMakine
        ? istemci
        : arkaMakineler[makine]?.istemci ?? istemci;
    final eski = _terminaller['makine:$makine'];
    if (eski != null && identical(eski.istemci, i)) return eski;
    return _terminaller['makine:$makine'] = TerminalOturumu(i, '');
  }

  /// Kayıtlı bir sunucuya SSH terminali (sunucu başına bir tane, açık kalır).
  TerminalOturumu sunucuTerminali(String sunucu) =>
      _terminaller['ssh:$sunucu'] ??= TerminalOturumu(
        istemci,
        '~',
        sunucu: sunucu,
        klasor: '~',
      );

  /// Köprüde açılmış bir terminal (ajanın komut hazırladığı).
  TerminalOturumu acikTerminal(String tid) =>
      _terminaller['tid:$tid'] ??= TerminalOturumu(istemci, '', tid: tid);

  /// Arka planda açık kalma ayarı (bildirim alanındaki servis).
  void arkaPlandaAcikDegistir(bool v) {
    ayarlar.arkaPlandaAcik = v;
    notifyListeners();
  }

  void kenarCubuguDegistir() {
    kenarCubugu = !kenarCubugu;
    ayarlar.kenarCubugu = kenarCubugu;
    notifyListeners();
  }

  /// Claude ve Codex kullanım sınırlarını yeniden okut (token harcamaz);
  /// sonuçlar 'kota' olaylarıyla gelir.
  Future<void> kotaYenile() async {
    if (!yetenek('kota_oku') || kotaOkunuyor) return;
    kotaOkunuyor = true;
    notifyListeners();
    final sorulan = istemci;
    try {
      final d = await sorulan.iste('kota_oku');
      if (d['kotalar'] is Map && identical(sorulan, istemci)) {
        kotalar = (d['kotalar'] as Map).map(
          (k, v) => MapEntry(k as String, v as List),
        );
      }
    } catch (_) {
    } finally {
      kotaOkunuyor = false;
      notifyListeners();
    }
  }

  /// Uzak oturumdaki dosyayı bu cihazın önbelleğine indirir ve yerel yolunu
  /// verir (önizleyiciler yerel dosya okur; düzenleyiciden kaydedilen
  /// önbellek dosyasını köprü sunucuya geri yazar). Göreli yol oturumun
  /// uzak klasörüne göredir.
  Future<String> uzakYerel(Sohbet s, String yol) async {
    var tam = yol;
    if (!tam.startsWith('/') && !tam.startsWith('~')) {
      final kok = s.uzakKlasor ?? '~';
      tam = '${kok.endsWith('/') ? kok : '$kok/'}$tam';
    }
    final r = await istemci.iste('uzak_indir', {
      'sunucu': s.sunucu,
      'yol': tam,
    });
    return r['yol'] as String;
  }

  /// Sesli konuşmayı aç ya da kapat (kulaklık tuşu, kısayol, bildirim).
  /// Açık oturum sesi desteklemiyorsa Asistan açılır.
  Future<void> sesiAcKapat() async {
    if (!yetenek('ses')) return;
    var s = secili;
    if (s != null && s.ses.acik) {
      await s.ses.bitir();
      return;
    }
    if (s == null || !s.sesDestekleniyor(sesKaynagi)) {
      if (!yetenek('asistan')) return;
      await asistanAc();
      s = secili;
      if (s == null) return;
    }
    await sesiBaslat(s);
  }

  /// Sesi taşıyan: Gemini seçili ve köprü destekliyorsa 'gemini', yoksa 'codex'.
  String get sesKaynagi =>
      ayarlar.sesKaynagi == 'gemini' && yetenek('gemini_ses')
      ? 'gemini'
      : 'codex';

  /// Seçilen Yankı düzeninde Gemini iş yapıyor mu.
  static bool geminiCalisir(YankiSecimi y) =>
      y.isci == 'gemini' || y.yazili == 'gemini';

  /// Ses açılmadan: Gemini son seçilen işçiyse sohbet ona geçer (ayar
  /// değişmişken eski sohbette işi eski ajan yapıyordu) ve köprü o düzeni bilmiyorsa
  /// güncellenir (eski köprü Gemini'yi sessizce atlayıp işi başka ajana
  /// veriyordu). Dönen metin konuşmanın neden açılamadığıdır.
  Future<String?> _sesHazirla(Sohbet s) async {
    final istenen = s.yanki
        ? YankiSecimi.varsayilan(ayarlar)
        : const YankiSecimi();
    if (s.yanki && geminiCalisir(istenen) && !yetenek('gemini_ajan')) {
      final makine = profilAdi;
      final eski = istemci;
      if (!await kopruyuGuncelle()) {
        return tx(
          '{m}: köprü eski ({v}), Gemini orada iş yapamaz ve güncellenemedi: {e}',
          {'m': makine, 'v': kopruSurumu ?? '?', 'e': hata ?? '-'},
        );
      }
      if (!identical(eski, istemci)) {
        return tx('{m}: köprü güncellendi. Mikrofona yeniden dokun.', {
          'm': makine,
        });
      }
    }
    final geminiGerek =
        sesKaynagi == 'gemini' || (s.yanki && geminiCalisir(istenen));
    if (geminiGerek && yetenek('kimlik_kanali')) {
      final d = await istemci.iste('kimlik_durum');
      final var_ =
          d['gemini'] == true ||
          ((d['anahtarlar'] as List?) ?? const []).contains('GEMINI_API_KEY');
      if (!var_) {
        return tx('{m}: Gemini API anahtarı yok. Yankı ayarlarından ekle.', {
          'm': profilAdi,
        });
      }
    }
    // Yalnız Gemini düzeni taşınır; sohbetin Codex modeli kendisinin kalır.
    if (s.yanki && !s.calisiyor && geminiCalisir(istenen)) {
      await s.yankiDegistir(
        istenen.kopya(ajanModel: () => s.model, ajanEffort: () => s.effort),
      );
    }
    if (yetenek('ses_araci')) {
      unawaited(
        istemci
            .iste('ses_hazirla', {'oturum': s.id})
            .then((_) {}, onError: (_) {}),
      );
    }
    return null;
  }

  /// Gemini gerçekten iş yapabiliyor mu (anahtar, model, araç çağrısı).
  Future<Map<String, dynamic>> geminiDene([String? model]) =>
      istemci.iste('gemini_dene', {'model': ?model});

  /// [s] sohbetinde sesli konuşmayı ayarlardaki seçimlerle başlat.
  Future<void> sesiBaslat(Sohbet s) => s.ses.baslat(
    hazirla: () => _sesHazirla(s),
    ses: gecerliSes(ayarlar.sesSesi),
    dil: ayarlar.sesDili,
    model: ayarlar.sesModeli.isEmpty ? null : ayarlar.sesModeli,
    sesleOnay: ayarlar.sesleOnay,
    kaynak: sesKaynagi,
    geminiSes: ayarlar.geminiSesi.isEmpty ? null : ayarlar.geminiSesi,
    geminiModel: ayarlar.geminiModeli.isEmpty ? null : ayarlar.geminiModeli,
    kazanc: ayarlar.sesKazanci,
    // Köprü ses açılırken güncellenebilir: yetenekler o zaman okunur.
    geminiAyari: () => GeminiSesAyari(
      genel: yetenek('ses_genel'),
      uzak: profil != null,
      dusunme: ayarlar.geminiDusunme,
      hassas: ayarlar.geminiHassas,
      kulaklik: ayarlar.geminiKulaklik,
      kesme: ayarlar.geminiKesme,
      kazanc: ayarlar.sesKazanci,
    ),
  );

  /// Ekranda özeti görünen bir ayar değişti (ör. sesi taşıyan).
  void ayarDegisti() => notifyListeners();

  void onizle(String? yol) {
    onizlenen = yol;
    notifyListeners();
  }

  @override
  void dispose() {
    _bitti = true;
    acilan = null;
    if (_ana == null) {
      komsuluk?.kapat();
      aktarimlar.dispose();
    }
    _toparlama?.cancel();
    _olayAbone?.cancel();
    _acikSohbetleriKapat();
    istemci.durum.removeListener(_durumDegisti);
    istemci.kapat();
    _nesil++;
    for (final h in _hedefler.values) {
      h.dispose();
    }
    if (_ana == null && EkranHizmeti.destekleniyor) telefonAdb.dispose();
    if (_ana == null) {
      yerelMotor.removeListener(_yerelDegisti);
      _yerelCalisma?.dispose();
    }
    for (final m in arkaMakineler.values) {
      m.dispose();
    }
    super.dispose();
  }

  // --- birden çok köprü: etkin makine Calisma'nın kendi bağlantısı; ötekilere
  // arka planda bağlı kalınır (sohbet listesi, onaylar, bildirimler).

  /// Etkin makine: 'yerel' (bu cihaz) ya da profil kimliği.
  String get etkinMakine => profil?['id'] as String? ?? 'yerel';

  /// Bütün makineler: bu cihaz ve köprü profilleri, (kimlik, ad).
  List<(String, String)> get makineListesi => [
    if (yerelVar || profil == null) ('yerel', buCihazAdi),
    for (final p in ayarlar.kopruProfilleri)
      // aynı köprüye çıkan ikinci profil ayrı makine gibi listelenmez
      if (ayniMakine(p) == null)
        (
          p['id'] as String,
          p['ad'] as String? ?? p['sunucu'] as String? ?? '?',
        ),
  ];

  /// [p] profili başka bir profille aynı köprüye mi çıkıyor (her köprünün
  /// anahtarı kendine özgü): öyleyse listede kalan o profil. Kalan, adı
  /// köprünün bildirdiği makine adına uyan profildir (ör. "erkan-ofis" için
  /// "ofis"); hiçbiri ya da ikisi de uyuyorsa önce eklenen. Örn. "t100"
  /// kaydının adresi aslında ofis makinesine çıkıyorsa "t100" gizlenir.
  Map<String, dynamic>? ayniMakine(Map<String, dynamic> p) {
    final tok = p['token'];
    if (tok == null) return null;
    final grup = [
      for (final x in ayarlar.kopruProfilleri)
        if (x['token'] == tok) x,
    ];
    if (grup.length < 2) return null;
    bool uyar(Map<String, dynamic> x) {
      final makine = (x['makine'] as String? ?? '').toLowerCase();
      if (makine.isEmpty) return false;
      return [x['ad'], x['sunucu']].whereType<String>().any(
        (a) => a.isNotEmpty && makine.contains(a.toLowerCase()),
      );
    }

    // Etkin olan her zaman görünür (o anki makinenin oturumları kaybolmasın).
    final etkin = grup.where((x) => x['id'] == ayarlar.etkinProfil).firstOrNull;
    final uyanlar = grup.where(uyar).toList();
    final kalan = etkin ?? (uyanlar.length == 1 ? uyanlar.first : grup.first);
    return kalan['id'] == p['id'] ? null : kalan;
  }

  String makineAdi(String id) {
    if (id == 'yerel') return buCihazAdi;
    final p = ayarlar.kopruProfilleri.where((x) => x['id'] == id).firstOrNull;
    return p?['ad'] as String? ?? p?['sunucu'] as String? ?? id;
  }

  /// Etkin olmayan makinelerin arka plan bağlantıları.
  final arkaMakineler = <String, Makine>{};
  final _arkaAbone = <String, StreamSubscription>{};

  /// Arka plandaki makinelerin olayları ('makine' alanıyla): bildirimler dinler.
  final _arkaAkisi = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get arkaOlaylar => _arkaAkisi.stream;

  /// Etkin olmayan her makineye bağlanır; artık olmayanları ya da etkin olanı kapatır.
  Future<void> makineleriKur() async {
    if (_ana != null) return;
    final istenen = {
      for (final m in makineListesi)
        if (m.$1 != etkinMakine) m.$1: m.$2,
    };
    for (final id in arkaMakineler.keys.toList()) {
      if (!istenen.containsKey(id)) {
        await _arkaAbone.remove(id)?.cancel();
        arkaMakineler.remove(id)?.dispose();
      }
    }
    for (final e in istenen.entries) {
      final m = arkaMakineler[e.key] ?? _makineEkle(e.key, e.value);
      if (!m.basladi) unawaited(m.baslat());
    }
    notifyListeners();
  }

  /// Arka plan bağlantısını kaydeder; bağlanmayı [makineleriKur] başlatır.
  Makine _makineEkle(String id, String ad) {
    final p = ayarlar.kopruProfilleri.where((x) => x['id'] == id).firstOrNull;
    final m = Makine(
      id: id,
      ad: ad,
      tunel: p == null
          ? () async =>
                (host: '127.0.0.1', port: ayarlar.port, token: ayarlar.token)
          // Anahtar değişmiş olabilir: her seferinde kayıtlı profilden.
          : () => makineYolu(id),
      durumGeldi: (d) {
        _adiIsle(id, d);
        notifyListeners();
      },
      baglaninca: p == null ? null : (i, y) => cihaziKaydet(id, i, y),
    );
    arkaMakineler[id] = m;
    m.addListener(() {
      notifyListeners();
      unawaited(_arkaKopruyuGuncelle(m)); // yeni bağlandı ya da işi bitti
    });
    _arkaAbone[id] = m.olaylar.listen(
      (ev) => ev['ev'] == 'komsu_tasi' && m.istemci != null
          ? unawaited(komsuluk?.tasi(m.istemci!, ev))
          : _arkaAkisi.add({...ev, 'makine': m.id}),
    );
    return m;
  }

  /// Makineler arası ajan mesajları; ayar için açılan ikinci çalışmada yoktur.
  late final Komsuluk? komsuluk = _ana != null
      ? null
      : Komsuluk(
          () => [
            if (baglanti == BaglantiDurumu.bagli && yetenek('komsu'))
              (id: etkinMakine, ad: _komsuAdi(etkinMakine), istemci: istemci),
            for (final m in arkaMakineler.values)
              if (m.baglanti == BaglantiDurumu.bagli &&
                  m.yetenekler.contains('komsu') &&
                  m.istemci != null)
                (id: m.id, ad: _komsuAdi(m.id), istemci: m.istemci!),
          ],
        );

  /// Bir makinede ayarı değişti: öteki köprüler hemen öğrensin.
  void komsulariTazele() => (_ana ?? this).komsuluk?.tazele();

  /// Kullanıcının makineye verdiği ad; bu cihazınkini köprüsü bilir.
  String? _komsuAdi(String id) => id == 'yerel' ? null : makineAdi(id);

  /// Bir sohbetin hangi makinede olduğu (etkin makine ya da arka plandaki biri).
  String? oturumunMakinesi(String oturum) {
    if (oturumlar.any((o) => o['id'] == oturum)) return etkinMakine;
    for (final m in arkaMakineler.values) {
      if (m.oturumlar.any((o) => o['id'] == oturum) ||
          m.onaylar.containsKey(oturum)) {
        return m.id;
      }
    }
    return null;
  }

  /// Onay kararını sohbetin bulunduğu makinenin köprüsüne iletir.
  Future<void> onayVer(String oturum, String rid, String karar) async {
    final mid = oturumunMakinesi(oturum);
    final hedef = mid == null || mid == etkinMakine
        ? istemci
        : _makineKoprusu(mid);
    await hedef.iste('onay', {'oturum': oturum, 'rid': rid, 'karar': karar});
  }

  /// Sohbeti açmadan ona yazar (iş panosu).
  Future<void> iseYaz(String makine, String oturum, String metin) =>
      _makineKoprusu(makine).mesajGonder({
        'oturum': oturum,
        'metin': metin,
        'ekler': const <String>[],
      });

  /// İş panosunun makineleri: kartları kendi köprüsünde duran, bağlı olanlar.
  List<String> get panoMakineleri => [
    if (yetenek('pano') && baglanti == BaglantiDurumu.bagli) etkinMakine,
    for (final m in arkaMakineler.values)
      if (m.yetenekler.contains('pano') && m.baglanti == BaglantiDurumu.bagli)
        m.id,
  ];

  /// Kartların durduğu görev kuyruğuna istek ([op]: kuyruk_ekle,
  /// kuyruk_baslat…); yanıttaki kuyruk.
  Future<Map<String, dynamic>> panoIste(
    String makine,
    String op, [
    Map<String, dynamic> p = const {},
  ]) async {
    final r = await _makineKoprusu(makine).iste(op, p);
    return (r['kuyruk'] as Map).cast<String, dynamic>();
  }

  /// [makine]deki sohbetler; bağlı değilse son bilinenler.
  List<Map<String, dynamic>> makineOturumlari(String makine) =>
      makine == etkinMakine
      ? oturumlar
      : arkaMakineler[makine]?.oturumlar ?? const [];

  /// [makine]de iş verilebilecek ajanlar.
  List<String> makineAjanlari(String makine) => [
    for (final a
        in makine == etkinMakine
            ? ajanlar
            : arkaMakineler[makine]?.ajanlar ?? const <Map<String, dynamic>>[])
      if (a['kurulu'] == true && (a['api'] != true || a['giris'] == true))
        a['ad'] as String,
  ];

  Future<void> isiDurdur(String makine, String oturum) =>
      _makineKoprusu(makine).iste('durdur', {'oturum': oturum});

  /// Makinesine bağlanılması beklenen sohbet; listede seçili görünür.
  String? acilan;

  int _acma = 0;

  /// Başka bir makinedeki sohbeti açar: o makine etkin olur.
  Future<void> makinedeAc(String makine, Map<String, dynamic> ozet) async {
    if (makine != etkinMakine || acilan != null) {
      final id = acilan = ozet['id'] as String;
      // Aynı sohbete yeniden dokunulduysa eski bekleyiş de bırakılır.
      final no = ++_acma;
      bool sende() => acilan == id && no == _acma;
      if (makine != etkinMakine) {
        final gecis = profilSec(makine == 'yerel' ? null : makine);
        acilan = id; // profilSec elle geçişte bekleyeni bırakır
        notifyListeners();
        try {
          await gecis;
        } catch (_) {
          if (sende()) {
            acilan = null;
            notifyListeners();
          }
          rethrow;
        }
      } else {
        notifyListeners();
      }
      for (
        var i = 0;
        i < 40 && sende() && baglanti != BaglantiDurumu.bagli;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      // Beklerken başka bir sohbete ya da makineye geçildi.
      if (!sende() || makine != etkinMakine) {
        if (sende()) {
          acilan = null;
          notifyListeners();
        }
        return;
      }
    }
    await sec(ozet);
  }

  // --- genel hafıza: kullanıcının her projede geçerli tercihleri. Her makinenin
  // köprüsünde bir kopyası durur; uygulama bağlandığı makineyle farkı birleştirir,
  // böylece bir makinede yazılan ötekilere de ulaşır.

  String get _hafizaMakinesi => profil?['id'] as String? ?? 'yerel';

  void _genelHafizaSakla(String makine, String metin) {
    ayarlar.genelHafiza = metin;
    final bilinen = {
      'yerel',
      makine,
      for (final p in ayarlar.kopruProfilleri) p['id'],
    };
    ayarlar.genelHafizaTabanlari = {
      for (final x in ayarlar.genelHafizaTabanlari.entries)
        if (bilinen.contains(x.key)) x.key: x.value,
      makine: metin,
    };
  }

  /// Aynı anda iki eşitleme olmasın (birden çok makine açık olabilir): sırayla.
  static Future<void> _hafizaSirasi = Future.value();

  Future<void> genelHafizaEsitle() =>
      _hafizaSirasi = _hafizaSirasi.then((_) async {
        final ist = istemci, makine = _hafizaMakinesi;
        try {
          final r = await ist.iste('genel_hafiza', {
            'metin': ayarlar.genelHafiza,
            'taban': ?ayarlar.genelHafizaTabanlari[makine],
          });
          _genelHafizaSakla(makine, r['metin'] as String? ?? '');
        } catch (_) {} // sonraki bağlantıda yeniden denenir
      });

  /// Kullanıcının düzenlediği metni kaydeder; bu sırada ajanın eklediği satır
  /// kaybolmaz ([taban]: düzenlemeye başladığı metin). Kaydedilen hâli döner.
  Future<String> genelHafizaKaydet(String metin, String taban) async {
    final makine = _hafizaMakinesi;
    final r = await istemci.iste('genel_hafiza', {
      'metin': metin,
      'taban': taban,
    });
    final yeni = r['metin'] as String? ?? '';
    _genelHafizaSakla(makine, yeni);
    return yeni;
  }

  Future<void> _gorevVarsayilanlariniGetir() async {
    try {
      final r = await istemci.iste('gorev_varsayilanlari');
      gorevVarsayilanlari = _gorevHaritasi(r['varsayilanlar']);
      notifyListeners();
    } catch (_) {}
  }

  static Map<String, Map<String, dynamic>> _gorevHaritasi(Object? v) =>
      ((v as Map?) ?? const {}).map(
        (k, x) => MapEntry(k as String, (x as Map).cast<String, dynamic>()),
      );

  /// İş verilirken ajan söylenmemişse kullanılacak ajan; null: işi veren
  /// sohbetin kendi ajanı.
  String? get gorevAjani => gorevVarsayilanlari['*']?['ajan'] as String?;

  Future<void> gorevAjaniSec(String? ajan) async {
    final r = await istemci.iste('gorev_varsayilani', {
      'ajan': '*',
      'secim': ajan ?? '',
    });
    gorevVarsayilanlari = _gorevHaritasi(r['varsayilanlar']);
    notifyListeners();
  }

  /// Bir ajanın görev varsayılanını kaydeder (ikisi de boşsa siler).
  Future<void> gorevVarsayilaniSec(
    String ajan,
    String? model,
    String? effort,
  ) async {
    final r = await istemci.iste('gorev_varsayilani', {
      'ajan': ajan,
      'model': model ?? '',
      'effort': effort ?? '',
    });
    gorevVarsayilanlari = _gorevHaritasi(r['varsayilanlar']);
    notifyListeners();
  }
}

/// Bu cihazın köprüsü kapandı; kurulum kuyruğu bekler.
class _KopruKapandi implements Exception {
  const _KopruKapandi();
}
