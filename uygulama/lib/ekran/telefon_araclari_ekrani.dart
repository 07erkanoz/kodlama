import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/ayar_parcalari.dart';
import '../dil/dil.dart';
import '../servis/telefon_araclari.dart';

/// Ayarlar › Telefon araçları: ajanların telefonda yapabildikleri ve Android
/// izinlerinin durumu. Buradan vermek şart değil; ilk kullanımda da sorulur.
class TelefonAraclariSayfasi extends StatefulWidget {
  const TelefonAraclariSayfasi({super.key, this.bilgisayar});

  /// Ajanların çalıştığı bilgisayar (telefon ona henüz açılmadıysa).
  final String? bilgisayar;

  @override
  State<TelefonAraclariSayfasi> createState() => _TelefonAraclariSayfasiState();
}

class _TelefonAraclariSayfasiState extends State<TelefonAraclariSayfasi>
    with WidgetsBindingObserver {
  Map<String, bool>? _izinler;
  String? _hata;
  String? _sorulan;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _yukle();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Android ayarlarından dönünce yeni durum görünsün.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _yukle();
  }

  Future<void> _yukle() async {
    try {
      final r = await TelefonAraclari.izinler();
      if (mounted) setState(() => _izinler = r);
    } on PlatformException catch (e) {
      if (mounted) setState(() => _hata = e.message ?? e.code);
    }
  }

  Future<void> _iste(String grup) async {
    if (_sorulan != null) return;
    setState(() {
      _sorulan = grup;
      _hata = null;
    });
    try {
      final r = await TelefonAraclari.izinIste(grup);
      if (mounted) setState(() => _izinler = r);
    } on PlatformException catch (e) {
      if (mounted) setState(() => _hata = e.message ?? e.code);
    } finally {
      if (mounted) setState(() => _sorulan = null);
    }
  }

  static (IconData, String, String) _tanim(String grup) => switch (grup) {
    'dosyalar' => (
      Icons.folder_outlined,
      tx('Dosyalar ve galeri'),
      tx('İndirilenler, fotoğraflar ve öteki dosyalar'),
    ),
    'kamera' => (
      Icons.photo_camera_outlined,
      tx('Kamera'),
      tx('Fotoğraf çeker'),
    ),
    'mikrofon' => (
      Icons.mic_none,
      tx('Mikrofon'),
      tx('Ses kaydeder, söylediğini yazıya çevirir'),
    ),
    'konum' => (
      Icons.location_on_outlined,
      tx('Konum'),
      tx('Bulunduğun yer ve yakındaki Wi-Fi ağları'),
    ),
    'sms' => (
      Icons.sms_outlined,
      tx('SMS gönderme'),
      tx('Her mesajdan önce sana sorulur'),
    ),
    'arama' => (
      Icons.call_outlined,
      tx('Aramalar'),
      tx('Arama geçmişi ve arama; aramadan önce sorulur'),
    ),
    'rehber' => (
      Icons.contacts_outlined,
      tx('Rehber'),
      tx('Kişi bulur ve ekler'),
    ),
    'takvim' => (
      Icons.event_outlined,
      tx('Takvim'),
      tx('Etkinlikleri okur ve ekler'),
    ),
    'ekran_ayari' => (
      Icons.brightness_6_outlined,
      tx('Ekran parlaklığı'),
      tx('Parlaklığı değiştirir'),
    ),
    'hareket' => (
      Icons.directions_walk,
      tx('Adım sayar'),
      tx('Adım sayısını okur'),
    ),
    _ => (Icons.extension_outlined, grup, ''),
  };

  Widget _satir(String grup, bool verildi) {
    final (simge, ad, ne) = _tanim(grup);
    return AyarSatiri(
      simge: Icon(
        simge,
        size: 21,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      baslik: ad,
      aciklama: ne,
      sag: _sorulan == grup
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : verildi
          ? Icon(
              Icons.check_circle,
              size: 20,
              color: const Color(0xFF22A06B),
              semanticLabel: tx('İzin verildi'),
            )
          : TextButton(
              onPressed: () => _iste(grup),
              child: Text(tx('İzin ver')),
            ),
      dokun: verildi ? null : () => _iste(grup),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _izinler;
    return Scaffold(
      appBar: AppBar(title: Text(tx('Telefon araçları'))),
      body: ayarSayfasi(context, [
        ayarNotu(
          context,
          tx(
            'Sohbette "fotoğraf çek", "takvimime ekle" ya da "panodakini oku" '
            'de; ajan bu telefonda yapar. İzinleri şimdi vermen gerekmez, '
            'Android ilk kullanımda sorar.',
          ),
        ),
        if (widget.bilgisayar case final b?)
          ayarNotu(
            context,
            tx(
              '{m} üzerindeki ajanlar da kullansın istersen bir önceki '
              'sayfada "Bu telefonu ajanlara aç" seçeneğini aç.',
              {'m': b},
            ),
          ),
        if (_hata case final e?)
          ayarNotu(context, e, renk: Theme.of(context).colorScheme.error),
        const SizedBox(height: 14),
        if (l == null && _hata == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (l != null)
          AyarGrubu(
            tx('İzin isteyenler'),
            [for (final x in l.entries) _satir(x.key, x.value)],
            bilgi: tx(
              'Pano, bildirim, sesli okuma, titreşim, fener, ses düzeyi, '
              'alarm, paylaşma, indirme ve duvar kâğıdı izin istemeden çalışır. '
              'SMS ve bildirimleri ajan, telefon kontrolü açıksa ekrandan okur.',
            ),
          ),
      ]),
    );
  }
}
