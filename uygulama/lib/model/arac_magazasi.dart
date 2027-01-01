import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../dil/dil.dart';
import '../servis/tarayici.dart';
import '../servis/bildirim.dart';
import '../servis/donus_dinleyici.dart';
import '../servis/kopru_istemci.dart';
import 'calisma.dart';

/// Aracın parası: bedava mı, bedava planı mı var, satıştan pay mı alıyor.
enum AracUcreti { ucretsiz, plan, komisyon, ucretli }

/// 1.1.2027: çoğu firmaların fiyat sayfasından; birkaçı (ödeme araçları,
/// Excalidraw) bilinen hâliyle. Emin olunmayan burada yoktur, etiketsizdir.
const _ucretler = {
  AracUcreti.ucretsiz:
      'polyhaven ambientcg oyunpaketleri godot threejs babylonjs playcanvas '
      'dart excalidraw deepwiki mslearn firebase',
  AracUcreti.plan:
      'elevenlabs huggingface figma framer webflow miro notion linear todoist '
      'clickup airtable monday sentry expo posthog mixpanel grafana supabase '
      'vercel cloudflare netlify neon railway appwrite prisma context7 exa '
      'tavily firecrawl',
  AracUcreti.komisyon:
      'iyzico paytr shopier stripe paddle revenuecat polar paypal',
  AracUcreti.ucretli:
      'tripo meshy fal replicate recraft runway planetscale atlassian '
      'browserstack',
};
final _ucreti = {
  for (final e in _ucretler.entries)
    for (final ad in e.value.split(' ')) ad: e.key,
};

/// Mağazadaki hazır bir araç: üreticisinin kendi resmî MCP sunucusu ya da
/// resmî belgeleri.
class HazirArac {
  const HazirArac(
    this.ad,
    this.baslik,
    this.aciklama,
    this.renk, {
    required this.tur,
    this.url,
    this.komut,
    this.belge,
    String? harf,
  }) : _harf = harf;

  final String ad; // CLI'daki adı
  final String baslik;
  final String aciklama;
  final int renk;
  final String tur;
  final String? url;
  final List<String>? komut;

  /// Ajanlara açık sunucusu olmayan firma: köprü onun geliştirici belgelerini
  /// okuyan kendi aracını ekler.
  final String? belge;

  /// Ekli araç bu mu, yoksa kullanıcının aynı adı verdiği kendi aracı mı?
  bool ayni(EkliArac a) => belge != null
      ? a.komut.length > 1 &&
            a.komut[a.komut.length - 2] == '--belge-mcp' &&
            a.komut.last == belge
      : url != null
      ? _sade(a.url) == _sade(url)
      : listEquals(a.komut, komut);

  static String? _sade(String? u) =>
      u?.toLowerCase().replaceFirst(RegExp(r'/+$'), '');
  final String? _harf;
  AracUcreti? get ucret => _ucreti[ad];

  /// 0.78.0 ile gelen köprü araçları: 'oyun_araclari' yeteneğini ister.
  bool get yeniKopru => const {
    'ambientcg',
    'oyunpaketleri',
    'babylonjs',
    'playcanvas',
  }.contains(belge);

  /// Parasız başlanabilir mi ("Ücretsiz" süzgeci).
  bool get bedava => ucret == AracUcreti.ucretsiz || ucret == AracUcreti.plan;
  String get harf => _harf ?? baslik[0];
}

/// Mağazadaki türler: kimlik ve görünen ad.
List<(String, String)> get aracTurleri => [
  ('medya', tx('Görsel ve ses')),
  ('oyun', tx('Oyun ve 3B')),
  ('tasarim', tx('Tasarım')),
  ('is', tx('Notlar ve işler')),
  ('uygulama', tx('Uygulama ve hatalar')),
  ('sunucu', tx('Sunucu ve veri')),
  ('odeme', tx('Ödeme')),
  ('belge', tx('Belge ve arama')),
];

/// İlk bakışta gösterilenler.
const onerilenler = ['context7', 'sentry', 'tripo', 'firebase'];

List<HazirArac> get _yerelOdeme => [
  HazirArac(
    'iyzico',
    'iyzico',
    tx('Belgelerini okuyup ödemeyi koda ekler'),
    0xFF1B5FB8,
    tur: 'odeme',
    belge: 'iyzico',
    harf: 'i',
  ),
  HazirArac(
    'paytr',
    'PayTR',
    tx('Belgelerini okuyup ödemeyi koda ekler'),
    0xFF0F6E8C,
    tur: 'odeme',
    belge: 'paytr',
  ),
  HazirArac(
    'shopier',
    'Shopier',
    tx('Belgelerini okuyup ödemeyi koda ekler'),
    0xFF7A2E8C,
    tur: 'odeme',
    belge: 'shopier',
  ),
];

List<HazirArac> get hazirAraclar => [
  HazirArac(
    'polyhaven',
    'Poly Haven',
    tx('Ücretsiz 3B model, doku ve gökyüzü; projene indirir'),
    0xFF2F6B4F,
    tur: 'oyun',
    belge: 'polyhaven',
  ),
  HazirArac(
    'ambientcg',
    'ambientCG',
    tx('Ücretsiz gerçekçi kaplama, gökyüzü ve çıkartma; projene indirir'),
    0xFF8A4B1F,
    tur: 'oyun',
    belge: 'ambientcg',
  ),
  HazirArac(
    'oyunpaketleri',
    'KayKit + Kenney',
    tx('Animasyonlu karakter, mekân ve Godot başlangıç oyunları'),
    0xFF5B3FA8,
    tur: 'oyun',
    belge: 'oyunpaketleri',
  ),
  HazirArac(
    'godot',
    'Godot',
    tx('Oyun motorunun güncel belgelerini okur'),
    0xFF2B6CA3,
    tur: 'oyun',
    belge: 'godot',
  ),
  HazirArac(
    'threejs',
    'Three.js',
    tx('Web sayfasında 3B için güncel belgeleri okur'),
    0xFF26262B,
    tur: 'oyun',
    belge: 'threejs',
    harf: '3',
  ),
  HazirArac(
    'babylonjs',
    'Babylon.js',
    tx('Web oyunu motorunun güncel belgelerini okur'),
    0xFFA0432E,
    tur: 'oyun',
    belge: 'babylonjs',
  ),
  HazirArac(
    'playcanvas',
    'PlayCanvas',
    tx('Web oyunu motorunun güncel belgelerini okur'),
    0xFF35506B,
    tur: 'oyun',
    belge: 'playcanvas',
  ),
  HazirArac(
    'tripo',
    'Tripo 3D',
    tx('Yazıdan ya da resimden 3B model; kendi kredini kullanır'),
    0xFF1F2937,
    tur: 'oyun',
    url: 'https://msapi.tripo3d.ai/mcp',
  ),
  HazirArac(
    'meshy',
    'Meshy',
    tx('3B model, doku ve iskelet; kendi kredini kullanır'),
    0xFF3F7A1E,
    tur: 'oyun',
    url: 'https://mcp.meshy.ai/mcp',
  ),
  HazirArac(
    'elevenlabs',
    'ElevenLabs',
    tx('Seslendirme ve ses efekti; kendi kredini kullanır'),
    0xFF27272B,
    tur: 'medya',
    url: 'https://api.elevenlabs.io/v1/mcp',
  ),
  HazirArac(
    'fal',
    'fal',
    tx('Yüzlerce görsel, video, ses ve 3B model'),
    0xFF6D3BD1,
    tur: 'medya',
    url: 'https://mcp.fal.ai/mcp',
  ),
  HazirArac(
    'replicate',
    'Replicate',
    tx('Açık yapay zekâ modellerini çalıştırır'),
    0xFFB4431F,
    tur: 'medya',
    url: 'https://mcp.replicate.com/mcp',
  ),
  HazirArac(
    'scenario',
    'Scenario',
    tx('Oyun görselleri, kendi tarzında; kendi kredini kullanır'),
    0xFF334E8C,
    tur: 'medya',
    url: 'https://mcp.scenario.com/mcp',
  ),
  HazirArac(
    'recraft',
    'Recraft',
    tx('İkon, logo ve vektör çizim; kendi kredini kullanır'),
    0xFF7A2E5D,
    tur: 'medya',
    url: 'https://mcp.recraft.ai/mcp',
  ),
  HazirArac(
    'runway',
    'Runway',
    tx('Video üretir; kendi kredini kullanır'),
    0xFF3B3B41,
    tur: 'medya',
    url: 'https://mcp.runwayml.com/mcp',
  ),
  HazirArac(
    'huggingface',
    'Hugging Face',
    tx('Model, veri kümesi ve deneme arar'),
    0xFF946200,
    tur: 'medya',
    url: 'https://huggingface.co/mcp',
  ),
  HazirArac(
    'figma',
    'Figma',
    tx('Tasarımı koda çevirir'),
    0xFFA53D2A,
    tur: 'tasarim',
    url: 'https://mcp.figma.com/mcp',
  ),
  HazirArac(
    'canva',
    'Canva',
    tx('Afiş, sunum ve sosyal medya görseli'),
    0xFF0E7C86,
    tur: 'tasarim',
    url: 'https://mcp.canva.com/mcp',
  ),
  HazirArac(
    'framer',
    'Framer',
    tx('Siteni düzenler ve yayınlar'),
    0xFF1D4ED8,
    tur: 'tasarim',
    url: 'https://mcp.framer.com/mcp',
  ),
  HazirArac(
    'webflow',
    'Webflow',
    tx('Site tasarımı ve içeriği'),
    0xFF2A4BD0,
    tur: 'tasarim',
    url: 'https://mcp.webflow.com/mcp',
  ),
  HazirArac(
    'miro',
    'Miro',
    tx('Tahtalarını okur, şema çizer'),
    0xFF8A6A00,
    tur: 'tasarim',
    url: 'https://mcp.miro.com/',
  ),
  HazirArac(
    'excalidraw',
    'Excalidraw',
    tx('Elle çizilmiş gibi şemalar'),
    0xFF5B54B8,
    tur: 'tasarim',
    url: 'https://mcp.excalidraw.com/mcp',
  ),
  HazirArac(
    'notion',
    'Notion',
    tx('Notlarını ve sayfalarını okur, yazar'),
    0xFF3B3B41,
    tur: 'is',
    url: 'https://mcp.notion.com/mcp',
  ),
  HazirArac(
    'linear',
    'Linear',
    tx('İş listesi ve görevler'),
    0xFF4450B8,
    tur: 'is',
    url: 'https://mcp.linear.app/mcp',
  ),
  HazirArac(
    'todoist',
    'Todoist',
    tx('Yapılacaklar listen'),
    0xFFB3382C,
    tur: 'is',
    url: 'https://ai.todoist.net/mcp',
  ),
  HazirArac(
    'atlassian',
    'Jira',
    tx('Jira işleri ve Confluence sayfaları'),
    0xFF1D57B8,
    tur: 'is',
    url: 'https://mcp.atlassian.com/v1/mcp',
  ),
  HazirArac(
    'clickup',
    'ClickUp',
    tx('Görevler ve belgeler'),
    0xFF6A3FC4,
    tur: 'is',
    url: 'https://mcp.clickup.com/mcp',
  ),
  HazirArac(
    'airtable',
    'Airtable',
    tx('Tablolarını okur, yazar'),
    0xFF1A6E8E,
    tur: 'is',
    url: 'https://mcp.airtable.com/mcp',
  ),
  HazirArac(
    'monday',
    'monday.com',
    tx('Panolar ve görevler'),
    0xFFA82C55,
    tur: 'is',
    url: 'https://mcp.monday.com/mcp',
  ),
  HazirArac(
    'sentry',
    'Sentry',
    tx('Yayındaki uygulamanın çökmeleri'),
    0xFF4B3A78,
    tur: 'uygulama',
    url: 'https://mcp.sentry.dev/mcp',
  ),
  HazirArac(
    'firebase',
    'Crashlytics',
    tx('Android ve iOS çökme raporları'),
    0xFFD9660B,
    tur: 'uygulama',
    harf: 'F',
    komut: const ['npx', '-y', 'firebase-tools@latest', 'mcp'],
  ),
  HazirArac(
    'expo',
    'Expo',
    tx('Expo belgeleri, derleme ve yayın'),
    0xFF27272B,
    tur: 'uygulama',
    url: 'https://mcp.expo.dev/mcp',
  ),
  HazirArac(
    'dart',
    tx('Flutter ve Dart'),
    tx('Çalışan uygulamanın hataları, paket arama'),
    0xFF0B6C9C,
    tur: 'uygulama',
    harf: 'F',
    komut: const ['dart', 'mcp-server', '--force-roots-fallback'],
  ),
  HazirArac(
    'posthog',
    'PostHog',
    tx('Kullanım ölçümü ve deneyler'),
    0xFFB0480E,
    tur: 'uygulama',
    url: 'https://mcp.posthog.com/mcp',
  ),
  HazirArac(
    'mixpanel',
    'Mixpanel',
    tx('Kullanıcılar ne yapıyor, raporlar'),
    0xFF5A3FC0,
    tur: 'uygulama',
    url: 'https://mcp.mixpanel.com/mcp',
  ),
  HazirArac(
    'browserstack',
    'BrowserStack',
    tx('Gerçek telefon ve tarayıcılarda deneme'),
    0xFF2F6B2F,
    tur: 'uygulama',
    url: 'https://mcp.browserstack.com/mcp',
  ),
  HazirArac(
    'grafana',
    'Grafana',
    tx('Sunucu ölçümleri ve kayıtları'),
    0xFFB5530C,
    tur: 'uygulama',
    url: 'https://mcp.grafana.com/mcp',
  ),
  HazirArac(
    'supabase',
    'Supabase',
    tx('Veritabanı ve sunucu tarafı'),
    0xFF1D7A52,
    tur: 'sunucu',
    url: 'https://mcp.supabase.com/mcp',
  ),
  HazirArac(
    'vercel',
    'Vercel',
    tx('Yayınlar ve kayıtları'),
    0xFF27272B,
    tur: 'sunucu',
    url: 'https://mcp.vercel.com',
  ),
  HazirArac(
    'cloudflare',
    'Cloudflare',
    tx('Alan adı, Workers ve depolama'),
    0xFFB55410,
    tur: 'sunucu',
    url: 'https://mcp.cloudflare.com/mcp',
  ),
  HazirArac(
    'netlify',
    'Netlify',
    tx('Siteyi yayınlar ve yönetir'),
    0xFF0F766E,
    tur: 'sunucu',
    url: 'https://netlify-mcp.netlify.app/mcp',
  ),
  HazirArac(
    'neon',
    'Neon',
    tx('Sunucusuz Postgres veritabanı'),
    0xFF11734B,
    tur: 'sunucu',
    url: 'https://mcp.neon.tech/mcp',
  ),
  HazirArac(
    'railway',
    'Railway',
    tx('Uygulama ve veritabanı barındırma'),
    0xFF4A2F73,
    tur: 'sunucu',
    url: 'https://mcp.railway.com/mcp',
  ),
  HazirArac(
    'appwrite',
    'Appwrite',
    tx('Hesap, veritabanı ve dosya deposu'),
    0xFFB02A53,
    tur: 'sunucu',
    url: 'https://mcp.appwrite.io/mcp',
  ),
  HazirArac(
    'planetscale',
    'PlanetScale',
    tx('MySQL ve Postgres veritabanı'),
    0xFF3B3B41,
    tur: 'sunucu',
    url: 'https://mcp.pscale.dev/mcp/planetscale',
  ),
  HazirArac(
    'prisma',
    'Prisma',
    tx('Postgres veritabanı ve şeması'),
    0xFF2D4A6B,
    tur: 'sunucu',
    url: 'https://mcp.prisma.io/mcp',
  ),
  // Türkçede yerel ödeme sistemleri önce
  if (!Dil.ingilizce) ..._yerelOdeme,
  HazirArac(
    'stripe',
    'Stripe',
    tx('Ödemeler ve abonelikler'),
    0xFF5046C8,
    tur: 'odeme',
    url: 'https://mcp.stripe.com',
  ),
  HazirArac(
    'paddle',
    'Paddle',
    tx('Yurt dışına yazılım satışı, vergisiyle birlikte'),
    0xFF3B3B41,
    tur: 'odeme',
    url: 'https://mcp.paddle.com/mcp',
  ),
  HazirArac(
    'revenuecat',
    'RevenueCat',
    tx('Uygulama içi satın alma ve abonelik'),
    0xFFB23A4E,
    tur: 'odeme',
    url: 'https://mcp.revenuecat.ai/mcp',
  ),
  HazirArac(
    'polar',
    'Polar',
    tx('Yazılım ve abonelik satışı'),
    0xFF1F5FA8,
    tur: 'odeme',
    url: 'https://mcp.polar.sh/mcp/polar-mcp',
  ),
  HazirArac(
    'paypal',
    'PayPal',
    tx('Fatura, ödeme ve iade'),
    0xFF1B4C9A,
    tur: 'odeme',
    url: 'https://mcp.paypal.com/mcp',
  ),
  if (Dil.ingilizce) ..._yerelOdeme,
  HazirArac(
    'context7',
    tx('Güncel belgeler'),
    tx('Kütüphanelerin son sürüm belgeleri · Context7'),
    0xFF0F766E,
    tur: 'belge',
    harf: 'C',
    url: 'https://mcp.context7.com/mcp',
  ),
  HazirArac(
    'deepwiki',
    'DeepWiki',
    tx('GitHub depolarını anlatır'),
    0xFF1F5FA8,
    tur: 'belge',
    url: 'https://mcp.deepwiki.com/mcp',
  ),
  HazirArac(
    'mslearn',
    'Microsoft Learn',
    tx('Microsoft ve Azure belgeleri'),
    0xFF0B6BA8,
    tur: 'belge',
    url: 'https://learn.microsoft.com/api/mcp',
  ),
  HazirArac(
    'exa',
    'Exa',
    tx('Web\'de ve kodda arama'),
    0xFF2747C7,
    tur: 'belge',
    url: 'https://mcp.exa.ai/mcp',
  ),
  HazirArac(
    'tavily',
    'Tavily',
    tx('Ajanlar için web araması'),
    0xFF3E6B3A,
    tur: 'belge',
    url: 'https://mcp.tavily.com/mcp/',
  ),
  HazirArac(
    'firecrawl',
    'Firecrawl',
    tx('Sayfaları temiz metne çevirir'),
    0xFFC2410C,
    tur: 'belge',
    url: 'https://mcp.firecrawl.dev/mcp',
  ),
];

/// Ajanlara ekli bir araç.
class EkliArac {
  EkliArac(Map m)
    : ad = m['ad'] as String,
      imza = m['imza'] as String?,
      url = m['url'] as String?,
      komut = ((m['komut'] as List?) ?? const []).cast<String>(),
      ajanlar = {
        for (final e in ((m['ajanlar'] as Map?) ?? const {}).entries)
          e.key as String: (e.value as Map)['acik'] == false
              ? 'kapali'
              : e.value['durum'] as String,
      };
  final String ad;

  /// Aynı adı taşıyan başka araçtan ayıran kimlik (köprü verir).
  final String? imza;
  final String? url;
  final List<String> komut;

  /// Ajan → 'hazir', 'giris' (hesap istiyor), 'hata', 'bilinmiyor', 'kapali'
  /// (ajanın ayarında kapatılmış).
  final Map<String, String> ajanlar;
}

/// Süren ya da hatayla biten ekleme.
class AracIsi {
  AracIsi(Map m)
    : ad = m['ad'] as String,
      kimlik = m['kimlik'] as String?,
      hazir = m['hazir'] == true,
      imza = m['imza'] as String?,
      yerel = m['yerel'] == true,
      durum = m['durum'] as String,
      ajan = m['ajan'] as String?,
      url = m['url'] as String?,
      kapi = (m['kapi'] as num?)?.toInt(),
      yol = m['yol'] as String?,
      adim = (m['adim'] as num?)?.toInt() ?? 0,
      toplam = (m['toplam'] as num?)?.toInt() ?? 0,
      hata = m['hata'] as String?,
      olmayan = [...?(m['olmayan'] as List?)?.cast<String>()];
  final String ad;
  final String? kimlik;

  /// Seçilmişti ama eklenemedi.
  final List<String> olmayan;

  /// Mağazadaki araç (değilse kullanıcının kendi eklediği).
  final bool hazir;

  /// Eklenen aracın kimliği ([EkliArac.imza]); köprüden ilk olay gelene dek null.
  final String? imza;

  /// Köprünün hemen reddettiği ekleme: onun listesinde yoktur, liste yenilenince
  /// nedeni ekrandan silinmez.
  final bool yerel;

  /// 'ekleniyor', 'sirada' (başka aracın girişi açık), 'giris', 'hazir', 'hata',
  /// 'vazgecildi'
  final String durum;
  final String? ajan;
  final String? url;
  final int? kapi;
  final String? yol;
  final int adim; // kaçıncı ajanın girişi
  final int toplam;
  final String? hata;
  bool get suruyor => const {'ekleniyor', 'sirada', 'giris'}.contains(durum);
}

/// "Araçlar" sayfasının durumu: ekli araçlar, süren eklemeler ve hesap girişi.
class AracMagazasi extends ChangeNotifier {
  AracMagazasi(
    this.c, {
    @visibleForTesting this.tarayici = _tarayiciyiAc,
    @visibleForTesting DonusDinleyici? dinleyici,
  }) : _dinleyici = dinleyici ?? DonusDinleyici() {
    _bagliydi = _bagli;
    _abone = c.olaylar.listen(_olay);
    c.addListener(_baglanti);
  }

  final Calisma c;
  final Future<void> Function(Uri adres) tarayici;
  final DonusDinleyici _dinleyici;
  late final StreamSubscription<Map<String, dynamic>> _abone;

  /// Girişini bu sayfanın yürüttüğü işler: buradan başlatılan ya da giriş
  /// sayfası buradan (yeniden) açılan.
  /// Araç → işin kimliği: başka cihazın aynı adla başlattığı iş bizim sayılmaz.
  final _benim = <String, String?>{};
  bool _bizim(AracIsi i) =>
      _benim.containsKey(i.ad) && _benim[i.ad] == i.kimlik;
  final _kimlik = 'arac-${DateTime.now().microsecondsSinceEpoch}';

  List<EkliArac>? araclar;
  List<String> ajanlar = const [];
  final isler = <String, AracIsi>{};
  String? hata;

  /// Araç hazır olunca çağrılır (ad).
  void Function(String ad, {required bool hazir})? hazirOldu;

  /// Aynı adlı başka araç eklenirken gelen ekleme köprüde reddedildi (neden).
  void Function(String hata)? eklenemedi;

  /// Tarayıcıdan dönülemediyse adres elle yapıştırılabilsin: giriş bir süre
  /// bitmeyince true.
  bool yapistirilabilir = false;
  Timer? _bekleme;

  /// Tarayıcıda açık olan giriş (araç ve adresi). Aynı anda bir tane: ötekiler
  /// sırasını bekler.
  ({String ad, String url})? _acik;
  Future<bool>? _dinleme;
  bool _dinlenemedi = false;
  int _acis = 0;
  late bool _bagliydi;
  bool get _bagli => c.baglanti == BaglantiDurumu.bagli;
  int _sorgu = 0;
  bool _bitti = false;

  static Future<void> _tarayiciyiAc(Uri adres) async {
    // Android'de uygulamanın içindeki tarayıcı sekmesi: giriş bitince kapanır,
    // Atölye arka planda durdurulmaz. Sekmesi bozuk tarayıcıda (Huawei)
    // tarayıcının kendisi açılır.
    if (Tarayici.secilebilir &&
        await supportsLaunchMode(LaunchMode.inAppBrowserView) &&
        await Tarayici.sekmeOlur()) {
      await launchUrl(adres, mode: LaunchMode.inAppBrowserView);
    } else {
      await Tarayici.ac(adres);
    }
  }

  @override
  void dispose() {
    _bitti = true;
    _bekleme?.cancel();
    unawaited(_abone.cancel());
    c.removeListener(_baglanti);
    unawaited(_dinleyici.kapat());
    super.dispose();
  }

  void _bildir() {
    if (!_bitti) notifyListeners();
  }

  /// Hat yenilendi: arada kaçan olaylar yerine son durum köprüden alınır.
  void _baglanti() {
    final b = _bagli;
    if (b && !_bagliydi) unawaited(yukle());
    _bagliydi = b;
  }

  /// Listeyi alır; ardından adresli araçların hesabı açık mı diye bakılır.
  Future<void> yukle() async {
    final no = ++_sorgu;
    for (final denetle in [false, true]) {
      try {
        final r = await c.istemci.iste('arac_liste', {'denetle': denetle});
        if (_bitti || no != _sorgu) return;
        final onceki = {
          for (final a in araclar ?? <EkliArac>[]) (a.ad, a.imza): a,
        };
        araclar = [for (final x in r['araclar'] as List) EkliArac(x as Map)];
        if (!denetle) {
          // Bilinen durum, denetim bitene kadar "denetleniyor"a dönmesin.
          for (final a in araclar!) {
            a.ajanlar.updateAll(
              (ajan, d) => d == 'bilinmiyor'
                  ? onceki[(a.ad, a.imza)]?.ajanlar[ajan] ?? d
                  : d,
            );
          }
        }
        ajanlar = (r['ajanlar'] as List).cast<String>();
        hata = r['hata'] as String?;
        isler
          ..removeWhere((_, i) => !i.yerel)
          ..addEntries([
            for (final x in r['isler'] as List)
              MapEntry((x as Map)['ad'] as String, AracIsi(x)),
          ]);
        // Hat kopukken biten işler
        _benim.removeWhere((ad, k) => isler[ad]?.kimlik != k);
        _girisleriYurut();
      } catch (e) {
        if (_bitti || no != _sorgu) return;
        hata = '$e';
      }
      _bildir();
    }
  }

  void _olay(Map<String, dynamic> e) {
    if (e['ev'] != 'magaza') return;
    final i = AracIsi(e);
    if (i.kimlik == _kimlik) _benim[i.ad] = _kimlik;
    switch (i.durum) {
      case 'hazir' || 'vazgecildi':
        isler.remove(i.ad);
      default:
        isler[i.ad] = i;
    }
    if (!i.suruyor) {
      final bizim = _bizim(i);
      if (bizim) _benim.remove(i.ad);
      if (bizim && i.durum == 'hazir') {
        hazirOldu?.call(i.ad, hazir: i.hazir);
      }
      unawaited(yukle());
    }
    _girisleriYurut();
    _bildir();
  }

  /// Açık giriş bittiyse kapatır, sıradakini açar.
  void _girisleriYurut() {
    if (_bitti) return;
    final a = _acik;
    final simdiki = a == null ? null : isler[a.ad];
    // Bu aracın girişi sürüyorsa beklenir; aynı aracın öteki ajana geçişi
    // yeni bir adrestir.
    if (simdiki?.durum == 'giris' && simdiki!.url == a!.url) return;
    final sirada =
        simdiki != null && simdiki.durum == 'giris' && _bizim(simdiki)
        ? simdiki
        : isler.values
              .where((i) => i.durum == 'giris' && _bizim(i))
              .firstOrNull;
    if (sirada != null) {
      unawaited(girisiAc(sirada.ad));
    } else if (a != null) {
      _girisBitti();
    }
  }

  void _girisBitti() {
    _bekleme?.cancel();
    yapistirilabilir = false;
    if (_acik == null) return;
    _acik = null;
    unawaited(_dinleyici.kapat());
    unawaited(Bildirim.oneGetir());
  }

  /// Giriş sayfasını açar (kapatıldıysa yeniden) ve dönüşü bekler.
  Future<void> girisiAc(String ad) async {
    final i = isler[ad];
    final adres = Uri.tryParse(i?.url ?? '');
    if (_bitti ||
        i == null ||
        i.kapi == null ||
        adres == null ||
        !(adres.isScheme('https') || adres.isScheme('http'))) {
      return;
    }
    _benim[ad] = i.kimlik;
    final ayni = _acik?.url == i.url;
    final ikinci = _acik != null && !ayni;
    _acik = (ad: ad, url: i.url!);
    final no = ++_acis;
    yapistirilabilir = false;
    _bekleme?.cancel();
    _bekleme = Timer(const Duration(seconds: 25), () {
      yapistirilabilir = true;
      _bildir();
    });
    // Aynı giriş yeniden açılıyorsa kapısı zaten dinleniyor; dinlenemediyse
    // (kapı o an doluydu) yeniden denenir.
    if (!ayni || _dinlenemedi) {
      _dinlenemedi = false;
      _dinleme = _dinleyici.ac(
        i.kapi!,
        i.yol ?? '/',
        (donus) => donusVer(ad, donus),
        sayfa: tx('Tamam. Atölye\'ye dönebilirsin.'),
      );
    }
    final dinleniyor = await _dinleme ?? false;
    if (_bitti || _acik == null || no != _acis) return;
    _dinlenemedi = !dinleniyor;
    // Öteki ajanın girişi: önceki sekme kapanır, yenisi açılır.
    if (ikinci) await Bildirim.oneGetir();
    await tarayici(adres);
  }

  Future<void> donusVer(String ad, String adres) =>
      c.istemci.iste('arac_donus', {'ad': ad, 'adres': adres.trim()});

  Future<void> ekle(
    String ad, {
    String? url,
    List<String>? komut,
    String? belge,
    bool hazir = false,
    List<String>? ajanlar,
    Map<String, String> ortam = const {},
    Map<String, String> basliklar = const {},
    String imza = '',
    bool tasi = false,
  }) async {
    AracIsi is_(String durum, [String? hata]) => AracIsi({
      'ad': ad,
      'hazir': hazir,
      // Köprü kabul edene dek kurulu kayıtlardan yalnız [imza]nınkine sayılır.
      'imza': imza,
      'durum': durum,
      'kimlik': _kimlik,
      'hata': hata,
      'yerel': hata != null,
      // Köprüye ulaşılamadı: "Yeniden dene" düğmesi kalsın.
      'olmayan': hata == null ? null : ajanlar,
    });
    // Bu adla süren iş varsa ekranda kalır: köprü yenisini reddedebilir.
    final yerel = isler[ad]?.suruyor ?? false ? null : is_('ekleniyor');
    if (yerel != null) {
      _benim[ad] = _kimlik;
      isler[ad] = yerel;
      _bildir();
    }
    try {
      await c.istemci.iste('arac_ekle', {
        'ad': ad,
        'kimlik': _kimlik,
        'url': ?url,
        'komut': ?komut,
        'belge': ?belge,
        'hazir': hazir,
        'ajanlar': ?ajanlar,
        if (ortam.isNotEmpty) 'ortam': ortam,
        if (basliklar.isNotEmpty) 'basliklar': basliklar,
        // Ekli olduğu ajandaki anahtarları köprü taşır; değerleri buraya gelmez.
        if (tasi) 'tasi': true,
      });
    } catch (e) {
      if (_bitti) return;
      if (isler[ad] case final i? when i.suruyor && i != yerel) {
        eklenemedi?.call('$e');
        return;
      }
      _benim.remove(ad);
      isler[ad] = is_('hata', '$e');
      _bildir();
    }
  }

  /// Bu adın boş olduğu ajanlar (başka bir araç aynı adı taşıyor olabilir).
  List<String> eksikAjanlar(EkliArac a) => [
    for (final x in ajanlar)
      if (!(araclar ?? const []).any(
        (b) => b.ad == a.ad && b.ajanlar.containsKey(x),
      ))
        x,
  ];

  /// Ekli aracı [ajanlar]a ekler; hesap isteyenlerde girişi yürütür (ajanda
  /// zaten ekliyse yalnız giriş). [hazir]: mağazadaki araçsa o.
  Future<void> tamamla(EkliArac a, Iterable<String> ajanlar, HazirArac? hazir) {
    final belge = hazir?.belge; // komutunu köprü kurar: yeri değişmiş olabilir
    return ekle(
      a.ad,
      ajanlar: [...ajanlar],
      url: a.url,
      komut: a.url == null && belge == null ? a.komut : null,
      belge: belge,
      hazir: hazir != null,
      imza: a.imza ?? '',
      tasi: belge == null,
    );
  }

  Future<void> vazgec(String ad) async {
    await c.istemci.iste('arac_vazgec', {'ad': ad});
    if (_bitti) return;
    _benim.remove(ad);
    isler.remove(ad);
    _girisleriYurut();
    _bildir();
    await yukle();
  }

  /// [a]yı bulunduğu ajanlardan kaldırır.
  Future<void> sil(EkliArac a) async {
    try {
      await c.istemci.iste('arac_sil', {
        'ad': a.ad,
        'imza': ?a.imza,
        'ajanlar': [...a.ajanlar.keys],
      });
      final i = isler[a.ad];
      if (i != null && i.yerel && i.imza == a.imza) isler.remove(a.ad);
    } finally {
      await yukle(); // başka cihazdan değiştiyse yeni hâli görünür
    }
  }
}
