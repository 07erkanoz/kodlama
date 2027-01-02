import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../dil/dil.dart';
import '../servis/tarayici.dart';

/// "Tarayıcıda aç"ın altında: sayfa bu cihazın tarayıcısında açılmıyorsa başka
/// tarayıcı ya da başka bir telefon. Yalnız Android'de görünür.
class TarayiciSecenekleri extends StatefulWidget {
  const TarayiciSecenekleri({
    super.key,
    required this.adres,
    this.solda = false,
    this.kodGerek = false,
  });
  final Uri adres;

  /// Giriş sayfası sonunda bir kod verir; kod bu cihaza yazılacak.
  final bool kodGerek;

  /// Satır sola yaslanır (kurulum sayfası).
  final bool solda;

  @override
  State<TarayiciSecenekleri> createState() => _TarayiciSecenekleriState();
}

class _TarayiciSecenekleriState extends State<TarayiciSecenekleri> {
  List<TarayiciBilgisi> _liste = const [];

  @override
  void initState() {
    super.initState();
    Tarayici.liste().then((l) {
      if (mounted) setState(() => _liste = l);
    });
  }

  Future<void> _sec() async {
    final secili = await Tarayici.secili();
    if (!mounted) return;
    final y = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tx('Hangi tarayıcıda açılsın?')),
        children: [
          for (final t in _liste)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, t.paket),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(child: Text(t.ad)),
                    if (secili == t.paket || secili == null && t.varsayilan)
                      const Icon(Icons.check_rounded, size: 20),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (y == null) return;
    await Tarayici.hatirla(y);
    await Tarayici.ac(widget.adres);
  }

  @override
  Widget build(BuildContext context) {
    if (!Tarayici.secilebilir) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        alignment: widget.solda ? WrapAlignment.start : WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(
            tx('Sayfa açılmıyor mu?'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (_liste.length > 1)
            TextButton(onPressed: _sec, child: Text(tx('Başka tarayıcı'))),
          TextButton(
            onPressed: () => baskaTelefondaAc(
              context,
              widget.adres,
              kodGerek: widget.kodGerek,
            ),
            child: Text(tx('Başka telefon')),
          ),
        ],
      ),
    );
  }
}

/// Giriş penceresini kapatır; üstünde açık kalan (karekod, tarayıcı seçimi)
/// varsa önce onlar kapanır.
void girisPenceresiniKapat(BuildContext pencere, [Object? sonuc]) {
  final yol = ModalRoute.of(pencere);
  // Kullanıcı o an kapattıysa (kapanışı sürüyor) alttaki sayfa kapanmasın.
  if (yol == null || !yol.isActive) return;
  Navigator.of(pencere)
    ..popUntil((y) => y == yol)
    ..pop(sonuc);
}

/// Adresin karekodu: başka telefonun kamerasıyla okunur.
Future<void> baskaTelefondaAc(
  BuildContext context,
  Uri adres, {
  bool? kodGerek,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(tx('Başka telefonda aç')),
    scrollable: true,
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Karekod(veri: '$adres', boyut: 260),
          const SizedBox(height: 14),
          Text(
            kodGerek ?? true
                ? tx(
                    'Öteki telefonun kamerasıyla oku, orada giriş yap. Sayfa '
                    'kod verirse buradaki giriş penceresine yapıştır.',
                  )
                : tx(
                    'Öteki telefonun kamerasıyla oku, orada giriş yap. '
                    'Burası kendiliğinden ilerler.',
                  ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          Clipboard.setData(ClipboardData(text: '$adres'));
          Navigator.pop(context);
        },
        child: Text(tx('Bağlantıyı kopyala')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tx('Kapat')),
      ),
    ],
  ),
);

/// Huawei'de yalnız kendi tarayıcısı varken girişten önce çıkar: Edge ya da
/// Opera mağazadan kurulur, dönünce giriş orada kendiliğinden açılır.
class TarayiciKurPenceresi extends StatefulWidget {
  const TarayiciKurPenceresi({super.key, required this.adres});
  final Uri adres;

  /// Pencereyi açar; ekran yoksa false (adres doğrudan açılır).
  static bool goster(NavigatorState? gezgin, Uri adres) {
    if (gezgin == null || !gezgin.mounted) return false;
    if (_acik) return true;
    _acik = true;
    showDialog<void>(
      context: gezgin.context,
      builder: (_) => TarayiciKurPenceresi(adres: adres),
    ).whenComplete(() => _acik = false);
    return true;
  }

  static bool _acik = false;

  @override
  State<TarayiciKurPenceresi> createState() => _TarayiciKurPenceresiState();
}

class _TarayiciKurPenceresiState extends State<TarayiciKurPenceresi>
    with WidgetsBindingObserver {
  String? _hata;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState durum) {
    if (durum == AppLifecycleState.resumed) _bak();
  }

  /// Mağazadan dönüldü: kurulduysa giriş açılır.
  Future<void> _bak() async {
    if (await Tarayici.eksik() || !mounted) return;
    _git();
  }

  void _git() {
    Navigator.pop(context);
    Tarayici.ac(widget.adres);
  }

  Future<void> _kur(({String paket, String ad}) t) async {
    if (await Tarayici.magazadaAc(t.paket) || !mounted) return;
    setState(
      () => _hata = tx(
        'Mağaza açılamadı. AppGallery\'de "{ad}" diye ara, kurunca buraya dön.',
        {'ad': t.ad},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tx('Giriş için bir tarayıcı gerekiyor')),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tx(
                'Huawei\'nin kendi tarayıcısında giriş sayfaları takılabiliyor. '
                'Edge ya da Opera\'yı bir kez kur; buraya dönünce giriş '
                'kendiliğinden açılır.',
              ),
            ),
            const SizedBox(height: 16),
            for (final t in Tarayici.onerilen) ...[
              FilledButton(
                onPressed: () => _kur(t),
                child: Text(tx('{ad} kur', {'ad': t.ad})),
              ),
              const SizedBox(height: 8),
            ],
            if (_hata != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_hata!, style: TextStyle(color: r.error)),
              ),
            TextButton(
              onPressed: () => baskaTelefondaAc(context, widget.adres),
              child: Text(tx('Başka telefonda aç')),
            ),
            TextButton(
              onPressed: () async {
                final l = await Tarayici.liste();
                if (l.isNotEmpty) await Tarayici.hatirla(l.first.paket);
                if (mounted) _git();
              },
              child: Text(tx('Yine de Huawei tarayıcısında aç')),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
      ],
    );
  }
}

/// [veri]nin karekodu; koyu temada da okunsun diye hep beyaz zeminde.
class Karekod extends StatelessWidget {
  const Karekod({super.key, required this.veri, required this.boyut});
  final String veri;
  final double boyut;

  @override
  Widget build(BuildContext context) => Semantics(
    label: tx('Karekod'),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: boyut),
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _KarekodBoyaci(
            QrImage(
              QrCode.fromData(
                data: veri,
                errorCorrectLevel: QrErrorCorrectLevel.L,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _KarekodBoyaci extends CustomPainter {
  _KarekodBoyaci(this.kod);
  final QrImage kod;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final n = kod.moduleCount,
        k = size.width / (n + 8); // çevresi dört kare boş
    final siyah = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (kod.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTRB(
              ((x + 4) * k).floorToDouble(),
              ((y + 4) * k).floorToDouble(),
              ((x + 5) * k).floorToDouble(),
              ((y + 5) * k).floorToDouble(),
            ),
            siyah,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_KarekodBoyaci eski) => !identical(eski.kod, kod);
}
