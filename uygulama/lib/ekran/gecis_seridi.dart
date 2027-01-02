import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import 'yerel_kurulum.dart';

/// Ana ekranın altında, Termux'tan geçiş bitene dek: sayfa geri tuşuyla
/// kapandıysa oraya döndürür, kurulum arkada sürüyorsa bunu söyler.
class GecisSeridi extends StatefulWidget {
  const GecisSeridi({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<GecisSeridi> createState() => _GecisSeridiState();
}

class _GecisSeridiState extends State<GecisSeridi> {
  Calisma get c => widget.calisma.ana;
  late final Listenable _dinlenen = Listenable.merge([c, c.yerelMotor]);
  bool _gerekli = false;
  (bool, int)? _bakilan;

  @override
  void initState() {
    super.initState();
    _dinlenen.addListener(_bak);
    _bak();
  }

  @override
  void dispose() {
    _dinlenen.removeListener(_bak);
    super.dispose();
  }

  /// Termux'un kurulu olduğu yalnız çalışma yeri ya da erteleme değişince
  /// sorulur.
  Future<void> _bak() async {
    final a = c.ayarlar;
    final simdi = (c.termuxta, a.gecisErtelendi);
    if (_bakilan != simdi) {
      _bakilan = simdi;
      final g = c.termuxta && a.gecisErtelendi > 0 && await c.gecisGerekli();
      if (_bakilan == simdi) _gerekli = g;
    }
    if (mounted) setState(() {});
  }

  /// Yazı, süren bir iş mi, kapatılabilir mi; gösterecek bir şey yoksa null.
  (String, {bool suruyor, bool kapanir, bool hata})? get _durum {
    final d = c.yerelMotor.durum;
    final a = c.ayarlar;
    if (c.linuxta) {
      if (d.iss == 'tasima' || d.iss == 'kurulum' && d.tasima == 'bekliyor') {
        return (
          tx('Termux\'tan geçiş arkada sürüyor'),
          suruyor: true,
          kapanir: false,
          hata: false,
        );
      }
      if (d.iss == 'kurulum' ||
          c.kurulanAjan != null ||
          d.kopruAcik &&
              a.kurulacakAjanlar.any((x) => !c.ajanHatalari.containsKey(x))) {
        return (
          tx('Kurulum arkada sürüyor'),
          suruyor: true,
          kapanir: false,
          hata: false,
        );
      }
      if (d.iss != null) return null;
      if (d.yarim) {
        return (
          tx('Bu cihazdaki kurulum tamamlanmadı'),
          suruyor: false,
          kapanir: false,
          hata: true,
        );
      }
      if (a.gecisKapali) return null;
      if (d.tasima == 'hata' || d.tasimaEksik.isNotEmpty) {
        return (
          d.tasima == 'hata'
              ? tx('Termux\'takiler daha gelmedi; orada duruyorlar')
              : tx('Termux\'taki bazı dosyalar gelmedi; orada duruyorlar'),
          suruyor: false,
          kapanir: true,
          hata: true,
        );
      }
      if (a.kurulacakAjanlar.any(c.ajanHatalari.containsKey)) {
        return (
          tx('Bazıları kurulamadı'),
          suruyor: false,
          kapanir: true,
          hata: true,
        );
      }
      if (a.bekleyenTailscale) {
        return (
          tx('Bilgisayarlarına ulaşmak için Tailscale girişi kaldı'),
          suruyor: false,
          kapanir: true,
          hata: false,
        );
      }
      return null;
    }
    if (!_gerekli || a.gecisKapali) return null;
    return (
      tx('Termux\'la çalışıyorsun. Hazır olunca geçebilirsin'),
      suruyor: false,
      kapanir: true,
      hata: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final x = _durum;
    if (x == null) return const SizedBox.shrink();
    final r = Theme.of(context).colorScheme;
    return Material(
      color: r.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              if (x.suruyor)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  Icons.move_down_rounded,
                  size: 19,
                  color: x.hata ? r.error : r.onSurfaceVariant,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  x.$1,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: r.onSurface),
                ),
              ),
              TextButton(
                onPressed: () =>
                    YerelKurulum.gecisiAc(Navigator.of(context), c),
                child: Text(c.termuxta ? tx('Geçir') : tx('Göster')),
              ),
              if (x.kapanir)
                IconButton(
                  tooltip: tx('Kapat'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => c.gecisErtele(kapat: true),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
