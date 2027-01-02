import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../arayuz/ayar_parcalari.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/guncelleme.dart';

const _site = 'lifeos.com.tr/atolye';
const _depo = 'github.com/07erkanoz/kodlama';

/// Ayarlar › Hakkında: sürüm, web sitesi, kaynak kodu ve lisanslar.
class HakkindaSayfasi extends StatefulWidget {
  const HakkindaSayfasi({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<HakkindaSayfasi> createState() => _HakkindaSayfasiState();
}

class _HakkindaSayfasiState extends State<HakkindaSayfasi> {
  late final _surum = _oku();

  static Future<({int kod, String ad})?> _oku() async {
    try {
      if (await kuruluSurum(goster: true) case final v?) return v;
      // Linux'ta derlemenin yanındaki dosya.
      final m = jsonDecode(await rootBundle.loadString('version.json')) as Map;
      return (
        kod: int.tryParse('${m['build_number']}') ?? 0,
        ad: '${m['version']}',
      );
    } catch (_) {
      return null;
    }
  }

  static bool _eklendi = false;

  /// Paketin içindeki, pub'dan gelmeyen parçaların lisansları.
  static void _lisanslariEkle() {
    if (_eklendi) return;
    _eklendi = true;
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(const [
        'LifeOS Atölye',
      ], await rootBundle.loadString('assets/lisans/atolye.txt'));
      yield LicenseEntryWithLineBreaks(const [
        'Silero VAD',
      ], await rootBundle.loadString('assets/ses/silero_vad.LICENSE'));
      if (defaultTargetPlatform == TargetPlatform.android) {
        yield const LicenseEntryWithLineBreaks(
          ['proot-rs'],
          'GPL-3.0-or-later\n\n'
          'LifeOS Atölye ships proot-rs as a separate program and runs it '
          'to start Linux on this device. Its source, our changes and the '
          'full license are in the "proot" folder of '
          'https://$_depo\n\n'
          'Original: https://github.com/localdesktop/localdesktop',
        );
      }
    });
  }

  Future<void> _ac(String adres) async {
    final u = Uri.parse('https://$adres');
    final acildi = await launchUrl(
      u,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (acildi || !mounted) return;
    await Clipboard.setData(ClipboardData(text: '$u'));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tx('Adres kopyalandı.'))));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    Widget simge(IconData i) => Icon(i, size: 22, color: r.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Center(
          child: Image.asset(
            'assets/ikon/ikon.png',
            width: 96,
            height: 96,
            filterQuality: FilterQuality.medium,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          uygulamaAdi,
          textAlign: TextAlign.center,
          style: t.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -.4,
          ),
        ),
        const SizedBox(height: 4),
        FutureBuilder(
          future: _surum,
          builder: (context, s) {
            final v = s.data;
            final k = widget.calisma.kopruSurumu ?? '';
            return Text(
              [
                if (v != null)
                  tx('Sürüm {ad} ({kod})', {'ad': v.ad, 'kod': v.kod}),
                if (k.isNotEmpty) tx('köprü {v}', {'v': k}),
              ].join(' · '),
              textAlign: TextAlign.center,
              style: t.textTheme.bodyMedium?.copyWith(
                color: r.onSurfaceVariant,
              ),
            );
          },
        ),
        const SizedBox(height: 14),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Text(
              tx(
                'Claude Code, Codex, Antigravity, OpenCode, Gemini ve kendi '
                'modelinle telefonundan, tabletinden ve bilgisayarından '
                'çalışırsın. Kodun ve sohbetlerin kendi cihazlarında kalır.',
              ),
              textAlign: TextAlign.center,
              style: t.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 22),
        AyarGrubu(null, [
          AyarSatiri(
            simge: simge(Icons.language_rounded),
            baslik: tx('Web sitesi'),
            aciklama: _site,
            sag: ayarOku,
            dokun: () => _ac(Dil.ingilizce ? '$_site?lang=en' : _site),
          ),
          AyarSatiri(
            simge: simge(Icons.code_rounded),
            baslik: tx('Kaynak kodu'),
            aciklama: _depo,
            sag: ayarOku,
            dokun: () => _ac(_depo),
          ),
          AyarSatiri(
            simge: simge(Icons.feedback_outlined),
            baslik: tx('Hata bildir ya da öner'),
            aciklama: tx('GitHub\'da herkese açık yazılır'),
            sag: ayarOku,
            dokun: () => _ac('$_depo/issues'),
          ),
        ]),
        AyarGrubu(tx('Lisans'), [
          AyarSatiri(
            simge: simge(Icons.balance_rounded),
            baslik: tx('MIT lisansı'),
            aciklama: tx(
              'Özgürce kullanabilir, değiştirebilir ve dağıtabilirsin',
            ),
            sag: ayarOku,
            dokun: () => showDialog<void>(
              context: context,
              builder: (x) => AlertDialog(
                title: Text(tx('MIT lisansı')),
                content: SingleChildScrollView(
                  child: FutureBuilder(
                    future: rootBundle.loadString('assets/lisans/atolye.txt'),
                    builder: (_, s) => SelectableText(
                      // Satırlar dosyada sabit genişlikte kırılmış.
                      (s.data ?? '').trim().replaceAll(
                        RegExp(r'(?<!\n)\n(?!\n)'),
                        ' ',
                      ),
                      style: t.textTheme.bodyMedium?.copyWith(height: 1.5),
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(x),
                    child: Text(tx('Kapat')),
                  ),
                ],
              ),
            ),
          ),
          AyarSatiri(
            simge: simge(Icons.inventory_2_outlined),
            baslik: tx('Açık kaynak lisansları'),
            aciklama: tx('Atölye\'nin içinde kullanılan yazılımlar'),
            sag: ayarOku,
            dokun: () async {
              _lisanslariEkle();
              final v = await _surum;
              if (!context.mounted) return;
              showLicensePage(
                context: context,
                applicationName: uygulamaAdi,
                applicationVersion: v?.ad,
                applicationIcon: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Image.asset('assets/ikon/ikon.png', width: 64),
                ),
                applicationLegalese: '© 2026 Erkan Öz · MIT',
              );
            },
          ),
        ]),
        ayarNotu(context, '© 2026 Erkan Öz · LifeOS'),
      ],
    );
  }
}
