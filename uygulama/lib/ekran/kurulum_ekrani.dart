import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/kopru_istemci.dart';
import '../servis/masaustu_kopru.dart';
import '../servis/yerel_token.dart';
import 'masaustu_kurulum.dart';

/// Bilgisayarda (ve geliştirmede web'de) ilk açılış. Android'inki
/// yerel_kurulum.dart'ta.
class KurulumEkrani extends StatefulWidget {
  const KurulumEkrani({super.key, required this.calisma, required this.bitti});

  final Calisma calisma;
  final VoidCallback bitti;

  @override
  State<KurulumEkrani> createState() => _KurulumEkraniState();
}

class _KurulumEkraniState extends State<KurulumEkrani> {
  /// Köprüye bağlanıldı: bu bilgisayarın kurulum ekranına geçilir.
  bool _masaustu = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.calisma;
    if (_masaustu) return MasaustuKurulum(calisma: c, bitti: widget.bitti);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              children: [
                Text(
                  uygulamaAdi,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 24),
                _ElleBaglan(
                  calisma: c,
                  bitti: () {
                    if (MasaustuKopru.destekleniyor) {
                      setState(() => _masaustu = true);
                    } else {
                      c.ayarlar.kurulumBitti = true;
                      widget.bitti();
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Android dışı (masaüstü, web): köprü elle başlatılır, buradan bağlanılır.
class _ElleBaglan extends StatefulWidget {
  const _ElleBaglan({required this.calisma, required this.bitti});
  final Calisma calisma;
  final VoidCallback bitti;

  @override
  State<_ElleBaglan> createState() => _ElleBaglanState();
}

class _ElleBaglanState extends State<_ElleBaglan> {
  late final _port = TextEditingController(
    text: '${widget.calisma.ayarlar.port}',
  );
  late final _token = TextEditingController(text: yerelKopruAnahtari() ?? '');
  String? _hata;
  bool _bekliyor = false;

  @override
  void initState() {
    super.initState();
    // Masaüstünde köprüyü uygulama başlatır ve anahtarı kendisi okur.
    if (MasaustuKopru.destekleniyor) _otomatik();
  }

  Future<void> _otomatik() async {
    setState(() => _bekliyor = true);
    try {
      final anahtar = await MasaustuKopru.baslat(
        port: int.tryParse(_port.text) ?? 8765,
      );
      if (anahtar != null) _token.text = anahtar;
      final p = MasaustuKopru.sonPort;
      if (p != null) _port.text = '$p';
      await _baglan();
    } catch (e) {
      if (mounted) {
        setState(() {
          _bekliyor = false;
          _hata = '$e';
        });
      }
    }
  }

  Future<void> _baglan() async {
    final c = widget.calisma;
    setState(() {
      _bekliyor = true;
      _hata = null;
    });
    c.ayarlar
      ..port = int.tryParse(_port.text) ?? 8765
      ..token = _token.text.trim();
    await c.yenidenKur();
    for (var i = 0; i < 20 && c.baglanti == BaglantiDurumu.baglaniyor; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
    }
    if (!mounted) return;
    if (c.baglanti == BaglantiDurumu.bagli) {
      widget.bitti();
    } else {
      setState(() {
        _bekliyor = false;
        _hata = c.baglanti == BaglantiDurumu.yetkisiz
            ? tx('Anahtar yanlış.')
            : tx('Köprüye ulaşılamadı.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Masaüstünde her şey kendiliğinden: adres ve anahtar yalnız olmazsa çıkar.
    if (MasaustuKopru.destekleniyor && _bekliyor && _hata == null) {
      return Column(
        children: [
          const SizedBox(height: 40),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(tx('Atölye bu bilgisayarda başlatılıyor…')),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          MasaustuKopru.destekleniyor
              ? tx(
                  'Köprü bu bilgisayarda kendiliğinden başlatılır ve anahtarı okunur. Olmazsa elle başlatabilirsin:\n  python3 kopru/atolye_kopru.py\nAnahtarı görmek için:\n  python3 kopru/atolye_kopru.py --token-goster',
                )
              : tx(
                  'Köprüyü kendin başlat:\n  python3 kopru/atolye_kopru.py\nAnahtarı görmek için:\n  python3 kopru/atolye_kopru.py --token-goster',
                ),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _port,
          decoration: const InputDecoration(labelText: 'Port'),
          keyboardType: TextInputType.number,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _token,
          decoration: InputDecoration(labelText: tx('Anahtar')),
          onSubmitted: (_) => _baglan(),
        ),
        if (_hata != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _hata!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _bekliyor ? null : _baglan,
          child: Text(tx('Bağlan')),
        ),
      ],
    );
  }
}
