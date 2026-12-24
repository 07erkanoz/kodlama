import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../arayuz/kod_sehri/is_karti.dart';
import '../arayuz/kod_sehri/ressam.dart';
import '../arayuz/kod_sehri/sehir.dart';
import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/sohbet.dart';
import '../model/yol.dart';

/// Çalışma alanı: açık sohbetin projesi bir "kod şehri" olarak; ajan robotu
/// okuduğu, yazdığı dosyaların binalarına uçar, komutları kulede çalıştırır,
/// onay isterken binayı amber bir kafese alır. "Üs" görünümünde bütün
/// makinelerin projeleri tek şehirde: çalışanlar parlar, onay bekleyenler kafeste.
class CalismaAlani extends StatefulWidget {
  const CalismaAlani({super.key, required this.calisma, this.sohbet});
  final Calisma calisma;

  /// Açık sohbet; yoksa doğrudan Üs görünümü.
  final Sohbet? sohbet;

  @override
  State<CalismaAlani> createState() => _CalismaAlaniState();
}

const _zemin = Color(0xFF04060D);
const _panel = Color(0xC7090E1C);
const _cizgi = Color(0x386E96DC);
const _soluk = Color(0xFF8D9BBB);
const _onayRenk = Color(0xFFFFB547);
const _veri = TextStyle(
  fontFamily: 'monospace',
  fontSize: 11.5,
  color: Color(0xFFE8EEFB),
);

class _CalismaAlaniState extends State<CalismaAlani>
    with SingleTickerProviderStateMixin {
  Calisma get c => widget.calisma;
  Sohbet? get s => widget.sohbet;

  late bool _us = s == null;
  SehirOyunu? _proje;
  SehirOyunu? _usOyun;
  String? _hata;
  final _kam = Kamera();
  final _saat = ValueNotifier(0);
  final _hud = ValueNotifier(0);
  late final Ticker _ticker;
  Duration _son = Duration.zero;
  StreamSubscription? _abone;
  bool _elle = false;
  Timer? _elleBitti;
  double? _olcekBas, _uzakBas;
  int _kare = 0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _ticker = createTicker(_tik)..start();
    _abone = c.olaylar.listen((e) {
      if (s != null && e['oturum'] == s!.id) _proje?.olay(e);
    });
    if (s != null) unawaited(_projeyiKur());
    _usuKur();
    c.addListener(_usuKur);
  }

  @override
  void dispose() {
    c.removeListener(_usuKur);
    _abone?.cancel();
    _ticker.dispose();
    _elleBitti?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  /// Projenin dosyaları (köprüden); eski köprüde sohbetin dokunduğu dosyalar.
  Future<void> _projeyiKur() async {
    final s = this.s!;
    var dosyalar = <(String, int)>[];
    if (c.yetenek('proje_haritasi')) {
      try {
        final r = await c.istemci.iste('proje_haritasi', {
          'oturum': s.id,
          'cwd': s.cwd,
        });
        dosyalar = [
          for (final d
              in (r['dosyalar'] as List? ?? const []).whereType<List>())
            (d[0] as String, (d[1] as num).toInt()),
        ];
      } catch (e) {
        _hata = '$e';
      }
    }
    await s.dosyalariGetir(); // yüklenmemiş eski bölümlerdekiler de
    if (!mounted) return;
    final oyun = SehirOyunu(
      sehir: Sehir.kur(dosyalar),
      cwd: s.cwd,
      ajan: s.ajan,
    );
    // Sohbetin şimdiye kadarki hali: değişen dosyalar, çalışıyor mu, bekleyen onay.
    for (final o in s.dosyalar.reversed) {
      oyun.olay({'ev': 'dosya', 'yol': o.yol, 'eylem': o.eylem});
    }
    for (final o in s.ogeler) {
      if (o is AracOge) oyun.gecmis.insert(0, '${o.ad} · ${o.ozet}');
      if (o is OnayOge && !o.kapandi) {
        oyun.olay({
          'ev': 'onay',
          'rid': o.rid,
          'arac': o.arac,
          'ozet': o.ozet,
          'girdi': _json(o.girdi),
        });
      }
    }
    if (oyun.gecmis.length > 12)
      oyun.gecmis.removeRange(12, oyun.gecmis.length);
    oyun.calisiyor = s.calisiyor;
    // Geçmiş turların dosyaları sonraki turun sonucuna sayılmasın.
    if (!s.calisiyor) oyun.turDegisen.clear();
    if (!mounted) return;
    setState(() => _proje = oyun);
  }

  static Object? _json(String g) {
    try {
      return jsonDecode(g);
    } catch (_) {
      return g;
    }
  }

  /// Üs: makineler mahalle, projeler bina (sohbet sayısıyla); çalışanlar parlar.
  void _usuKur() {
    final girdiler = <(String, int)>[];
    final durum = <String, (bool, bool)>{}; // yol → (çalışıyor, onay)
    void ekle(
      String makine,
      List<Map<String, dynamic>> oturumlar,
      Set<String> onayli,
    ) {
      final projeler = <String, List<Map<String, dynamic>>>{};
      for (final o in oturumlar) {
        if (o['asistan'] == true) continue;
        final ad = (o['sunucu'] as String?) != null
            ? '${o['sunucu']}·${(o['uzak_klasor'] as String? ?? '~').yolAdi}'
            : (o['cwd'] as String? ?? '').yolParcalari.lastOrNull ?? '?';
        (projeler[ad] ??= []).add(o);
      }
      for (final p in projeler.entries) {
        final yol = '$makine/${p.key}';
        girdiler.add((yol, 80 * p.value.length + 60));
        durum[yol] = (
          p.value.any((o) => o['durum'] == 'calisiyor'),
          p.value.any((o) => onayli.contains(o['id'])),
        );
      }
    }

    ekle(c.makineAdi(c.etkinMakine), c.oturumlar, const {});
    for (final m in c.arkaMakineler.values) {
      ekle(m.ad, m.oturumlar, m.onaylar.keys.toSet());
    }
    final anahtar = girdiler.map((g) => g.$1).join('|');
    if (_usOyun == null || _usAnahtar != anahtar) {
      _usAnahtar = anahtar;
      _usOyun = SehirOyunu(sehir: Sehir.kur(girdiler), cwd: '', ajan: 'claude');
    }
    _usDurum = durum;
  }

  String? _usAnahtar;
  Map<String, (bool, bool)> _usDurum = {};

  SehirOyunu? get _oyun => _us ? _usOyun : _proje;

  void _tik(Duration d) {
    final oyun = _oyun;
    if (oyun == null) {
      _son = d;
      return;
    }
    // Boşta (iş, onay, inceleme, parçacık yok) ~20 kare/sn yeter: pil.
    final bosta =
        !oyun.calisiyor &&
        oyun.simdiki == null &&
        oyun.kuyruk.isEmpty &&
        oyun.onay == null &&
        oyun.inceleme == null &&
        oyun.parcaciklar.isEmpty &&
        !_elle &&
        !(_us && _usDurum.values.any((x) => x.$1 || x.$2));
    if (bosta && (d - _son).inMicroseconds < 48000) return;
    final dt = ((d - _son).inMicroseconds / 16667).clamp(0.0, 3.0);
    _son = d;
    if (_us) _usAnimasyon(oyun, dt);
    oyun.ilerle(dt);
    if (!_elle) {
      _kam.aci += .0011 * dt;
      // İşi izle: odaklanan işte yaklaş, boşta şehrin tamamı (Üs hep geniş).
      _kam.izle(oyun, dt, carpan: _us ? 1.05 : 1, odakla: !_us);
    }
    _saat.value++;
    if (++_kare % 8 == 0) _hud.value++;
  }

  /// Üs: çalışan projelerin binaları parlar; robot sırayla onların üstünde dolaşır.
  void _usAnimasyon(SehirOyunu oyun, double dt) {
    final calisan = <Bina>[];
    for (final b in oyun.sehir.binalar) {
      final (cal, onay) = _usDurum[b.yol] ?? (false, false);
      if (cal) {
        b.parlak = math.max(b.parlak, .55 + .3 * math.sin(oyun.zaman * .05));
        calisan.add(b);
      }
      if (onay && oyun.onay?.bina != b) {
        oyun.onay = (rid: '', arac: '', ozet: '', bina: b);
      }
    }
    if (oyun.onay != null &&
        !(_usDurum[oyun.onay!.bina?.yol] ?? (false, false)).$2)
      oyun.onay = null;
    if (oyun.simdiki == null && oyun.kuyruk.isEmpty && calisan.isNotEmpty) {
      final b = calisan[(oyun.zaman ~/ 300) % calisan.length];
      oyun.kuyruk.add(
        Eylem('izle', tx('{yol} · çalışıyor', {'yol': b.yol}), yol: b.yol),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _zemin,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                _elleBasla();
                _kam.uzaklik = (_kam.uzaklik + e.scrollDelta.dy * .04).clamp(
                  10.0,
                  160.0,
                );
              }
            },
            child: GestureDetector(
              onScaleStart: (d) {
                _elleBasla();
                _olcekBas = 1;
                _uzakBas = _kam.uzaklik;
              },
              onScaleUpdate: (d) {
                _kam.aci -= d.focalPointDelta.dx * .006;
                _kam.egim = (_kam.egim + d.focalPointDelta.dy * .004).clamp(
                  .18,
                  1.3,
                );
                if (d.scale != _olcekBas && _uzakBas != null) {
                  _kam.uzaklik = (_uzakBas! / d.scale).clamp(10.0, 160.0);
                }
              },
              onScaleEnd: (_) => _elleBitir(),
              child: _oyun == null
                  ? Center(
                      child: Text(
                        _hata ?? tx('Şehir kuruluyor…'),
                        style: _veri.copyWith(color: _soluk),
                      ),
                    )
                  : CustomPaint(
                      painter: SehirRessami(_oyun!, _kam, _saat),
                      size: Size.infinite,
                    ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _hud,
            builder: (context, _, _) => _ustBilgi(context),
          ),
        ],
      ),
    );
  }

  void _elleBasla() {
    _elle = true;
    _elleBitti?.cancel();
  }

  void _elleBitir() {
    _elleBitti?.cancel();
    _elleBitti = Timer(const Duration(seconds: 6), () => _elle = false);
  }

  Widget _ustBilgi(BuildContext context) {
    final oyun = _oyun;
    final genis = MediaQuery.sizeOf(context).width >= 720;
    final pad = MediaQuery.paddingOf(context);
    final s = this.s;
    final gecen = s?.turBasi == null
        ? null
        : DateTime.now().difference(s!.turBasi!);
    final adim = oyun == null
        ? ''
        : _us
        ? _projedeCalisan(_usDurum.values.where((d) => d.$1).length)
        : oyun.onay != null
        ? '${tx('Onay bekliyor')} · ${oyun.onay!.arac}'
              '${oyun.onaylar.length > 1 ? ' (+${oyun.onaylar.length - 1})' : ''}'
        : oyun.yeniden != null
        ? '${tx('Yanıt alınamadı, yeniden deniyor')} · ${oyun.yeniden!.$1}'
              '${oyun.yeniden!.$2 != null ? '/${oyun.yeniden!.$2}' : ''}'
        : oyun.simdiki?.metin ??
              (oyun.dusunuyor
                  ? tx('Düşünüyor…')
                  : oyun.calisiyor
                  ? tx('Çalışıyor…')
                  : tx('Yeni görev bekleniyor'));
    return Stack(
      children: [
        // üst: başlık ve görünüm seçimi
        Positioned(
          left: math.max(16, pad.left),
          right: math.max(16, pad.right),
          top: pad.top + 10,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                tooltip: tx('Kapat'),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white70),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (_us ? tx('Atölye üssü') : s?.baslik ?? '').toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _us
                          ? '${_sayili(c.makineListesi.length, tx('1 makine'), tx('{n} makine', {'n': c.makineListesi.length}))} · '
                                '${_sayili(_usDurum.length, tx('1 proje'), tx('{n} proje', {'n': _usDurum.length}))}'
                          : [
                              c.makineAdi(c.etkinMakine),
                              ajanAdi(s?.ajan ?? ''),
                              if (s?.model != null) s!.model!,
                              s?.cwd.yolAdi ?? '',
                              if (gecen != null && (oyun?.calisiyor ?? false))
                                '${gecen.inMinutes.toString().padLeft(2, '0')}:${(gecen.inSeconds % 60).toString().padLeft(2, '0')}',
                            ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _veri.copyWith(color: _soluk),
                    ),
                  ],
                ),
              ),
              if (this.s != null)
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: _panel,
                    foregroundColor: _soluk,
                    selectedBackgroundColor: const Color(0xFF62D0FF),
                    selectedForegroundColor: _zemin,
                    side: const BorderSide(color: _cizgi),
                  ),
                  segments: [
                    ButtonSegment(value: false, label: Text(tx('Proje'))),
                    ButtonSegment(value: true, label: Text(tx('Üs'))),
                  ],
                  selected: {_us},
                  onSelectionChanged: (v) => setState(() => _us = v.first),
                ),
            ],
          ),
        ),
        // turun sayaçları (projede)
        if (!_us && oyun != null && oyun.sayac.isNotEmpty)
          Positioned(
            left: 16,
            right: 16,
            top: pad.top + 64,
            child: TurSayaclari(oyun: oyun),
          ),
        // şu anki adım: Üs'te ya da iş kartı boşken
        if (adim.isNotEmpty &&
            (_us ||
                oyun == null ||
                (oyun.simdiki == null && !oyun.dusunuyor) ||
                s == null) &&
            !(oyun?.sayac.isNotEmpty == true && !_us))
          Positioned(
            left: 0,
            right: 0,
            top: pad.top + 64,
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 520),
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: _panel,
                  border: Border.all(
                    color: oyun?.onay != null ? _onayRenk : _cizgi,
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: oyun?.onay != null
                            ? _onayRenk
                            : oyun?.robot.renk,
                        boxShadow: [
                          BoxShadow(
                            color:
                                (oyun?.onay != null
                                    ? _onayRenk
                                    : oyun?.robot.renk) ??
                                _soluk,
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        adim,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _veri.copyWith(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        // sağ: değişen dosyalar (geniş ekranda)
        if (genis && !_us && oyun != null)
          Positioned(
            right: math.max(16, pad.right),
            top: pad.top + 110,
            width: 230,
            child: _kutu(tx('Değişen dosyalar'), [
              if (oyun.degisen.isEmpty)
                Text(tx('henüz yok'), style: _veri.copyWith(color: _soluk)),
              for (final d in oyun.degisen.entries.take(10))
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        d.key.yolAdi,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _veri,
                      ),
                    ),
                    if (d.value.$1 + d.value.$2 > 0) ...[
                      Text(
                        '+${d.value.$1}',
                        style: _veri.copyWith(color: const Color(0xFF4ADE80)),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '−${d.value.$2}',
                        style: _veri.copyWith(color: const Color(0xFFFF5A6A)),
                      ),
                    ],
                  ],
                ),
            ]),
          ),
        // Üs: çalışan projeler (dokununca o sohbetin şehrine)
        if (_us)
          Positioned(
            left: math.max(16, pad.left),
            right: math.max(16, pad.right),
            bottom: pad.bottom + 14,
            child: _usListesi(),
          )
        else if (oyun != null)
          Positioned(
            left: math.max(16, pad.left),
            right: math.max(16, pad.right),
            bottom: pad.bottom + 14,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: [
                  for (final (i, g)
                      in oyun.gecmis.take(10).toList().reversed.indexed)
                    Container(
                      margin: const EdgeInsets.only(left: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _panel,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color:
                              i == math.min(9, oyun.gecmis.length - 1) &&
                                  oyun.simdiki != null
                              ? oyun.robot.renk
                              : _cizgi,
                        ),
                      ),
                      child: Text(
                        g,
                        style: _veri.copyWith(fontSize: 11, color: _soluk),
                      ),
                    ),
                ],
              ),
            ),
          ),
        // canlı iş kartı: robotun o anki işinin kendisi
        if (!_us && oyun != null && s != null && oyun.onay == null)
          Positioned(
            left: math.max(16, pad.left),
            right: math.max(16, pad.right),
            bottom: pad.bottom + 52,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 560,
                  maxHeight: MediaQuery.sizeOf(context).height * .38,
                ),
                child: SingleChildScrollView(
                  reverse: true,
                  physics: const NeverScrollableScrollPhysics(),
                  child: IsKarti(oyun: oyun, sohbet: s),
                ),
              ),
            ),
          ),
        // onay kartı
        if (!_us && oyun?.onay != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: pad.bottom + 52,
            child: Center(child: _onayKarti(oyun!)),
          ),
        // bitiş
        if (!_us && (oyun?.bittiParlama ?? 0) > 0)
          Center(
            child: Opacity(
              opacity: oyun!.bittiParlama.clamp(0.0, 1.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    oyun.bittiHata ? tx('DURDU') : tx('TAMAMLANDI'),
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 4,
                      color: oyun.bittiHata
                          ? const Color(0xFFFF5A6A)
                          : const Color(0xFF4ADE80),
                      shadows: const [
                        Shadow(color: Color(0x884ADE80), blurRadius: 24),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(oyun.bittiMetni ?? '', style: _veri),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _kutu(String baslik, List<Widget> icerik) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
      color: _panel,
      border: Border.all(color: _cizgi),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          baslik.toUpperCase(),
          style: const TextStyle(
            color: _soluk,
            fontSize: 10.5,
            letterSpacing: 1.6,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        ...icerik.map(
          (w) => Padding(padding: const EdgeInsets.only(bottom: 3), child: w),
        ),
      ],
    ),
  );

  Widget _onayKarti(SehirOyunu oyun) {
    final o = oyun.onay!;
    return Container(
      width: math.min(440, MediaQuery.sizeOf(context).width - 32),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: const Color(0xE6241806),
        border: Border.all(color: _onayRenk),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [BoxShadow(color: Color(0x40FFB547), blurRadius: 40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '▲ ${tx('ONAY BEKLİYOR')}',
            style: const TextStyle(
              color: _onayRenk,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.black26,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '${o.arac}: ${o.ozet}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: _veri.copyWith(color: const Color(0xFFFFE2B0)),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _onayRenk,
                  foregroundColor: const Color(0xFF231400),
                ),
                onPressed: () => _karar(o.rid, 'izin'),
                child: Text(tx('İzin ver')),
              ),
              OutlinedButton(
                onPressed: () => _karar(o.rid, 'hep'),
                child: Text(tx('Bu oturumda hep')),
              ),
              TextButton(
                onPressed: () => _karar(o.rid, 'red'),
                child: Text(
                  tx('Reddet'),
                  style: const TextStyle(color: Color(0xFFFF5A6A)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _karar(String rid, String karar) async {
    final s = this.s;
    if (s == null) return;
    try {
      await c.onayVer(s.id, rid, karar);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Onay iletilemedi: {e}', {'e': e}))),
        );
      }
    }
  }

  static String _sayili(int n, String bir, String cok) => n == 1 ? bir : cok;

  static String _projedeCalisan(int n) => n == 1
      ? tx('1 projede ajan çalışıyor')
      : tx('{n} projede ajan çalışıyor', {'n': n});

  Widget _usListesi() {
    final satirlar = <(String, Map<String, dynamic>, bool)>[];
    for (final o in c.oturumlar) {
      if (o['durum'] == 'calisiyor') satirlar.add((c.etkinMakine, o, false));
    }
    for (final m in c.arkaMakineler.values) {
      for (final o in m.oturumlar) {
        final onay = m.onaylar.containsKey(o['id']);
        if (o['durum'] == 'calisiyor' || onay) satirlar.add((m.id, o, onay));
      }
    }
    if (satirlar.isEmpty) {
      return Center(
        child: Text(
          tx('Şu an çalışan ajan yok'),
          style: _veri.copyWith(color: _soluk),
        ),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (m, o, onay) in satirlar)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                backgroundColor: _panel,
                side: BorderSide(color: onay ? _onayRenk : _cizgi),
                avatar: Icon(
                  onay ? Icons.priority_high_rounded : Icons.bolt_rounded,
                  size: 16,
                  color: onay ? _onayRenk : const Color(0xFF62D0FF),
                ),
                label: Text(
                  '${c.makineAdi(m)} · ${o['baslik'] ?? ''}',
                  style: _veri,
                ),
                onPressed: () async {
                  await c.makinedeAc(m, o);
                  final sec = c.secili;
                  if (!mounted || sec == null) return;
                  await Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => CalismaAlani(calisma: c, sohbet: sec),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
