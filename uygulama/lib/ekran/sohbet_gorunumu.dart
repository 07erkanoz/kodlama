import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/ajan_ayarlari.dart';
import '../arayuz/arac_kartlari.dart';
import '../arayuz/inceleme_kartlari.dart';
import '../arayuz/inceleyen_secici.dart';
import '../arayuz/kota_karti.dart';
import '../arayuz/markdown.dart';
import '../arayuz/mesaj_kopyala.dart';
import '../arayuz/mesaj_kutusu.dart';
import '../arayuz/ortak.dart';
import '../arayuz/plan_karti.dart';
import '../arayuz/ssh_hatasi.dart';
import '../arayuz/yanki/yanki_figur.dart';
import '../arayuz/yanki/yanki_paneli.dart';
import '../model/calisma.dart';
import '../model/widget_akisi.dart';
import '../model/inceleyen.dart';
import '../model/kota_surdurme.dart';
import '../model/sesli_konusma.dart';
import '../model/sohbet.dart';
import '../servis/indirme.dart';
import '../servis/kopru_istemci.dart' show KopruHatasi;
import '../servis/pano.dart';
import '../servis/yerel_dosya.dart';
import 'ayarlar_ekrani.dart';
import 'canli_onizleme.dart';
import 'teslim_karti.dart';
import 'terminal_sayfasi.dart';
import 'onizleme.dart';
import 'tasarim_onizleme.dart';
import 'uygulama_izni.dart';
import 'zamanlanmis_isler.dart';
import '../dil/dil.dart';
import '../model/yol.dart';

/// Sohbetin ekrandaki birimi: tek tek öğeler değil, okunur gruplar.
sealed class _Blok {}

class _KullaniciBlok extends _Blok {
  _KullaniciBlok(this.oge);
  final KullaniciOge oge;
}

class _AjanBasligi extends _Blok {
  _AjanBasligi([this.ajan]);

  /// Oturumun ajanından farklıysa (Yankı'da Claude); yoksa oturumun ajanı.
  final String? ajan;
}

class _MetinBlok extends _Blok {
  _MetinBlok(this.oge);
  final MetinOge oge;
}

class _DusunceBlok extends _Blok {
  _DusunceBlok(this.oge);
  final DusunceOge oge;

  /// Tur yazılı yanıt vermeden bitti: ajanın son sözü bu düşünce.
  bool sonSoz = false;
}

class _EtkinlikBlok extends _Blok {
  _EtkinlikBlok(this.araclar);
  final List<AracOge> araclar;
}

class _OnayBlok extends _Blok {
  _OnayBlok(this.oge);
  final OnayOge oge;
}

class _DosyaBlok extends _Blok {
  /// Yol → son hali. Harita: tek turda binlerce dosya gelebilir, her dosyada
  /// listeyi baştan taramak uygulamayı dondurur.
  final dosyalar = <String, DosyaOge>{};
  void ekle(DosyaOge o) {
    dosyalar.remove(o.yol); // en son değişen sona geçsin
    dosyalar[o.yol] = o;
  }
}

class _BittiBlok extends _Blok {
  _BittiBlok(this.oge, this.yanit);
  final BittiOge oge;

  /// Bu turda ajanın yazdığı metinler, Markdown olarak (kopyalamak için).
  final String yanit;
}

class _GecisBlok extends _Blok {
  _GecisBlok(this.oge);
  final GecisOge oge;
}

class _IncelemeBlok extends _Blok {
  _IncelemeBlok(this.oge);
  final IncelemeOge oge;
}

class _IncelemeSonucBlok extends _Blok {
  _IncelemeSonucBlok(this.oge);
  final IncelemeSonucOge oge;
}

class _IncelemeIletildiBlok extends _Blok {
  _IncelemeIletildiBlok(this.oge);
  final KullaniciOge oge;
}

class _TerminalIstekBlok extends _Blok {
  _TerminalIstekBlok(this.oge);
  final TerminalIstekOge oge;
}

class _TeslimBlok extends _Blok {
  _TeslimBlok(this.oge);
  final TeslimOge oge;
}

class _OnizlemeBlok extends _Blok {
  _OnizlemeBlok(this.oge);
  final OnizlemeOge oge;
}

/// Köprü araçlarının kartı: izleme, zamanlama ya da tablo.
class _AracKartiBlok extends _Blok {
  _AracKartiBlok(this.oge);
  final Oge oge;
}

class _PlanBlok extends _Blok {
  _PlanBlok(this.oge);
  final PlanOge oge;
}

class _TurKaydiBlok extends _Blok {
  _TurKaydiBlok(this.oge);
  final TurKaydiOge oge;
}

class _SikistirmaBlok extends _Blok {
  _SikistirmaBlok(this.oge);
  final SikistirmaOge oge;
}

class _UyariBlok extends _Blok {
  _UyariBlok(this.metin, {this.bilgi = false, this.ssh, this.kur});
  final String metin;
  final bool bilgi;
  final Map<String, dynamic>? ssh;
  final Map<String, dynamic>? kur;
}

List<_Blok> _bloklar(List<Oge> ogeler, String ajan) {
  final out = <_Blok>[];
  // Ajan başlığı yalnız ilk yanıtta ve konuşan ajan değişince (Yankı'da
  // Codex ↔ Claude) görünür; her turda tekrarlanmaz.
  var ilk = true;
  String? kaynak;
  final turMetni = <String>[];
  _DusunceBlok? sonDusunce;
  for (final o in ogeler) {
    // Yankı'da aynı turda Codex ve Claude konuşabilir: ajan değişince başlık
    // Bekleyen onay akışta değil, yazma kutusunun üstünde durur.
    if (o is OnayOge && !o.kapandi) continue;
    if (o is! KullaniciOge &&
        o is! DosyaOge &&
        o is! BittiOge &&
        o is! SikistirmaOge &&
        o is! IncelemeOge &&
        o is! IncelemeSonucOge &&
        o is! PlanOge &&
        o is! GecisOge &&
        (ilk || (o.kaynak ?? ajan) != kaynak)) {
      out.add(_AjanBasligi(o.kaynak));
      kaynak = o.kaynak ?? ajan;
      ilk = false;
    }
    switch (o) {
      case KullaniciOge(inceleme: _?):
        out.add(_IncelemeIletildiBlok(o));
        turMetni.clear();
        // Ajan başlığı düzeltme turunda yeniden görünsün.
        ilk = true;
      case KullaniciOge():
        out.add(_KullaniciBlok(o));
        turMetni.clear();
        sonDusunce = null;
      case IncelemeOge():
        out.add(_IncelemeBlok(o));
        ilk = true;
      case IncelemeSonucOge():
        out.add(_IncelemeSonucBlok(o));
      case MetinOge():
        out.add(_MetinBlok(o));
        if (o.metin.trim().isNotEmpty) turMetni.add(o.metin.trim());
      case DusunceOge():
        out.add(sonDusunce = _DusunceBlok(o));
      case AracOge():
        if (out.lastOrNull case _EtkinlikBlok(:final araclar)) {
          araclar.add(o);
        } else {
          out.add(_EtkinlikBlok([o]));
        }
      case OnayOge():
        out.add(_OnayBlok(o));
      case DosyaOge():
        final son = out.lastOrNull;
        final blok = son is _DosyaBlok ? son : _DosyaBlok();
        if (!identical(son, blok)) out.add(blok);
        blok.ekle(o);
      case BittiOge():
        if (turMetni.isEmpty) sonDusunce?.sonSoz = true;
        sonDusunce = null;
        out.add(_BittiBlok(o, turMetni.join('\n\n')));
        turMetni.clear();
      case GecisOge():
        // "Buradan sonrası Codex": ajan başlığının yerini tutar.
        out.add(_GecisBlok(o));
        kaynak = o.ajan;
        ilk = false;
        turMetni.clear();
      case TerminalIstekOge():
        out.add(_TerminalIstekBlok(o));
      case TeslimOge():
        out.add(_TeslimBlok(o));
      case OnizlemeOge():
        out.add(_OnizlemeBlok(o));
      case IzlemeOge() || ZamanlamaOge() || TabloOge():
        out.add(_AracKartiBlok(o));
      case PlanOge():
        out.add(_PlanBlok(o));
      case TurKaydiOge():
        out.add(_TurKaydiBlok(o));
      case UyariOge():
        out.add(_UyariBlok(o.metin, bilgi: o.bilgi, ssh: o.ssh, kur: o.kur));
      case SikistirmaOge():
        out.add(_SikistirmaBlok(o));
    }
  }
  return _katla(out);
}

/// Claude masaüstündeki düzen: ajanın ara notları ve düşünceleri akışta
/// sırasıyla görünür (düşünce ayara göre açık durur ya da bitince katlanır),
/// araç adımları aralarında tek satırlık özet olarak durur. Yalnız tur kaydı
/// bitiş satırının altına taşınır; boş metinler atılır.
List<_Blok> _katla(List<_Blok> bloklar) {
  final out = <_Blok>[];
  // Tur kaydı ajanın "bitti"sinden hemen önce gelir: bitiş satırının altına.
  _TurKaydiBlok? kayit;
  for (final b in bloklar) {
    switch (b) {
      case _TurKaydiBlok():
        kayit = b;
      case _MetinBlok(:final oge) when oge.metin.trim().isEmpty:
        break;
      case _KullaniciBlok() || _IncelemeIletildiBlok():
        if (kayit != null) out.add(kayit);
        kayit = null;
        out.add(b);
      case _BittiBlok():
        out.add(b);
        if (kayit != null) out.add(kayit);
        kayit = null;
      default:
        out.add(b);
    }
  }
  if (kayit != null) out.add(kayit);
  return out;
}

final _yolDeseni = RegExp(r'''/[^\s"'`<>()]+''');

/// Göreli bir bağlantıyı çözer. Ajan oturum klasörünün dışında (başka bir
/// depoda) çalışmış olabilir: önce sohbette geçen tam yollardan bu göreli
/// yolla biteni, sonra kardeş bir proje klasöründe aynı alt klasörü içeren
/// bir kök aranır; yoksa oturum klasörüne göre.
String goreliBaglantiCoz(String goreli, String cwd, List<Oge> ogeler) {
  // Bütün sohbet taranır (en yeniden geriye): uzun oturumlarda dosyanın
  // okunduğu ya da yazıldığı adım çok geride kalabilir.
  final ilk = goreli.yolParcalari.firstOrNull ?? '';
  final kardesAra = goreli.contains(RegExp(r'[\\/]')) && ilk.isNotEmpty;
  // yalnız oturum klasörünün kardeşleri (ör. Projeler/LifeosArch-yedek):
  // /usr/lib gibi alakasız yerler göreli bağlantıyı kaçırmasın
  final ust = cwd.ustYol;
  String? kardes;
  String? bak(String y) {
    if (y.endsWith('/$goreli')) return y;
    if (kardesAra &&
        kardes == null &&
        !y.startsWith('$cwd/') &&
        y.startsWith('$ust/')) {
      final i = y.indexOf('/$ilk/');
      if (i > 0) kardes = '${y.substring(0, i)}/$goreli';
    }
    return null;
  }

  for (final o in ogeler.reversed) {
    final metin = switch (o) {
      DosyaOge(:final yol) => yol,
      AracOge(:final ozet, :final girdi) => '$ozet $girdi',
      MetinOge(:final metin) => metin,
      _ => null,
    };
    if (metin == null) continue;
    for (final m in _yolDeseni.allMatches(metin)) {
      final bulunan = bak(m.group(0)!);
      if (bulunan != null) return bulunan;
    }
  }
  return kardes ?? '$cwd/$goreli';
}

/// Proje klasörünü yoldan atar, komutun başındaki `cd PROJE &&` önekini gizler.
String kisaYol(String s, String? kok) {
  if (kok == null || kok.isEmpty) return s;
  final k = kok.endsWith('/') ? kok.substring(0, kok.length - 1) : kok;
  var x = s;
  for (final on in ['cd $k && ', 'cd "$k" && ', "cd '$k' && "]) {
    if (x.startsWith(on)) x = x.substring(on.length);
  }
  return x.replaceAll('$k/', '');
}

/// Bir grup aracın özeti: "7 komut çalıştırdı, 2 dosya okudu".
String aracOzeti(List<AracOge> a) {
  final say = <String, int>{};
  for (final x in a) {
    final ad = aracGorunumu(x.ad).$1;
    say[ad] = (say[ad] ?? 0) + 1;
  }
  return say.entries
      .map(
        (e) => switch ((e.key, e.value)) {
          ('Komut', 1) => tx('1 komut çalıştırdı'),
          ('Komut', final n) => tx('{n} komut çalıştırdı', {'n': n}),
          ('Okudu', 1) => tx('1 dosya okudu'),
          ('Okudu', final n) => tx('{n} dosya okudu', {'n': n}),
          ('Yazdı', 1) => tx('1 dosya yazdı'),
          ('Yazdı', final n) => tx('{n} dosya yazdı', {'n': n}),
          ('Düzenledi', 1) => tx('1 düzenleme'),
          ('Düzenledi', final n) => tx('{n} düzenleme', {'n': n}),
          ('Dosya aradı', 1) => tx('1 dosya araması'),
          ('Dosya aradı', final n) => tx('{n} dosya araması', {'n': n}),
          ('İçerik aradı', 1) => tx('1 içerik araması'),
          ('İçerik aradı', final n) => tx('{n} içerik araması', {'n': n}),
          ("Web'de aradı", 1) => tx('1 web araması'),
          ("Web'de aradı", final n) => tx('{n} web araması', {'n': n}),
          ('Sayfa okudu', 1) => tx('1 sayfa okudu'),
          ('Sayfa okudu', final n) => tx('{n} sayfa okudu', {'n': n}),
          ('Plan', _) => tx('planı güncelledi'),
          (final ad, 1) => aracEtiketi(ad),
          (final ad, final n) => '${aracEtiketi(ad)} ×$n',
        },
      )
      .join(', ');
}

/// Sohbet: ajanın yazdıkları zengin metin; araç adımları tek bir etkinlik
/// satırında; düzenlemeler ve onaylar diff olarak; üretilen dosyalar
/// önizlenebilir çipler olarak.
class SohbetGorunumu extends StatefulWidget {
  const SohbetGorunumu({
    super.key,
    required this.calisma,
    required this.sohbet,
    this.dosyaAc,
  });

  final Calisma calisma;
  final Sohbet sohbet;
  final void Function(String yol)? dosyaAc;

  @override
  State<SohbetGorunumu> createState() => _SohbetGorunumuState();
}

class _SohbetGorunumuState extends State<SohbetGorunumu> {
  final _yazi = TextEditingController();
  final _yaziOdak = FocusNode();
  final _ekler = <String>[];
  final _kaydirma = _CapaKaydirma();
  final _altta = ValueNotifier(true);
  bool _ekYukleniyor = false;

  // Okuma yerini koruma: liste ters (0 en alt) olduğundan alttaki yanıt uzadıkça
  // yukarıdaki her şey yukarı kayar. Kullanıcı yukarı çıktıysa, ekranın üstündeki
  // öğe ve altındakiler büyüdükçe kaydırma aynı karede o kadar düzeltilir
  // (_CapaKutusu); yalnız en alttayken yanıt izlenir.
  late final _capa = _CapaYonetici(_kaydirma);
  final _listeAnahtari = GlobalKey();
  bool _capaBekliyor = false;
  bool _icerikDegisti = false;

  /// Yukarıdayken yeni içerik geldi: "en alta in" düğmesi bunu söyler.
  final _yeniVar = ValueNotifier(false);

  Sohbet get s => widget.sohbet;

  /// Düğmenin işi ulaşmadıysa (bağlantı yok) sessiz kalmaz, söyler.
  Future<void> _soyle(Future<void> Function() is_) async {
    try {
      await is_();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tx('Köprüye ulaşmadı: {e}', {'e': e}))),
        );
    }
  }

  void _taslakYaz() => widget.calisma.taslakYaz(s.id, _yazi.text, _ekler);

  /// Çapraz inceleme (köprü 0.20+): yerel proje oturumlarında.
  bool get _incelemeVar =>
      widget.calisma.yetenek('inceleme') &&
      !s.yanki &&
      !s.asistan &&
      s.sunucu == null;

  /// Onaylarda "Bu projede hep" seçeneği (Asistan bir projeye bağlı değil).
  bool get _projeIzniVar => widget.calisma.yetenek('proje_izni') && !s.asistan;

  @override
  void initState() {
    super.initState();
    if (widget.calisma.taslaklar[s.id] case final t?) {
      _yazi.text = t.metin;
      _ekler.addAll(t.ekler);
    }
    // Ekran değişince (katlama) yenisi eskisi kapanmadan kurulur: her değişiklikte saklanır.
    _yazi.addListener(_taslakYaz);
    widget.calisma.paylasim.addListener(_paylasimiAl);
    WidgetsBinding.instance.addPostFrameCallback((_) => _paylasimiAl());
    widget.sohbet.addListener(_ulasmayaniAl);
    widget.sohbet.addListener(_terminalIstegiBak);
    widget.sohbet.addListener(_incelemeyeBak);
    WidgetsBinding.instance.addPostFrameCallback((_) => _terminalIstegiBak());
    WidgetsBinding.instance.addPostFrameCallback((_) => _ulasmayaniAl());
    // Liste ters: 0 en alt. Biraz yukarı çıkınca "en alta in" düğmesi görünür.
    _kaydirma.addListener(() {
      _altta.value = !_kaydirma.hasClients || _kaydirma.offset < 400;
      if (_enAltta) _yeniVar.value = false;
      _capaIste();
    });
  }

  bool get _enAltta => !_kaydirma.hasClients || _kaydirma.offset <= 2;

  /// Kare çizildikten sonra: ekranın üstündeki öğeyi bul, öğe sayısını kaydet;
  /// yukarıdayken içerik değiştiyse "yeni" de.
  void _capaIste() {
    if (_capaBekliyor) return;
    _capaBekliyor = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _capaBekliyor = false;
      if (!mounted) return;
      _capa.ustSira = _ustSira();
      if (_icerikDegisti && !_enAltta) _yeniVar.value = true;
      _icerikDegisti = false;
      _eskileriIste();
    });
  }

  /// Başa yaklaşıldıysa (ya da ekran dolmadıysa) önceki bölüm gelir.
  void _eskileriIste() {
    if (!s.eskiVar || s.eskiHatasi != null || !_kaydirma.hasClients) return;
    if (_boyBayat) {
      // Çizilmiş öğeler değişmedikçe liste yeni boyunu hesaplamaz: hesaplatılıp
      // öyle bakılır, yoksa bütün eski bölümler peş peşe istenir.
      _boyBayat = false;
      void bak(RenderObject o) {
        if (o is RenderSliverMultiBoxAdaptor) return o.markNeedsLayout();
        o.visitChildren(bak);
      }

      final liste = _listeAnahtari.currentContext?.findRenderObject();
      if (liste != null) bak(liste);
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted) _eskileriIste();
        })
        ..scheduleFrame();
      return;
    }
    final k = _kaydirma.position;
    if (!k.hasContentDimensions || k.extentAfter > 1500) return;
    unawaited(s.eskileriYukle());
  }

  /// Bir önceki çizimdeki geçmiş: eski bölüm başa eklenince öğelerin sırası
  /// kaymasın diye sayım [_taban]'dan başlar (eksiye iner).
  int _kurulum = 0, _basaEklenen = 0, _taban = 0;
  Oge? _sonOge;
  bool _boyBayat = false;

  /// Yalnız başa eski bölüm eklendiyse true.
  bool _tabaniHesapla(int blokSayisi) {
    final son = s.ogeler.lastOrNull;
    final ek = s.basaEklenen - _basaEklenen;
    if (s.kurulum != _kurulum) {
      _taban = 0;
      _capa.sifirla();
    } else if (ek > 0) {
      // Aynı karede sona da öğe gelmiş olabilir: başa eklenenler ayrı sayılır.
      _taban -= blokSayisi - _bloklar(s.ogeler.sublist(ek), s.ajan).length;
    }
    if (ek > 0) _boyBayat = true;
    final basa = ek > 0 && identical(son, _sonOge);
    _kurulum = s.kurulum;
    _basaEklenen = s.basaEklenen;
    _sonOge = son;
    return basa;
  }

  /// Ekranın üst kenarındaki (ya da onu kesen) öğenin kronolojik sırası.
  int? _ustSira() {
    final liste = _listeAnahtari.currentContext?.findRenderObject();
    if (liste is! RenderBox || !liste.hasSize) return null;
    final vUst = liste.localToGlobal(Offset.zero).dy;
    int? sira;
    double? enUst;
    for (final e in _capa.kutular.entries) {
      final k = e.value;
      if (!k.attached || !k.hasSize) continue;
      final ust = k.localToGlobal(Offset.zero).dy;
      if (ust + k.size.height <= vUst) continue; // tamamen ekranın üstünde
      if (enUst == null || ust < enUst) {
        enUst = ust;
        sira = e.key;
      }
    }
    return sira;
  }

  void _enAlta() {
    _yeniVar.value = false;
    if (!_kaydirma.hasClients) return;
    _kaydirma.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  /// Ajan kullanıcının çalıştıracağı bir komut hazırladı: sohbet ekrandaysa
  /// terminal kendiliğinden açılır (her istek için bir kez; köprüde hâlâ
  /// yaşıyorsa). Değilse bildirim gelir, dokununca sohbet ve terminal açılır.
  final _acilanTerminaller = <String>{};
  void _terminalIstegiBak() {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    for (final o in s.ogeler.whereType<TerminalIstekOge>()) {
      if (o.durum != 'bekliyor' || !_acilanTerminaller.add(o.tid)) continue;
      unawaited(_terminaliAc(o, yalnizCanliysa: true));
    }
  }

  Future<void> _terminaliAc(
    TerminalIstekOge o, {
    bool yalnizCanliysa = false,
  }) async {
    if (yalnizCanliysa) {
      try {
        final g = await widget.calisma.istemci.iste('terminal_gecmis', {
          'tid': o.tid,
        });
        if (g['canli'] != true) return;
      } catch (_) {
        return; // köprü yeniden başlamış: terminal yok
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TerminalSayfasi(
          calisma: widget.calisma,
          cwd: s.cwd,
          oturum: widget.calisma.acikTerminal(o.tid),
          baslik: o.sunucu == null ? 'Terminal' : 'Terminal · ${o.sunucu}',
          ipucu: o.durum == 'bekliyor'
              ? tx(
                  '{ajan} bu komutu senin çalıştırmanı istiyor: '
                  'inceleyip Enter\'a bas; istenirse parolanı gir. '
                  'Sonuç {ajana} döner.',
                  {'ajan': ajanKisaAdi(s.ajan), 'ajana': ajanaYonelme(s.ajan)},
                )
              : null,
        ),
      ),
    );
  }

  /// Gönderilmiş mesajı yazma kutusuna al: düzenleyip yeni mesaj olarak gönder.
  void _duzenle(KullaniciOge o) {
    _yazi.value = TextEditingValue(
      text: o.metin,
      selection: TextSelection.collapsed(offset: o.metin.length),
    );
    setState(() {
      _ekler
        ..clear()
        ..addAll(o.ekler);
    });
    _yaziOdak.requestFocus();
  }

  /// Son yanıtın altındaki düğmenin inceleyeni: bu sohbette seçilen, sohbetin
  /// inceleme ayarı, en son seçilen; hazır değillerse hazır bir başkası.
  String get _inceleyen => inceleyenSec(
    widget.calisma.ajanlarBurada(s.sunucu),
    yazan: s.ajan,
    gemini: s.sunucu == null && widget.calisma.yetenek('gemini_ajan'),
    istenen: [
      s.elleInceleyen,
      if (_incelemeVar) s.inceleme?['ajan'] as String?,
      widget.calisma.ayarlar.sonInceleyen,
    ],
    dolu: (a) {
      final asil = s.kotaOncesi;
      if (asil?.ajan == a && asil!.acilis != null) return !asil.acildi;
      return !anahtarliAjan(a) &&
          s.sunucu == null &&
          kotaDurumu(widget.calisma.guncelKotalar, a)?.bos == 0;
    },
  );

  /// İstek yoldayken düğme bekler: iki dokunuş iki inceleme başlatmasın.
  bool _inceletiliyor = false;

  Future<void> _incelet(String yanit) async {
    if (_inceletiliyor) return;
    setState(() => _inceletiliyor = true);
    try {
      await _oneriyeIncelet(yanit);
    } finally {
      if (mounted) setState(() => _inceletiliyor = false);
    }
  }

  Future<void> _oneriyeIncelet(String yanit) async {
    final ajan = _inceleyen;
    if (s.sunucu case final sunucu?) {
      // Düğme çizilirken sunucuda hangi ajanların olduğu bilinmiyordu.
      await widget.calisma.sunucuAjanlariGetir(sunucu);
      if (!mounted) return;
      if (_inceleyen != ajan) {
        setState(() {});
        return _inceleyenSec(yanit);
      }
    }
    await _inceletBaslat(ajan, yanit);
  }

  /// "Kime incelettirelim?" listesi; seçilen hemen inceler ve hatırlanır.
  Future<void> _inceleyenSec(String yanit, {IncelemeOge? hatali}) async {
    final ajan = await inceleyenSor(
      context,
      calisma: widget.calisma,
      yazan: s.ajan,
      secili: _inceleyen,
      sunucu: s.sunucu,
      hataAjan: hatali?.ajan,
      hata: hatali?.hata,
      ayarAc: _incelemeVar ? _incelemeAyarlari : null,
    );
    if (ajan == null || !mounted) return;
    widget.calisma.ayarlar.sonInceleyen = ajan;
    setState(() {
      s.elleInceleyen = ajan;
      _inceletiliyor = true;
    });
    try {
      await _inceletBaslat(ajan, yanit);
    } finally {
      if (mounted) setState(() => _inceletiliyor = false);
    }
  }

  void _incelemeAyarlari() {
    if (!mounted) return;
    unawaited(
      incelemePaneliAc(
        context,
        calisma: widget.calisma,
        dinle: s,
        yazan: s.ajan,
        ayar: () => s.inceleme,
        degistir: _incelemeAyarla,
      ),
    );
  }

  Future<void> _incelemeAyarla(Map<String, dynamic>? v) async {
    final m = ScaffoldMessenger.of(context);
    try {
      await s.incelemeAyarla(v);
    } catch (e) {
      m.showSnackBar(
        SnackBar(content: Text(tx('İnceleme ayarlanamadı: {e}', {'e': e}))),
      );
    }
  }

  /// Son yapılan işin son incelemesi; sonra yeni iş istendiyse yok.
  IncelemeOge? get _sonInceleme => s.ogeler.reversed
      .takeWhile((x) => x is! KullaniciOge)
      .whereType<IncelemeOge>()
      .firstOrNull;

  /// Düğmeyle başlatılan inceleme sürerken: ondan önceki son kart ve yanıt.
  ({IncelemeOge? once, String ajan, String yanit})? _beklenenInceleme;

  /// Düğmeyle başlatılan inceleme yapılamadıysa (abonelik yok, kota bitti)
  /// başka bir ajan seçtirir. Kullanıcı bir şey yazıyorsa araya girmez;
  /// karttaki düğme durur.
  void _incelemeyeBak() {
    final b = _beklenenInceleme;
    if (b == null) return;
    final son = _sonInceleme;
    if (son == null || identical(son, b.once) || son.durum == 'basladi') return;
    _beklenenInceleme = null;
    if (son.durum != 'hata' ||
        !son.elle ||
        son.ajan != b.ajan ||
        !mounted ||
        _yazi.text.isNotEmpty ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(son, _sonInceleme)) {
        unawaited(_inceleyenSec(b.yanit, hatali: son));
      }
    });
  }

  Future<void> _inceletBaslat(String ajan, String yanit) async {
    final m = ScaffoldMessenger.of(context);
    final kartla = _incelemeVar;
    try {
      if (kartla) {
        _beklenenInceleme = (once: _sonInceleme, ajan: ajan, yanit: yanit);
        await s.incelet(ajan);
        return;
      }
      await widget.calisma.inceletme(s, yanit, ajan);
    } catch (e) {
      _beklenenInceleme = null;
      m.showSnackBar(
        SnackBar(
          content: Text(tx('İnceleme başlatılamadı: {e}', {'e': e})),
          // Sunucuda oturum açılamadı: başka bir ajan açılabilir.
          action: kartla || !mounted
              ? null
              : SnackBarAction(
                  label: tx('Başka ajan seç'),
                  onPressed: () {
                    if (mounted) unawaited(_inceleyenSec(yanit));
                  },
                ),
        ),
      );
    }
  }

  Future<void> _yenidenGonder(KullaniciOge o) async {
    try {
      await s.gonder(o.metin, ekler: o.ekler);
      _enAlta();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Gönderilemedi: {e}', {'e': e}))),
        );
      }
    }
  }

  /// Başlangıç ekranından gönderilip ulaşmayan ilk mesajı kutuya geri koy.
  void _ulasmayaniAl() {
    final g = widget.sohbet.gonderilemedi;
    if (g == null || !mounted) return;
    widget.sohbet.gonderilemedi = null;
    if (_yazi.text.trim().isEmpty) _yazi.text = g.metin;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tx('Mesaj gönderilemedi: {e}', {'e': g.hata}))),
    );
  }

  Future<void> _ayarla(Map<String, Object?> d) => _soyle(() => s.ayarla(d));

  @override
  void dispose() {
    widget.calisma.paylasim.removeListener(_paylasimiAl);
    widget.sohbet.removeListener(_ulasmayaniAl);
    widget.sohbet.removeListener(_terminalIstegiBak);
    widget.sohbet.removeListener(_incelemeyeBak);
    _yazi.dispose();
    _yaziOdak.dispose();
    _kaydirma.dispose();
    _altta.dispose();
    _yeniVar.dispose();
    super.dispose();
  }

  /// Paylaş menüsünden bu sohbete gönderilen: metin yazma kutusuna, dosyalar ek olur.
  Future<void> _paylasimiAl() async {
    final p = widget.calisma.paylasim.value;
    if (p == null || !mounted || widget.calisma.secili?.id != s.id) return;
    widget.calisma.paylasim.value = null;
    if (p.metin.trim().isNotEmpty) {
      final once = _yazi.text.trim();
      _yazi.text = once.isEmpty ? p.metin.trim() : '$once\n\n${p.metin.trim()}';
    }
    await _yukle([
      for (final d in p.dosyalar) (ad: d.ad, oku: () => yerelDosyaOku(d.yol)),
    ]);
  }

  /// Mesajdaki bir bağlantıya ya da dosya yoluna dokunuldu. Web adresleri
  /// tarayıcıda; HTML sayfaları göreli dosyalarıyla tarayıcıda; diğer
  /// dosyalar (resim, PDF, kod…) uygulamanın önizlemesinde açılır.
  void _dosyaAc(String hedef, {bool yerel = false}) {
    var yol = hedef.trim();
    final adres = Uri.tryParse(yol);
    if (adres != null && yerelAdres(adres)) {
      // ajanın başlattığı geliştirme sunucusu: uygulamanın içinde aç
      onizlemeAc(context, widget.calisma, adres);
      return;
    }
    if (adres != null && (adres.scheme == 'http' || adres.scheme == 'https')) {
      launchUrl(adres, mode: LaunchMode.externalApplication);
      return;
    }
    if (yol.startsWith('file://')) yol = Uri.decodeComponent(yol.substring(7));
    // `a.dart:42`, `a.dart:42:7`, `a.dart#L42` gibi satır ekleri
    yol = yol.replaceFirst(RegExp(r'(#L\d+(-L?\d+)?|(:\d+){1,2})$'), '');
    if (s.sunucu != null && !yerel) {
      final m = ScaffoldMessenger.of(context);
      if (!widget.calisma.yetenek('uzak_dosya')) {
        m.showSnackBar(
          SnackBar(
            content: Text(
              tx(
                '{yol} {sunucu} sunucusunda; önizlemek için köprüyü güncelle.',
                {'yol': yol, 'sunucu': s.sunucu},
              ),
            ),
          ),
        );
        return;
      }
      // Uzak dosya: bu cihaza indirilip yerel önizleyiciyle açılır.
      m.showSnackBar(
        SnackBar(
          content: Text(tx('{ad} sunucudan alınıyor…', {'ad': yol.yolAdi})),
          duration: const Duration(seconds: 2),
        ),
      );
      widget.calisma
          .uzakYerel(s, yol)
          .then(
            (y) {
              if (mounted) _dosyaAc(y, yerel: true);
            },
            onError: (Object e) {
              m.showSnackBar(
                SnackBar(content: Text(tx('Açılamadı: {e}', {'e': e}))),
              );
            },
          );
      return;
    }
    final String tam;
    if (yol.mutlakYol) {
      tam = yol;
    } else if (yol.startsWith('~/')) {
      tam = '${_ev(s.cwd)}${yol.substring(1)}';
    } else {
      final goreli = yol.replaceFirst(RegExp(r'^\./'), '');
      tam = goreliBaglantiCoz(goreli, s.cwd, s.ogeler);
      if (s.eskiVar && !_sohbetteGecer(tam)) {
        // Yol henüz yüklenmemiş bir bölümde geçiyor olabilir.
        unawaited(
          s.yoluBul(goreli).then((y) {
            if (mounted) _dosyaAc(y ?? tam);
          }),
        );
        return;
      }
    }
    final u = tam.split('.').last.toLowerCase();
    if ((u == 'html' || u == 'htm') &&
        widget.calisma.yetenek('tasarim_onizleme')) {
      tasarimAc(context, widget.calisma, [tam], sohbet: s, kardesler: true);
      return;
    }
    if ((u == 'html' || u == 'htm') && !widget.calisma.kopruEski) {
      onizlemeAc(
        context,
        widget.calisma,
        widget.calisma.istemci.sayfaAdresi(tam),
      );
      return;
    }
    if (widget.dosyaAc != null) {
      widget.dosyaAc!(tam);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => OnizlemeSayfasi(calisma: widget.calisma, yol: tam),
        ),
      );
    }
  }

  bool _sohbetteGecer(String yol) => s.ogeler.any(
    (o) => switch (o) {
      DosyaOge(yol: final y) => y == yol,
      AracOge(:final ozet, :final girdi) =>
        ozet.contains(yol) || girdi.contains(yol),
      MetinOge(:final metin) => metin.contains(yol),
      _ => false,
    },
  );

  /// Termux'ta ev klasörü: `/data/data/com.termux/files/home`.
  static String _ev(String cwd) {
    final i = cwd.indexOf('/files/home');
    return i < 0 ? cwd : cwd.substring(0, i + '/files/home'.length);
  }

  bool get _sesVar =>
      s.sesDestekleniyor(widget.calisma.sesKaynagi) &&
      widget.calisma.yetenek('ses');

  void _sesDegistir() {
    final ses = s.ses;
    if (ses.acik) {
      ses.bitir();
    } else {
      final a = widget.calisma.ayarlar;
      widget.calisma.sesiBaslat(s);
      // Yankı görünümünde konuşma doğrudan tam ekran açılır.
      if (a.sesGorunumu != 'sade' && a.sesTamEkran) _yankiEkraniAc();
    }
  }

  List<OnayOge> _bekleyenOnaylar() => [
    for (final o in s.ogeler)
      if (o is OnayOge && !o.kapandi) o,
  ];

  /// Sesli konuşmanın tam ekranı; bekleyen onaylar orada da verilir.
  void _yankiEkraniAc() => Navigator.of(context).push(
    // Figür küçük önizlemeden büyüyerek açılır (Hero); arka plan yumuşakça
    // kararır.
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 520),
      reverseTransitionDuration: const Duration(milliseconds: 380),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        child: child,
      ),
      pageBuilder: (_, _, _) => YankiEkrani(
        ses: s.ses,
        gorunum: widget.calisma.ayarlar.sesGorunumu,
        ekDinle: s,
        ek: (context) {
          final bekleyen = _bekleyenOnaylar();
          if (bekleyen.isEmpty) return const SizedBox.shrink();
          return BekleyenOnaylar(
            onaylar: bekleyen,
            ajan: s.ajan,
            karar: (o, k) => _soyle(() => s.onayla(o, k)),
            projede: _projeIzniVar,
          );
        },
      ),
    ),
  );

  Future<void> _sikistir() async {
    try {
      await s.sikistir();
      _enAlta();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Sıkıştırılamadı: {e}', {'e': e}))),
        );
      }
    }
  }

  /// Süren ek yüklemesi: gönder'e yükleme bitmeden basılırsa mesaj, ek
  /// köprüye inene kadar bekler (ek yarım ya da eksik gitmez).
  Future<void>? _yuklemeIsi;

  Future<void> _gonder() async {
    if (_yuklemeIsi case final is_?) await is_;
    final metin = _yazi.text.trim();
    if (metin.isEmpty && _ekler.isEmpty) return;
    final ekler = List<String>.of(_ekler);
    _yazi.clear();
    setState(_ekler.clear);
    _enAlta(); // gönderen yanıtı görmek ister
    try {
      await s.gonder(metin, ekler: ekler);
    } catch (e) {
      // Ulaşmadı: yazılan metin ve ekler kaybolmasın.
      if (_yazi.text.trim().isEmpty) _yazi.text = metin;
      if (mounted) setState(() => _ekler.addAll(ekler));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Gönderilemedi: {e}', {'e': e}))),
        );
      }
    }
  }

  /// Ekleri köprüye yükler (oturum klasörüne) ve yazma kutusuna ekler.
  Future<void> _yukle(
    List<({String ad, Future<Uint8List> Function() oku})> dosyalar,
  ) async {
    if (dosyalar.isEmpty) return;
    final once = _yuklemeIsi;
    final is_ = _yukleIs(dosyalar, once);
    _yuklemeIsi = is_;
    await is_;
    if (identical(_yuklemeIsi, is_)) _yuklemeIsi = null;
  }

  Future<void> _yukleIs(
    List<({String ad, Future<Uint8List> Function() oku})> dosyalar,
    Future<void>? once,
  ) async {
    if (once != null) await once;
    if (mounted) setState(() => _ekYukleniyor = true);
    try {
      for (final f in dosyalar) {
        final veri = await f.oku();
        // Köprü 64 MB'tan büyük iletide bağlantıyı keser (base64 üçte bir büyütür).
        if (veri.length > 45 * 1024 * 1024) {
          throw KopruHatasi(tx('{ad} çok büyük (en çok 45 MB)', {'ad': f.ad}));
        }
        final yol = await s.ekYukle(f.ad, base64Encode(veri));
        if (mounted) setState(() => _ekler.add(yol));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Ek yüklenemedi: {e}', {'e': e}))),
        );
      }
    } finally {
      if (mounted) setState(() => _ekYukleniyor = false);
    }
  }

  Future<void> _dosyaSec() async {
    final secilen = await FilePicker.pickFiles();
    await _yukle([for (final f in secilen) (ad: f.name, oku: f.readAsBytes)]);
  }

  Future<void> _resimSec(ImageSource kaynak) async {
    final secici = ImagePicker();
    final resimler = kaynak == ImageSource.camera
        ? [?await secici.pickImage(source: kaynak, imageQuality: 85)]
        : await secici.pickMultiImage(imageQuality: 85);
    await _yukle([for (final r in resimler) (ad: r.name, oku: r.readAsBytes)]);
  }

  Future<void> _panodanResim() async {
    final r = await Pano.resim();
    if (r == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tx('Panoda resim yok.'))));
      }
      return;
    }
    await _yukle([(ad: r.ad, oku: () => yerelDosyaOku(r.yol))]);
  }

  /// Köprü diyagram aracını biliyorsa (0.53+) ve sohbet bir kodlama oturumuysa.
  bool get _diyagramVar =>
      widget.calisma.yetenek('diyagram') && !s.yanki && !s.asistan;

  /// Tek dokunuşla diyagram: ne gösterileceği seçilir, ajana hazır istek gider;
  /// ajan diyagram_goster ile animasyonlu diyagramı sohbete koyar.
  Future<void> _diyagram() async {
    HapticFeedback.selectionClick();
    final istekler = [
      (
        Icons.account_tree_outlined,
        tx('Projenin yapısı'),
        tx('Ana parçalar ve aralarındaki bağlantılar'),
        tx(
          'Bu projenin yapısını diyagram_goster ile animasyonlu bir mimari diyagram olarak göster: ana parçalar, aralarındaki bağlantılar, uygun gruplar ve adım adım anlatan hikâye adımları. Kodu okuyarak çıkar, kutu adlarını kısa tut.',
        ),
      ),
      (
        Icons.published_with_changes_rounded,
        tx('Bu sohbette yapılanlar'),
        tx('Değişen parçalar durumlarıyla, adım adım'),
        tx(
          'Bu sohbette yaptıklarını diyagram_goster ile göster: dokunduğun parçaları durumlarıyla (yeni, degisti, silindi, sorun) işaretle, aralarındaki bağlantıları çiz ve ne yaptığını adım adım anlatan hikâye adımları ekle.',
        ),
      ),
      (
        Icons.route_outlined,
        tx('Konuşulan akış'),
        tx('İstek ve cevap ya da iş akışı'),
        tx(
          'Son konuştuğumuz konunun akışını diyagram_goster ile anlat: uygun türü seç (akış ya da sıra diyagramı), adımları sırayla çiz ve hikâye adımları ekle.',
        ),
      ),
    ];
    final secim = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, (simge, ad, alt, _)) in istekler.indexed)
              ListTile(
                leading: Icon(simge),
                title: Text(ad),
                subtitle: Text(alt),
                onTap: () => Navigator.pop(context, i),
              ),
          ],
        ),
      ),
    );
    if (secim == null || !mounted) return;
    _enAlta();
    try {
      await s.gonder(istekler[secim].$4);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Gönderilemedi: {e}', {'e': e}))),
        );
      }
    }
  }

  /// Android'de: dosya, kamera, galeri, pano; diğerlerinde dosya seçici.
  Future<void> _ekSec() async {
    if (!Pano.destekleniyor) return _dosyaSec();
    final secim = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, simge, ad) in [
              (0, Icons.photo_camera_outlined, tx('Fotoğraf çek')),
              (1, Icons.photo_library_outlined, tx('Galeriden resim')),
              (2, Icons.content_paste, tx('Panodaki resim')),
              (3, Icons.attach_file, tx('Dosya')),
            ])
              ListTile(
                leading: Icon(simge),
                title: Text(ad),
                onTap: () => Navigator.pop(context, i),
              ),
          ],
        ),
      ),
    );
    switch (secim) {
      case 0:
        await _resimSec(ImageSource.camera);
      case 1:
        await _resimSec(ImageSource.gallery);
      case 2:
        await _panodanResim();
      case 3:
        await _dosyaSec();
    }
  }

  @override
  Widget build(BuildContext context) {
    _taslakYaz(); // ekler setState ile değişir
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final bloklar = _bloklar(s.ogeler, s.ajan);
        final araclar = ajanAraclari(
          calisma: widget.calisma,
          dinle: s,
          etkin: !s.calisiyor,
          ayar: () =>
              (ajan: s.ajan, model: s.model, effort: s.effort, mod: s.mod),
          modelSec: (v) => _ayarla({
            'model': v,
            'effort': uygunEffort(widget.calisma, s.ajan, v, s.effort),
          }),
          effortSec: (v) => _ayarla({'effort': v}),
          modSec: s.modDegistir,
        );
        final eskiSatiri = s.eskiVar ? 1 : 0;
        final say = bloklar.length + (s.calisiyor ? 1 : 0) + eskiSatiri;
        // İçerik değişti: yukarıdaysak okunan yer korunsun, yeni var denilsin.
        final oncekiSon = _sonOge;
        final basa = _tabaniHesapla(bloklar.length);
        _capa.sayi(bloklar.length + _taban);
        // Yalnız eski bölüm istendi ya da başa eklendiyse "yeni ileti" denmesin.
        if (!basa &&
            (s.calisiyor ||
                !identical(oncekiSon, _sonOge) ||
                !s.eskiYukleniyor && s.eskiHatasi == null)) {
          _icerikDegisti = true;
        }
        _capaIste();
        final bekleyen = _bekleyenOnaylar();
        return Column(
          children: [
            Expanded(
              child: SohbettekiUygulamaIzni(
                calisma: widget.calisma,
                sohbet: s.id,
                child: s.yukleniyor
                    ? const Center(child: CircularProgressIndicator())
                    : bloklar.isEmpty && s.yuklemeHatasi != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                tx('Sohbet yüklenemedi: {e}', {
                                  'e': s.yuklemeHatasi,
                                }),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              FilledButton.tonalIcon(
                                onPressed: s.gecmisiYukle,
                                icon: const Icon(Icons.refresh_rounded),
                                label: Text(tx('Yeniden dene')),
                              ),
                            ],
                          ),
                        ),
                      )
                    : bloklar.isEmpty
                    ? _Bos(sohbet: s)
                    : Stack(
                        children: [
                          ListView.builder(
                            key: _listeAnahtari,
                            controller: _kaydirma,
                            reverse: true,
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                            itemCount: say,
                            // Alta yeni öğe gelince çizilmiş öğeler yeni
                            // sıralarında tanınır: çok yukarıdayken de okunan
                            // yer kaymaz, açık kart açık kalır.
                            findChildIndexCallback: (k) {
                              if (k is! ValueKey<int>) return null;
                              final i =
                                  bloklar.length -
                                  1 -
                                  (k.value - _taban) +
                                  (s.calisiyor ? 1 : 0);
                              return i < 0 || i >= say ? null : i;
                            },
                            itemBuilder: (context, i) {
                              if (s.calisiyor && i == 0) {
                                return _sar(_Calisiyor(sohbet: s));
                              }
                              if (eskiSatiri == 1 && i == say - 1) {
                                return _EskiSatiri(sohbet: s);
                              }
                              final sira =
                                  bloklar.length -
                                  1 -
                                  (i - (s.calisiyor ? 1 : 0));
                              return _Capa(
                                key: ValueKey(sira + _taban),
                                sira: sira + _taban,
                                yonetici: _capa,
                                child: _sar(_blok(bloklar[sira])),
                              );
                            },
                          ),
                          if (s.tazeleniyor)
                            const Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              child: LinearProgressIndicator(minHeight: 2),
                            )
                          else if (s.yuklemeHatasi != null)
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 8,
                              child: Center(
                                child: FilledButton.tonalIcon(
                                  onPressed: s.gecmisiYukle,
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    tx('Yeni iletiler alınamadı, yeniden dene'),
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            right: 0,
                            left: 0,
                            bottom: 8,
                            child: ListenableBuilder(
                              listenable: Listenable.merge([_altta, _yeniVar]),
                              builder: (context, _) {
                                // Yukarıdayken yeni içerik geldiyse düğme hep
                                // görünür ve bunu söyler.
                                final yeni = _yeniVar.value;
                                final gizli = _altta.value && !yeni;
                                return IgnorePointer(
                                  ignoring: gizli,
                                  child: AnimatedOpacity(
                                    opacity: gizli ? 0 : 1,
                                    duration: const Duration(milliseconds: 150),
                                    child: Center(
                                      child: yeni
                                          ? FilledButton.tonalIcon(
                                              onPressed: _enAlta,
                                              icon: const Icon(
                                                Icons.arrow_downward_rounded,
                                                size: 18,
                                              ),
                                              label: Text(
                                                s.calisiyor
                                                    ? tx('Yanıt sürüyor')
                                                    : tx('Yeni ileti'),
                                              ),
                                            )
                                          : IconButton.filledTonal(
                                              tooltip: tx('En alta in'),
                                              onPressed: _enAlta,
                                              icon: const Icon(
                                                Icons.arrow_downward_rounded,
                                              ),
                                            ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
              ),
            ),
            if (bekleyen.isNotEmpty)
              _sar(
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: BekleyenOnaylar(
                    onaylar: bekleyen,
                    ajan: s.ajan,
                    karar: (o, k) => _soyle(() => s.onayla(o, k)),
                    projede: _projeIzniVar,
                  ),
                ),
              ),
            if (_sesVar)
              ListenableBuilder(
                listenable: s.ses,
                builder: (context, _) => s.ses.acik || s.ses.hata != null
                    ? _sar(
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                          child: _SesPaneli(
                            ses: s.ses,
                            gorunum: widget.calisma.ayarlar.sesGorunumu,
                            tamEkran: _yankiEkraniAc,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            if (s.yanki)
              _sar(
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 2,
                    children: [_yankiCipi(), _cihazCipi()],
                  ),
                ),
              ),
            // Claude'un önerdiği sonraki mesaj: dokununca kutuya yazılır.
            if (s.oneri != null && !s.calisiyor)
              ListenableBuilder(
                listenable: _yazi,
                builder: (context, _) => _yazi.text.isNotEmpty
                    ? const SizedBox.shrink()
                    : _sar(
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ActionChip(
                              avatar: const Icon(
                                Icons.lightbulb_outline_rounded,
                                size: 16,
                              ),
                              label: Text(
                                s.oneri!,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onPressed: () {
                                _yazi.text = s.oneri!;
                                _yazi.selection = TextSelection.collapsed(
                                  offset: _yazi.text.length,
                                );
                                _yaziOdak.requestFocus();
                              },
                            ),
                          ),
                        ),
                      ),
              ),
            if (s.kotaOncesi != null)
              _sar(
                DonusSeridi(
                  calisma: widget.calisma,
                  sohbet: s,
                  acildi: () => setState(() {}),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 780),
                    child: MesajKutusu(
                      odak: _yaziOdak,
                      enAzSatir: 2,
                      istemler: widget.calisma.ayarlar.istemler,
                      denetleyici: _yazi,
                      gonder: _gonder,
                      durdur: () => _soyle(s.durdur),
                      calisiyor: s.calisiyor,
                      ekle: _ekSec,
                      ekler: _ekler,
                      ekYukleniyor: _ekYukleniyor,
                      ekKaldir: (e) => setState(() => _ekler.remove(e)),
                      icerikEklendi: (ad, veri) =>
                          _yukle([(ad: ad, oku: () async => veri)]),
                      dosyaYapistir: (dosyalar) => _yukle([
                        for (final d in dosyalar)
                          (ad: d.ad, oku: () => yerelDosyaOku(d.yol)),
                      ]),
                      ipucu: s.calisiyor
                          ? tx('Araya yaz — çalışan işe eklenir')
                          : tx('Devam et…'),
                      // Yankı'da modeller Yankı panelindedir; çipleri kutunun üstünde.
                      cipler: [
                        if (!s.yanki) araclar.model,
                        if (s.baglam?['yuzde'] is num)
                          _BaglamCipi(
                            s.baglam!,
                            sikistir:
                                widget.calisma.yetenek('sikistir') &&
                                    switch (s.ajan) {
                                      'claude' => true,
                                      'codex' => widget.calisma.yetenek(
                                        'sikistir_codex',
                                      ),
                                      'gemini' || 'kendi' =>
                                        widget.calisma.yetenek('sikistir_api'),
                                      _ => false,
                                    } &&
                                    !s.calisiyor
                                ? _sikistir
                                : null,
                          ),
                        if (_incelemeVar)
                          incelemeCipi(
                            calisma: widget.calisma,
                            dinle: s,
                            etkin: !s.calisiyor,
                            yazan: s.ajan,
                            ayar: () => s.inceleme,
                            degistir: _incelemeAyarla,
                          ),
                      ],
                      sagda: [
                        if (_diyagramVar)
                          IconButton(
                            tooltip: tx('Diyagramla göster'),
                            icon: const Icon(Icons.schema_outlined),
                            onPressed: _diyagram,
                          ),
                        araclar.bicim,
                        if (_sesVar)
                          ListenableBuilder(
                            listenable: s.ses,
                            builder: (context, _) => IconButton(
                              tooltip: s.ses.acik
                                  ? tx('Sesli konuşmayı bitir')
                                  : tx('Codex ile sesli konuş'),
                              isSelected: s.ses.acik,
                              icon: const Icon(Icons.graphic_eq_rounded),
                              selectedIcon: const Icon(
                                Icons.graphic_eq_rounded,
                              ),
                              onPressed: _sesDegistir,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Yankı: bütün rollerin seçimi tek çipte. Değişen her seçim bu sohbette
  /// kalır ve yeni Yankı/Asistan oturumlarının varsayılanı olur.
  Widget _yankiCipi() => yankiCipi(
    calisma: widget.calisma,
    dinle: s,
    etkin: !s.calisiyor,
    secim: () => s.yankiSecimi,
    degisti: (yeni) async {
      await s.yankiDegistir(yeni);
      yeni.kaydet(widget.calisma.ayarlar);
    },
  );

  /// Asistan'ın denetlediği cihaz: kayıtlı sunuculardan biri ya da hiçbiri.
  Widget _cihazCipi() {
    final c = widget.calisma;
    final cihaz = s.cihaz;
    final araclar = s.cihazAraclari;
    return SecimCipi<String>(
      simge: s.cihazDegisiyor
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(cihaz == null ? Icons.devices_other : Icons.dns_outlined),
      etiket: cihaz == null
          ? tx('Cihaz seç')
          : tx('Cihaz: {ad}', {'ad': cihaz}),
      ipucu: tx('Asistan hangi cihazı denetlesin'),
      etkin: !s.calisiyor && !s.cihazDegisiyor,
      secili: cihaz ?? '',
      secenekler: [
        ('', tx('Cihaz yok'), tx('Yalnız bu telefondaki araçlar'), true),
        for (final k in c.sunucular)
          (
            k['ad'] as String,
            k['ad'] as String,
            k['ad'] == cihaz && araclar.isNotEmpty
                ? '${k['host']} · ${araclar.map(_aracAdi).join(', ')}'
                : 'SSH · ${k['host']}',
            true,
          ),
      ],
      secildi: (v) async {
        final m = ScaffoldMessenger.of(context);
        try {
          final bulunan = await s.cihazSec(v.isEmpty ? null : v);
          widget.calisma.ayarlar.yankiCihaz = v.isEmpty ? null : v;
          if (v.isEmpty) return;
          m.showSnackBar(
            SnackBar(
              content: Text(
                bulunan.isEmpty
                    ? tx('{ad} bağlandı ama LifeOS araçları bulunamadı.', {
                        'ad': v,
                      })
                    : tx('{ad}: {araclar} bağlandı.', {
                        'ad': v,
                        'araclar': bulunan.map(_aracAdi).join(tx(' ve ')),
                      }),
              ),
            ),
          );
        } catch (e) {
          m.showSnackBar(
            SnackBar(content: Text(tx('Cihaza bağlanılamadı: {e}', {'e': e}))),
          );
        }
      },
    );
  }

  static String _aracAdi(String a) => switch (a) {
    'lifeos' => 'LifeOS',
    'folio' => 'LifeOS Folio',
    _ => a,
  };

  Widget _sar(Widget w) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 780),
      child: SizedBox(width: double.infinity, child: w),
    ),
  );

  /// Yolları kısaltmak için projenin klasörü (uzakta uzak klasör).
  String? get _kok => s.sunucu == null ? s.cwd : s.uzakKlasor;

  /// Kotadan duruş: sondaysa kart; iş sürdüyse ince bir çizgi (hemen ardından
  /// ajan değiştiyse onun çizgisi yeter).
  Widget _kotaBlogu(BittiOge oge, KotaDurusu kota) {
    if (s.kotaKartinda != null && identical(oge, s.sonDurak)) {
      return KotaKarti(
        key: ObjectKey(oge),
        calisma: widget.calisma,
        sohbet: s,
        durus: kota,
      );
    }
    final sonraki = s.ogeler
        .skip(s.ogeler.indexOf(oge) + 1)
        .where((o) => o is! TurKaydiOge && o is! DosyaOge && o is! TeslimOge)
        .firstOrNull;
    return sonraki is GecisOge
        ? const SizedBox.shrink()
        : SohbetCizgisi(
            ajan: kota.ajan,
            metin: tx('{ajanin} kotası doldu', {'ajanin': ajanin(kota.ajan)}),
          );
  }

  Widget _aracKarti(Oge o) {
    final k = widget.calisma.istemci;
    return switch (o) {
      IzlemeOge() => IzlemeKarti(
        key: ValueKey('izleme-${o.id}'),
        oge: o,
        durdur: () => k.iste('izleme_durdur', {'id': o.id}),
      ),
      ZamanlamaOge() => ZamanlamaKarti(
        key: ValueKey('zamanlama-${o.id}'),
        oge: o,
        kaldir: () => k.iste('zaman_sil', {'id': o.id}),
        duzenle: () async {
          final yeni = await zamanlanmisIsDuzenle(
            context,
            widget.calisma,
            o.is_,
          );
          if (yeni != null) await k.iste('zaman_kaydet', {'is': yeni});
        },
      ),
      TabloOge() => TabloKarti(key: ValueKey('tablo-${o.id}'), oge: o),
      _ => const SizedBox.shrink(),
    };
  }

  /// Mesajdan kart çıkarılabilir mi: proje sohbeti ve panoyu bilen köprü.
  bool get _panoVar => widget.calisma.yetenek('pano') && !s.yanki;

  Future<void> _panoyaEkle(String metin) async {
    final m = ScaffoldMessenger.of(context), c = widget.calisma;
    final satirlar = metin.split('\n').where((x) => x.trim().isNotEmpty);
    var baslik = satirlar.isEmpty ? '' : WidgetAkisi.sade(satirlar.first);
    if (baslik.length > 90) baslik = '${baslik.substring(0, 89)}…';
    try {
      final makine = c.etkinMakine;
      final k = await c.panoIste(makine, 'kuyruk_ekle', {
        'pano': true,
        'metin': metin.trim(),
        // Başlık metnin kendisiyse kartta yinelenmesin.
        if (baslik != metin.trim()) 'baslik': baslik,
        'ajan': s.ajan,
        'cwd': s.sunucu == null ? s.cwd : null,
        'sunucu': s.sunucu,
        'uzak_klasor': s.sunucu == null ? null : s.uzakKlasor,
        'kaynak': s.id,
      });
      final id = ((k['gorevler'] as List).last as Map)['id'];
      m
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            persist: false,
            content: Text(tx('İş panosuna eklendi')),
            action: SnackBarAction(
              label: tx('Geri al'),
              onPressed: () => unawaited(
                c
                    .panoIste(makine, 'kuyruk_sil', {'id': id})
                    .then<void>((_) {}, onError: (_) {}),
              ),
            ),
          ),
        );
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text(tx('Yapılamadı: {e}', {'e': e}))));
    }
  }

  Widget _blok(_Blok b) => switch (b) {
    _KullaniciBlok(:final oge) => _KullaniciBalonu(
      oge: oge,
      // Ek her ekran düzeninde tam ekran açılsın (dar ekranda yan panel görünmez).
      dosyaAc: (yol) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => OnizlemeSayfasi(calisma: widget.calisma, yol: yol),
        ),
      ),
      resim: (yol) => kopruResmi(
        widget.calisma.dosyaAnahtari(yol),
        widget.calisma.dosyaAdresi(yol),
      ),
      duzenle: _duzenle,
      panoya: _panoVar ? (m) => unawaited(_panoyaEkle(m)) : null,
      yenidenGonder: _yenidenGonder,
    ),
    _AjanBasligi(:final ajan) => _AjanSatiri(ajan: ajan ?? s.ajan),
    _MetinBlok(:final oge) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Markdown(oge.metin, size: 15, onLink: _dosyaAc, mesaj: true),
    ),
    _DusunceBlok(:final oge, :final sonSoz) => _Dusunce(
      oge: oge,
      hepAcik: widget.calisma.ayarlar.dusunceAcik,
      sonSoz: sonSoz,
      onLink: _dosyaAc,
    ),
    _EtkinlikBlok(:final araclar) => _Etkinlik(araclar: araclar, kok: _kok),
    _OnayBlok(:final oge) => _OnayKarti(
      oge: oge,
      ajan: oge.kaynak ?? s.ajan,
      karar: (k) => s.onayla(oge, k),
      projede: _projeIzniVar,
    ),
    _DosyaBlok(:final dosyalar) => _Dosyalar(
      dosyalar: dosyalar.values,
      ac: _dosyaAc,
    ),
    _GecisBlok(:final oge) => SohbetCizgisi(
      ajan: oge.ajan,
      metin: tx('Buradan sonrası {ajan}', {'ajan': ajanKisaAdi(oge.ajan)}),
    ),
    _BittiBlok(oge: BittiOge(:final kota?) && final oge)
        when widget.calisma.yetenek('kota_surdur') =>
      _kotaBlogu(oge, kota),
    _BittiBlok(:final oge)
        when s.kotaBekleme != null &&
            identical(oge, s.sonDurak) &&
            s.kotaKartinda != null &&
            widget.calisma.yetenek('kota_surdur') =>
      _kotaBlogu(oge, s.kotaKartinda!),
    _BittiBlok(:final oge, :final yanit) => _BittiSatiri(
      oge: oge,
      yanit: yanit,
      panoya: _panoVar ? () => unawaited(_panoyaEkle(yanit)) : null,
      // Son tur, proje oturumunda: öbür ajana inceletilebilir.
      incelet:
          !s.yanki &&
              oge.hata == null &&
              identical(oge, s.ogeler.whereType<BittiOge>().lastOrNull)
          ? () => _incelet(yanit)
          : null,
      inceleyen: _inceleyen,
      yazan: s.ajan,
      inceleyenSec: _inceletiliyor ? null : () => _inceleyenSec(yanit),
      // Devralan ajan işi yapamadı: kullanıcı onunla kalmasın.
      baskaAjan:
          s.ajanDegisti &&
              !s.calisiyor &&
              !s.yanki &&
              widget.calisma.yetenek('kota_surdur') &&
              identical(oge, s.sonDurak)
          ? () => baskasiylaSurdur(context, widget.calisma, s)
          : null,
    ),
    _IncelemeBlok(:final oge) => IncelemeKarti(
      oge: oge,
      onLink: _dosyaAc,
      yazan: s.ajan,
      // Otomatik inceleme açıkken yazan ajan incelemeyi kendisi yürütür
      // (incelet aracı); düğme yalnız elle, tek seferlik inceleme için.
      ilet:
          widget.calisma.yetenek('inceleme_ilet') &&
              s.inceleme?['bicim'] != 'oto' &&
              // Köprü son raporu iletir; eski kartın düğmesi onu göndermesin.
              identical(
                oge,
                s.ogeler.reversed.whereType<IncelemeOge>().firstOrNull,
              ) &&
              // Eski köprü raporun kimliğini bilmez: yenisi gelmiş olabilir.
              (oge.rapor != null || !s.eskidi)
          ? () => s.incelemeIlet(oge)
          : null,
      baskaAjan:
          _incelemeVar &&
              !oge.plan &&
              !s.calisiyor &&
              !_inceletiliyor &&
              identical(oge, _sonInceleme)
          ? () => _inceleyenSec('', hatali: oge)
          : null,
    ),
    _IncelemeSonucBlok(:final oge) => IncelemeSonucSatiri(oge: oge),
    _PlanBlok(:final oge) => PlanKarti(
      key: ValueKey('plan-${oge.id}'),
      oge: oge,
      sohbet: s,
      // Uygula yalnız en son planda ve ondan sonra yeni mesaj yazılmadıysa.
      sonPlan: s.ogeler.reversed
          .takeWhile((x) => x is! KullaniciOge)
          .contains(oge),
      kuyrukVar: widget.calisma.yetenek('kuyruk'),
      hasatVar: widget.calisma.yetenek('hasat'),
    ),
    _TurKaydiBlok(:final oge) => _TurKaydiSatiri(
      oge: oge,
      etkin: !s.calisiyor,
      geriAl: (ileri) => s.turGeriAl(oge.no, ileri: ileri),
    ),
    _IncelemeIletildiBlok(:final oge) => IncelemeIletildiSatiri(
      oge: oge,
      yazan: s.ajan,
    ),
    _UyariBlok(:final metin, :final ssh?) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SshHataKarti(calisma: widget.calisma, mesaj: metin, ayrinti: ssh),
    ),
    _TeslimBlok(:final oge) => TeslimKarti(
      key: ValueKey('teslim-${oge.id}'),
      oge: oge,
      calisma: widget.calisma,
      ajan: s.ajan,
    ),
    _AracKartiBlok(:final oge) => _aracKarti(oge),
    _OnizlemeBlok(:final oge) when oge.tarayici => TarayiciKarti(
      key: ValueKey('tarayici-${oge.id}'),
      oge: oge,
      resim: (yol) => kopruResmi(
        widget.calisma.dosyaAnahtari(yol),
        widget.calisma.dosyaAdresi(yol),
      ),
      ac: (i) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              OnizlemeSayfasi(calisma: widget.calisma, yol: oge.yollar[i]),
        ),
      ),
    ),
    _OnizlemeBlok(:final oge) => _OnizlemeKarti(
      oge: oge,
      ac: (i) => tasarimAc(
        context,
        widget.calisma,
        oge.yollar,
        ilk: i,
        cihaz: oge.cihaz,
        baslik: oge.baslik,
        sohbet: s,
      ),
    ),
    _TerminalIstekBlok(:final oge) => _TerminalIstekKarti(
      oge: oge,
      ajan: s.ajan,
      ac: () => _terminaliAc(oge),
    ),
    _UyariBlok(:final metin, :final kur?) => _KurulmamisAjanSatiri(
      calisma: widget.calisma,
      metin: metin,
      sunucu: kur['sunucu'] as String? ?? '',
    ),
    _UyariBlok(:final metin, :final bilgi) => _UyariSatiri(
      metin: metin,
      bilgi: bilgi,
    ),
    _SikistirmaBlok(:final oge) => _SikistirmaSatiri(oge: oge),
  };
}

// ---------------------------------------------------------------- parçalar

/// Ajanın önizlemeye koyduğu tasarımlar: dokununca cihaz çerçevesinde açılır.
class _OnizlemeKarti extends StatelessWidget {
  const _OnizlemeKarti({required this.oge, required this.ac});
  final OnizlemeOge oge;
  final void Function(int ilk) ac;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final adlar = [
      for (final y in oge.yollar)
        y.yolAdi.replaceFirst(RegExp(r'\.html?$'), ''),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: r.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => ac(0),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.design_services_outlined, color: r.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            oge.baslik.isNotEmpty
                                ? oge.baslik
                                : tx('Tasarımlar'),
                            style: t.textTheme.titleSmall,
                          ),
                          Text(
                            tx('{n} ekran · dokun, cihaz çerçevesinde aç', {
                              'n': oge.yollar.length,
                            }),
                            style: t.textTheme.bodySmall?.copyWith(
                              color: r.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.open_in_full,
                      size: 18,
                      color: r.onSurfaceVariant,
                    ),
                  ],
                ),
                if (adlar.length > 1) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (i, ad) in adlar.indexed.take(12))
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(ad),
                          onPressed: () => ac(i),
                        ),
                      if (adlar.length > 12)
                        Chip(label: Text('+${adlar.length - 12}')),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bos extends StatelessWidget {
  const _Bos({required this.sohbet});
  final Sohbet sohbet;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AjanRozeti(ajan: sohbet.ajan, boyut: 44),
            const SizedBox(height: 14),
            Text(
              '${ajanAdi(sohbet.ajan)} · ${sohbet.cwd.yolAdi}',
              style: t.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              tx('Ne yapmak istediğini yaz.'),
              style: t.textTheme.bodyMedium?.copyWith(
                color: t.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AjanSatiri extends StatelessWidget {
  const _AjanSatiri({required this.ajan});
  final String ajan;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Row(
        children: [
          AjanRozeti(ajan: ajan, boyut: 22),
          const SizedBox(width: 8),
          Text(
            ajanAdi(ajan),
            style: t.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Çalışırken en altta duran canlı durum: ne yaptığı, neyle uğraştığı ve
/// ne kadar süredir çalıştığı.
class _Calisiyor extends StatefulWidget {
  const _Calisiyor({required this.sohbet});
  final Sohbet sohbet;

  @override
  State<_Calisiyor> createState() => _CalisiyorState();
}

class _CalisiyorState extends State<_Calisiyor> {
  late final Timer _saat;

  @override
  void initState() {
    super.initState();
    _saat = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _saat.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final e = widget.sohbet.etkinlik;
    if (e == null) return const SizedBox.shrink();
    final bas = widget.sohbet.turBasi;
    final sure = bas == null ? null : DateTime.now().difference(bas);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: e.onay
                ? Icon(Icons.front_hand_outlined, size: 14, color: r.primary)
                : CircularProgressIndicator(strokeWidth: 2, color: r.primary),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: e.metin,
                    style: TextStyle(
                      color: r.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (e.ayrinti?.isNotEmpty == true)
                    TextSpan(
                      text: '  ${e.ayrinti}',
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.textTheme.bodySmall?.copyWith(
                color: r.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ),
          if (sure != null) ...[
            const SizedBox(width: 8),
            Text(
              sureYazisi(sure),
              style: t.textTheme.bodySmall?.copyWith(
                color: r.outline,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String sureYazisi(Duration d) {
  final sn = d.inSeconds;
  if (sn < 60) return tx('{sn} sn', {'sn': sn});
  final dk = sn ~/ 60;
  if (dk < 60) return tx('{dk} dk {sn} sn', {'dk': dk, 'sn': sn % 60});
  return tx('{sa} sa {dk} dk', {'sa': dk ~/ 60, 'dk': dk % 60});
}

/// Modelin düşünmesi. [hepAcik]: yazısı akışta açık durur, simgesine
/// dokununca katlanır. Değilse düşünürken son satırları canlı görünür,
/// bitince "Düşündü · 8 sn" satırına katlanır; dokununca açılır.
class _Dusunce extends StatefulWidget {
  const _Dusunce({
    required this.oge,
    required this.hepAcik,
    this.sonSoz = false,
    this.onLink,
  });
  final DusunceOge oge;
  final bool hepAcik;

  /// Tur yazılı yanıt vermeden bitti: ayar ne olursa olsun açık gelir.
  final bool sonSoz;
  final void Function(String hedef)? onLink;

  @override
  State<_Dusunce> createState() => _DusunceState();
}

class _DusunceState extends State<_Dusunce> {
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final o = widget.oge;
    final sure = o.bitis?.difference(o.baslangic);
    final metin = o.metin.trim();
    final acik = o.acik ?? (widget.hepAcik || widget.sonSoz);
    void cevir() => setState(() => o.acik = !acik);
    // Düşünürken başlık yazılmaz: alttaki gösterge zaten "Düşünüyor" der.
    if (o.akiyor && metin.isEmpty) return const SizedBox.shrink();
    final baslik = o.akiyor
        ? tx('Düşünüyor…')
        : sure != null && sure.inSeconds > 0
        ? tx('Düşündü · {sure}', {'sure': sureYazisi(sure)})
        : tx('Düşünce');
    final simge = Icon(
      Icons.psychology_outlined,
      size: 16,
      color: o.akiyor ? r.primary : r.onSurfaceVariant,
    );
    if (acik && metin.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: '$baslik · ${tx('Katla')}',
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: cevir,
                // Dokunma alanı geniş, simge araç satırlarıyla aynı hizada.
                child: Padding(
                  padding: const EdgeInsets.only(top: 3, right: 8, bottom: 16),
                  child: simge,
                ),
              ),
            ),
            Expanded(
              child: Markdown(
                metin,
                size: 14,
                renk: r.onSurfaceVariant,
                onLink: widget.onLink,
              ),
            ),
          ],
        ),
      );
    }
    if (o.akiyor) {
      return Container(
        margin: const EdgeInsets.only(left: 7, top: 4, bottom: 4),
        padding: const EdgeInsets.only(left: 14),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: r.outlineVariant, width: 2)),
        ),
        child: ShaderMask(
          shaderCallback: (b) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black],
            stops: [0, .45],
          ).createShader(b),
          blendMode: BlendMode.dstIn,
          child: Text(
            _sonSatirlar(metin, 3),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: t.textTheme.bodySmall?.copyWith(
              color: r.onSurfaceVariant,
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: metin.isEmpty ? null : cevir,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                simge,
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    baslik,
                    style: t.textTheme.labelLarge?.copyWith(
                      color: r.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (metin.isNotEmpty) ...[
                  const SizedBox(width: 2),
                  Icon(Icons.expand_more, size: 18, color: r.outline),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _sonSatirlar(String s, int n) {
    final satirlar = s.split('\n').where((x) => x.trim().isNotEmpty).toList();
    return satirlar
        .sublist(satirlar.length > n ? satirlar.length - n : 0)
        .join('\n');
  }
}

class _KullaniciBalonu extends StatelessWidget {
  const _KullaniciBalonu({
    required this.oge,
    required this.dosyaAc,
    required this.duzenle,
    required this.yenidenGonder,
    this.panoya,
    this.resim,
  });
  final KullaniciOge oge;

  /// Mesajı iş panosuna kart olarak koyar; köprü bilmiyorsa null.
  final void Function(String metin)? panoya;
  final void Function(String) dosyaAc;

  /// Resim ekinin köprüdeki adresi (balonda küçük resim için).
  final ImageProvider Function(String)? resim;

  static final _resimUzantisi = RegExp(
    r'\.(png|jpe?g|gif|webp|bmp)$',
    caseSensitive: false,
  );
  final void Function(KullaniciOge) duzenle;
  final void Function(KullaniciOge) yenidenGonder;

  Future<bool> _tamamla(
    BuildContext context,
    Future<void> Function() tamamla,
  ) async {
    final m = ScaffoldMessenger.of(context);
    try {
      await tamamla();
      return true;
    } catch (e) {
      m.showSnackBar(
        SnackBar(content: Text(tx('Köprüye ulaşmadı: {e}', {'e': e}))),
      );
      return false;
    }
  }

  /// Kısaltılmış geldiyse önce tamamı alınır; alınamazsa null.
  Future<String?> _tamMetin(BuildContext context) async {
    if (oge.tamamla case final tamamla?) {
      if (!context.mounted || !await _tamamla(context, tamamla)) return null;
    }
    return oge.metin;
  }

  Future<void> _menu(BuildContext context) async {
    HapticFeedback.selectionClick();
    final secim = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: Text(tx('Kopyala')),
              onTap: () => Navigator.pop(context, 'kopyala'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(tx('Düzenleyip gönder')),
              subtitle: Text(tx('Metin yazma kutusuna gelir')),
              onTap: () => Navigator.pop(context, 'duzenle'),
            ),
            ListTile(
              leading: const Icon(Icons.replay_rounded),
              title: Text(tx('Yeniden gönder')),
              onTap: () => Navigator.pop(context, 'yeniden'),
            ),
            if (panoya != null && oge.metin.trim().isNotEmpty)
              ListTile(
                leading: const Icon(Icons.view_kanban_outlined),
                title: Text(tx('İş panosuna ekle')),
                subtitle: Text(tx('Sonra yapılacak bir kart olur')),
                onTap: () => Navigator.pop(context, 'pano'),
              ),
          ],
        ),
      ),
    );
    if (secim != null && context.mounted) await _yap(context, secim);
  }

  Future<void> _yap(BuildContext context, String secim) async {
    final metin = await _tamMetin(context);
    if (metin == null) return;
    switch (secim) {
      case 'kopyala':
        await Clipboard.setData(ClipboardData(text: metin));
      case 'duzenle':
        duzenle(oge);
      case 'yeniden':
        yenidenGonder(oge);
      case 'pano':
        panoya?.call(metin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    // Fareyle uzun basılmaz: kopyalama düğmesi görünür, yazı seçilir,
    // menüdeki işler sağ tıktadır.
    final fareyle = kIsWeb || masaustuUygulamasi;
    final balon = Container(
      margin: EdgeInsets.only(top: 18, bottom: 4, left: fareyle ? 0 : 56),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: r.surfaceContainerHigh,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
          bottomLeft: Radius.circular(18),
          bottomRight: Radius.circular(6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (oge.metin.isNotEmpty)
            Text(
              oge.metin,
              style: t.textTheme.bodyLarge?.copyWith(
                fontSize: 15,
                height: 1.45,
              ),
            ),
          if (oge.tamamla case final tamamla?)
            TextButton(
              onPressed: () => _tamamla(context, tamamla),
              child: Text(tx('Tamamını göster')),
            ),
          if (oge.ekler.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                for (final e in oge.ekler)
                  if (resim != null && _resimUzantisi.hasMatch(e))
                    GestureDetector(
                      onTap: () => dosyaAc(e),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image(
                          image: ResizeImage(resim!(e), width: 420),
                          height: 140,
                          width: 140,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            width: 140,
                            height: 140,
                            color: r.surfaceContainerHighest,
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: r.onSurfaceVariant,
                            ),
                          ),
                          loadingBuilder: (context, cocuk, ilerleme) =>
                              ilerleme == null
                              ? cocuk
                              : Container(
                                  width: 140,
                                  height: 140,
                                  color: r.surfaceContainerHighest,
                                  alignment: Alignment.center,
                                  child: const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    )
                  else
                    ActionChip(
                      avatar: Icon(dosyaSimgesi(e), size: 14),
                      label: Text(e.yolAdi.replaceFirst(RegExp(r'^\d+_'), '')),
                      onPressed: () => dosyaAc(e),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
    if (!fareyle) {
      return Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(onLongPress: () => _menu(context), child: balon),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(left: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (oge.metin.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4, right: 4),
              child: KopyalaDugmesi(
                metin: () => _tamMetin(context),
                ipucu: tx('Mesajı kopyala'),
                kopyalandi: tx('Kopyalandı'),
              ),
            ),
          Flexible(
            child: masaustuUygulamasi
                ? SelectionArea(
                    contextMenuBuilder: ekliSecimMenusu([
                      for (final (secim, ad) in [
                        ('kopyala', tx('Mesajı kopyala')),
                        ('duzenle', tx('Düzenleyip gönder')),
                        ('yeniden', tx('Yeniden gönder')),
                        if (panoya != null && oge.metin.trim().isNotEmpty)
                          ('pano', tx('İş panosuna ekle')),
                      ])
                        (ad: ad, yap: () => unawaited(_yap(context, secim))),
                    ]),
                    child: balon,
                  )
                : GestureDetector(
                    onLongPress: () => _menu(context),
                    child: balon,
                  ),
          ),
        ],
      ),
    );
  }
}

/// [aracGorunumu] adının ekranda gösterilen (çevrilmiş) hali; ad Türkçe
/// anahtar olarak kalır ([aracOzeti] onunla sayar).
String aracEtiketi(String ad) => switch (ad) {
  'Komut' => tx('Komut'),
  'Okudu' => tx('Okudu'),
  'Yazdı' => tx('Yazdı'),
  'Düzenledi' => tx('Düzenledi'),
  'Defter' => tx('Defter'),
  'Dosya aradı' => tx('Dosya aradı'),
  'İçerik aradı' => tx('İçerik aradı'),
  "Web'de aradı" => tx("Web'de aradı"),
  'Sayfa okudu' => tx('Sayfa okudu'),
  'Alt görev' => tx('Alt görev'),
  'Plan' => tx('Plan'),
  'Değişiklik' => tx('Değişiklik'),
  _ => ad,
};

/// Aracın insanca adı ve simgesi.
(String, IconData) aracGorunumu(String ad) => switch (ad) {
  'Bash' || 'Komut' => ('Komut', Icons.terminal_rounded),
  'Read' => ('Okudu', Icons.visibility_outlined),
  'Write' => ('Yazdı', Icons.note_add_outlined),
  'Edit' || 'MultiEdit' || 'Düzenle' => ('Düzenledi', Icons.edit_outlined),
  'NotebookEdit' => ('Defter', Icons.edit_note),
  'Glob' => ('Dosya aradı', Icons.manage_search),
  'Grep' => ('İçerik aradı', Icons.search),
  'WebSearch' || 'webSearch' => ('Web\'de aradı', Icons.travel_explore),
  'WebFetch' => ('Sayfa okudu', Icons.public),
  'Task' || 'Agent' => ('Alt görev', Icons.account_tree_outlined),
  'TodoWrite' => ('Plan', Icons.checklist),
  'Dosya değişikliği' => ('Değişiklik', Icons.edit_outlined),
  _ => (ad, Icons.extension_outlined),
};

/// Araç adımları: çerçevesiz, soluk tek satır ("7 komut çalıştırdı · …");
/// dokununca adımlar tek tek açılır.
class _Etkinlik extends StatefulWidget {
  const _Etkinlik({required this.araclar, this.kok});
  final List<AracOge> araclar;
  final String? kok;

  @override
  State<_Etkinlik> createState() => _EtkinlikState();
}

class _EtkinlikState extends State<_Etkinlik> {
  bool _acik = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final a = widget.araclar;
    final suruyor = a.any((x) => !x.bitti || x.altSuruyor);
    final hata = a.where((x) => x.hata).length;
    final son = a.last;
    final (sonAd, sonSimge) = aracGorunumu(son.ad);
    final baslik = a.length == 1 ? aracEtiketi(sonAd) : aracOzeti(a);
    final ayrinti = kisaYol(son.ozet, widget.kok);
    final soluk = r.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _acik = !_acik),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 15,
                    height: 15,
                    child: suruyor
                        ? CircularProgressIndicator(
                            strokeWidth: 1.6,
                            color: soluk,
                          )
                        : Icon(
                            hata > 0 ? Icons.error_outline : sonSimge,
                            size: 15,
                            color: hata > 0 ? r.error : soluk,
                          ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: baslik),
                          if (ayrinti.isNotEmpty)
                            TextSpan(
                              text: a.length == 1
                                  ? '  $ayrinti'
                                  : '  · $ayrinti',
                              style: TextStyle(color: r.outline),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.bodySmall?.copyWith(
                        color: soluk,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Icon(
                    _acik ? Icons.expand_more : Icons.chevron_right,
                    size: 16,
                    color: r.outline,
                  ),
                ],
              ),
            ),
          ),
          if (_acik)
            Container(
              margin: const EdgeInsets.only(left: 7, bottom: 4),
              padding: const EdgeInsets.only(left: 8),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: r.outlineVariant, width: 1.5),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final x in a) _AracSatiri(oge: x, kok: widget.kok),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Listenin başı: önceki bölüm gelirken döner, gelmediyse yeniden denetir.
class _EskiSatiri extends StatelessWidget {
  const _EskiSatiri({required this.sohbet});
  final Sohbet sohbet;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: Center(
      child: sohbet.eskiHatasi != null
          ? TextButton.icon(
              onPressed: sohbet.eskileriYukle,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(tx('Önceki iletiler gelmedi, yeniden dene')),
            )
          : const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
    ),
  );
}

/// Kısaltılmış gelen içerik köprüden alınırken; alınamadıysa dokununca
/// yeniden denenir.
class _TamamiGeliyor extends StatefulWidget {
  const _TamamiGeliyor({super.key, required this.tamamla});
  final Future<void> Function() tamamla;

  @override
  State<_TamamiGeliyor> createState() => _TamamiGeliyorState();
}

class _TamamiGeliyorState extends State<_TamamiGeliyor> {
  bool _olmadi = false;

  @override
  void initState() {
    super.initState();
    unawaited(_al());
  }

  Future<void> _al() async {
    try {
      await widget.tamamla();
    } catch (_) {
      if (mounted) setState(() => _olmadi = true);
    }
  }

  @override
  Widget build(BuildContext context) => _olmadi
      ? Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              setState(() => _olmadi = false);
              unawaited(_al());
            },
            child: Text(tx('Tamamı gelmedi, yeniden dene')),
          ),
        )
      : const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: LinearProgressIndicator(minHeight: 2),
        );
}

class _AracSatiri extends StatefulWidget {
  const _AracSatiri({required this.oge, this.kok});
  final AracOge oge;
  final String? kok;

  @override
  State<_AracSatiri> createState() => _AracSatiriState();
}

class _AracSatiriState extends State<_AracSatiri> {
  bool _acik = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final o = widget.oge;
    final (ad, simge) = aracGorunumu(o.ad);
    final fark = _acik ? girdidenFark(o.girdi) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _acik = !_acik),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                Icon(
                  simge,
                  size: 15,
                  color: o.hata ? r.error : r.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 92,
                  child: Text(
                    aracEtiketi(ad),
                    style: t.textTheme.labelMedium?.copyWith(
                      color: o.hata ? r.error : r.onSurface,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    kisaYol(o.ozet, widget.kok),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: monospace.copyWith(
                      fontSize: 12,
                      color: r.onSurfaceVariant,
                    ),
                  ),
                ),
                if (o.altlar.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text(
                      o.altlar.length == 1
                          ? tx('1 adım')
                          : tx('{n} adım', {'n': o.altlar.length}),
                      style: t.textTheme.labelSmall?.copyWith(
                        color: r.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (!o.bitti || o.altSuruyor)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_acik)
          Padding(
            padding: const EdgeInsets.fromLTRB(29, 2, 4, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (o.tamamla case final tamamla?)
                  _TamamiGeliyor(key: ObjectKey(o), tamamla: tamamla),
                if (o.altAjan) ...[
                  // Alt ajanın görevi, adımları ve (bitince) raporu
                  Text(
                    _altGorev(o.girdi) ?? o.ozet,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.bodySmall?.copyWith(
                      color: r.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final x in o.altlar)
                    _AracSatiri(oge: x, kok: widget.kok),
                  if (o.altlar.isEmpty && o.altSuruyor)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        tx('Alt ajan başladı…'),
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if ((o.cikti ?? '').trim().isNotEmpty && !o.altSuruyor) ...[
                    const SizedBox(height: 6),
                    KodKutusu(metin: o.cikti!, hata: o.hata, enFazla: 400),
                  ],
                ] else if (_komutMu(o.ad))
                  KomutKarti(
                    komut: _komutMetni(o.girdi) ?? o.ozet,
                    cikti: o.cikti,
                    hata: o.hata,
                    bitti: o.bitti,
                  )
                else if (o.ad == 'TodoWrite' && _planMaddeleri(o.girdi) != null)
                  PlanListesi(maddeler: _planMaddeleri(o.girdi)!)
                else if (fark != null)
                  for (final (yol, satirlar) in fark)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: DiffGorunumu(
                        yol: yol,
                        satirlar: satirlar,
                        enFazla: 300,
                      ),
                    )
                else
                  KodKutusu(metin: _girdiMetni(o.girdi), enFazla: 160),
                if ((o.cikti ?? '').trim().isNotEmpty &&
                    fark == null &&
                    !o.altAjan &&
                    !_komutMu(o.ad) &&
                    o.ad != 'TodoWrite') ...[
                  const SizedBox(height: 6),
                  KodKutusu(metin: o.cikti!, hata: o.hata),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

bool _komutMu(String ad) => ad == 'Bash' || ad == 'Komut';

/// Alt ajana verilen görev (Agent/Task girdisindeki prompt).
String? _altGorev(String girdi) {
  try {
    final j = jsonDecode(girdi);
    if (j is Map && j['prompt'] is String) return j['prompt'] as String;
  } catch (_) {}
  return null;
}

String? _komutMetni(String girdi) {
  try {
    final j = jsonDecode(girdi);
    if (j is Map && j['command'] is String) {
      final k = j['command'] as String;
      // Codex komutu "bash -lc '…'" sarmalıyla verir
      final m = RegExp(
        r"^\S*?(?:ba|z)?sh -lc '(.*)'$",
        dotAll: true,
      ).firstMatch(k);
      return m?.group(1) ?? k;
    }
  } catch (_) {}
  return null;
}

/// TodoWrite girdisindeki maddeler: (metin, durum).
List<(String, String)>? _planMaddeleri(String girdi) {
  try {
    final j = jsonDecode(girdi);
    final liste = j is Map ? j['todos'] : null;
    if (liste is! List) return null;
    return [
      for (final m in liste)
        if (m is Map && m['content'] is String)
          (m['content'] as String, '${m['status'] ?? 'pending'}'),
    ];
  } catch (_) {
    return null;
  }
}

/// Komut adımı: terminal görünümlü kart; komut, çıktı, çıkış durumu ve
/// kopyalama.
class KomutKarti extends StatelessWidget {
  const KomutKarti({
    super.key,
    required this.komut,
    this.cikti,
    this.hata = false,
    this.bitti = true,
  });
  final String komut;
  final String? cikti;
  final bool hata;
  final bool bitti;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    const zemin = Color(0xFF1E1F22);
    const yazi = Color(0xFFD7DAE0);
    final soluk = yazi.withValues(alpha: .6);
    final mono = monospace.copyWith(fontSize: 12, height: 1.5, color: yazi);
    final c = (cikti ?? '').trimRight();
    return Container(
      decoration: BoxDecoration(
        color: zemin,
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: Colors.white.withValues(alpha: .05),
            padding: const EdgeInsets.only(left: 10, right: 2),
            height: 30,
            child: Row(
              children: [
                Icon(Icons.terminal_rounded, size: 14, color: soluk),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    !bitti
                        ? tx('çalışıyor…')
                        : hata
                        ? tx('hata ile bitti')
                        : tx('tamamlandı'),
                    style: t.textTheme.labelSmall?.copyWith(
                      color: hata ? const Color(0xFFFF8A80) : soluk,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tx('Komutu kopyala'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 14,
                  color: soluk,
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: komut)),
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: '\$ ',
                    style: TextStyle(color: Color(0xFF98C379)),
                  ),
                  TextSpan(text: komut),
                ],
              ),
              style: mono,
              softWrap: false,
            ),
          ),
          if (c.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(
                    c.length > 20000 ? '${c.substring(0, 20000)}\n…' : c,
                    style: mono.copyWith(
                      color: hata ? const Color(0xFFFFB4AB) : soluk,
                    ),
                    softWrap: false,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Ajanın planı (TodoWrite): yapılanlar işaretli, süren vurgulu.
class PlanListesi extends StatelessWidget {
  const PlanListesi({super.key, required this.maddeler});
  final List<(String, String)> maddeler;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (metin, durum) in maddeler)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  switch (durum) {
                    'completed' => Icons.check_circle_rounded,
                    'in_progress' => Icons.radio_button_checked_rounded,
                    _ => Icons.radio_button_unchecked_rounded,
                  },
                  size: 16,
                  color: switch (durum) {
                    'completed' => r.primary,
                    'in_progress' => r.tertiary,
                    _ => r.outline,
                  },
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    metin,
                    style: t.textTheme.bodyMedium?.copyWith(
                      color: durum == 'completed' ? r.onSurfaceVariant : null,
                      decoration: durum == 'completed'
                          ? TextDecoration.lineThrough
                          : null,
                      fontWeight: durum == 'in_progress'
                          ? FontWeight.w600
                          : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

String _girdiMetni(String girdi) {
  try {
    final j = jsonDecode(girdi);
    if (j is Map && j['command'] != null) return '\$ ${j['command']}';
    if (j is Map) return const JsonEncoder.withIndent('  ').convert(j);
  } catch (_) {}
  return girdi;
}

class _OnayKarti extends StatelessWidget {
  const _OnayKarti({
    super.key,
    required this.oge,
    required this.ajan,
    required this.karar,
    this.projede = false,
  });

  final OnayOge oge;
  final String ajan;
  final void Function(String) karar;
  final bool projede;

  String get _baslik {
    if (oge.guven) {
      return tx('Bu projeye güveniyor musun? {ad}', {'ad': oge.ozet});
    }
    final yol = oge.ozet.yolAdi;
    return switch (oge.arac) {
      'Bash' || 'Komut' => tx('Komut çalıştırmak istiyor'),
      'Write' => tx('Dosya oluşturmak istiyor: {yol}', {'yol': yol}),
      'Edit' ||
      'MultiEdit' => tx('Dosyayı düzenlemek istiyor: {yol}', {'yol': yol}),
      'Dosya değişikliği' => tx('Dosyaları değiştirmek istiyor'),
      'WebFetch' => tx('Bir sayfayı okumak istiyor'),
      'WebSearch' => tx('Web\'de aramak istiyor'),
      _ => tx('{arac} kullanmak istiyor', {'arac': oge.arac}),
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    if (oge.kapandi) {
      final (simge, metin, renk) = switch (oge.karar) {
        'red' when oge.guven => (
          Icons.gpp_maybe_outlined,
          tx('Güvenilmedi, projenin komutları kapalı'),
          r.onSurfaceVariant,
        ),
        _ when oge.guven => (
          Icons.verified_user_outlined,
          tx('Projeye güvenildi'),
          r.onSurfaceVariant,
        ),
        'red' => (Icons.block, tx('Reddedildi'), r.error),
        'hep' => (
          Icons.done_all,
          tx('Bu oturumda hep izinli'),
          r.onSurfaceVariant,
        ),
        'proje' => (
          Icons.verified_outlined,
          tx('Bu projede hep izinli'),
          r.onSurfaceVariant,
        ),
        _ => (Icons.check, tx('İzin verildi'), r.onSurfaceVariant),
      };
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(simge, size: 15, color: renk),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$metin · ${oge.ozet}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodySmall?.copyWith(color: renk),
              ),
            ),
          ],
        ),
      );
    }
    final fark = girdidenFark(oge.girdi);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: r.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: r.primary.withValues(alpha: .55), width: 1.3),
        boxShadow: [
          BoxShadow(color: r.primary.withValues(alpha: .10), blurRadius: 18),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: r.primary.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  oge.guven
                      ? Icons.verified_user_outlined
                      : aracGorunumu(oge.arac).$2,
                  size: 16,
                  color: r.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      oge.guven
                          ? tx('Proje güveni')
                          : tx('{ajan} izin istiyor', {'ajan': ajanAdi(ajan)}),
                      style: t.textTheme.labelSmall?.copyWith(
                        color: r.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      _baslik,
                      style: t.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (oge.neden.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              oge.neden,
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 12),
          if (fark != null)
            for (final (yol, satirlar) in fark)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: DiffGorunumu(yol: yol, satirlar: satirlar),
              )
          else
            KodKutusu(metin: _girdiMetni(oge.girdi), enFazla: 200),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton(
                onPressed: () => karar('red'),
                child: Text(oge.guven ? tx('Güvenme') : tx('Reddet')),
              ),
              if (!oge.guven)
                OutlinedButton(
                  onPressed: () => karar('hep'),
                  child: Text(tx('Bu oturumda hep')),
                ),
              if (projede && !oge.guven)
                OutlinedButton(
                  onPressed: () => karar('proje'),
                  child: Text(tx('Bu projede hep')),
                ),
              FilledButton.icon(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  karar('izin');
                },
                icon: const Icon(Icons.check, size: 18),
                label: Text(oge.guven ? tx('Güven') : tx('İzin ver')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Cevap bekleyen onaylar: akışın içinde yukarıda kaybolmasın diye yazma
/// kutusunun (ve ses panelinin) hemen üstünde, sırayla tek tek. Uzun bir
/// diff ekranı kaplamasın: yükseklik sınırlı, kart kendi içinde kayar.
class BekleyenOnaylar extends StatelessWidget {
  const BekleyenOnaylar({
    super.key,
    required this.onaylar,
    required this.ajan,
    required this.karar,
    this.projede = false,
  });

  final List<OnayOge> onaylar;

  /// "Bu projede hep" düğmesi gösterilsin mi (köprü destekliyor, proje oturumu).
  final bool projede;

  /// Oturumun ajanı; öğe başka bir ajandan geliyorsa (Yankı'da Claude) o.
  final String ajan;
  final void Function(OnayOge oge, String karar) karar;

  @override
  Widget build(BuildContext context) {
    final ilk = onaylar.first;
    final t = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .5,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onaylar.length > 1)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 2),
                child: Text(
                  tx('{n} onay bekliyor · sıradaki 1/{n}', {
                    'n': onaylar.length,
                  }),
                  style: t.textTheme.labelMedium?.copyWith(
                    color: t.colorScheme.primary,
                  ),
                ),
              ),
            _OnayKarti(
              key: ValueKey(ilk.rid),
              oge: ilk,
              ajan: ilk.kaynak ?? ajan,
              karar: (k) => karar(ilk, k),
              projede: projede,
            ),
          ],
        ),
      ),
    );
  }
}

class _Dosyalar extends StatelessWidget {
  const _Dosyalar({required this.dosyalar, required this.ac});
  final Iterable<DosyaOge> dosyalar;
  final void Function(String) ac;

  /// Kartta en çok bu kadar düğme çizilir; kalanı dokununca açılan listede.
  static const _enCok = 24;

  /// Bütün dosyalar: yalnız görünen satırlar çizilir.
  void _hepsi(BuildContext context) {
    final liste = dosyalar.toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView.builder(
        itemCount: liste.length,
        itemBuilder: (context, i) {
          final d = liste[i];
          return ListTile(
            dense: true,
            leading: Icon(dosyaSimgesi(d.yol)),
            title: Text(d.goreli, overflow: TextOverflow.ellipsis),
            subtitle: Text(_eylem(d)),
            onTap: d.eylem == 'silindi'
                ? null
                : () {
                    Navigator.pop(context);
                    ac(d.yol);
                  },
          );
        },
      ),
    );
  }

  static String _eylem(DosyaOge d) => switch (d.eylem) {
    'yeni' => tx('yeni'),
    'silindi' => tx('silindi'),
    _ => tx('değişti'),
  };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final d in dosyalar.take(_enCok))
            ActionChip(
              avatar: Icon(dosyaSimgesi(d.yol), size: 15),
              tooltip: d.goreli,
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Uzun yollar ekrandan taşmasın: dosya adı hep görünür,
                  // klasörü sönük ve gerekirse kısaltılmış.
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: d.goreli.yolAdi),
                          if (d.goreli.contains('/'))
                            TextSpan(
                              text: '  ${d.goreli.ustYol}',
                              style: TextStyle(
                                color: r.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _eylem(d),
                    style: t.textTheme.labelSmall?.copyWith(
                      color: d.eylem == 'yeni'
                          ? const Color(0xFF22C55E)
                          : d.eylem == 'silindi'
                          ? r.error
                          : r.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              onPressed: d.eylem == 'silindi' ? null : () => ac(d.yol),
            ),
          if (dosyalar.length > _enCok)
            ActionChip(
              avatar: const Icon(Icons.more_horiz_rounded, size: 15),
              label: Text(
                dosyalar.length - _enCok == 1
                    ? tx('… ve 1 dosya daha')
                    : tx('… ve {n} dosya daha', {
                        'n': dosyalar.length - _enCok,
                      }),
              ),
              onPressed: () => _hepsi(context),
            ),
        ],
      ),
    );
  }
}

class _BittiSatiri extends StatelessWidget {
  const _BittiSatiri({
    required this.oge,
    required this.yanit,
    required this.inceleyen,
    required this.yazan,
    this.incelet,
    this.inceleyenSec,
    this.baskaAjan,
    this.panoya,
  });
  final BittiOge oge;
  final String yanit;

  /// Yanıtı iş panosuna kart olarak koyar.
  final VoidCallback? panoya;

  /// Hata satırında "Başka ajanla sürdür".
  final VoidCallback? baskaAjan;

  /// Verilirse "[inceleyen]e incelet" düğmesi ve yanında başka bir ajan
  /// seçtiren ok görünür.
  final VoidCallback? incelet, inceleyenSec;
  final String inceleyen, yazan;

  String get _maliyet => oge.maliyet == null
      ? ''
      : ' · ${'\u0024'}${oge.maliyet!.toStringAsFixed(3)}';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    if (oge.hata != null) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: r.errorContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline, size: 16, color: r.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    oge.hata!,
                    style: t.textTheme.bodySmall?.copyWith(
                      color: r.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
            if (baskaAjan != null)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: TextButton(
                  onPressed: baskaAjan,
                  style: TextButton.styleFrom(
                    foregroundColor: r.onErrorContainer,
                  ),
                  child: Text(tx('Başka ajanla sürdür')),
                ),
              ),
          ],
        ),
      );
    }
    final kopyalanir = yanit.isNotEmpty;
    if (oge.maliyet == null && !kopyalanir && incelet == null) {
      return const SizedBox(height: 4);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          if (kopyalanir)
            KopyalaDugmesi(
              metin: () => yanit,
              ipucu: '${tx('Yanıtı kopyala')}$_maliyet',
              kopyalandi: tx('Kopyalandı'),
            ),
          if (kopyalanir && panoya != null)
            IconButton(
              tooltip: tx('İş panosuna ekle'),
              visualDensity: VisualDensity.compact,
              iconSize: 17,
              color: r.onSurfaceVariant,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: panoya,
              icon: const Icon(Icons.view_kanban_outlined),
            ),
          if (incelet != null) ...[
            Flexible(
              child: InkWell(
                onTap: incelet,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 9, 2, 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AjanRozeti(ajan: inceleyen, boyut: 18),
                      const SizedBox(width: 7),
                      Flexible(
                        child: SiganYazi(
                          inceleyen == yazan
                              ? tx('Yeniden incelet')
                              : tx('{ajan} incelet', {
                                  'ajan': ajanaYonelme(inceleyen),
                                }),
                          style: t.textTheme.labelMedium?.copyWith(
                            color: r.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Tooltip(
              message: tx('Başka ajan seç'),
              child: InkWell(
                onTap: inceleyenSec,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(2, 9, 12, 9),
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
          if (oge.maliyet != null && !kopyalanir)
            Padding(
              padding: EdgeInsets.only(left: kopyalanir ? 4 : 0),
              child: Text(
                '\$${oge.maliyet!.toStringAsFixed(3)}',
                style: t.textTheme.labelSmall?.copyWith(color: r.outline),
              ),
            ),
        ],
      ),
    );
  }
}

/// Ajanın kullanıcıya bıraktığı komut: ne ve neden, durum, "Terminali aç".
class _TerminalIstekKarti extends StatelessWidget {
  const _TerminalIstekKarti({
    required this.oge,
    required this.ajan,
    required this.ac,
  });
  final TerminalIstekOge oge;
  final String ajan;
  final VoidCallback ac;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final bekliyor = oge.durum == 'bekliyor';
    final (simge, renk, durum) = switch (oge.durum) {
      'bitti' when oge.kod == 0 => (
        Icons.check_circle_rounded,
        const Color(0xFF16A34A),
        tx('Çalıştı · sonuç {ajana} döndü', {'ajana': ajanaYonelme(ajan)}),
      ),
      'bitti' => (
        Icons.error_outline_rounded,
        r.error,
        tx('Hata ile bitti (çıkış {kod}) · sonuç {ajana} döndü', {
          'kod': oge.kod,
          'ajana': ajanaYonelme(ajan),
        }),
      ),
      'kapandi' => (
        Icons.cancel_outlined,
        r.onSurfaceVariant,
        tx('Terminal çalıştırılmadan kapatıldı'),
      ),
      'iptal' => (
        Icons.cancel_outlined,
        r.onSurfaceVariant,
        tx('İptal edildi; komut çalıştırılmadı'),
      ),
      'zaman_asimi' => (
        Icons.schedule_rounded,
        const Color(0xFFD97706),
        tx('Beklenmedi; terminal hâlâ açık'),
      ),
      _ => (
        Icons.keyboard_rounded,
        const Color(0xFFD97706),
        tx('Seni bekliyor'),
      ),
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: bekliyor
            ? const Color(0xFFF59E0B).withValues(alpha: .08)
            : r.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: bekliyor
              ? const Color(0xFFF59E0B).withValues(alpha: .6)
              : r.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.terminal_rounded, size: 18, color: r.onSurface),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  oge.sunucu == null
                      ? tx('{ajan} bu komutu senin çalıştırmanı istiyor', {
                          'ajan': ajanKisaAdi(ajan),
                        })
                      : tx(
                          '{ajan} bu komutu senin çalıştırmanı istiyor ({sunucu})',
                          {'ajan': ajanKisaAdi(ajan), 'sunucu': oge.sunucu},
                        ),
                  style: t.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          if (oge.neden.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                oge.neden,
                style: t.textTheme.bodySmall?.copyWith(
                  color: r.onSurfaceVariant,
                ),
              ),
            ),
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF0F1117),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              '\$ ${oge.komut}',
              style: monospace.copyWith(
                color: const Color(0xFFE5E7EB),
                fontSize: 12.5,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(simge, size: 16, color: renk),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  durum,
                  style: t.textTheme.bodySmall?.copyWith(color: renk),
                ),
              ),
              (bekliyor ? FilledButton.icon : TextButton.icon)(
                onPressed: ac,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(bekliyor ? tx('Terminali aç') : 'Terminal'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Ajan sunucuda kurulu değil: uyarı ve sunucunun ayarlarına giden düğme
/// (orada kurulum ve giriş yapılır).
class _KurulmamisAjanSatiri extends StatelessWidget {
  const _KurulmamisAjanSatiri({
    required this.calisma,
    required this.metin,
    required this.sunucu,
  });
  final Calisma calisma;
  final String metin;
  final String sunucu;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      decoration: BoxDecoration(
        color: r.errorContainer.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.download_for_offline_outlined,
                size: 18,
                color: r.error,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(metin, style: t.textTheme.bodySmall)),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => AyarlarEkrani(
                    calisma: calisma,
                    kategori: 'sunucular',
                    sunucuDene: sunucu,
                  ),
                ),
              ),
              icon: const Icon(Icons.dns_outlined, size: 18),
              label: Text(tx('{sunucu} ayarlarında kur', {'sunucu': sunucu})),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Bağlam özetlendi · 40 bin → 13 bin token": Claude Code sohbetin eski
/// kısmını özetledi (elle ya da eşikte kendiliğinden).
class _SikistirmaSatiri extends StatelessWidget {
  const _SikistirmaSatiri({required this.oge});
  final SikistirmaOge oge;

  static String _bin(int n) =>
      n >= 1000 ? tx('{n} bin', {'n': (n / 1000).round()}) : '$n';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final once = oge.once, sonra = oge.sonra;
    final ayrinti = once != null && sonra != null
        ? tx('{once} → {sonra} token', {
            'once': _bin(once),
            'sonra': _bin(sonra),
          })
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Divider(color: r.outlineVariant)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.compress_rounded, size: 14, color: r.outline),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    [
                      oge.elle
                          ? tx('Bağlam özetlendi')
                          : tx('Bağlam doldu, otomatik özetlendi'),
                      ?ayrinti,
                    ].join(' · '),
                    style: t.textTheme.labelSmall?.copyWith(color: r.outline),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: Divider(color: r.outlineVariant)),
        ],
      ),
    );
  }
}

class _UyariSatiri extends StatelessWidget {
  const _UyariSatiri({required this.metin, this.bilgi = false});
  final String metin;
  final bool bilgi;

  @override
  Widget build(BuildContext context) {
    if (!bilgi) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: KodKutusu(metin: metin, hata: true, enFazla: 140),
      );
    }
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 15, color: t.colorScheme.outline),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              metin,
              style: t.textTheme.bodySmall?.copyWith(
                color: t.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sesli konuşma sürerken yazma kutusunun üstünde: durum, son söylenenler,
/// sessize al ve bitir.
class _SesPaneli extends StatelessWidget {
  const _SesPaneli({
    required this.ses,
    required this.gorunum,
    required this.tamEkran,
  });
  final SesliKonusma ses;
  final VoidCallback tamEkran;

  /// 'sade' ya da Yankı'nın figürlerinden biri ('yanki', 'ag', 'dalga').
  final String gorunum;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final (durum, renk) = switch (ses.durum) {
      SesDurumu.kapali => (tx('Kapalı'), r.outline),
      SesDurumu.baglaniyor => (tx('Bağlanıyor…'), r.tertiary),
      SesDurumu.dinliyor => (
        ses.sessiz ? tx('Sessizde') : tx('Dinliyor'),
        r.primary,
      ),
      SesDurumu.konusuyor => (tx('Konuşuyor'), r.secondary),
      SesDurumu.calisiyor => (
        ses.gemini ? tx('Ajan çalışıyor') : tx('Codex çalışıyor'),
        r.tertiary,
      ),
    };
    final son = ses.satirlar.length > 4
        ? ses.satirlar.sublist(ses.satirlar.length - 4)
        : ses.satirlar;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: r.primaryContainer.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: renk.withValues(alpha: .4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (gorunum != 'sade' && ses.acik)
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 8),
              child: GestureDetector(
                onTap: tamEkran,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    color: yankiZemini,
                    height: gorunum == 'kure' ? 120 : 92,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Hero(
                            tag: 'yanki-figur',
                            child: YankiFiguru(
                              ses: ses,
                              gorunum: gorunum,
                              olcek: .34,
                            ),
                          ),
                        ),
                        // Tam ekrana geçiş: figürün üstünde, gözden kaçmaz.
                        Positioned(
                          top: 8,
                          right: 8,
                          child: _TamEkranDugmesi(onPressed: tamEkran),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              if (ses.durum == SesDurumu.baglaniyor ||
                  ses.durum == SesDurumu.calisiyor)
                SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: renk),
                )
              else
                Icon(
                  ses.acik ? Icons.graphic_eq_rounded : Icons.mic_off_rounded,
                  size: 18,
                  color: renk,
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ses.acik
                      ? tx('Sesli konuşma · {durum}', {'durum': durum})
                      : tx('Sesli konuşma'),
                  style: t.labelLarge?.copyWith(color: renk),
                ),
              ),
              if (ses.acik)
                IconButton(
                  tooltip: ses.sessiz ? tx('Mikrofonu aç') : tx('Sessize al'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    ses.sessiz ? Icons.mic_off_rounded : Icons.mic_rounded,
                    size: 20,
                  ),
                  onPressed: ses.sessizeAl,
                ),
              IconButton(
                tooltip: ses.acik ? tx('Bitir') : tx('Kapat'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () {
                  if (ses.acik) {
                    ses.bitir();
                  } else {
                    ses.hatayiKapat();
                  }
                },
              ),
            ],
          ),
          if (ses.hata != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: Text(
                ses.hata!,
                style: t.bodySmall?.copyWith(color: r.error),
              ),
            ),
          for (final satir in son)
            if (satir.metin.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: Text(
                  satir.metin.trim(),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyMedium?.copyWith(
                    color: satir.kullanici ? r.onSurfaceVariant : r.onSurface,
                    fontStyle: satir.kullanici ? FontStyle.italic : null,
                  ),
                ),
              ),
          if (ses.acik && son.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                tx(
                  'Konuşabilirsin. "Kapat" deyince biter; onayları ekrandan verirsin.',
                ),
                style: t.bodySmall?.copyWith(color: r.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

/// Yankı figürünün üstündeki "Tam ekran" düğmesi: koyu zeminde açık, yazılı.
class _TamEkranDugmesi extends StatelessWidget {
  const _TamEkranDugmesi({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: .14),
    shape: StadiumBorder(
      side: BorderSide(color: Colors.white.withValues(alpha: .28)),
    ),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onPressed,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.fullscreen_rounded, size: 18, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              tx('Tam ekran'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Sohbetin kaydırıcısı: çapa yerleşim sırasında kaydırmayı düzelttiyse liste
/// aynı karede yeni konumla yeniden yerleşir.
class _CapaKaydirma extends ScrollController {
  _CapaYonetici? yonetici;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _CapaKonumu(
    kaydirma: this,
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
  );
}

class _CapaKonumu extends ScrollPositionWithSingleContext {
  _CapaKonumu({
    required this.kaydirma,
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  final _CapaKaydirma kaydirma;
  bool duzeltildi = false;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final tamam = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent,
    );
    final kalan = kaydirma.yonetici?.kalanDuzeltme() ?? 0;
    if (kalan.abs() > .1) {
      correctBy(kalan);
      duzeltildi = true;
    }
    if (duzeltildi) {
      duzeltildi = false;
      return false; // görünüm yeniden yerleşsin
    }
    return tamam;
  }
}

/// Okuma yerini koruyan çapanın ortak durumu: öğelerin kutuları ve son
/// yükseklikleri, ekranın üstündeki öğe, bir önceki karedeki öğe sayısı.
class _CapaYonetici {
  _CapaYonetici(this.kaydirma) {
    kaydirma.yonetici = this;
  }
  final _CapaKaydirma kaydirma;
  final kutular = <int, RenderBox>{};
  final yukseklik = <int, double>{};
  int? ustSira;
  int _bilinen = 0; // önceki karede kaç öğe vardı (yeni öğeyi tanımak için)
  int _simdiki = 0;

  void sifirla() {
    yukseklik.clear();
    ustSira = null;
  }

  /// Bu karedeki öğe sayısı. Sohbet yeniden yüklendiyse (azaldıysa) eski
  /// yükseklikler geçersizdir.
  void sayi(int n) {
    if (n < _simdiki) {
      yukseklik.clear();
      ustSira = null;
    }
    _bilinen = _simdiki;
    _simdiki = n;
    _duzeltilen = 0;
    _ustYeri = n > _bilinen && ustSira != null ? _yeri(ustSira!) : null;
  }

  /// Alta öğe eklenen karede üstteki öğenin listedeki önceki yeri ve o karede
  /// yapılan düzeltme.
  double? _ustYeri;
  double _duzeltilen = 0;

  double? _yeri(int sira) {
    RenderObject? k = kutular[sira];
    while (k != null) {
      final v = k.parentData;
      if (v is SliverMultiBoxAdaptorParentData) return v.layoutOffset;
      k = k.parent;
    }
    return null;
  }

  /// Çok yukarıdayken alta eklenen öğe hiç çizilmez, [yerlesti] çağrılmaz:
  /// üstteki öğe listede ne kadar kaydıysa kaydırma da o kadar düzeltilir.
  double kalanDuzeltme() {
    final once = _ustYeri;
    _ustYeri = null;
    if (once == null || !kaydirma.hasClients) return 0;
    if (kaydirma.position.pixels <= 2) return 0;
    final simdi = _yeri(ustSira ?? 0);
    return simdi == null ? 0 : simdi - once - _duzeltilen;
  }

  /// Öğe yerleşti: üstteki öğe ya da altındakilerden biri büyüdüyse (ya da
  /// yeni geldiyse) kaydırmayı aynı karede o kadar düzelt.
  void yerlesti(int sira, double h) {
    final eski = yukseklik[sira];
    yukseklik[sira] = h;
    if (!kaydirma.hasClients) return;
    final konum = kaydirma.position;
    if (konum.pixels <= 2) return; // en altta: yanıt izlenir
    final ust = ustSira;
    if (ust == null || sira < ust) return;
    final double fark;
    if (eski != null) {
      fark = h - eski;
    } else if (sira >= _bilinen) {
      fark = h; // bu karede gelen yeni öğe
    } else {
      return; // kaydırınca ilk kez çizilen eski öğe
    }
    if (fark.abs() > .1) {
      konum.correctBy(fark);
      _duzeltilen += fark;
      // Aynı karede yeniden yerleşsin (yoksa düzeltme bir kare geç görünür).
      if (konum is _CapaKonumu) konum.duzeltildi = true;
    }
  }
}

/// Sohbet öğesinin kutusunu kronolojik sırasıyla kaydeder ve her
/// yerleşmesini çapaya bildirir.
class _Capa extends SingleChildRenderObjectWidget {
  const _Capa({
    super.key,
    required this.sira,
    required this.yonetici,
    super.child,
  });
  final int sira;
  final _CapaYonetici yonetici;

  @override
  _CapaKutusu createRenderObject(BuildContext context) =>
      _CapaKutusu(sira, yonetici);

  @override
  void updateRenderObject(BuildContext context, _CapaKutusu r) {
    if (r.sira != sira) {
      final k = r.yonetici.kutular;
      if (identical(k[r.sira], r)) k.remove(r.sira);
      r.sira = sira;
      if (r.attached) k[sira] = r;
      r.markNeedsLayout();
    }
  }
}

class _CapaKutusu extends RenderProxyBox {
  _CapaKutusu(this.sira, this.yonetici);
  int sira;
  final _CapaYonetici yonetici;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    yonetici.kutular[sira] = this;
  }

  @override
  void detach() {
    if (identical(yonetici.kutular[sira], this)) yonetici.kutular.remove(sira);
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    yonetici.yerlesti(sira, size.height);
  }
}

/// Bağlamın doluluğu: küçük bir halka ve yüzde; dokununca ayrıntı.
class _BaglamCipi extends StatelessWidget {
  const _BaglamCipi(this.b, {this.sikistir});
  final Map<String, dynamic> b;

  /// Bağlamı şimdi özetletir; null ise düğme kapalıdır (bu ajanda yok ya da
  /// ajan çalışıyor).
  final Future<void> Function()? sikistir;

  void _ac(BuildContext context, String bilgi) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tx('Bağlam'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(bilgi),
              const SizedBox(height: 8),
              Text(
                tx(
                  'Sıkıştırınca ajan sohbetin eski kısmını özetler; '
                  'sonraki turlar daha az token harcar. Ayrıntılar özette '
                  'kaybolabilir.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: sikistir == null
                    ? null
                    : () {
                        Navigator.pop(context);
                        sikistir!();
                      },
                icon: const Icon(Icons.compress_rounded, size: 18),
                label: Text(tx('Şimdi sıkıştır')),
              ),
              if (sikistir == null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    tx(
                      'Ajan çalışırken sıkıştırılamaz; bazı ajanlar da bunu '
                      'yalnız kendisi yapar.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _bin(num? n) => n == null
      ? '?'
      : n >= 1000000
      ? '${(n / 1000000).toStringAsFixed(n % 1000000 == 0 ? 0 : 1)} M'
      : tx('{n} bin', {'n': (n / 1000).round()});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final yuzde = (b['yuzde'] as num).toDouble();
    final sikistirma = b['sikistirma'] as num?;
    final ust = b['ust'] as num?;
    // Otomatik sıkıştırma eşiğine yaklaşınca uyarı rengi
    final esik = sikistirma != null && ust != null && ust > 0
        ? sikistirma / ust * 100
        : 90;
    final renk = yuzde >= esik - 10
        ? t.colorScheme.error
        : yuzde >= 50
        ? const Color(0xFFF59E0B)
        : t.colorScheme.onSurfaceVariant;
    final bilgi =
        tx('Bağlam: {kul} / {ust} token', {
          'kul': _bin(b['kullanilan'] as num?),
          'ust': _bin(ust),
        }) +
        (sikistirma != null
            ? '\n${tx('Otomatik özetleme {n} tokende', {'n': _bin(sikistirma)})}'
            : '');
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _ac(context, bilgi),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                value: (yuzde / 100).clamp(0.0, 1.0),
                strokeWidth: 2.2,
                color: renk,
                backgroundColor: t.colorScheme.outlineVariant,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              tx('%{n}', {'n': yuzde.round()}),
              style: t.textTheme.labelSmall?.copyWith(color: renk),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Bu tur 3 dosyayı değiştirdi · Geri al": turun dosyalarını turun öncesine
/// döndürür (önce yedek alınır; "Yeniden uygula" ile geri gelir).
class _TurKaydiSatiri extends StatefulWidget {
  const _TurKaydiSatiri({
    required this.oge,
    required this.etkin,
    required this.geriAl,
  });
  final TurKaydiOge oge;
  final bool etkin;
  final Future<void> Function(bool ileri) geriAl;

  @override
  State<_TurKaydiSatiri> createState() => _TurKaydiSatiriState();
}

class _TurKaydiSatiriState extends State<_TurKaydiSatiri> {
  bool _calisiyor = false;

  Future<void> _yap(bool ileri) async {
    final o = widget.oge;
    if (!ileri) {
      final evet = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            o.sayi == 1
                ? tx('Bu turun 1 dosyası geri alınsın mı?')
                : tx('Bu turun {n} dosyası geri alınsın mı?', {'n': o.sayi}),
          ),
          content: SingleChildScrollView(
            child: Text(
              '${tx('Dosyalar ajan bu turda dokunmadan önceki hallerine döner; '
              'turda eklenenler silinir. Önce şimdiki halin yedeği alınır, '
              '"Yeniden uygula" ile geri getirebilirsin. Commit\'lerine ve '
              'git index\'ine dokunulmaz.')}\n\n'
              '${o.dosyalar.join('\n')}'
              '${o.sayi - o.dosyalar.length == 1
                  ? '\n${tx('… ve 1 dosya daha')}'
                  : o.sayi > o.dosyalar.length
                  ? '\n${tx('… ve {n} dosya daha', {'n': o.sayi - o.dosyalar.length})}'
                  : ''}',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('Geri al')),
            ),
          ],
        ),
      );
      if (evet != true) return;
    }
    setState(() => _calisiyor = true);
    try {
      await widget.geriAl(ileri);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ileri
                  ? tx('Uygulanamadı: {e}', {'e': e})
                  : tx('Geri alınamadı: {e}', {'e': e}),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _calisiyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final o = widget.oge;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(
            o.geriAlindi ? Icons.undo_rounded : Icons.history_rounded,
            size: 15,
            color: r.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              o.geriAlindi
                  ? (o.sayi == 1
                        ? tx('Bu turun 1 dosyası geri alındı')
                        : tx('Bu turun {n} dosyası geri alındı', {'n': o.sayi}))
                  : o.sayi == 1
                  ? tx('Bu tur 1 dosyayı değiştirdi')
                  : tx('Bu tur {n} dosyayı değiştirdi', {'n': o.sayi}),
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 4),
          if (_calisiyor)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: widget.etkin ? () => _yap(o.geriAlindi) : null,
              child: Text(o.geriAlindi ? tx('Yeniden uygula') : tx('Geri al')),
            ),
        ],
      ),
    );
  }
}
