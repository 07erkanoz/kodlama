import 'dart:async';

import 'package:flutter/material.dart';

import '../servis/tarayici.dart';
import '../arayuz/tarayici_secenekleri.dart';
import '../arayuz/ayar_parcalari.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/kilit.dart';
import '../servis/tailnet.dart';

/// Tailscale'deki bir makineyi köprü olarak ekler: listeden dokunulur. Listeyi
/// bağlı bir köprü ya da bu cihazın köprüsünün kendi Tailscale'i verir; yeni
/// telefonda bir kez tarayıcıdan girilir. Ad yazmak yalnız yedek yoldur.
class TailscaleEklePenceresi extends StatefulWidget {
  const TailscaleEklePenceresi({
    super.key,
    required this.calisma,
    this.yalnizGiris = false,
  });
  final Calisma calisma;

  /// Makine eklenmez: giriş hemen başlar, girilince pencere `true` ile kapanır.
  final bool yalnizGiris;

  @override
  State<TailscaleEklePenceresi> createState() => _TailscaleEklePenceresiState();
}

class _TailscaleEklePenceresiState extends State<TailscaleEklePenceresi> {
  List<Map<String, dynamic>>? _liste;
  TailnetDurumu? _durum;
  bool _listeSoruldu = false;

  /// Bu cihazın köprüsünün Tailscale'i ([Calisma.tsIc]); yoksa null.
  Map<String, dynamic>? _ic;
  Timer? _izle;
  String? _acilan; // tarayıcıda açılmış giriş adresi
  bool _elleYaz = false;
  bool _mesgul = false;
  bool _vazgecti = false;
  String? _hata;
  final _elle = TextEditingController();
  late final AppLifecycleListener _donus;

  @override
  void initState() {
    super.initState();
    // Tailscale'i açıp dönünce durum tazelenir.
    _donus = AppLifecycleListener(onResume: _yukle);
    _elle.addListener(() => setState(() => _hata = null));
    _yukle();
  }

  @override
  void dispose() {
    _izle?.cancel();
    _donus.dispose();
    _elle.dispose();
    super.dispose();
  }

  Future<TailnetDurumu>? _durumBekleyen;

  Future<void> _yukle() async {
    if (widget.yalnizGiris) return _yalnizGir();
    final bekleyen = _durumBekleyen = Tailnet.durum();
    unawaited(
      bekleyen.then((d) {
        if (mounted && _durumBekleyen == bekleyen) setState(() => _durum = d);
      }),
    );
    List<Map<String, dynamic>>? liste;
    try {
      liste = await widget.calisma.tailscaleMakineleri();
    } catch (_) {} // listeyi verebilecek makine yok
    var ic = await widget.calisma.tsIc();
    // Listeyi başka bir makine vermiş olabilir; bağlanmak için bu cihazın da
    // ağda olması gerekir: ya kendi Tailscale'i ya köprününki.
    if (ic != null && ic['bagli'] != true) {
      final cihaz = await bekleyen;
      if (cihaz.ad != null || cihaz.ip != null) {
        if (liste != null) ic = null;
      } else {
        liste = null;
      }
    }
    if (!mounted) return;
    setState(() {
      _liste = liste;
      _listeSoruldu = true;
      _ic = ic;
    });
    // Girilmiş ama liste daha gelmemişse de sorulur.
    if (ic?['suruyor'] == true || ic?['bagli'] == true && liste == null) {
      _girisiIzle();
    }
  }

  Future<void> _yalnizGir() async {
    final ic = await widget.calisma.tsIc();
    if (!mounted) return;
    if (ic?['bagli'] == true) return _girildi();
    final ilk = !_listeSoruldu;
    setState(() {
      _listeSoruldu = true;
      _ic = ic;
    });
    if (ic == null) return;
    if (ic['suruyor'] == true) {
      if (_izle?.isActive != true) _girisiIzle();
    } else if (ilk) {
      await _gir();
    }
  }

  void _girildi() {
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _gir() async {
    setState(() => _ic = {...?_ic, 'suruyor': true, 'hata': null});
    _acilan = null;
    final ic = await widget.calisma.tsIc('gir');
    if (!mounted) return;
    setState(() => _ic = ic ?? _ic);
    _girisiIzle();
  }

  /// Yanlış hesapla girildiyse: çıkar, tarayıcıda yeniden giriş açılır.
  Future<void> _hesapDegistir() async {
    setState(() {
      _liste = null;
      _ic = {...?_ic, 'bagli': false, 'suruyor': true};
      _hata = null;
    });
    try {
      await widget.calisma.tsIc('cik');
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
      return _yukle();
    }
    if (mounted) await _gir();
  }

  /// Kurulum ve giriş köprüde sürer; adres gelince tarayıcı açılır, girilince
  /// liste kendiliğinden gelir. Uygulama kapanıp açılsa da kaldığı yerden.
  void _girisiIzle() {
    _izle?.cancel();
    var soruluyor = false;
    _izle = Timer.periodic(const Duration(seconds: 1), (z) async {
      if (soruluyor) return;
      soruluyor = true;
      final ic = await widget.calisma.tsIc();
      soruluyor = false;
      if (!mounted || !z.isActive || ic == null) return;
      setState(() => _ic = ic);
      final url = ic['url'] as String?;
      if (url != null && url != _acilan) {
        _acilan = url;
        unawaited(_tarayici(url));
      }
      if (ic['suruyor'] == true) return;
      z.cancel();
      if (ic['bagli'] == true) await _yukle();
    });
  }

  Future<void> _tarayici(String url) =>
      Tarayici.ac(Uri.parse(url)).then((_) {}, onError: (_) {});

  /// Ağın adı: cihazın Tailscale'inden, köprününkinden ya da listeden.
  String? get _alan =>
      Tailnet.alan(_durum?.ad) ??
      Tailnet.alan(_ic?['ad'] as String?) ??
      Tailnet.alan(_liste?.firstOrNull?['adres'] as String?);

  String get _adres => Tailnet.tamamla(_elle.text, _alan);

  Future<void> _ekle(String adres, {int port = 8765}) async {
    if (adres.isEmpty || _mesgul) return;
    setState(() {
      _mesgul = true;
      _hata = null;
    });
    String? hata;
    try {
      // Kısa ad ağın adıyla tamamlanır; ağın adı henüz okunuyor olabilir.
      if (!adres.contains('.')) {
        Future<TailnetDurumu>? soru;
        while (soru != _durumBekleyen) {
          soru = _durumBekleyen; // beklerken yeniden sorulduysa sonuncusu
          await soru;
        }
        if (_vazgecti) return;
        adres = Tailnet.tamamla(adres, _alan);
      }
      if (await (Kilit.ornek?.dogrula(tx('Yeni makine ekle')) ??
          Future.value(true))) {
        await widget.calisma.tailscaleProfilEkle(
          adres,
          port: port,
          vazgecildi: () => _vazgecti,
        );
        if (mounted && !_vazgecti) Navigator.pop(context);
        return;
      }
    } catch (e) {
      hata = '$e';
    }
    if (!mounted) return;
    setState(() {
      _mesgul = false;
      _hata = hata;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final adres = _adres;
    // Ad yazmak yedek yol: liste ya da giriş düğmesi varken istenince açılır.
    final elle =
        !widget.yalnizGiris &&
        (_elleYaz || _listeSoruldu && _liste == null && _ic == null);
    return PopScope(
      onPopInvokedWithResult: (cikti, _) {
        if (!cikti) return;
        _vazgecti = true;
        if (_ic?['suruyor'] == true) unawaited(widget.calisma.tsIc('iptal'));
      },
      child: AlertDialog(
        title: Text(
          tx(
            widget.yalnizGiris
                ? "Tailscale'e gir"
                : "Tailscale'den makine ekle",
          ),
        ),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_liste case final l?) ...[
                Text(
                  tx(
                    l.isEmpty
                        ? 'Bu Tailscale hesabında başka bilgisayar yok. '
                              'Bilgisayarında aynı hesapla girdiğinden emin ol.'
                        : 'Bir bilgisayara dokun, bağlansın.',
                  ),
                  style: t.textTheme.bodySmall,
                ),
                for (final m in l) _makine(m, r),
              ] else if (!_listeSoruldu)
                const LinearProgressIndicator()
              else if (_ic case final ic?)
                _giris(ic, t)
              else
                Text(
                  tx(
                    widget.yalnizGiris
                        ? 'Bu cihazın köprüsüne ulaşılamadı. Köprü açılınca '
                              'yeniden dene.'
                        : "Bu bilgisayarda Tailscale'e girilmemiş. Girince "
                              'makinelerin burada listelenir.',
                  ),
                  style: t.textTheme.bodySmall,
                ),
              if (_liste != null && _ic?['bagli'] == true)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _mesgul ? null : _hesapDegistir,
                    child: Text(tx('Başka hesapla gir')),
                  ),
                ),
              if (!elle && !widget.yalnizGiris)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() => _elleYaz = true),
                    child: Text(tx('Listede yok mu? Adını yaz')),
                  ),
                ),
              if (elle) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _elle,
                  enabled: !_mesgul,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tx('Makinenin Tailscale adı (ör. ofis)'),
                    helperText: adres == _elle.text.trim() ? null : adres,
                    helperMaxLines: 2,
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (v) =>
                      _ekle(Tailnet.tamamla(v, null), port: Tailnet.portu(v)),
                ),
              ],
              if (_mesgul) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(),
              ],
              if (_hata != null) ...[
                const SizedBox(height: 10),
                SelectableText(
                  _hata!,
                  style: t.textTheme.bodySmall?.copyWith(color: r.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          if (elle)
            FilledButton(
              onPressed: _mesgul || adres.isEmpty
                  ? null
                  : () => _ekle(
                      Tailnet.tamamla(_elle.text, null),
                      port: Tailnet.portu(_elle.text),
                    ),
              child: Text(tx('Bağlan')),
            ),
        ],
      ),
    );
  }

  Widget _makine(Map<String, dynamic> m, ColorScheme r) => ListTile(
    contentPadding: EdgeInsets.zero,
    enabled: !_mesgul && m['cevrimici'] == true && m['adres'] != null,
    leading: Icon(
      (m['os'] as String? ?? '') == 'windows'
          ? Icons.desktop_windows_outlined
          : Icons.computer,
      color: m['cevrimici'] == true && m['kopru'] != false
          ? const Color(0xFF22C55E)
          : r.onSurfaceVariant,
    ),
    title: Text(
      [
        m['ad'] as String? ?? '',
        if (m['kendi'] == true) tx('(listeyi veren)'),
      ].join(' '),
    ),
    subtitle: Text(
      m['cevrimici'] != true
          ? tx('çevrimdışı')
          : switch (m['kopru']) {
              true => tx('Atölye açık'),
              false => tx(
                "Atölye'ye ulaşılamıyor; o makinede açık ve güncel olmalı",
              ),
              _ => tx('çevrimiçi'),
            },
    ),
    onTap: () => _ekle(m['adres'] as String),
  );

  /// Bu cihazın köprüsü Tailscale'e girsin: tek düğme, gerisi kendiliğinden.
  Widget _giris(Map<String, dynamic> ic, ThemeData t) {
    final suruyor = ic['suruyor'] == true, url = ic['url'] as String?;
    final yuzde = (ic['yuzde'] as num?)?.toInt();
    final onay = ic['durum'] == 'NeedsMachineAuth';
    final metin = ic['bagli'] == true
        ? tx('Bilgisayarların aranıyor…')
        : onay
        ? tx(
            'Bu cihaz hesapta onay bekliyor. Tailscale yönetim sayfasından '
            'onayla.',
          )
        : url != null
        ? tx(
            widget.yalnizGiris
                ? "Tarayıcıda Tailscale'e gir; gerisi kendiliğinden ilerler."
                : "Tarayıcıda Tailscale'e gir; liste kendiliğinden gelecek.",
          )
        : yuzde != null
        ? tx('Hazırlanıyor… %{y}', {'y': yuzde})
        : suruyor
        ? tx('Hazırlanıyor…')
        : tx(
            'Tarayıcıda bir kez giriş yap; bilgisayarların burada listelenir. '
            'Ad yazman ya da başka uygulama açman gerekmez.',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(metin, style: t.textTheme.bodyMedium),
        const SizedBox(height: 12),
        if (suruyor || ic['bagli'] == true) ...[
          LinearProgressIndicator(value: yuzde == null ? null : yuzde / 100),
          if (url != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _tarayici(url),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(tx('Tarayıcıyı yeniden aç')),
            ),
            TarayiciSecenekleri(adres: Uri.parse(url)),
          ],
        ] else ...[
          FilledButton.icon(
            onPressed: _gir,
            icon: const Icon(Icons.login, size: 18),
            label: Text(tx("Tailscale'e gir")),
          ),
          if (ic['kurulu'] != true) ...[
            const SizedBox(height: 6),
            Text(
              tx('İlk seferde yaklaşık 40 MB iner.'),
              style: t.textTheme.bodySmall,
            ),
          ],
        ],
        if (ic['hata'] case final String h) ...[
          const SizedBox(height: 8),
          SelectableText(
            h,
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error),
          ),
        ],
      ],
    );
  }
}

/// Bu cihazın köprüsündeki Tailscale: giriş durumu ve düğmesi. Ayarlar ›
/// Bağlantı'da ve ilk kurulumun giriş adımında durur; ayrı uygulama gerekmez.
class TailscaleCihazSatiri extends StatefulWidget {
  const TailscaleCihazSatiri({
    super.key,
    required this.calisma,
    this.ekle = false,
    this.satir,
  });
  final Calisma calisma;

  /// Verilirse ayar kartının bu başlıklı satırı olarak çizilir.
  final String? satir;

  /// Girilmişse bilgisayar ekleme ve çıkış da sunulur (ayarlar).
  final bool ekle;

  @override
  State<TailscaleCihazSatiri> createState() => _TailscaleCihazSatiriState();
}

class _TailscaleCihazSatiriState extends State<TailscaleCihazSatiri> {
  Map<String, dynamic>? _ic;
  bool _soruldu = false, _mesgul = false;
  late final _donus = AppLifecycleListener(onResume: _bak);

  @override
  void initState() {
    super.initState();
    _donus;
    _bak();
  }

  @override
  void dispose() {
    _donus.dispose();
    super.dispose();
  }

  Future<void> _bak() async {
    final ic = await widget.calisma.tsIc();
    if (!mounted) return;
    setState(() {
      _ic = ic;
      _soruldu = true;
    });
  }

  Future<void> _ac({required bool yalnizGiris}) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => TailscaleEklePenceresi(
        calisma: widget.calisma,
        yalnizGiris: yalnizGiris,
      ),
    );
    await _bak();
  }

  Future<void> _cik() async {
    setState(() => _mesgul = true);
    final m = ScaffoldMessenger.maybeOf(context);
    try {
      await widget.calisma.tsIc('cik');
    } catch (e) {
      m?.showSnackBar(SnackBar(content: Text('$e')));
    }
    await _bak();
    if (mounted) setState(() => _mesgul = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final bagli = _ic?['bagli'] == true;
    if (widget.satir case final baslik?) {
      return AyarSatiri(
        simge: Icon(Icons.public_rounded, size: 21, color: r.onSurfaceVariant),
        baslik: baslik,
        aciklama: !_soruldu
            ? tx('Bakılıyor…')
            : _ic == null
            ? tx('Bu cihazın köprüsüne ulaşılamadı.')
            : bagli
            ? tx('Bağlı, evin dışından da çalışır')
            : _ic?['kurulu'] == true
            ? tx('Giriş yapılmadı.')
            : tx('Giriş yapılmadı. İlk seferde yaklaşık 40 MB iner.'),
        sag: _ic == null
            ? null
            : bagli
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AyarNoktasi(acik: true),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: PopupMenuButton<bool>(
                      enabled: !_mesgul,
                      padding: EdgeInsets.zero,
                      tooltip: tx('{ad} seçenekleri', {'ad': 'Tailscale'}),
                      icon: const Icon(Icons.more_vert_rounded, size: 19),
                      onSelected: (ekle) =>
                          ekle ? _ac(yalnizGiris: false) : _cik(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: true,
                          child: Text(tx('Bilgisayar ekle')),
                        ),
                        PopupMenuItem(
                          value: false,
                          child: Text(tx('Çıkış yap')),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : AyarDugmesi(tx('Bağla'), () => _ac(yalnizGiris: true)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              bagli ? Icons.check_circle : Icons.hub_outlined,
              size: 20,
              color: bagli ? const Color(0xFF22C55E) : r.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                !_soruldu
                    ? tx('Bakılıyor…')
                    : _ic == null
                    ? tx('Bu cihazın köprüsüne ulaşılamadı.')
                    : bagli
                    ? tx('Girildi; bilgisayarlarına her yerden ulaşırsın.')
                    : _ic?['kurulu'] == true
                    ? tx('Giriş yapılmadı.')
                    : tx('Giriş yapılmadı. İlk seferde yaklaşık 40 MB iner.'),
              ),
            ),
          ],
        ),
        if (_ic != null && (!bagli || widget.ekle)) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (!bagli)
                FilledButton.tonalIcon(
                  onPressed: () => _ac(yalnizGiris: true),
                  icon: const Icon(Icons.login, size: 18),
                  label: Text(tx("Tailscale'e gir")),
                )
              else ...[
                FilledButton.tonalIcon(
                  onPressed: _mesgul ? null : () => _ac(yalnizGiris: false),
                  icon: const Icon(Icons.add_link, size: 18),
                  label: Text(tx('Bilgisayar ekle')),
                ),
                TextButton(
                  onPressed: _mesgul ? null : _cik,
                  child: Text(tx('Çıkış yap')),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}
