import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/kopru_istemci.dart';

/// Köprünün makinesinin masaüstü, canlı: kareler köprüden kendi hızında gelir
/// (bağlantı yavaşsa kendiliğinden seyrekleşir); dokunuşlar o makinenin
/// sanal faresine ve klavyesine gider (LifeOS, izin penceresi yok).
class CanliMasaustu extends StatefulWidget {
  const CanliMasaustu({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<CanliMasaustu> createState() => _CanliMasaustuState();
}

class _CanliMasaustuState extends State<CanliMasaustu>
    with WidgetsBindingObserver {
  Uint8List? _kare;
  int _genislik = 0, _yukseklik = 0;
  String? _hata;
  bool _lifeosKapali = false;
  bool _calisiyor = true;
  bool _onde = true;
  Offset? _son; // son dokunulan nokta (karenin pikselleri): kaydırma orada
  final _yazi = TextEditingController();
  int _kareSayisi = 0;
  DateTime _olcumBasi = DateTime.now();
  double _fps = 0;

  KopruIstemci get _i => widget.calisma.istemci;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_dongu());
  }

  @override
  void dispose() {
    _calisiyor = false;
    WidgetsBinding.instance.removeObserver(this);
    _yazi.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Arka plandayken kare istenmez (pil ve veri), öne gelince sürer.
    _onde = s == AppLifecycleState.resumed;
  }

  int _istenenGenislik() {
    final m = MediaQuery.maybeOf(context);
    if (m == null) return 1280;
    final px = (m.size.longestSide * m.devicePixelRatio).round();
    return px.clamp(640, 1600);
  }

  Future<void> _dongu() async {
    while (_calisiyor) {
      if (!_onde || _lifeosKapali) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        continue;
      }
      try {
        final r = await _i.iste('canli_masaustu_kare', {
          'en': _istenenGenislik(),
          'kalite': 60,
        });
        if (!mounted) return;
        final veri = base64Decode(r['veri'] as String);
        _kareSayisi++;
        final gecen = DateTime.now().difference(_olcumBasi).inMilliseconds;
        if (gecen >= 2000) {
          _fps = _kareSayisi * 1000 / gecen;
          _kareSayisi = 0;
          _olcumBasi = DateTime.now();
        }
        setState(() {
          _kare = veri;
          _genislik = (r['genislik'] as num?)?.toInt() ?? 0;
          _yukseklik = (r['yukseklik'] as num?)?.toInt() ?? 0;
          _hata = null;
        });
      } on KopruHatasi catch (e) {
        if (!mounted) return;
        setState(() {
          _hata = e.mesaj;
          _lifeosKapali = e.ayrinti?['lifeos_kapali'] == true;
        });
        await Future<void>.delayed(const Duration(seconds: 2));
      } catch (e) {
        if (!mounted) return;
        setState(() => _hata = '$e');
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  Future<void> _eylem(
    String eylem, [
    Map<String, dynamic> ek = const {},
  ]) async {
    try {
      await _i.iste('canli_masaustu_eylem', {'eylem': eylem, ...ek});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  /// Görüntüdeki konum (widget'ın kendi boyutunda) → karenin pikselleri.
  Map<String, dynamic>? _nokta(Offset yerel, Size boyut) {
    if (_genislik == 0 || boyut.width == 0) return null;
    final x = (yerel.dx / boyut.width * _genislik).clamp(0, _genislik - 1);
    final y = (yerel.dy / boyut.height * _yukseklik).clamp(0, _yukseklik - 1);
    _son = Offset(x.toDouble(), y.toDouble());
    return {'x': x.round(), 'y': y.round()};
  }

  Future<void> _kontroluAc() async {
    try {
      await _i.iste('canli_masaustu_ac');
      setState(() {
        _lifeosKapali = false;
        _hata = null;
      });
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    }
  }

  void _kaydir(int miktar) {
    final s = _son ?? Offset(_genislik / 2, _yukseklik / 2);
    unawaited(
      _eylem('kaydir', {
        'x': s.dx.round(),
        'y': s.dy.round(),
        'miktar': miktar,
      }),
    );
  }

  Future<void> _gonderYazi() async {
    final t = _yazi.text;
    if (t.isEmpty) return;
    _yazi.clear();
    await _eylem('yaz', {'metin': t});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final kare = _kare;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(widget.calisma.kopruEtiketi),
        actions: [
          if (_fps > 0)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  tx('{n} kare/sn', {'n': _fps.toStringAsFixed(0)}),
                  style: t.textTheme.labelSmall,
                ),
              ),
            ),
          IconButton(
            tooltip: tx('Yukarı kaydır'),
            onPressed: () => _kaydir(-3),
            icon: const Icon(Icons.keyboard_arrow_up),
          ),
          IconButton(
            tooltip: tx('Aşağı kaydır'),
            onPressed: () => _kaydir(3),
            icon: const Icon(Icons.keyboard_arrow_down),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_hata != null)
            Material(
              color: t.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Expanded(child: Text(_hata!)),
                    if (_lifeosKapali)
                      FilledButton(
                        onPressed: _kontroluAc,
                        child: Text(tx('Bilgisayar kontrolünü aç')),
                      ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: kare == null
                ? const Center(child: CircularProgressIndicator())
                : InteractiveViewer(
                    maxScale: 5,
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: _genislik > 0 && _yukseklik > 0
                            ? _genislik / _yukseklik
                            : 16 / 9,
                        child: LayoutBuilder(
                          builder: (context, k) {
                            final boyut = Size(k.maxWidth, k.maxHeight);
                            return GestureDetector(
                              onTapUp: (d) {
                                final n = _nokta(d.localPosition, boyut);
                                if (n != null) unawaited(_eylem('tikla', n));
                              },
                              onDoubleTapDown: (d) =>
                                  _nokta(d.localPosition, boyut),
                              onDoubleTap: () {
                                final s = _son;
                                if (s != null) {
                                  unawaited(
                                    _eylem('cift', {
                                      'x': s.dx.round(),
                                      'y': s.dy.round(),
                                    }),
                                  );
                                }
                              },
                              onLongPressStart: (d) {
                                final n = _nokta(d.localPosition, boyut);
                                if (n != null) unawaited(_eylem('sag', n));
                              },
                              child: Image.memory(
                                kare,
                                gaplessPlayback: true,
                                fit: BoxFit.fill,
                                filterQuality: FilterQuality.medium,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
          ),
          Material(
            color: t.colorScheme.surface,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _yazi,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _gonderYazi(),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: tx('Bilgisayara yaz…'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tx('Gönder'),
                      onPressed: _gonderYazi,
                      icon: const Icon(Icons.send),
                    ),
                    PopupMenuButton<String>(
                      tooltip: tx('Tuşlar'),
                      icon: const Icon(Icons.keyboard),
                      onSelected: (tus) =>
                          unawaited(_eylem('tus', {'tuslar': tus})),
                      itemBuilder: (_) => [
                        for (final (tus, ad) in [
                          ('enter', 'Enter'),
                          ('backspace', tx('Geri sil')),
                          ('tab', 'Tab'),
                          ('esc', 'Esc'),
                          ('ctrl+c', 'Ctrl+C'),
                          ('ctrl+v', 'Ctrl+V'),
                          ('ctrl+z', 'Ctrl+Z'),
                          ('alt+tab', 'Alt+Tab'),
                          ('alt+f4', 'Alt+F4'),
                          ('super', tx('Başlat menüsü')),
                        ])
                          PopupMenuItem(value: tus, child: Text(ad)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
