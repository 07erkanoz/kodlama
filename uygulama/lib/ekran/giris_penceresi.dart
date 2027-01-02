import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/gemini_anahtari.dart';
import '../arayuz/ortak.dart';
import '../arayuz/tarayici_secenekleri.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/kurulum.dart';
import '../model/terminal_oturumu.dart';
import '../servis/tarayici.dart';
import '../servis/termux.dart';
import 'kurulum_paneli.dart' show kopruEskiYazisi;
import 'opencode_giris.dart';
import 'terminal_sayfasi.dart';

/// Ajanın hesabına giriş: Termux açılmaz. Köprü CLI'ın giriş komutunu çalıştırır;
/// adres (ve Codex'te cihaz kodu) burada gösterilir, hesap girişi tarayıcıda
/// yapılır. Atölye hiçbir kimlik bilgisi görmez ya da saklamaz.
///
/// Köprü eskiyse (`giris` yeteneği yok) eski yola düşer: Termux'ta giriş açılır.
Future<void> girisPenceresi(
  BuildContext context,
  Calisma c,
  String ajan, {
  String? sunucu,
}) async {
  if (ajan == 'gemini') {
    await geminiAnahtariGir(context, c); // hesap yok, anahtar var
    return;
  }
  if (ajan == 'opencode') {
    // Köprünün makinesinde OpenCode'un giriş API'si: bağlantı ve kod burada.
    // SSH'li sunucuda ya da eski köprüde terminal açılır.
    if (sunucu == null && c.yetenek('opencode_giris')) {
      await opencodeGirisi(context, c);
    } else {
      await _opencodeGirisi(context, c, sunucu);
    }
    return;
  }
  if (sunucu == null && !c.yetenek('giris')) {
    final mesaj = ScaffoldMessenger.of(context);
    if (!c.termuxKoprusu) {
      mesaj.showSnackBar(SnackBar(content: Text(kopruEskiYazisi)));
      return;
    }
    bool acildi;
    try {
      acildi = await Termux.girisAc(ajan);
    } catch (_) {
      acildi = false;
    }
    mesaj.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 7),
        content: Text(
          acildi
              ? tx(
                  'Köprü eski; giriş Termux\'ta açılıyor. Önce Ayarlar → Köprü → "Köprüyü güncelle" ile uygulama içinde girebilirsin.',
                )
              : tx(
                  'Köprü eski; giriş komutu kopyalandı: Termux\'ta uzun bas → Paste → Enter.',
                ),
        ),
      ),
    );
    return;
  }
  final gezgin = Navigator.of(context, rootNavigator: true);
  if (GirisDurumu.pencerede) return;
  GirisDurumu.pencerede = true;
  // Yarım kalan giriş sürüyorsa ona dönülür: yenisi başlasa eldeki kod
  // geçersiz kalırdı.
  final g = c.giris;
  final devam =
      await c.girisiYokla() != GirisYoklama.yok &&
      g.ajan == ajan &&
      g.sunucu == sunucu;
  if (!devam) await c.girisBaslat(ajan, sunucu: sunucu);
  await _pencereyiAc(gezgin, c, devam: devam);
}

/// Kurulum ekranlarında ajanın hesabı bağlı mı. OpenCode'un ücretsiz modelleri
/// girişsiz çalışır, ama isteyen kendi hesabını bağlar: bağlayana kadar düğme
/// durur.
bool ajanGirisli(String ad, Map<String, dynamic>? a) =>
    a?[ad == 'opencode' ? 'saglayici' : 'giris'] == true;

/// O satırın alt yazısı.
String ajanGirisYazisi(String ad, Map<String, dynamic>? a) => ajanGirisli(ad, a)
    ? tx('Giriş yapıldı')
    : ad == 'opencode'
    ? tx('Ücretsiz modelleri girişsiz çalışır')
    : tx('Kuruldu');

/// Süren girişin penceresi; [devam]: tarayıcı daha önce açılmıştı.
Future<void> _pencereyiAc(
  NavigatorState gezgin,
  Calisma c, {
  bool devam = false,
}) async {
  final g = c.giris;
  GirisDurumu.pencerede = true;
  // Başlarken Ayarlar'dan çıkıldıysa oranın bağlantısı kapanmıştır.
  if (!gezgin.mounted || c.bitti) {
    GirisDurumu.pencerede = false;
    return;
  }
  final ajan = g.ajan!;
  final sunucu = g.sunucu;
  try {
    await showDialog<void>(
      context: gezgin.context,
      barrierDismissible: false,
      builder: (context) =>
          _GirisPenceresi(calisma: c, ajan: ajan, sunucu: sunucu, devam: devam),
    );
  } finally {
    GirisDurumu.pencerede = false;
  }
}

/// Giriş sürerken tarayıcıya gidilir; o arada Android uygulamayı kapatmış ya da
/// pencere kapanmış olabilir. Dönünce pencere kendiliğinden yeniden açılır ki
/// kodu girecek yer olsun.
class GirisYoneticisi with WidgetsBindingObserver {
  GirisYoneticisi(
    this.c,
    this.gezgin, {
    @visibleForTesting Calisma Function(String makine)? baglan,
  }) : _baglan = baglan ?? c.ayriHedef {
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_bak);
    c.giris.addListener(_bak);
  }

  final Calisma c;
  final GlobalKey<NavigatorState> gezgin;

  final Calisma Function(String makine) _baglan;

  /// Giriş başka bir makinenin ayarlarından başlatıldıysa oraya bağlantı.
  Calisma? _yan;

  /// Uygulama açıldı ya da öne geldi: süren giriş varsa penceresi açılır.
  /// Kullanıcı pencereyi bırakıp başka sayfaya gittiyse önüne çıkmaz.
  bool _acilsin = true;

  void birak() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_bak);
    c.giris.removeListener(_bak);
    _yaniBirak();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!GirisDurumu.pencerede) _acilsin = true;
    unawaited((_yan ?? c).girisiYokla());
    _bak();
  }

  void _yaniBirak() {
    final y = _yan;
    _yan = null;
    if (y == null) return;
    y.giris.removeListener(_bak);
    // Penceresi kapanma hareketini bitirsin.
    Timer(const Duration(seconds: 1), y.dispose);
  }

  void _bak() {
    if (GirisDurumu.pencerede) return;
    final makine = c.ayarlar.surenGiris?['makine'];
    if (_yan != null && makine != _yan!.etkinMakine) _yaniBirak();
    if (makine is! String || !_acilsin) return;
    if (makine != c.etkinMakine && _yan == null) {
      if (!c.basladi || !c.makineListesi.any((m) => m.$1 == makine)) return;
      _yan = _baglan(makine)..giris.addListener(_bak);
      return; // bağlanınca sorar, sürüyorsa buraya yine gelinir
    }
    final y = _yan ?? c;
    if (!_guncel(y)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final n = gezgin.currentState;
      if (n == null || GirisDurumu.pencerede || !_guncel(y)) return;
      _acilsin = false;
      await _pencereyiAc(n, y, devam: true);
      _bak(); // bittiyse ayrı bağlantı kapanır
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// [y]deki giriş, beklenen giriş mi ve sürüyor mu.
  bool _guncel(Calisma y) {
    final k = c.ayarlar.surenGiris;
    return k != null &&
        k['kimlik'] == y.giris.kimlik &&
        k['makine'] == y.etkinMakine &&
        y.giris.calisiyor &&
        y.giris.url != null;
  }
}

class _GirisPenceresi extends StatefulWidget {
  const _GirisPenceresi({
    required this.calisma,
    required this.ajan,
    this.sunucu,
    this.devam = false,
  });
  final Calisma calisma;
  final String ajan;

  /// Yarım kalan girişe dönüldü: tarayıcı kendiliğinden yeniden açılmaz.
  final bool devam;

  /// Giriş bu sunucuda yapılıyor (null: bu cihaz).
  final String? sunucu;

  @override
  State<_GirisPenceresi> createState() => _GirisPenceresiState();
}

class _GirisPenceresiState extends State<_GirisPenceresi> {
  final _kod = TextEditingController();
  late bool _acildi = widget.devam;
  bool _kapaniyor = false;
  bool _kodGitti = false; // kod gönderildi, doğrulama bekleniyor
  String? _kodHatasi; // gönderilemedi; kod kutuda durur

  Calisma get c => widget.calisma;

  @override
  void initState() {
    super.initState();
    c.giris.addListener(_degisti);
    _degisti();
  }

  @override
  void dispose() {
    c.giris.removeListener(_degisti);
    _kod.dispose();
    super.dispose();
  }

  void _degisti() {
    final g = c.giris;
    // Başarılıysa kısa bir "tamam" gösterip kapat.
    if (g.basarili == true && !_kapaniyor) {
      _kapaniyor = true;
      Future<void>.delayed(const Duration(milliseconds: 1400), () {
        if (mounted) girisPenceresiniKapat(context);
      });
    }
    // Adres (Codex'te kod da) gelince tarayıcıyı bir kez kendiliğinden aç;
    // yalnız telefonda (masaüstünde istenmeyen pencere açmasın).
    final hazir =
        g.url != null &&
        (widget.ajan == 'claude' ||
            widget.ajan == 'claude_jeton' ||
            g.kod != null);
    if (hazir && !_acildi && Termux.destekleniyor) {
      _acildi = true;
      if (g.kod != null) Clipboard.setData(ClipboardData(text: g.kod!));
      final kimlik = g.kimlik;
      Future<void>.delayed(const Duration(milliseconds: 900), () {
        if (mounted && g.calisiyor && g.kimlik == kimlik) _tarayiciAc();
      });
    }
    if (mounted) setState(() {});
  }

  Future<void> _tarayiciAc() async {
    final adres = Uri.tryParse(c.giris.url ?? '');
    if (adres == null || adres.scheme != 'https') return;
    await Tarayici.ac(adres);
  }

  Future<void> _iptalEt() async {
    await c.girisIptalEt();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final g = c.giris;
    final ad = girisAdi(widget.ajan);
    final bitti = !g.calisiyor && g.basarili != null;

    Widget icerik;
    if (g.basarili == true) {
      icerik = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle, size: 48, color: Color(0xFF22C55E)),
          const SizedBox(height: 12),
          Text(
            widget.ajan == 'claude_jeton'
                ? tx('Sunucular için Claude anahtarı alındı.')
                : tx('{ad} hesabına giriş yapıldı.', {'ad': ad}),
            style: t.textTheme.titleSmall,
          ),
        ],
      );
    } else if (bitti) {
      icerik = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.error_outline, size: 40, color: r.error),
          const SizedBox(height: 12),
          Text(
            g.hata ?? tx('Giriş tamamlanamadı.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: r.onSurfaceVariant),
          ),
        ],
      );
    } else if (g.url == null) {
      icerik = Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 14),
          Expanded(child: Text(tx('Giriş başlatılıyor…'))),
        ],
      );
    } else {
      icerik = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(switch (widget.ajan) {
            'codex' => tx('1. Tarayıcıda ChatGPT hesabınla giriş yap.'),
            'gh' => tx('1. Tarayıcıda GitHub hesabınla giriş yap.'),
            'agy' => tx(
              '1. Tarayıcıda Google hesabınla giriş yap; verilen kodu kopyala.',
            ),
            _ => tx('1. Tarayıcıda Claude hesabınla giriş yap ve izin ver.'),
          }, style: t.textTheme.bodyMedium),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _tarayiciAc,
            icon: const Icon(Icons.open_in_browser, size: 18),
            label: Text(tx('Tarayıcıda aç')),
          ),
          if (Uri.tryParse(g.url!) case final adres?)
            TarayiciSecenekleri(adres: adres, kodGerek: g.kod == null),
          if (g.kod != null) ...[
            const SizedBox(height: 18),
            Text(
              widget.ajan == 'gh'
                  ? tx('2. GitHub bu kodu isteyecek:')
                  : tx('2. İstenirse bu kodu gir:'),
              style: t.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: r.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SelectableText(
                        g.kod!,
                        style: monospace.copyWith(
                          fontSize: 26,
                          letterSpacing: 2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tx('Kopyala'),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: g.kod!)),
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.ajan == 'gh'
                  ? tx('Kod panoya da kopyalandı.')
                  : tx('Kod panoya da kopyalandı; 15 dakika geçerli.'),
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
          ],
          // Claude, Claude sunucu anahtarı ve Antigravity tarayıcıda bir kod
          // gösterir; köprü kod istediğini bildirirse başka girişlerde de.
          if (widget.ajan == 'claude' ||
              widget.ajan == 'claude_jeton' ||
              widget.ajan == 'agy' ||
              g.kodIste) ...[
            const SizedBox(height: 18),
            Text(
              tx('2. Sayfa bir kod gösterirse buraya yapıştır:'),
              style: t.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _kod,
              enabled: !_kodGitti,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                hintText: tx('Kod'),
                errorText: _kodHatasi,
                errorMaxLines: 4,
              ),
              onSubmitted: (_) => _kodGonder(),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder(
              valueListenable: _kod,
              builder: (context, v, _) => v.text.trim().isEmpty
                  ? FilledButton.icon(
                      onPressed: _kodGitti ? null : _yapistir,
                      icon: const Icon(Icons.content_paste_rounded, size: 18),
                      label: Text(tx('Yapıştır ve gönder')),
                    )
                  : FilledButton(
                      onPressed: _kodGitti ? null : _kodGonder,
                      child: Text(tx('Gönder')),
                    ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _kodGitti
                      ? tx('Kod gönderildi, doğrulanıyor…')
                      : tx('Giriş tamamlanınca burası kendiliğinden kapanır.'),
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    return AlertDialog(
      title: Text(
        widget.sunucu == null
            ? tx('{ad} girişi · {yer}', {'ad': ad, 'yer': c.kopruEtiketi})
            : tx('{ad} girişi · {yer}', {'ad': ad, 'yer': widget.sunucu}),
      ),
      // Başlık da kayar: büyük yazıda ve klavye açıkken kod kutusuna yer kalır.
      scrollable: true,
      content: SizedBox(width: 420, child: icerik),
      actions: [
        if (bitti && g.basarili != true)
          TextButton(onPressed: _bastan, child: Text(tx('Yeniden dene'))),
        if (!bitti && g.url != null)
          TextButton(onPressed: _bastan, child: Text(tx('Baştan başla'))),
        if (g.basarili != true)
          TextButton(
            onPressed: bitti ? () => Navigator.of(context).pop() : _iptalEt,
            child: Text(bitti ? tx('Kapat') : tx('İptal')),
          ),
      ],
    );
  }

  Future<void> _bastan() async {
    _kod.clear();
    _acildi = _kapaniyor = _kodGitti = false;
    _kodHatasi = null;
    await c.girisBaslat(widget.ajan, sunucu: widget.sunucu);
  }

  /// Panodaki koda benziyorsa hemen gönderilir; değilse kutuda gösterilir.
  Future<void> _yapistir() async {
    final kimlik = c.giris.kimlik;
    final p = await Clipboard.getData(Clipboard.kTextPlain);
    final metin = p?.text?.trim() ?? '';
    if (!mounted || _kodGitti || c.giris.kimlik != kimlik) return;
    if (metin.length < 10 ||
        metin.contains(RegExp(r'\s')) ||
        metin.startsWith('http')) {
      setState(
        () => _kodHatasi = tx(
          'Panoda kod yok. Tarayıcıdaki sayfada "Kodu kopyala"ya bas.',
        ),
      );
      return;
    }
    _kod.text = metin;
    await _kodGonder();
  }

  Future<void> _kodGonder() async {
    final kod = _kod.text.trim();
    if (kod.isEmpty || _kodGitti) return;
    setState(() {
      _kodGitti = true;
      _kodHatasi = null;
    });
    final kimlik = c.giris.kimlik;
    final hata = await c.girisKodGonder(kod);
    if (!mounted || c.giris.kimlik != kimlik) return; // baştan başlandı
    setState(() {
      if (hata == null) {
        _kod.clear();
      } else {
        _kodGitti = false;
        _kodHatasi = hata;
      }
    });
  }
}

/// Terminali açar; açılamazsa (köprü yok, terminal desteklenmiyor) nedeni
/// gösterilir ve false döner.
Future<bool> _terminaliAc(
  TerminalOturumu t,
  ScaffoldMessengerState mesaj,
) async {
  String? hata;
  try {
    await t.baslat();
    hata = t.hata;
  } catch (e) {
    hata = '$e';
  }
  if (hata == null) return true;
  mesaj.showSnackBar(
    SnackBar(content: Text(tx('Terminal açılamadı: {e}', {'e': hata}))),
  );
  return false;
}

/// OpenCode'un girişi sağlayıcı başınadır (OpenCode Zen, OpenRouter, GitHub
/// Copilot, kendi API anahtarın…) ve etkileşimli bir seçiciyle yapılır: köprü
/// onu sürmez, makinede bir terminal açılır ve `opencode auth login` hazır
/// yazılır. Anahtar uygulamaya değil, OpenCode'un kendi dosyasına gider.
Future<void> _opencodeGirisi(
  BuildContext context,
  Calisma c,
  String? sunucu,
) async {
  final mesaj = ScaffoldMessenger.of(context);
  final t = sunucu != null ? c.sunucuTerminali(sunucu) : c.terminal('');
  if (!await _terminaliAc(t, mesaj)) return;
  t.yaz('opencode auth login\r');
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => TerminalSayfasi(
        calisma: c,
        cwd: t.cwd,
        oturum: t,
        baslik: sunucu == null
            ? tx('OpenCode girişi')
            : tx('OpenCode girişi · {yer}', {'yer': sunucu}),
        ipucu: tx(
          'Oklarla sağlayıcını seç, Enter\'a bas; istenen anahtarı yapıştır ya da tarayıcı girişini tamamla. Bitince geri dön.',
        ),
      ),
    ),
  );
  await c.yenile();
}

/// Termux dışında (masaüstü ya da bağlı olunan başka makinenin köprüsü)
/// OpenCode'u kurar: köprünün makinesinde terminal açılır, resmi kurulum
/// komutu hazır yazılır; kullanıcı inceleyip Enter'a basar. Köprü kurulanı
/// yeniden başlamadan görür (~/.opencode/bin).
Future<void> opencodeKur(BuildContext context, Calisma c) async {
  final mesaj = ScaffoldMessenger.of(context);
  final t = c.terminal('');
  if (!await _terminaliAc(t, mesaj)) return;
  t.yaz('curl -fsSL https://opencode.ai/install | bash');
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => TerminalSayfasi(
        calisma: c,
        cwd: t.cwd,
        oturum: t,
        baslik: tx('OpenCode kurulumu · {yer}', {'yer': c.kopruEtiketi}),
        ipucu: tx(
          'OpenCode\'un resmi kurulum komutu hazır: Enter\'a bas. Bitince geri dön; OpenCode ajan listesinde görünür.',
        ),
      ),
    ),
  );
  await c.yenile();
}
