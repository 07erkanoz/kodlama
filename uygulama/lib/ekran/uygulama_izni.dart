import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ajan_ayarlari.dart' show effortAdi;
import '../arayuz/ayar_parcalari.dart';
import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/uygulama_secimi.dart';
import '../servis/bildirim.dart';
import '../servis/kopru_istemci.dart';
import 'uygulamalar_ekrani.dart';

/// Ekranda hangi sayfa olursa olsun görünen, kapatılana dek duran uyarı.
void genelUyari(BuildContext context, String metin) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    content: Text(metin),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tx('Tamam')),
      ),
    ],
  ),
);

/// Bilgisayardaki bir uygulama Atölye'nin ajanlarını kullanmak isterse
/// (köprünün "uygulama_izni" olayı) izin penceresini açar. Telefondaki
/// uygulamalar için aynı işi Android'in KopruIzni ekranı yapar.
class UygulamaIzniDinleyici {
  UygulamaIzniDinleyici(
    this.c,
    this.gezgin, {
    @visibleForTesting Calisma Function(String makine)? ayriHedef,
  }) : ayriHedef = ayriHedef ?? c.ayriHedef {
    _a = c.olaylar.listen((e) => _olay(e, null));
    _b = c.arkaOlaylar.listen((e) => _olay(e, e['makine'] as String?));
  }

  final Calisma c;
  final GlobalKey<NavigatorState> gezgin;
  final Calisma Function(String makine) ayriHedef;
  late final StreamSubscription _a, _b;
  static const _bildirim = 91;

  /// Açık istek: kimliği → kapatan işlev (pencere ya da sohbetteki kart).
  final _acik = <String, VoidCallback>{};

  void dispose() {
    _a.cancel();
    _b.cancel();
  }

  void _olay(Map<String, dynamic> e, String? makine) {
    // Bir sohbete bağlı olmayan uyarılar (yeni cihaz, dolu depolama…).
    final b = gezgin.currentContext;
    if (e['ev'] == 'uyari' && e['oturum'] == null && b != null && b.mounted) {
      if (e['cihaz'] == c.ayarlar.cihazKimligi) return; // eklenen bu cihaz
      genelUyari(b, '${e['metin']}');
      return;
    }
    final rid = e['rid'];
    if (rid is! String) return;
    if (e['ev'] == 'uygulama_izni') unawaited(_sor(rid, e, makine));
    if (e['ev'] == 'uygulama_izni_kapandi') {
      // Başka bir cihazdan yanıtlandı ya da süresi doldu.
      _acik.remove(rid)?.call();
      unawaited(Bildirim.iptal(_bildirim));
    }
  }

  Future<void> _sor(String rid, Map<String, dynamic> e, String? makine) async {
    final gezici = gezgin.currentState;
    if (gezici == null || _acik.containsKey(rid)) return;
    final KopruIstemci? hedef = makine == null
        ? c.istemci
        : c.arkaMakineler[makine]?.istemci;
    final ad = '${e['ad']}';
    final yer = c.makineAdi(makine ?? c.etkinMakine);
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      unawaited(
        Bildirim.goster(
          kimlik: _bildirim,
          baslik: tx('{ad} Atölye\'ye bağlanmak istiyor', {'ad': ad}),
          metin: tx('İzin vermek için dokun.'),
          onemli: true,
        ),
      );
    }
    // Kartı ekleten sohbet ekrandaysa orada çıkar, yoksa pencerede.
    final kartta =
        makine == null &&
        e['sohbet'] != null &&
        c.secili?.id == e['sohbet'] &&
        !gezici.canPop();
    final yanit = Completer<(bool, Map<String, dynamic>?)?>();
    void ver(bool izin, Map<String, dynamic>? secim) {
      if (!yanit.isCompleted) yanit.complete((izin, secim));
    }

    if (kartta) {
      final UygulamaIzniIstegi istek = (istek: e, yanit: ver);
      c.uygulamaIzni.value = istek;
      _acik[rid] = () {
        if (!yanit.isCompleted) yanit.complete(null);
      };
      unawaited(
        yanit.future.whenComplete(() {
          if (identical(c.uygulamaIzni.value, istek)) {
            c.uygulamaIzni.value = null;
          }
        }),
      );
    } else {
      // Arkadaki makineye pencere süresince ayrı bağlantı: modeller oradan.
      final yan = makine == null || makine == c.etkinMakine
          ? null
          : ayriHedef(makine);
      final rota = DialogRoute<void>(
        context: gezici.context,
        barrierDismissible: false,
        builder: (context) => Dialog(
          insetPadding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: UygulamaIzniKarti(
              istek: e,
              calisma: yan ?? c,
              makine: yer,
              pencerede: true,
              yanit: (izin, secim) {
                ver(izin, secim);
                Navigator.pop(context);
              },
            ),
          ),
        ),
      );
      _acik[rid] = () {
        if (rota.isActive) {
          // Üstünde açık kalan model seçimi de kapanır.
          gezgin.currentState
            ?..popUntil((r) => r is! ModalBottomSheetRoute)
            ..removeRoute(rota);
        }
        if (!yanit.isCompleted) yanit.complete(null);
      };
      unawaited(
        gezici.push(rota).whenComplete(() {
          _acik[rid]?.call();
          // Kapanış çizilirken kart hâlâ ekranda.
          if (yan != null) Timer(const Duration(seconds: 1), yan.dispose);
        }),
      );
    }
    final y = await yanit.future;
    // Başka yerden yanıtlandıysa ya da süresi dolduysa yanıt yok.
    if (_acik.remove(rid) == null || y == null) return;
    try {
      await hedef?.iste('uygulama_izni_yanit', {
        'rid': rid,
        'izin': y.$1,
        'secim': ?y.$2,
      });
    } catch (_) {}
  }
}

/// Uygulamanın adı, modeli ve neye ulaşamadığı; izin ver ya da reddet.
class UygulamaIzniKarti extends StatefulWidget {
  const UygulamaIzniKarti({
    super.key,
    required this.istek,
    required this.calisma,
    required this.makine,
    required this.yanit,
    this.pencerede = false,
  });
  final Map<String, dynamic> istek;
  final Calisma calisma;
  final String makine;
  final bool pencerede;

  /// İkinci değer kartta görünen model: izinle birlikte o kaydedilir.
  final void Function(bool izin, Map<String, dynamic>? secim) yanit;

  @override
  State<UygulamaIzniKarti> createState() => _UygulamaIzniKartiState();
}

class _UygulamaIzniKartiState extends State<UygulamaIzniKarti> {
  late UygulamaSecimi? _secim = switch (widget.istek['secim']) {
    final Map m => UygulamaSecimi.oku(m.cast<String, dynamic>()),
    _ => null,
  };

  var _istendi = false;

  @override
  void initState() {
    super.initState();
    widget.calisma.addListener(_degisti);
    _modelAdlari();
  }

  @override
  void dispose() {
    widget.calisma.removeListener(_degisti);
    super.dispose();
  }

  void _degisti() {
    if (!mounted) return;
    _modelAdlari();
    setState(() {});
  }

  /// Arkadaki makinenin bağlantısı kart açıldıktan sonra kurulabilir.
  void _modelAdlari() {
    final s = _secim, c = widget.calisma;
    if (_istendi || !c.yetenek('dis_ajan')) return;
    if (s?.ajan == null || s!.makine != null) return;
    _istendi = true;
    c.modelleriYukle(s.ajan!);
  }

  Future<void> _sec() async {
    final y = await modelSecimiAc(
      context,
      kaynak: ModelKaynagi(widget.calisma),
      secim: _secim!,
      baslik: tx('Uygulama hangi modeli kullansın?'),
    );
    if (y != null && mounted) {
      setState(() => _secim = y);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.istek, c = widget.calisma;
    final r = Theme.of(context).colorScheme;
    final ad = '${e['ad']}', s = _secim;
    const yazi = TextStyle(fontSize: 13.5, letterSpacing: 0);
    final soluk = yazi.copyWith(fontSize: 12.5, color: r.onSurfaceVariant);
    final araclar = [
      for (final a in (e['araclar'] as List?) ?? const [])
        if (a is Map) '${a['baslik']}',
    ];
    Widget satir(String sol, String sag, {VoidCallback? dokun}) => InkWell(
      onTap: dokun,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: Text(sol, style: soluk.copyWith(fontSize: 13)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(sag, textAlign: TextAlign.end, style: yazi),
            ),
            if (dokun != null)
              Icon(Icons.chevron_right_rounded, size: 18, color: r.primary),
          ],
        ),
      ),
    );
    final ic = Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              HarfSimgesi(ad),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx('{ad} bağlanmak istiyor', {'ad': ad}),
                      style: yazi.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (e['aciklama'] case final String a)
                      Text(a, style: soluk),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (widget.pencerede && s?.ajan != null)
            satir(tx('Uygulamanın yeri'), widget.makine),
          if (s?.ajan != null)
            satir(
              tx('Model'),
              [
                s!.model == null && s.modelAdi == null
                    ? ajanKisaAdi(s.ajan!)
                    : s.modelYazisi(c),
                if (s.effort != null) effortAdi(c, s.effort!).toLowerCase(),
                ?s.makineAd,
              ].join(' · '),
              dokun: c.yetenek('dis_ajan') ? _sec : null,
            )
          else
            satir(tx('Ajanlar'), widget.makine),
          satir(
            tx('Dosyaların'),
            e['yetkili'] == true ? tx('Görebilir') : tx('Göremez'),
          ),
          satir(
            tx('Komut'),
            e['yetkili'] == true ? tx('Çalıştırabilir') : tx('Çalıştıramaz'),
          ),
          if (araclar.isNotEmpty)
            satir(tx('Ajanlara açtığı'), araclar.join(', ')),
          const SizedBox(height: 4),
          Text(
            [
              '${e['kimlik']}',
              e['program'] is String
                  ? '${e['program']}'
                  : tx('İsteyen program belirlenemedi.'),
              if (widget.pencerede) tx('Bu uygulamayı sen açmadıysan reddet.'),
            ].join(' · '),
            style: soluk.copyWith(fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => widget.yanit(false, null),
                child: Text(tx('Reddet')),
              ),
              FilledButton(
                onPressed: () => widget.yanit(
                  true,
                  _secim?.ajan == null ? null : _secim!.istek,
                ),
                child: Text(tx('İzin ver')),
              ),
            ],
          ),
        ],
      ),
    );
    if (widget.pencerede) return SingleChildScrollView(child: ic);
    return Material(
      color: r.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: r.primary.withValues(alpha: .55)),
      ),
      child: ic,
    );
  }
}

/// Sohbetin iletileri ([child]) ve altında, o sohbetin bağladığı uygulamanın
/// kartı. Klavye açıkken de sığar: kart iletilerin yerinden çoğunu alır, uzunsa
/// kendi içinde kayar.
class SohbettekiUygulamaIzni extends StatelessWidget {
  const SohbettekiUygulamaIzni({
    super.key,
    required this.calisma,
    required this.sohbet,
    required this.child,
  });
  final Calisma calisma;
  final String sohbet;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, yer) => Column(
      children: [
        Expanded(child: child),
        ValueListenableBuilder(
          valueListenable: calisma.uygulamaIzni,
          builder: (context, i, _) => i == null || i.istek['sohbet'] != sohbet
              ? const SizedBox.shrink()
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 780,
                    maxHeight: yer.maxHeight * .85,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: UygulamaIzniKarti(
                      key: ValueKey(i.istek['rid']),
                      istek: i.istek,
                      calisma: calisma,
                      makine: calisma.makineAdi(calisma.etkinMakine),
                      yanit: i.yanit,
                    ),
                  ),
                ),
        ),
      ],
    ),
  );
}
