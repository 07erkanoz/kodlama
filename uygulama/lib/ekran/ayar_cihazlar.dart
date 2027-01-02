import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ayar_parcalari.dart';
import '../arayuz/cihaz_adi.dart';
import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/kilit.dart';
import '../servis/kopru_istemci.dart';
import '../servis/termux.dart';
import 'ayarlar_ekrani.dart' show sudoParolasiSor;
import 'bu_cihaz.dart';
import 'tailscale_ekle.dart';

/// Ayarlar › Cihazlar ve köprüler: geçilebilen makineler ile seçili makineye
/// bağlanabilen cihazlar tek listede; altında dışarıdan erişim.
class CihazAyarlari extends StatefulWidget {
  const CihazAyarlari({super.key, required this.calisma, required this.erisim});

  /// Ayarları düzenlenen makine.
  final Calisma calisma;

  /// "Dışarıdan erişim" satırları.
  final List<Widget> erisim;

  @override
  State<CihazAyarlari> createState() => _CihazAyarlariState();
}

typedef _Is = (String ad, IconData simge, FutureOr<void> Function() yap);

class _CihazAyarlariState extends State<CihazAyarlari> {
  Calisma get c => widget.calisma;
  Calisma get ana => c.ana;

  List<Map<String, dynamic>> _cihazlar = const [], _engelli = const [];

  /// Cihaz anahtarlarından önce eklenmiş cihazlar (yalnız tünel anahtarı).
  List<Map<String, dynamic>> _eskiler = const [];

  /// Makineler arası ajan mesajları: köprünün bilgisi (`komsu_bilgi`).
  Map<String, dynamic>? _komsu;
  String? _hata;
  bool _mesgul = false;

  static List<Map<String, dynamic>> _liste(Object? l) => [
    for (final x in (l as List?) ?? const [])
      (x as Map).cast<String, dynamic>(),
  ];

  @override
  void initState() {
    super.initState();
    c.addListener(_yetenekGeldi);
    _yetenekGeldi();
  }

  @override
  void dispose() {
    c.removeListener(_yetenekGeldi);
    super.dispose();
  }

  /// Köprünün yetenekleri bağlanınca gelir: her bilgi o zaman bir kez okunur.
  final _okunan = <String>{};
  void _yetenekGeldi() {
    if (c.yetenek('cihaz_anahtari') && _okunan.add('cihaz')) {
      _yap('cihaz_listesi');
    }
    if (c.yetenek('komsu') && _okunan.add('komsu')) _komsuOku();
    if (c.baglanti == BaglantiDurumu.bagli && _okunan.add('eski')) {
      _eskileriOku();
    }
  }

  Future<void> _eskileriOku() async {
    try {
      final r = await c.istemci.iste('kopru_cihazlari');
      if (mounted) setState(() => _eskiler = _liste(r['cihazlar']));
    } catch (_) {} // köprüsü eski ya da bağlı değil: satır görünmez
  }

  Future<void> _komsuOku() async {
    try {
      final k = await c.istemci.iste('komsu_bilgi');
      if (mounted) setState(() => _komsu = k);
    } catch (_) {} // satır görünmez
  }

  Future<void> _komsuAyarla(bool acik) async {
    if (await _yap('komsu_ayar', {'acik': acik})) {
      await _komsuOku();
      c.komsulariTazele();
    }
  }

  Future<bool> _yap(String op, [Map<String, dynamic> arg = const {}]) async {
    try {
      await c.istemci.iste(op, arg);
      final d = await c.istemci.iste('cihaz_listesi');
      if (mounted) {
        setState(() {
          _cihazlar = _liste(d['cihazlar']);
          _engelli = _liste(d['engelli']);
          _hata = null;
        });
      }
      return true;
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
      return false;
    }
  }

  void _bildir(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _mesgulken(Future<void> Function() is_) async {
    setState(() => _mesgul = true);
    try {
      await is_();
    } catch (e) {
      _bildir('$e');
    } finally {
      if (mounted) setState(() => _mesgul = false);
    }
  }

  Future<bool> _kaldirOnayi(Map<String, dynamic> x, String metin) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tx('{ad} kaldırılsın mı?', {'ad': x['ad']})),
          content: Text(metin),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Vazgeç')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('Kaldır')),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _kaldir(Map<String, dynamic> x) async {
    if (!await _kaldirOnayi(
      x,
      tx(
        'Cihazın bağlantısı hemen kesilir, {m} üzerindeki anahtarları silinir ve bir daha '
        'bağlanamaz. Telefonun kaybolduysa Tailscale hesabından da çıkar ve Claude, Codex, '
        'GitHub hesaplarında o cihazın oturumunu kapat.',
        {'m': c.kopruEtiketi},
      ),
    )) {
      return;
    }
    if (!await (Kilit.ornek?.dogrula(
          tx('{ad} kaldırılsın mı?', {'ad': x['ad']}),
        ) ??
        Future.value(true))) {
      return;
    }
    if (await _yap('cihaz_kaldir', {'kimlik': x['kimlik']})) {
      _bildir(tx('{ad} kaldırıldı.', {'ad': x['ad']}));
    }
  }

  Future<void> _eskiyiKaldir(Map<String, dynamic> x) async {
    if (!await _kaldirOnayi(
      x,
      tx(
        'Bu cihazın tünel anahtarı silinir; o cihaz bu köprüye bir daha bağlanamaz '
        '(yeniden eklemek için o cihazda profili yeniden oluşturmak gerekir).',
      ),
    )) {
      return;
    }
    try {
      await c.istemci.iste('kopru_cihazi_kaldir', {'anahtar': x['anahtar']});
    } catch (e) {
      _bildir(tx('Kaldırılamadı: {e}', {'e': e}));
    }
    await _eskileriOku();
  }

  Future<void> _izinVer(Map<String, dynamic> x) async {
    if (await (Kilit.ornek?.dogrula(tx('Yeniden izin ver')) ??
        Future.value(true))) {
      await _yap('cihaz_engel_kaldir', {'kimlik': x['kimlik']});
    }
  }

  Future<void> _dogrudanBaglan(Map<String, dynamic> p) => _mesgulken(
    () => ana.tailscaleDogrudanAc(
      parolaSor: (yanlis) => sudoParolasiSor(
        context,
        makine: '${p['ad']}',
        aciklama: tx(
          'Güvenlik duvarında Atölye köprüsünün portunu yalnız Tailscale '
          'ağına açmak için sudo parolan gerekiyor. Yalnız bu işte '
          'kullanılır, kaydedilmez.',
        ),
        yanlis: yanlis,
      ),
    ),
  );

  /// Aynı bilgisayar hem geçilebilen makine hem bağlanabilen cihaz olabilir:
  /// tek satırda görünsün. Ortak tek bilgileri makinenin kendi bildirdiği
  /// ad (kullanıcının verdiği etiket sayılmaz): o ad birden çok cihazda ya da
  /// makinede varsa hangisi olduğu belli değildir, ayrı durur.
  Map<String, dynamic>? _cihazi(Map<String, dynamic>? p) {
    if (p == null) return null;
    bool ayni(Map<String, dynamic> x, Map<String, dynamic> p) =>
        x['bu'] != true && x['ad'] != null && x['ad'] == p['makine'];
    final uyan = _cihazlar.where((x) => ayni(x, p)).toList();
    if (uyan.length != 1) return null;
    final makineler = ana.ayarlar.kopruProfilleri.where(
      (y) => ayni(uyan.single, y),
    );
    return makineler.length == 1 ? uyan.single : null;
  }

  Widget _makine(Map<String, dynamic>? p) {
    final id = p?['id'] as String? ?? 'yerel';
    final etkin = id == ana.etkinMakine;
    final arka = ana.arkaMakineler[id];
    final b = etkin ? ana.baglanti : arka?.baglanti ?? BaglantiDurumu.kapali;
    final ayni = p == null ? null : ana.ayniMakine(p);
    final hata = ayni != null
        ? tx(
            'Bu, {ad} ile aynı makine: "{s}" '
            'kaydının adresi o makineye çıkıyor. Sunucunun '
            'adresini kontrol et ya da bu profili sil.',
            {'ad': ayni['ad'], 's': p!['sunucu']},
          )
        : etkin
        ? ana.profilHatasi
        : b == BaglantiDurumu.bagli
        ? null
        : arka?.hata;
    final cihaz = _cihazi(p);
    return _Satir(
      key: ValueKey('m:$id'),
      simge: p == null && Termux.destekleniyor
          ? Icons.smartphone_rounded
          : Icons.computer_rounded,
      ad: p == null ? ana.buCihazAdi : p['ad'] as String? ?? '?',
      durum:
          hata ??
          switch (b) {
            BaglantiDurumu.bagli when etkin => tx('Şu an buradasın'),
            BaglantiDurumu.bagli => tx('Bağlı'),
            BaglantiDurumu.baglaniyor => tx('Bağlanıyor'),
            BaglantiDurumu.yetkisiz => tx('Anahtar yanlış'),
            BaglantiDurumu.kapali => tx('Bağlı değil'),
          },
      hatali: hata != null,
      acik: b == BaglantiDurumu.bagli,
      bekliyor: b == BaglantiDurumu.baglaniyor,
      ayrinti: p == null
          ? (ana.ayarlar.cihazAdi == null ? null : tx('Bu cihaz'))
          : [
              if (p['makine'] != null && p['makine'] != p['ad']) p['makine'],
              if (p['ts_adres'] != null)
                tx('Tailscale: {a}', {'a': p['ts_adres']}),
              if (p['sunucu'] != null) tx('sunucu: {s}', {'s': p['sunucu']}),
              if (p['ts_adres'] == null) tx('port {p}', {'p': p['port']}),
            ].join(' · '),
      isler: [
        if (!etkin)
          (
            tx('Sohbetlerde buna geç'),
            Icons.login_rounded,
            () => ana.profilSec(p == null ? null : id),
          )
        else if (b == BaglantiDurumu.kapali)
          (
            tx('Yeniden bağlan'),
            Icons.refresh_rounded,
            () => ana.profilSec(p == null ? null : id),
          ),
        (
          tx('Adını değiştir'),
          Icons.edit_outlined,
          () => makineAdiSor(
            context,
            ana,
            id,
            p == null ? ana.ayarlar.cihazAdi : p['ad'] as String?,
          ),
        ),
        if (p != null && etkin && !_mesgul && ana.yetenek('ts_dogrudan'))
          if (p['ts_adres'] == null)
            (
              tx("Tailscale'den doğrudan bağlan"),
              Icons.bolt_rounded,
              () => _dogrudanBaglan(p),
            )
          else if (p['sunucu'] != null)
            (
              tx('SSH tüneline dön'),
              Icons.undo_rounded,
              () => _mesgulken(ana.tailscaleDogrudanKapat),
            ),
        if (cihaz != null)
          (
            tx('Buraya bağlanmasını kaldır'),
            Icons.link_off_rounded,
            () => _kaldir(cihaz),
          ),
        if (p != null)
          (
            tx('Listeden sil'),
            Icons.delete_outline_rounded,
            () => ana.profilSil(id),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([ana, c, ...ana.arkaMakineler.values]),
    builder: (context, _) {
      final r = Theme.of(context).colorScheme;
      final profiller = ana.ayarlar.kopruProfilleri;
      final birlesen = {for (final p in profiller) ?_cihazi(p)?['kimlik']};
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AyarGrubu(tx('Cihazların'), [
            if (ana.profil == null &&
                ana.kopruSurumu != null &&
                !ana.yetenek('kopru_profili'))
              AyarSatiri(
                simge: Icon(
                  Icons.system_update_rounded,
                  size: 21,
                  color: r.error,
                ),
                baslik: tx('Köprü güncel değil'),
                aciklama: tx('Başka makineler için {g} gerekiyor; bağlı {s}', {
                  'g': Calisma.gerekenKopruSurumu,
                  's': ana.kopruSurumu,
                }),
                sag: AyarDugmesi(
                  tx('Güncelle'),
                  ana.kopruGuncelleniyor
                      ? null
                      : () async {
                          final tamam = await ana.kopruyuGuncelle();
                          _bildir(
                            tamam
                                ? tx('Köprü güncellendi.')
                                : tx(
                                    'Köprü güncellenemedi; Güncelleme ve köprü › "Araçları yeniden kur"u dene.',
                                  ),
                          );
                          await _eskileriOku();
                        },
                ),
              ),
            if (Termux.destekleniyor)
              BuCihazSatiri(calisma: ana, makine: _makine(null))
            else
              _makine(null),
            for (final p in profiller) _makine(p),
            for (final x in _cihazlar)
              if (x['bu'] != true && !birlesen.contains(x['kimlik']))
                _Satir(
                  key: ValueKey('c:${x['kimlik']}'),
                  simge: x['tur'] == 'android' || x['tur'] == 'iOS'
                      ? Icons.smartphone_rounded
                      : Icons.computer_rounded,
                  ad: '${x['ad']}',
                  acik: x['tur'] == 'kopru' ? null : x['bagli'] == true,
                  durum: x['tur'] == 'kopru'
                      ? tx('Ajanları buradaki sohbetlere yazabilir')
                      : x['bagli'] == true
                      ? tx('Bağlı')
                      : tx('Son görülme: {z}', {
                          'z': goreliZaman(x['son'] as num?),
                        }),
                  isler: [
                    (tx('Kaldır'), Icons.link_off_rounded, () => _kaldir(x)),
                  ],
                ),
            for (final x in _eskiler)
              _Satir(
                key: ValueKey('e:${x['anahtar']}'),
                simge: Icons.devices_other_rounded,
                ad: x['ad'] as String? ?? '?',
                durum: tx('Eski biçimde eklenmiş'),
                ayrinti: tx('anahtar …{a}', {'a': x['anahtar']}),
                isler: [
                  (
                    tx('Kaldır'),
                    Icons.link_off_rounded,
                    () => _eskiyiKaldir(x),
                  ),
                ],
              ),
            for (final x in _engelli)
              _Satir(
                key: ValueKey('b:${x['kimlik']}'),
                simge: Icons.block_rounded,
                ad: '${x['ad']}',
                durum: tx('Kaldırıldı; bağlanamaz'),
                isler: [
                  (
                    tx('Yeniden izin ver'),
                    Icons.undo_rounded,
                    () => _izinVer(x),
                  ),
                ],
              ),
            AyarSatiri(
              simge: Icon(Icons.add_circle_rounded, size: 21, color: r.primary),
              baslik: tx('Cihaz ekle'),
              aciklama: tx('Tailscale hesabındakiler listelenir'),
              sag: ayarOku,
              dokun: _mesgul
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      builder: (_) => TailscaleEklePenceresi(calisma: ana),
                    ),
            ),
          ]),
          if (_hata case final h?) ayarNotu(context, h, renk: r.error),
          if (widget.erisim.isNotEmpty)
            AyarGrubu(tx('Dışarıdan erişim'), widget.erisim),
          if (_komsu case final k?) ...[
            AyarGrubu(tx('Birlikte çalışma'), [
              AyarSatiri(
                simge: Icon(
                  Icons.forum_outlined,
                  size: 21,
                  color: r.onSurfaceVariant,
                ),
                baslik: tx('Ajanlar makineler arasında çalışsın'),
                aciklama: k['acik'] == true
                    ? tx('Öteki makinelere soru sorup iş verebilirler')
                    : tx('Kapalı'),
                sag: ayarAnahtari(k['acik'] == true, _komsuAyarla),
                dokun: () => _komsuAyarla(k['acik'] != true),
              ),
            ]),
            ayarNotu(context, _komsuAciklama(k)),
          ],
        ],
      );
    },
  );
}

/// Simge, ad, durum, nokta ve ⋮ menüsü. Satıra dokunmak da menüyü açar.
class _Satir extends StatefulWidget {
  const _Satir({
    super.key,
    required this.simge,
    required this.ad,
    required this.durum,
    required this.isler,
    this.acik,
    this.bekliyor = false,
    this.hatali = false,
    this.ayrinti,
  });
  final IconData simge;
  final String ad, durum;
  final bool? acik;
  final bool bekliyor, hatali;
  final String? ayrinti;
  final List<_Is> isler;

  @override
  State<_Satir> createState() => _SatirState();
}

class _SatirState extends State<_Satir> {
  // Menü açıkken liste yenilense de seçim kaybolmasın diye kalıcı.
  final _menu = GlobalKey<PopupMenuButtonState<_Is>>();

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final w = widget;
    return AyarSatiri(
      simge: Icon(w.simge, size: 21, color: r.onSurfaceVariant),
      baslik: w.ad,
      aciklama: w.durum,
      aciklamaRengi: w.hatali ? r.error : null,
      dokun: () => _menu.currentState?.showButtonMenu(),
      sag: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (w.acik case final acik?)
            AyarNoktasi(acik: acik, bekliyor: w.bekliyor),
          SizedBox(
            width: 36,
            height: 36,
            child: PopupMenuButton<_Is>(
              key: _menu,
              tooltip: tx('{ad} seçenekleri', {'ad': w.ad}),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.more_vert_rounded,
                size: 19,
                color: r.onSurfaceVariant,
              ),
              onSelected: (x) => x.$3(),
              itemBuilder: (_) => [
                if (w.ayrinti case final a? when a.isNotEmpty) ...[
                  PopupMenuItem(
                    enabled: false,
                    height: 34,
                    child: Text(
                      a,
                      style: ayarGrisi.copyWith(color: r.onSurfaceVariant),
                    ),
                  ),
                  const PopupMenuDivider(),
                ],
                for (final x in w.isler)
                  PopupMenuItem(
                    value: x,
                    child: Row(
                      children: [
                        Icon(x.$2, size: 19),
                        const SizedBox(width: 12),
                        Flexible(child: Text(x.$1)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _komsuAciklama(Map<String, dynamic> k) {
  final adlar = [
    for (final x in (k['komsular'] as List?) ?? const []) '${(x as Map)['ad']}',
  ].join(', ');
  final n = (k['bekleyen'] as num?)?.toInt() ?? 0;
  if (k['acik'] != true) {
    return tx(
      'Kapalı: öteki makineler bu makinenin sohbetlerini görmez, iş veremez.',
    );
  }
  return [
    adlar.isEmpty
        ? tx(
            'Bir ajan öteki makinelerindeki sohbetlere sorabilir ya da istersen işi '
            'orada başka bir ajana yaptırabilir. '
            'Uygulama iki makineye de bağlanınca kendiliğinden tanışırlar.',
          )
        : tx(
            'Buradaki ajanlar şu makinelerde de soru sorup iş yaptırabilir: {l}.',
            {'l': adlar},
          ),
    if (n > 0) tx('{n} mesaj sırada bekliyor.', {'n': n}),
  ].join(' ');
}
