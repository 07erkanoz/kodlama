import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/dikte_seridi.dart';
import '../arayuz/is_satiri.dart';
import '../arayuz/ortak.dart';
import '../arayuz/pano_karti.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/is_durumu.dart';
import '../model/pano.dart';
import '../servis/dikte.dart';
import '../servis/kopru_istemci.dart';
import 'pano_karti_duzenle.dart';

/// İş panosu: yapılacak, çalışan ve biten işler, bütün makinelerden. Kartlar
/// köprüde durur; sohbetten başlatılmış işler de kendiliğinden görünür.
class IsPanosu extends StatefulWidget {
  const IsPanosu({super.key, required this.calisma, this.durum});
  final Calisma calisma;

  /// Açık çalışma alanınınki; yoksa pano kendisi izler.
  final IsDurumu? durum;

  @override
  State<IsPanosu> createState() => _IsPanosuState();
}

class _IsPanosuState extends State<IsPanosu> {
  Calisma get c => widget.calisma;
  late final _isler = widget.durum ?? IsDurumu(c);
  late final _pano = PanoDurumu(c, _isler);

  /// Bitenlerin bu kadarı açık durur, eskisi düğmenin arkasındadır.
  static const _acikBiten = 6;

  String? _proje;
  var _sekme = PanoHali.yapilacak;
  bool _eskiler = false;

  /// Aranan söz; null: arama kapalı.
  String? _aranan;
  final _gidenler = <String>{};

  /// Yazılan iş ekran katlanınca, süzgeç çıkınca ya da bağlantı kopunca
  /// kaybolmasın.
  final _yeniIs = GlobalKey();
  bool _panoGoruldu = false;

  @override
  void dispose() {
    _pano.dispose();
    if (widget.durum == null) _isler.dispose();
    super.dispose();
  }

  Future<bool> _dene(Future<void> Function() f) async {
    // Pano kapanmışsa iş yine yapılır, söylenecek yer yoktur.
    final m = mounted ? ScaffoldMessenger.maybeOf(context) : null;
    try {
      await f();
      return true;
    } catch (e) {
      m
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text(tx('Yapılamadı: {e}', {'e': e}))),
        );
      return false;
    }
  }

  void _soyle(String metin, {String? dugme, VoidCallback? bas}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          // Yazma kutusunu örtmesin.
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.sizeOf(context).width >= 720 ? 96 : 140,
          ),
          persist: false,
          content: Text(metin),
          action: dugme == null
              ? null
              : SnackBarAction(label: dugme, onPressed: bas!),
        ),
      );
  }

  // --- kartın işleri

  Map<String, dynamic>? _ozet(PanoIsi x) =>
      x.is_?.ozet ??
      c
          .makineOturumlari(x.makine)
          .where((o) => o['id'] == x.oturum)
          .firstOrNull;

  Future<void> _sohbet(PanoIsi x) async {
    final o = _ozet(x);
    if (o == null) return;
    await _dene(
      () => isiAc(
        context,
        c,
        x.is_?.ozet != null
            ? x.is_!
            : AjanIsi(
                kimlik: '${x.makine}/${o['id']}',
                makine: x.makine,
                ajan: x.ajan,
                baslik: x.baslik,
                proje: x.proje,
                hal: IsHali.bitti,
                ozet: o,
              ),
      ),
    );
  }

  void _dokun(PanoIsi x) {
    if (x.hal == PanoHali.yapilacak || _ozet(x) == null) {
      if (x.kart != null) unawaited(_duzenle(x));
    } else {
      unawaited(_sohbet(x));
    }
  }

  Future<void> _duzenle(PanoIsi x) async {
    final y = await panoKartiDuzenle(
      context,
      calisma: c,
      is_: x,
      hedefler: _pano.hedefler,
    );
    if (y == null || !mounted) return;
    switch (y.is_) {
      case PanoKarari.sil:
        await _sil(x);
      case PanoKarari.siradanCikar:
        await _dene(() => _pano.iste(x.makine, 'kuyruk_cikar', {'id': x.id}));
      // Tek istek: pano bu arada kapansa da düzeltilen iş başlar.
      case PanoKarari.kaydet || PanoKarari.baslat:
        final baslat = y.is_ == PanoKarari.baslat;
        if (!baslat && y.alanlar.isEmpty) return;
        await _dene(
          () => _pano.iste(x.makine, 'kuyruk_duzenle', {
            'id': x.id,
            ...y.alanlar,
            if (baslat) 'baslat': true,
          }),
        );
    }
  }

  Future<void> _baslat(PanoIsi x) async {
    unawaited(HapticFeedback.lightImpact());
    await _dene(() => _pano.iste(x.makine, 'kuyruk_baslat', {'id': x.id}));
  }

  Future<void> _sil(PanoIsi x) async {
    final g = x.kart!;
    final yer = _pano.hepsi
        .where((y) => y.makine == x.makine && y.kart != null)
        .toList()
        .indexWhere((y) => y.id == x.id);
    if (!await _dene(() => _pano.iste(x.makine, 'kuyruk_sil', {'id': x.id}))) {
      return;
    }
    _soyle(
      tx('Kart silindi'),
      dugme: tx('Geri al'),
      bas: () => _dene(
        () => _pano.iste(x.makine, 'kuyruk_geri', {'gorev': g, 'yer': yer}),
      ),
    );
  }

  Future<void> _karar(PanoIsi x, String karar) async {
    final o = x.is_!.onaylar.first, k = '${x.makine}/${o['rid']}';
    setState(() => _gidenler.add(k));
    await _dene(
      () => c.onayVer('${o['oturum'] ?? x.oturum}', '${o['rid']}', karar),
    );
    if (mounted) setState(() => _gidenler.remove(k));
  }

  Future<void> _menu(PanoIsi x, Offset yer) async {
    unawaited(HapticFeedback.selectionClick());
    final ust = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final f = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(
        ust.globalToLocal(yer) & const Size(1, 1),
        Offset.zero & ust.size,
      ),
      items: [
        for (final (simge, ad, yap) in _menuIsleri(x))
          PopupMenuItem(
            value: yap,
            child: Row(
              children: [
                Icon(simge, size: 20),
                const SizedBox(width: 12),
                Flexible(child: Text(ad)),
              ],
            ),
          ),
      ],
    );
    f?.call();
  }

  List<(IconData, String, VoidCallback)> _menuIsleri(PanoIsi x) {
    final kart = x.kart != null, sohbet = _ozet(x) != null;
    void iste(String op, [Map<String, dynamic> p = const {}]) =>
        unawaited(_dene(() => _pano.iste(x.makine, op, {'id': x.id, ...p})));
    return [
      if (x.izin)
        (
          Icons.done_all_rounded,
          tx('Bu sohbette hep izin ver'),
          () => unawaited(_karar(x, 'hep')),
        ),
      if (sohbet)
        (
          Icons.chat_bubble_outline_rounded,
          tx('Sohbeti aç'),
          () => unawaited(_sohbet(x)),
        ),
      if (x.hal == PanoHali.yapilacak) ...[
        (Icons.edit_outlined, tx('Düzenle'), () => unawaited(_duzenle(x))),
        (
          x.oncelikli ? Icons.outlined_flag_rounded : Icons.flag_rounded,
          x.oncelikli ? tx('Önceliği kaldır') : tx('Öncelikli yap'),
          () => iste('kuyruk_duzenle', {'oncelik': !x.oncelikli}),
        ),
        x.bekliyor
            ? (
                Icons.playlist_remove_rounded,
                tx('Sıradan çıkar'),
                () => iste('kuyruk_cikar'),
              )
            : (
                Icons.playlist_add_rounded,
                tx('Sıraya koy'),
                () => unawaited(_sirala([x])),
              ),
      ],
      if (x.hal == PanoHali.calisiyor && x.is_?.ozet != null) ...[
        (
          Icons.edit_outlined,
          tx('Mesaj yaz'),
          () => unawaited(iseYazdir(context, c, x.is_!)),
        ),
        (
          Icons.stop_rounded,
          tx('Durdur'),
          () => unawaited(_dene(() => c.isiDurdur(x.makine, x.oturum!))),
        ),
      ],
      if (x.hal == PanoHali.bitti && kart)
        (Icons.replay_rounded, tx('Yeniden yap'), () => unawaited(_baslat(x))),
      if (x.hal != PanoHali.calisiyor && kart)
        (Icons.delete_outline_rounded, tx('Sil'), () => unawaited(_sil(x))),
    ];
  }

  // --- sıra

  Future<void> _sirala(List<PanoIsi> l) async {
    final idler = <String, List<String>>{};
    for (final x in l) {
      (idler[x.makine] ??= []).add(x.id!);
    }
    for (final e in idler.entries) {
      if (!await _dene(
        () => _pano.iste(e.key, 'kuyruk_sirala', {'idler': e.value}),
      )) {
        return;
      }
    }
    _soyle(
      l.length == 1
          ? tx('Sıraya girdi')
          : tx('{n} iş sıraya girdi, biri bitince öteki başlar', {
              'n': l.length,
            }),
      dugme: tx('Geri al'),
      bas: () => _dene(() async {
        for (final e in idler.entries) {
          for (final id in e.value) {
            // Bu arada başlamış olanı köprü çıkarmaz; ötekiler çıksın.
            try {
              await _pano.iste(e.key, 'kuyruk_cikar', {'id': id});
            } catch (_) {}
          }
        }
      }),
    );
  }

  Widget? _siraDugmesi(List<PanoIsi> yapilacak) {
    final bosta = [
      for (final x in yapilacak)
        if (!x.bekliyor) x,
    ];
    // Süzgeçte görünmeyen de sayılır: "Sürdür" onu da başlatır.
    final sirada = _pano.hepsi.any(
      (x) => x.bekliyor && x.kart!['hemen'] != true,
    );
    final (simge, ad, yap) = switch ((bosta.isEmpty, sirada)) {
      (_, true) when _pano.duraklatildi => (
        Icons.play_arrow_rounded,
        tx('Sürdür'),
        () => _pano.hepsineIste('kuyruk_ayar', (_) => {'duraklat': false}),
      ),
      (false, _) => (
        Icons.playlist_play_rounded,
        tx('Sırayla yap'),
        () => _sirala(bosta),
      ),
      (true, true) => (
        Icons.pause_rounded,
        tx('Duraklat'),
        () => _pano.hepsineIste('kuyruk_ayar', (_) => {'duraklat': true}),
      ),
      _ => (null, '', null),
    };
    if (simge == null) return null;
    return TextButton.icon(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () => unawaited(_dene(yap!)),
      icon: Icon(simge, size: 20),
      label: SiganYazi(ad, style: PanoKarti.dugmeYazisi),
    );
  }

  // --- görünüm

  bool _uyar(PanoIsi x) {
    final s = (_aranan ?? '').trim().toLowerCase();
    return s.isEmpty ||
        [
          x.baslik,
          x.metin,
          x.proje,
          x.makineAdi,
          ajanKisaAdi(x.ajan),
        ].any((a) => a.toLowerCase().contains(s));
  }

  static int _enYeni(PanoIsi a, PanoIsi b) =>
      (b.zaman ?? DateTime(0)).compareTo(a.zaman ?? DateTime(0));

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _pano,
        builder: (context, _) => LayoutBuilder(builder: _govde),
      ),
    ),
  );

  Widget _govde(BuildContext context, BoxConstraints k) {
    final r = Theme.of(context).colorScheme;
    final genis = k.maxWidth >= 720, kenar = genis ? 20.0 : 12.0;
    final hepsi = _pano.hepsi;
    final projeler = <String>{for (final x in hepsi) x.proje}..remove('');
    final proje = projeler.contains(_proje) ? _proje : null;
    final l = [
      for (final x in hepsi)
        if ((proje == null || x.proje == proje) && _uyar(x)) x,
    ];
    final makineler = {for (final x in hepsi) x.makine};
    List<PanoIsi> al(PanoHali h) => [
      for (final x in l)
        if (x.hal == h) x,
    ];
    final yapilacak = al(PanoHali.yapilacak);
    // Sıradakiler sırasıyla, sonra öncelikliler, sonra yazılış sırasıyla.
    final sirali = [
      ...yapilacak.where((x) => x.sira != null).toList()
        ..sort((a, b) => a.sira!.compareTo(b.sira!)),
      ...yapilacak.where((x) => x.sira == null && x.oncelikli),
      ...yapilacak.where((x) => x.sira == null && !x.oncelikli),
    ];
    final calisan = al(PanoHali.calisiyor)..sort(_enYeni);
    final bekleyen = [
      for (final x in calisan)
        if (x.izin) x,
    ];
    calisan.removeWhere((x) => x.izin);
    final biten = al(PanoHali.bitti)..sort(_enYeni);

    Widget kart(PanoIsi x) => PanoKarti(
      key: ValueKey(x.kimlik),
      is_: x,
      makineGoster: makineler.length > 1,
      dokun: () => _dokun(x),
      menu: (yer) => unawaited(_menu(x, yer)),
      baslat:
          x.kart == null || x.kart!['hemen'] == true && x.kart!['not'] == null
          ? null
          : () => unawaited(_baslat(x)),
      karar: (s) => unawaited(_karar(x, s)),
      gidiyor:
          x.izin &&
          _gidenler.contains(
            '${x.makine}/${x.is_!.onaylar.firstOrNull?['rid']}',
          ),
    );
    Widget bos(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 28, 12, 28),
      child: Text(
        s,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13.5, color: r.onSurfaceVariant),
      ),
    );
    final arama = (_aranan ?? '').trim().isNotEmpty;
    List<Widget> icerik(PanoHali h) => switch (h) {
      PanoHali.yapilacak => [
        for (final x in sirali) kart(x),
        if (sirali.isEmpty)
          bos(
            arama
                ? tx('Bulunamadı')
                : tx('Aklına gelen işi aşağıya yaz; istediğinde başlatırsın.'),
          ),
      ],
      PanoHali.calisiyor => [
        for (final x in [...bekleyen, ...calisan]) kart(x),
        if (bekleyen.isEmpty && calisan.isEmpty)
          bos(arama ? tx('Bulunamadı') : tx('Şu an çalışan ajan yok')),
      ],
      PanoHali.bitti => [
        for (final x in _eskiler || arama ? biten : biten.take(_acikBiten))
          kart(x),
        if (!_eskiler && !arama && biten.length > _acikBiten)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: r.onSurfaceVariant),
            onPressed: () => setState(() => _eskiler = true),
            child: Text(
              tx('Daha eski {n} iş', {'n': biten.length - _acikBiten}),
            ),
          ),
        if (biten.isEmpty)
          bos(arama ? tx('Bulunamadı') : tx('Biten işler burada durur.')),
      ],
    };
    final sayilar = {
      PanoHali.yapilacak: yapilacak.length,
      PanoHali.calisiyor: calisan.length + bekleyen.length,
      PanoHali.bitti: biten.length,
    };
    String ad(PanoHali h) => switch (h) {
      PanoHali.yapilacak => tx('Yapılacak'),
      PanoHali.calisiyor => tx('Çalışıyor'),
      PanoHali.bitti => tx('Bitti'),
    };
    Widget baslik(PanoHali h) => _Baslik(
      ad: ad(h),
      sayi: sayilar[h]!,
      nokta: switch (h) {
        PanoHali.yapilacak => null,
        PanoHali.calisiyor => r.primary,
        PanoHali.bitti => PanoKarti.yesil(context),
      },
      sag: h == PanoHali.yapilacak ? _siraDugmesi(sirali) : null,
    );

    final pano = _panoGoruldu |= c.panoMakineleri.isNotEmpty;
    final alt = Padding(
      padding: genis
          ? EdgeInsets.fromLTRB(20, 12, 20, k.maxHeight < 520 ? 8 : 16)
          : const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: pano
          ? _YeniIs(
              key: _yeniIs,
              calisma: c,
              pano: _pano,
              genis: genis,
              proje: proje,
              eklendi: () => setState(() => _sekme = PanoHali.yapilacak),
              dene: _dene,
            )
          : Text(
              c.baglanti == BaglantiDurumu.bagli
                  ? tx('Köprüyü güncelleyince kart eklenebilir.')
                  : tx('Köprü bekleniyor…'),
              textAlign: TextAlign.center,
              style: TextStyle(color: r.onSurfaceVariant),
            ),
    );
    // Yan tutulan telefonda proje düğmeleri başlığın yanına sığar.
    final alcak = k.maxHeight < 520 && genis;
    final suzgec = projeler.length > 1
        ? _Suzgec(
            projeler: projeler.toList(),
            secili: proje,
            kenar: alcak ? 12 : kenar,
            sec: (p) => setState(() => _proje = p),
          )
        : null;
    final bas = [
      _ust(context, kenar, alcak ? suzgec : null),
      if (suzgec != null && !alcak) ...[
        SizedBox(height: genis ? 10 : 8),
        suzgec,
      ],
      SizedBox(height: alcak ? 4 : (genis ? 14 : 12)),
    ];
    if (genis) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...bas,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final h in PanoHali.values)
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                        decoration: BoxDecoration(
                          color: r.onSurface.withValues(alpha: .035),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            baslik(h),
                            Expanded(
                              child: ListView(
                                key: PageStorageKey(h),
                                children: icerik(h),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          alt,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...bas,
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: r.onSurface.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            children: [
              for (final h in PanoHali.values)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: h == _sekme,
                    child: Material(
                      color: h == _sekme
                          ? r.surfaceContainerHighest
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => setState(() => _sekme = h),
                        child: Container(
                          height: 36,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: SiganYazi(
                            '${ad(h)} ${sayilar[h]}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: h == _sekme
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: h == _sekme
                                  ? r.onSurface
                                  : r.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            key: PageStorageKey(_sekme),
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            children: [
              // İzin bekleyen her sekmede en üstte: gözden kaçmasın.
              if (_sekme != PanoHali.calisiyor)
                for (final x in bekleyen) kart(x),
              baslik(_sekme),
              ...icerik(_sekme),
            ],
          ),
        ),
        alt,
      ],
    );
  }

  Widget _ust(BuildContext context, double kenar, Widget? suzgec) {
    final r = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(kenar - 12, 4, kenar - 12, 0),
      child: Row(
        children: [
          if (Navigator.canPop(context))
            IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_rounded),
            )
          else
            const SizedBox(width: 12),
          const SizedBox(width: 6),
          if (_aranan == null && suzgec != null) ...[
            SiganYazi(
              tx('İş panosu'),
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
            ),
            Expanded(child: suzgec),
          ] else
            Expanded(
              child: _aranan == null
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SiganYazi(
                        tx('İş panosu'),
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  : TextField(
                      autofocus: true,
                      onChanged: (v) => setState(() => _aranan = v),
                      decoration: InputDecoration(
                        hintText: tx('İş, proje ya da ajan ara'),
                        isDense: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                      style: const TextStyle(fontSize: 17),
                    ),
            ),
          IconButton(
            tooltip: _aranan == null ? tx('Ara') : tx('Aramayı kapat'),
            color: r.onSurfaceVariant,
            onPressed: () =>
                setState(() => _aranan = _aranan == null ? '' : null),
            icon: Icon(
              _aranan == null ? Icons.search_rounded : Icons.close_rounded,
            ),
          ),
          PopupMenuButton<VoidCallback>(
            tooltip: tx('Seçenekler'),
            icon: Icon(Icons.more_horiz_rounded, color: r.onSurfaceVariant),
            onSelected: (f) => f(),
            itemBuilder: (_) => _secenekler(),
          ),
        ],
      ),
    );
  }

  List<PopupMenuEntry<VoidCallback>> _secenekler() {
    void ayar(Map<String, dynamic> p) =>
        unawaited(_dene(() => _pano.hepsineIste('kuyruk_ayar', (_) => p)));
    final etkin = c.panoMakineleri.isNotEmpty;
    final biten = [
      for (final x in _pano.hepsi)
        if (x.hal == PanoHali.bitti &&
            x.kart != null &&
            (_proje == null || x.proje == _proje))
          x,
    ];
    return [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text(tx('Sırada aynı anda')),
      ),
      for (final n in [1, 2, 3])
        CheckedPopupMenuItem(
          checked: _pano.paralel == n,
          enabled: etkin,
          value: () => ayar({'paralel': n}),
          child: Text(n == 1 ? tx('1 iş') : tx('{n} iş', {'n': n})),
        ),
      const PopupMenuDivider(),
      PopupMenuItem(
        enabled: etkin,
        value: () => ayar({'duraklat': !_pano.duraklatildi}),
        child: Text(
          _pano.duraklatildi ? tx('Sırayı sürdür') : tx('Sırayı duraklat'),
        ),
      ),
      PopupMenuItem(
        enabled: etkin && biten.isNotEmpty,
        value: () => unawaited(
          _dene(
            () => _pano.hepsineIste(
              'kuyruk_temizle',
              (m) => {
                'idler': [
                  for (final x in biten)
                    if (x.makine == m) x.id,
                ],
              },
            ),
          ),
        ),
        child: Text(tx('Bitenleri temizle')),
      ),
    ];
  }
}

class _Baslik extends StatelessWidget {
  const _Baslik({required this.ad, required this.sayi, this.nokta, this.sag});
  final String ad;
  final int sayi;
  final Color? nokta;
  final Widget? sag;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return SizedBox(
      height: 44,
      child: LayoutBuilder(
        builder: (context, k) => Row(
          children: [
            if (nokta != null)
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(color: nokta, shape: BoxShape.circle),
              ),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: SiganYazi(
                      ad,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: r.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '$sayi',
                    style: TextStyle(fontSize: 13.5, color: r.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (sag != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: k.maxWidth * .56),
                child: sag,
              ),
          ],
        ),
      ),
    );
  }
}

/// Proje düğmeleri; ilki hepsi.
class _Suzgec extends StatelessWidget {
  const _Suzgec({
    required this.projeler,
    required this.secili,
    required this.kenar,
    required this.sec,
  });
  final List<String> projeler;
  final String? secili;
  final double kenar;
  final void Function(String?) sec;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: kenar),
      child: Row(
        spacing: 8,
        children: [
          for (final p in [null, ...projeler])
            Semantics(
              button: true,
              selected: p == secili,
              child: Material(
                color: p == secili
                    ? r.primary.withValues(alpha: .16)
                    : r.surfaceContainerLow,
                shape: StadiumBorder(
                  side: BorderSide(
                    color: p == secili ? r.primary : r.outlineVariant,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => sec(p == secili ? null : p),
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: 34,
                      maxWidth: 220,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Text(
                      p ?? tx('Bütün projeler'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: p == secili
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: p == secili ? r.primary : r.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Yeni iş kutusu: yaz, projesi ve ajanı hazır gelir, ekle.
class _YeniIs extends StatefulWidget {
  const _YeniIs({
    super.key,
    required this.calisma,
    required this.pano,
    required this.genis,
    required this.proje,
    required this.eklendi,
    required this.dene,
  });
  final Calisma calisma;
  final PanoDurumu pano;
  final bool genis;

  /// Süzgeçte seçili proje: yeni iş ona yazılır.
  final String? proje;
  final VoidCallback eklendi;
  final Future<bool> Function(Future<void> Function()) dene;

  @override
  State<_YeniIs> createState() => _YeniIsState();
}

class _YeniIsState extends State<_YeniIs> {
  final _metin = TextEditingController();
  final _odak = FocusNode();
  String? _ajan;

  /// Seçilen yer; yazmaya başlanınca hazır gelen de tutulur: makinesi kopar ya
  /// da başka proje öne geçerse yazılan iş başka yere gitmesin.
  PanoHedefi? _hedef;
  bool _elle = false;
  Dikte? _dikte;
  bool _gidiyor = false;

  bool get _enterEkler =>
      kIsWeb ||
      const {
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }.contains(defaultTargetPlatform);

  @override
  void initState() {
    super.initState();
    _metin.addListener(
      () => setState(() {
        if (_elle) return;
        _hedef = _metin.text.trim().isEmpty ? null : _hedef ?? _secilen;
      }),
    );
    _odak.onKeyEvent = (_, e) {
      if (_enterEkler &&
          e is KeyDownEvent &&
          e.logicalKey == LogicalKeyboardKey.enter &&
          !HardwareKeyboard.instance.isShiftPressed) {
        unawaited(_ekle());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
  }

  @override
  void didUpdateWidget(_YeniIs eski) {
    super.didUpdateWidget(eski);
    if (eski.proje != widget.proje) {
      _hedef = null;
      _ajan = null;
      _elle = false;
      if (_metin.text.trim().isNotEmpty) _hedef = _secilen;
    }
  }

  @override
  void dispose() {
    if (_dikte case final d?) {
      d.removeListener(_dikteDegisti);
      unawaited(d.vazgec());
      d.dispose();
    }
    _metin.dispose();
    _odak.dispose();
    super.dispose();
  }

  PanoHedefi? get _secilen {
    final l = widget.pano.hedefler;
    final acik = widget.calisma.secili;
    return l.where((h) => h.anahtar == _hedef?.anahtar).firstOrNull ??
        _hedef ??
        l.where((h) => h.ad == widget.proje).firstOrNull ??
        l
            .where((h) => h.ajan != null && acik != null && h.cwd == acik.cwd)
            .firstOrNull ??
        l.firstOrNull;
  }

  String _ajanSec(PanoHedefi? h) {
    final hazir = h == null
        ? const <String>[]
        : widget.calisma.makineAjanlari(h.makine);
    return hazir.contains(_ajan)
        ? _ajan!
        : hazir.contains(h?.ajan)
        ? h!.ajan!
        : hazir.firstOrNull ?? h?.ajan ?? 'claude';
  }

  Future<void> _ekle() async {
    final m = _metin.text.trim(), h = _secilen;
    if (m.isEmpty || h == null || _gidiyor) return;
    setState(() => _gidiyor = true);
    final oldu = await widget.dene(
      () => widget.pano.iste(h.makine, 'kuyruk_ekle', {
        'pano': true,
        'metin': m,
        'ajan': _ajanSec(h),
        ...h.alanlar,
      }),
    );
    if (!mounted) return;
    setState(() => _gidiyor = false);
    if (oldu) {
      // Beklerken yazılan kaybolmasın.
      if (_metin.text.trim() == m) _metin.clear();
      widget.eklendi();
    }
  }

  // --- mikrofon

  Future<void> _dikteAc() async {
    _odak.unfocus();
    final d = Dikte();
    setState(() => _dikte = d);
    d.addListener(_dikteDegisti);
    await d.basla();
  }

  void _dikteDegisti() {
    final d = _dikte;
    if (d == null || !mounted) return;
    if (d.acik) return setState(() {});
    final neden = d.hata;
    _dikteKapat(d.metin);
    if (neden != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(neden)));
    }
  }

  void _dikteKapat(String duyulan) {
    final d = _dikte;
    _dikte = null;
    d?.removeListener(_dikteDegisti);
    if (d != null) scheduleMicrotask(d.dispose);
    if (duyulan.isNotEmpty) _metin.text = Dikte.ekle(_metin.text, duyulan);
    if (mounted) setState(() {});
  }

  Future<void> _dikteBitir({bool ekle = false}) async {
    final d = _dikte;
    if (d == null || d.bitiyor) return;
    d.removeListener(_dikteDegisti);
    final m = await d.bitir();
    if (!mounted || _dikte != d) return;
    _dikteKapat(m);
    if (ekle) await _ekle();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), r = t.colorScheme;
    final h = _secilen, ajan = _ajanSec(h);
    final makineler = {for (final x in widget.pano.hedefler) x.makine};
    final kutu = BoxDecoration(
      color: r.surfaceContainerLow,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: r.outlineVariant),
    );
    if (_dikte case final d?) {
      return DecoratedBox(
        decoration: kutu,
        child: DikteSeridi(
          dikte: d,
          once: _metin.text,
          enAzSatir: 1,
          vazgec: () {
            unawaited(d.vazgec());
            _dikteKapat('');
          },
          birak: _dikteBitir,
          gonder: () => unawaited(_dikteBitir(ekle: true)),
        ),
      );
    }
    final yazi = TextField(
      controller: _metin,
      focusNode: _odak,
      minLines: 1,
      maxLines: 6,
      textInputAction: TextInputAction.newline,
      textCapitalization: TextCapitalization.sentences,
      onTapOutside: (_) => _odak.unfocus(),
      style: const TextStyle(fontSize: 15.5, height: 1.4),
      decoration: InputDecoration(
        hintText: tx('Yapılacak bir iş yaz…'),
        hintMaxLines: 1,
        isCollapsed: true,
        contentPadding: EdgeInsets.zero,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );
    final cipler = [
      _Cip<PanoHedefi>(
        ipucu: tx('Proje'),
        simge: Icon(Icons.folder_outlined, size: 15, color: r.onSurfaceVariant),
        ad: h?.ad ?? tx('Proje'),
        secili: h,
        secenekler: [
          for (final x in widget.pano.hedefler)
            (
              x,
              x.ad,
              makineler.length > 1
                  ? widget.calisma.makineAdi(x.makine)
                  : x.sunucu,
              null,
            ),
        ],
        sec: (x) => setState(() {
          _hedef = x;
          _elle = true;
          _ajan = null;
        }),
      ),
      _Cip<String>(
        ipucu: tx('Ajan'),
        simge: AjanRozeti(ajan: ajan, boyut: 18),
        ad: ajanKisaAdi(ajan),
        secili: ajan,
        secenekler: [
          for (final a
              in h == null
                  ? const <String>[]
                  : widget.calisma.makineAjanlari(h.makine))
            (a, ajanKisaAdi(a), null, AjanRozeti(ajan: a, boyut: 20)),
        ],
        sec: (x) => setState(() => _ajan = x),
      ),
    ];
    final dolu = _metin.text.trim().isNotEmpty && h != null && !_gidiyor;
    final dugmeler = [
      if (Dikte.destekleniyor)
        IconButton(
          tooltip: tx('Mikrofonla yaz'),
          color: r.onSurfaceVariant,
          iconSize: 22,
          visualDensity: VisualDensity.compact,
          onPressed: _dikteAc,
          icon: const Icon(Icons.mic_none_rounded),
        ),
      const SizedBox(width: 4),
      IconButton(
        tooltip: tx('İş panosuna ekle'),
        onPressed: dolu ? _ekle : () => _odak.requestFocus(),
        style: IconButton.styleFrom(
          fixedSize: const Size.square(40),
          minimumSize: const Size.square(40),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: r.primary,
          foregroundColor: r.onPrimary,
        ),
        icon: _gidiyor
            ? SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: r.onPrimary,
                ),
              )
            : const Icon(Icons.add_rounded, size: 22),
      ),
    ];
    return TextFieldTapRegion(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
        decoration: kutu,
        child: widget.genis
            ? Row(
                children: [
                  Expanded(child: yazi),
                  const SizedBox(width: 8),
                  for (final x in cipler) ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 190),
                      child: x,
                    ),
                    const SizedBox(width: 8),
                  ],
                  ...dugmeler,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  yazi,
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            for (final x in cipler) ...[
                              Flexible(child: x),
                              const SizedBox(width: 8),
                            ],
                          ],
                        ),
                      ),
                      ...dugmeler,
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

/// Seçtiren düğme: dokununca liste açılır.
class _Cip<T> extends StatelessWidget {
  const _Cip({
    required this.simge,
    required this.ad,
    required this.secenekler,
    required this.sec,
    required this.ipucu,
    this.secili,
  });
  final Widget simge;
  final String ad, ipucu;
  final List<(T, String ad, String? alt, Widget? simge)> secenekler;
  final void Function(T) sec;
  final T? secili;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return PopupMenuButton<T>(
      tooltip: ipucu,
      onSelected: sec,
      enabled: secenekler.isNotEmpty,
      constraints: const BoxConstraints(maxWidth: 320, maxHeight: 420),
      itemBuilder: (_) => [
        for (final (d, ad, alt, s) in secenekler)
          PopupMenuItem(
            value: d,
            child: Row(
              children: [
                if (s != null) ...[s, const SizedBox(width: 10)],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ad, maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (alt != null)
                        Text(
                          alt,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: r.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (d == secili)
                  Icon(Icons.check_rounded, size: 18, color: r.primary),
              ],
            ),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: r.surfaceContainerLow,
          border: Border.all(color: r.outlineVariant),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            simge,
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                ad,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: r.onSurface),
              ),
            ),
            Icon(
              Icons.expand_more_rounded,
              size: 16,
              color: r.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
