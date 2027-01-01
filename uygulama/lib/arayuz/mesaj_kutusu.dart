import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../model/istemler.dart';
import '../dil/dil.dart';
import '../model/sesli_konusma.dart';
import '../servis/dikte.dart';
import '../servis/pano.dart';
import 'dikte_seridi.dart';
import '../model/yol.dart';

/// Mesaj yazma kutusu: üstte ekler, ortada geniş metin alanı, altta ekle,
/// seçim çipleri ve gönder/durdur; tek satıra sığmazsa düğmeler alta iner. Fiziksel klavyesi olan cihazlarda (masaüstü, web)
/// Enter gönderir, Shift+Enter yeni satır açar.
class MesajKutusu extends StatefulWidget {
  const MesajKutusu({
    super.key,
    required this.denetleyici,
    required this.gonder,
    this.durdur,
    this.calisiyor = false,
    this.ekle,
    this.ekler = const [],
    this.ekKaldir,
    this.ekYukleniyor = false,
    this.cipler = const [],
    this.sagda = const [],
    this.ipucu,
    this.gonderilebilir = true,
    this.odak,
    this.otomatikOdak = false,
    this.enAzSatir = 2,
    this.icerikEklendi,
    this.dosyaYapistir,
    this.istemler = const [],
  });

  /// "/" yazınca önerilen hazır istemler.
  final List<Istem> istemler;

  /// Klavyeden (Gboard'un panosu, çıkartma, GIF) eklenen resim.
  final void Function(String ad, Uint8List veri)? icerikEklendi;

  /// Yapıştırılan resim ya da dosyalar (Ctrl+V, Yapıştır menüsü).
  final void Function(List<PanoDosyasi>)? dosyaYapistir;

  final TextEditingController denetleyici;
  final VoidCallback gonder;
  final VoidCallback? durdur;
  final bool calisiyor;
  final VoidCallback? ekle;
  final List<String> ekler;
  final void Function(String)? ekKaldir;
  final bool ekYukleniyor;

  /// Araç satırının solundaki düğmeler (model seçici gibi); sığmazsa kısalır.
  final List<Widget> cipler;

  /// Gönder düğmesinin hemen solundaki düğmeler (onay biçimi gibi).
  final List<Widget> sagda;
  final String? ipucu;
  final bool gonderilebilir;
  final FocusNode? odak;
  final bool otomatikOdak;

  /// Boşken metin alanının yüksekliği (satır).
  final int enAzSatir;

  @override
  State<MesajKutusu> createState() => _MesajKutusuState();
}

class _MesajKutusuState extends State<MesajKutusu> {
  late final FocusNode _odak = widget.odak ?? FocusNode();
  bool _odakta = false;

  bool get _enterGonderir =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    _odak.addListener(_odakDegisti);
    _odak.onKeyEvent = (node, e) {
      if (_enterGonderir &&
          e is KeyDownEvent &&
          e.logicalKey == LogicalKeyboardKey.enter &&
          !HardwareKeyboard.instance.isShiftPressed) {
        unawaited(_gonder());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    widget.denetleyici.addListener(_yenile);
  }

  /// Mikrofonla yazma sürerken açık.
  Dikte? _dikte;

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
    // Kendiliğinden durdu (uzun sessizlik, ağ): duyulan kutuda kalır.
    final neden = d.hata;
    _dikteKapat(d.metin);
    if (neden != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(neden)));
    }
  }

  /// [duyulan] kutudaki yazının sonuna eklenir; kutudaki silinmez.
  void _dikteKapat(String duyulan) {
    final d = _dikte;
    _dikte = null;
    d?.removeListener(_dikteDegisti);
    // Kendi bildiriminin içinden kapatılıyor olabilir.
    if (d != null) scheduleMicrotask(d.dispose);
    if (duyulan.isNotEmpty) {
      final m = Dikte.ekle(widget.denetleyici.text, duyulan);
      widget.denetleyici.value = TextEditingValue(
        text: m,
        selection: TextSelection.collapsed(offset: m.length),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _dikteBitir({bool gonder = false}) async {
    final d = _dikte;
    if (d == null || d.bitiyor) return;
    d.removeListener(_dikteDegisti);
    final m = await d.bitir();
    if (!mounted || _dikte != d) return;
    _dikteKapat(m);
    if (gonder &&
        widget.gonderilebilir &&
        (widget.denetleyici.text.trim().isNotEmpty ||
            widget.ekler.isNotEmpty)) {
      unawaited(_gonder());
    }
  }

  void _dikteVazgec() {
    unawaited(_dikte?.vazgec());
    _dikteKapat('');
  }

  bool get _dosyaYapisir => widget.dosyaYapistir != null && Pano.yapistirilir;

  /// Süren yapıştırma: hemen ardından gönderilen mesaj onu bekler.
  Future<void>? _yapisan;

  Future<void> _gonder() async {
    if (_yapisan case final y?) await y;
    if (mounted && widget.gonderilebilir) widget.gonder();
  }

  Future<void> _yapistir(SelectionChangedCause neden) async {
    final once = _yapisan;
    final y = _yapisan = _yapistirIs(neden, once);
    await y;
    if (identical(_yapisan, y)) _yapisan = null;
  }

  /// Panoda resim ya da dosya varsa eklenir, yoksa metin yapıştırılır.
  Future<void> _yapistirIs(
    SelectionChangedCause neden,
    Future<void>? once,
  ) async {
    if (once != null) await once;
    final dosyalar = await Pano.yapistirilacak();
    if (!mounted) return;
    if (dosyalar.isEmpty) {
      return _odak.context
          ?.findAncestorStateOfType<EditableTextState>()
          ?.pasteText(neden);
    }
    // Okunmadan önce bakılır: büyük dosya belleği doldurmasın.
    final sigan = [
      for (final d in dosyalar)
        if (d.boyut <= Pano.enBuyuk) d,
    ];
    if (sigan.length < dosyalar.length) {
      final buyuk = dosyalar.firstWhere((d) => d.boyut > Pano.enBuyuk);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tx('{ad} çok büyük (en çok 45 MB)', {'ad': buyuk.ad})),
        ),
      );
    }
    if (sigan.isNotEmpty) widget.dosyaYapistir?.call(sigan);
  }

  /// Flutter Yapıştır'ı yalnız panoda metin varken gösterir; resim için de çıksın.
  Widget _menu(BuildContext context, EditableTextState yazi) {
    final ogeler = [...yazi.contextMenuButtonItems];
    if (_dosyaYapisir) {
      final yapistir = ContextMenuButtonItem(
        kind: ContextMenuButtonKind.paste,
        onPressed: () {
          yazi.hideToolbar();
          unawaited(_yapistir(SelectionChangedCause.toolbar));
        },
      );
      final i = ogeler.indexWhere((o) => o.kind == yapistir.kind);
      if (i >= 0) {
        ogeler[i] = yapistir;
      } else {
        final kes = ogeler.lastIndexWhere(
          (o) =>
              o.kind == ContextMenuButtonKind.cut ||
              o.kind == ContextMenuButtonKind.copy,
        );
        ogeler.insert(kes + 1, yapistir);
      }
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: yazi.contextMenuAnchors,
      buttonItems: ogeler,
    );
  }

  void _odakDegisti() => setState(() => _odakta = _odak.hasFocus);
  void _yenile() => setState(() {});

  @override
  void dispose() {
    if (_dikte case final d?) {
      d.removeListener(_dikteDegisti);
      unawaited(d.vazgec());
      d.dispose();
    }
    widget.denetleyici.removeListener(_yenile);
    _odak.removeListener(_odakDegisti);
    if (widget.odak == null) _odak.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final dolu =
        widget.denetleyici.text.trim().isNotEmpty || widget.ekler.isNotEmpty;
    // Kutunun tamamı tek bir dokunma bölgesi: içindeki düğmeler (gönder,
    // model…) klavyeyi kapatmaz; dışına dokunmak kapatır.
    return TextFieldTapRegion(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          color: r.surfaceContainerLow,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: _odakta ? r.primary.withValues(alpha: .5) : r.outlineVariant,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: r.brightness == Brightness.dark ? .25 : .05,
              ),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.ekler.isNotEmpty || widget.ekYukleniyor)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final e in widget.ekler)
                      InputChip(
                        avatar: const Icon(Icons.attach_file, size: 14),
                        label: Text(e.yolAdi),
                        onDeleted: () => widget.ekKaldir?.call(e),
                      ),
                    if (widget.ekYukleniyor)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                  ],
                ),
              ),
            if (_dikte case final d?)
              DikteSeridi(
                dikte: d,
                once: widget.denetleyici.text,
                enAzSatir: widget.enAzSatir,
                vazgec: _dikteVazgec,
                birak: _dikteBitir,
                gonder: widget.gonderilebilir
                    ? () => _dikteBitir(gonder: true)
                    : null,
              )
            else ...[
              ..._oneriler(t),
              Actions(
                actions: {
                  if (_dosyaYapisir)
                    PasteTextIntent: CallbackAction<PasteTextIntent>(
                      onInvoke: (i) => unawaited(_yapistir(i.cause)),
                    ),
                },
                child: TextField(
                  controller: widget.denetleyici,
                  focusNode: _odak,
                  autofocus: widget.otomatikOdak,
                  minLines: widget.enAzSatir,
                  maxLines: 12,
                  textInputAction: TextInputAction.newline,
                  onTapOutside: (_) => _odak.unfocus(),
                  contextMenuBuilder: _menu,
                  contentInsertionConfiguration: widget.icerikEklendi == null
                      ? null
                      : ContentInsertionConfiguration(
                          onContentInserted: (icerik) {
                            final veri = icerik.data;
                            if (veri == null || veri.isEmpty) return;
                            final uzanti = icerik.mimeType.split('/').last;
                            widget.icerikEklendi!(
                              'klavye_${DateTime.now().millisecondsSinceEpoch}.$uzanti',
                              veri,
                            );
                          },
                        ),
                  style: t.textTheme.bodyLarge?.copyWith(
                    fontSize: 16,
                    height: 1.45,
                  ),
                  decoration: InputDecoration(
                    hintText: widget.ipucu ?? tx('Mesaj yaz'),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 8, 8),
                child: AracSatiri(
                  sol: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.ekle != null)
                        _Yuvarlak(
                          ipucu: tx('Dosya ekle'),
                          onTap: widget.ekle,
                          child: Icon(
                            Icons.add,
                            size: 22,
                            color: r.onSurfaceVariant,
                          ),
                        )
                      else
                        const SizedBox(width: 4),
                      Flexible(
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: widget.cipler,
                        ),
                      ),
                    ],
                  ),
                  sag: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ...widget.sagda,
                      if (Dikte.destekleniyor)
                        // Konuşma açıkken mikrofon onundur.
                        ValueListenableBuilder(
                          valueListenable: SesliKonusma.herhangiAcik,
                          builder: (context, konusuyor, _) => _Yuvarlak(
                            ipucu: tx('Mikrofonla yaz'),
                            onTap: konusuyor ? null : _dikteAc,
                            child: Icon(
                              Icons.mic_none_rounded,
                              size: 22,
                              color: konusuyor ? r.outline : r.onSurfaceVariant,
                            ),
                          ),
                        ),
                      const SizedBox(width: 4),
                      if (widget.calisiyor && widget.durdur != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: _Yuvarlak(
                            ipucu: tx('Durdur'),
                            onTap: widget.durdur,
                            cerceve: r.outline.withValues(alpha: .5),
                            zemin: r.surface,
                            child: Icon(
                              Icons.stop_rounded,
                              size: 18,
                              color: r.onSurface,
                            ),
                          ),
                        ),
                      _Yuvarlak(
                        ipucu: _enterGonderir
                            ? tx('Gönder (Enter)')
                            : tx('Gönder'),
                        onTap: dolu && widget.gonderilebilir ? _gonder : null,
                        zemin: dolu && widget.gonderilebilir
                            ? r.onSurface
                            : r.surfaceContainerHighest,
                        child: Icon(
                          Icons.arrow_upward_rounded,
                          size: 20,
                          color: dolu && widget.gonderilebilir
                              ? r.surface
                              : r.outline,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

extension on _MesajKutusuState {
  /// "/" ile başlayan yazıya uyan istemler; seçilince metin istemle değişir.
  List<Widget> _oneriler(ThemeData t) {
    final uyan = istemAra(widget.istemler, widget.denetleyici.text);
    if (uyan.isEmpty) return const [];
    return [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(top: 6),
          children: [
            for (final i in uyan)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                leading: Icon(
                  Icons.bolt_rounded,
                  size: 18,
                  color: t.colorScheme.primary,
                ),
                title: Text('/${i.ad}'),
                subtitle: Text(
                  i.metin,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () {
                  widget.denetleyici.value = TextEditingValue(
                    text: i.metin,
                    selection: TextSelection.collapsed(offset: i.metin.length),
                  );
                  _odak.requestFocus();
                },
              ),
          ],
        ),
      ),
      Divider(height: 1, color: t.colorScheme.outlineVariant),
    ];
  }
}

class _Yuvarlak extends StatelessWidget {
  const _Yuvarlak({
    required this.child,
    required this.onTap,
    required this.ipucu,
    this.zemin,
    this.cerceve,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String ipucu;
  final Color? zemin;
  final Color? cerceve;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: ipucu,
    child: Material(
      color: zemin ?? Colors.transparent,
      shape: CircleBorder(
        side: cerceve == null ? BorderSide.none : BorderSide(color: cerceve!),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(width: 36, height: 36, child: Center(child: child)),
      ),
    ),
  );
}

/// Mesaj kutusunun üstündeki bağlam seçicisi (proje, çalışma yeri).
class SecimCipi<T> extends StatelessWidget {
  const SecimCipi({
    super.key,
    required this.simge,
    required this.etiket,
    required this.secenekler,
    required this.secildi,
    this.secili,
    this.ipucu,
    this.etkin = true,
  });

  final Widget simge;
  final String etiket;
  final List<(T deger, String ad, String? aciklama, bool etkin)> secenekler;
  final void Function(T) secildi;
  final T? secili;
  final String? ipucu;
  final bool etkin;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return PopupMenuButton<T>(
      tooltip: ipucu ?? '',
      enabled: etkin,
      onSelected: secildi,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final (d, ad, aciklama, e) in secenekler)
          PopupMenuItem<T>(
            value: d,
            enabled: e,
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: d == secili
                      ? Icon(Icons.check, size: 16, color: r.primary)
                      : null,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ad),
                      if (aciklama != null)
                        Text(
                          aciklama,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: r.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: r.surfaceContainerLow,
          border: Border.all(color: r.outlineVariant),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconTheme(
              data: IconThemeData(size: 15, color: r.onSurfaceVariant),
              child: simge,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                etiket,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.labelLarge?.copyWith(
                  color: r.onSurface,
                  fontSize: 13.5,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.expand_more, size: 16, color: r.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Çalışma biçimleri: CLI'ların onay ayarlarına karşılık gelir.
List<(String, String, String, IconData)> get calismaBicimleri => [
  (
    'otomatik',
    tx('Otomatik'),
    tx('Güvenli işleri kendisi onaylar, yalnız riskli olanları sorar'),
    Icons.verified_user_outlined,
  ),
  (
    'sor',
    tx('Sor'),
    tx('Her değişiklik ve komut için onay'),
    Icons.help_outline_rounded,
  ),
  (
    'duzenle',
    tx('Düzenle'),
    tx('Dosya düzenlemeleri serbest, komutlarda sor'),
    Icons.edit_note,
  ),
  (
    'plan',
    tx('Plan'),
    tx('Yalnız okur ve plan yapar'),
    Icons.checklist_rounded,
  ),
  ('serbest', tx('Serbest'), tx('Sormadan çalışır'), Icons.lock_open_rounded),
];

(String, String, String, IconData) bicim(String kod) => calismaBicimleri
    .firstWhere((b) => b.$1 == kod, orElse: () => calismaBicimleri.first);

/// Yazma kutusunun alt satırı: solda model ve çipler, sağda düğmeler. Dar
/// ekranda ya da büyük yazıda sığmazlarsa düğmeler alt satıra iner; model
/// adı "Varsa…" diye kesilmez.
class AracSatiri extends MultiChildRenderObjectWidget {
  AracSatiri({super.key, required Widget sol, required Widget sag})
    : super(children: [sol, sag]);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderAracSatiri();
}

class _AracVerisi extends ContainerBoxParentData<RenderBox> {}

class _RenderAracSatiri extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _AracVerisi>,
        RenderBoxContainerDefaultsMixin<RenderBox, _AracVerisi> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _AracVerisi) child.parentData = _AracVerisi();
  }

  (Size, Offset, Offset) _yerlestir(double enCok, Size sol, Size sag) {
    final en = enCok.isFinite ? enCok : sol.width + sag.width;
    if (sol.width + sag.width <= en) {
      final boy = math.max(sol.height, sag.height);
      return (
        Size(en, boy),
        Offset(0, (boy - sol.height) / 2),
        Offset(en - sag.width, (boy - sag.height) / 2),
      );
    }
    return (
      Size(en, sol.height + sag.height),
      Offset.zero,
      Offset(en - sag.width, sol.height),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final k = BoxConstraints(maxWidth: constraints.maxWidth);
    return constraints.constrain(
      _yerlestir(
        constraints.maxWidth,
        firstChild!.getDryLayout(k),
        lastChild!.getDryLayout(k),
      ).$1,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    firstChild!.getMinIntrinsicWidth(height),
    lastChild!.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild!.getMaxIntrinsicWidth(height) +
      lastChild!.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      getDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  void performLayout() {
    final k = BoxConstraints(maxWidth: constraints.maxWidth);
    final sol = firstChild!..layout(k, parentUsesSize: true);
    final sag = lastChild!..layout(k, parentUsesSize: true);
    final (boyut, solYeri, sagYeri) = _yerlestir(
      constraints.maxWidth,
      sol.size,
      sag.size,
    );
    (sol.parentData! as _AracVerisi).offset = solYeri;
    (sag.parentData! as _AracVerisi).offset = sagYeri;
    size = constraints.constrain(boyut);
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
