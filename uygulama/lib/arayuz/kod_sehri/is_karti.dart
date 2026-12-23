import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../dil/dil.dart';
import '../../model/sohbet.dart';
import 'sehir.dart';

/// Kod şehrinin canlı iş kartı: robotun o anki işinin kendisi. Düşünürken
/// düşünce akar, okurken dosyanın satırları taramayla dolar, ararken
/// eşleşmeler düşer, yazarken diff, komutta terminal ve sonucu.
class IsKarti extends StatelessWidget {
  const IsKarti({super.key, required this.oyun, required this.sohbet});
  final SehirOyunu oyun;
  final Sohbet sohbet;

  @override
  Widget build(BuildContext context) {
    final icerik = _icerik();
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (w, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, .06),
            end: Offset.zero,
          ).animate(a),
          child: w,
        ),
      ),
      child: icerik == null
          ? const SizedBox.shrink(key: ValueKey('bos'))
          : KeyedSubtree(key: ValueKey(icerik.anahtar), child: _kart(icerik)),
    );
  }

  _Icerik? _icerik() {
    final e = oyun.simdiki;
    final inc = oyun.inceleme;
    if (e == null && inc != null && !oyun.dusunuyor) {
      return _Icerik.inceleme(inc, oyun.zaman);
    }
    if (e == null) {
      if (!oyun.dusunuyor) return null;
      final d = sohbet.ogeler.whereType<DusunceOge>().lastOrNull;
      return _Icerik.dusunce(d, oyun.zaman);
    }
    AracOge? a;
    if (e.aid != null) {
      for (final o in sohbet.ogeler.reversed) {
        if (o is AracOge && o.aid == e.aid) {
          a = o;
          break;
        }
      }
    }
    return _Icerik.arac(e, a, oyun);
  }

  Widget _kart(_Icerik i) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xE0070B17),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: i.renk.withValues(alpha: .45)),
        boxShadow: [
          BoxShadow(color: i.renk.withValues(alpha: .16), blurRadius: 28),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ilerleme şeridi
          SizedBox(
            height: 2,
            child: i.ilerleme == null
                ? LinearProgressIndicator(
                    color: i.renk,
                    backgroundColor: Colors.transparent,
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: i.ilerleme!.clamp(0.0, 1.0),
                      child: ColoredBox(color: i.renk),
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(
              children: [
                _Simge(renk: i.renk, simge: i.simge, nabiz: oyun.zaman),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i.baslik,
                        style: TextStyle(
                          color: i.renk,
                          fontSize: 11,
                          letterSpacing: 1.8,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (i.alt.isNotEmpty)
                        Text(
                          i.alt,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFE8EEFB),
                            fontSize: 13,
                            fontFamily: 'monospace',
                          ),
                        ),
                    ],
                  ),
                ),
                if (i.rozet != null) _Rozet(i.rozet!),
              ],
            ),
          ),
          if (i.satirlar.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: const Color(0x66000000),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final s in i.satirlar) _satir(s, i)],
              ),
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _satir(_Satir s, _Icerik i) {
    final (renk, arka) = switch (s.tur) {
      '+' => (const Color(0xFF86EFAC), const Color(0x1A22C55E)),
      '-' => (const Color(0xFFFCA5A5), const Color(0x1AEF4444)),
      '\$' => (i.renk, Colors.transparent),
      '!' => (const Color(0xFFFF8A8A), Colors.transparent),
      '~' => (const Color(0xFFB9C3DB), Colors.transparent),
      '•' => (const Color(0xFFFDE68A), Colors.transparent),
      _ => (const Color(0xFFCBD5EA), Colors.transparent),
    };
    return Container(
      color: arka,
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s.no != null)
            SizedBox(
              width: 30,
              child: Text(
                '${s.no}',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: Color(0xFF4B5874),
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          if (s.no != null) const SizedBox(width: 8),
          if (s.tur == '!' || s.tur == '•')
            Padding(
              padding: const EdgeInsets.only(right: 6, top: 2),
              child: Icon(
                s.tur == '!'
                    ? Icons.error_outline_rounded
                    : Icons.info_outline_rounded,
                size: 13,
                color: s.tur == '!'
                    ? const Color(0xFFFF8A8A)
                    : const Color(0xFFFBBF24),
              ),
            ),
          if (s.tur == '+' || s.tur == '-' || s.tur == '\$')
            SizedBox(
              width: 14,
              child: Text(
                s.tur,
                style: TextStyle(
                  color: renk,
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          Expanded(
            child: Text(
              s.metin,
              maxLines: s.tur == '~' || s.tur == '!' || s.tur == '•' ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: renk,
                fontSize: s.tur == '~' ? 12.5 : 11.5,
                height: s.tur == '~' ? 1.45 : 1.35,
                fontFamily: s.tur == '~' ? null : 'monospace',
                fontStyle: s.tur == '~' ? FontStyle.italic : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Satir {
  const _Satir(this.metin, {this.tur = ' ', this.no});
  final String metin;

  /// ' ' kod, '+' eklenen, '-' silinen, '$' komut, '!' hata, '~' düşünce.
  final String tur;
  final int? no;
}

class _Icerik {
  _Icerik({
    required this.anahtar,
    required this.baslik,
    required this.alt,
    required this.renk,
    required this.simge,
    this.rozet,
    this.ilerleme,
    this.satirlar = const [],
  });
  final Object anahtar;
  final String baslik, alt;
  final Color renk;
  final IconData simge;
  final (String, Color)? rozet;
  final double? ilerleme; // null: belirsiz (akan şerit)
  final List<_Satir> satirlar;

  static const _mavi = Color(0xFF62D0FF);
  static const _mor = Color(0xFFA78BFA);
  static const _sari = Color(0xFFFFD38A);
  static const _yesil = Color(0xFF4ADE80);
  static const _kirmizi = Color(0xFFFF5A6A);
  static const _pembe = Color(0xFFF0ABFC);
  static const _gok = Color(0xFF93C5FD);

  static _Icerik dusunce(DusunceOge? d, double zaman) {
    final metin = (d?.metin ?? '').trim();
    final satirlar = metin
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final son = satirlar.length > 3
        ? satirlar.sublist(satirlar.length - 3)
        : satirlar;
    final nokta = '.' * (1 + (zaman ~/ 20) % 3);
    final sure = d == null
        ? null
        : DateTime.now().difference(d.baslangic).inSeconds;
    return _Icerik(
      anahtar: d ?? 'dusunce',
      baslik: tx('DÜŞÜNÜYOR'),
      alt: son.isEmpty ? '${tx('Plan kuruyor')}$nokta' : '',
      renk: _pembe,
      simge: Icons.psychology_alt_rounded,
      rozet: sure == null ? null : (tx('{n} sn', {'n': sure}), _pembe),
      satirlar: [for (final s in son) _Satir(s, tur: '~')],
    );
  }

  static _Icerik inceleme(Inceleme i, double zaman) {
    final ad = switch (i.ajan) {
      'claude' => 'Claude',
      'codex' => 'Codex',
      'agy' => 'Antigravity',
      'opencode' => 'OpenCode',
      'gemini' => 'Gemini',
      _ => i.ajan,
    };
    final model = i.model == null || i.model!.isEmpty ? '' : ' · ${i.model}';
    final sayac = i.sayi != null && i.ust != null && !i.elle
        ? ('${i.sayi}/${i.ust}', i.robot.renk)
        : null;
    if (i.durum == 'inceliyor') {
      final nokta = '.' * (1 + (zaman ~/ 20) % 3);
      return _Icerik(
        anahtar: i,
        baslik: tx('İNCELİYOR'),
        alt: '$ad$model',
        renk: _mor,
        simge: Icons.rate_review_rounded,
        rozet: sayac,
        satirlar: [
          if (i.adimlar.isEmpty)
            _Satir(
              (i.dosyalar.length == 1
                      ? tx('1 dosyanın değişikliklerini okuyor')
                      : tx('{n} dosyanın değişikliklerini okuyor', {
                          'n': i.dosyalar.length,
                        })) +
                  nokta,
              tur: '~',
            )
          else
            for (final a in i.adimlar.take(4)) _Satir(a),
        ],
      );
    }
    if (i.durum == 'hata') {
      return _Icerik(
        anahtar: (i, 'hata'),
        baslik: tx('İNCELENEMEDİ'),
        alt: '$ad$model',
        renk: _kirmizi,
        simge: Icons.rate_review_rounded,
      );
    }
    final onay = i.karar == 'onay';
    final onemli = i.bulgular.where((b) => b.$1 == 'onemli').length;
    return _Icerik(
      anahtar: (i, 'rapor'),
      baslik: onay
          ? tx('İNCELEME: ONAY')
          : onemli > 0
          ? tx('İNCELEME: DÜZELT')
          : tx('İNCELEME RAPORU'),
      alt: '$ad$model',
      renk: onay ? _yesil : (onemli > 0 ? _kirmizi : _mor),
      simge: onay ? Icons.verified_rounded : Icons.rate_review_rounded,
      ilerleme: 1,
      rozet: onay
          ? (tx('ONAY'), _yesil)
          : onemli > 0
          ? (tx('{n} önemli', {'n': onemli}), _kirmizi)
          : sayac,
      satirlar: [
        if (i.bulgular.isEmpty) _Satir(tx('Sorun bulunmadı.'), tur: '~'),
        for (final (onem, metin) in i.bulgular.take(5))
          _Satir(metin, tur: onem == 'onemli' ? '!' : '•'),
      ],
    );
  }

  static Map<String, dynamic> _girdi(String? g) {
    if (g == null || !g.startsWith('{')) return const {};
    try {
      return (jsonDecode(g) as Map).cast<String, dynamic>();
    } catch (_) {
      return const {};
    }
  }

  static List<String> _satirlari(String? s) =>
      (s ?? '').split('\n').where((x) => x.trim().isNotEmpty).toList();

  /// "     12→kod" ya da "12\tkod" biçimli okuma çıktısı.
  static final _numarali = RegExp(r'^\s*(\d+)(?:→|\t)(.*)$');

  static _Icerik arac(Eylem e, AracOge? a, SehirOyunu oyun) {
    final g = _girdi(a?.girdi);
    final sure = oyun.sure;
    // satırlar zamanla dolar: kart her işte "çalışıyor" hissi versin
    int acik(int toplam, {double hiz = 7}) =>
        math.min(toplam, 1 + (sure / hiz).floor());
    final yol = oyun.goreli(e.yol ?? '');
    final bitti = a?.bitti ?? false;
    final hata = a?.hata ?? false;
    final sonuc = !bitti
        ? null
        : hata
        ? (tx('HATA'), _kirmizi)
        : (tx('TAMAM'), _yesil);
    switch (e.tur) {
      case 'oku':
        final satirlar = <_Satir>[];
        for (final s in _satirlari(a?.cikti).take(40)) {
          final m = _numarali.firstMatch(s);
          satirlar.add(
            m == null
                ? _Satir(s)
                : _Satir(m.group(2)!, no: int.tryParse(m.group(1)!)),
          );
        }
        final b = oyun.bina(e.yol);
        final gorunen = satirlar.take(acik(satirlar.length, hiz: 5)).toList();
        return _Icerik(
          anahtar: e,
          baslik: tx('OKUYOR'),
          alt: yol,
          renk: _mavi,
          simge: Icons.visibility_rounded,
          ilerleme: b?.okunan ?? (bitti ? 1 : null),
          rozet: satirlar.isEmpty
              ? null
              : (tx('{n}+ satır', {'n': satirlar.length}), _mavi),
          satirlar: gorunen.length > 7
              ? gorunen.sublist(gorunen.length - 7)
              : gorunen,
        );
      case 'ara':
        final eslesme = _satirlari(a?.cikti);
        final desen = g['pattern'] as String? ?? a?.ozet ?? '';
        return _Icerik(
          anahtar: e,
          baslik: tx('ARIYOR'),
          alt: desen,
          renk: _mor,
          simge: Icons.manage_search_rounded,
          rozet: bitti
              ? (
                  eslesme.length == 1
                      ? tx('1 sonuç')
                      : tx('{n} sonuç', {'n': eslesme.length}),
                  _mor,
                )
              : null,
          satirlar: [
            for (final s in eslesme.take(acik(math.min(6, eslesme.length))))
              _Satir(oyun.goreli(s.split(':').first)),
            if (eslesme.length > 6 && acik(7) >= 7)
              _Satir(
                eslesme.length - 6 == 1
                    ? tx('… 1 dosya daha')
                    : tx('… {n} dosya daha', {'n': eslesme.length - 6}),
              ),
          ],
        );
      case 'yaz' || 'yeni':
        final satirlar = <_Satir>[];
        if (g['content'] is String) {
          for (final s in _satirlari(g['content'] as String).take(30)) {
            satirlar.add(_Satir(s, tur: '+'));
          }
        } else {
          final duzenler = g['edits'] is List
              ? (g['edits'] as List).whereType<Map>()
              : [g];
          for (final d in duzenler) {
            for (final s in _satirlari(d['old_string'] as String?).take(8)) {
              satirlar.add(_Satir(s, tur: '-'));
            }
            for (final s in _satirlari(d['new_string'] as String?).take(12)) {
              satirlar.add(_Satir(s, tur: '+'));
            }
          }
          // Codex: değişiklik diff'i
          for (final c
              in (g['changes'] as List? ?? const []).whereType<Map>()) {
            for (final s in _satirlari(c['diff'] as String?)) {
              if (s.startsWith('+++') || s.startsWith('---')) continue;
              if (s.startsWith('+'))
                satirlar.add(_Satir(s.substring(1), tur: '+'));
              if (s.startsWith('-'))
                satirlar.add(_Satir(s.substring(1), tur: '-'));
            }
          }
        }
        final t = (sure / 120).clamp(0.0, 1.0);
        final gorunen = satirlar.take(acik(satirlar.length, hiz: 6)).toList();
        return _Icerik(
          anahtar: e,
          baslik: e.tur == 'yeni' ? tx('YENİ DOSYA') : tx('YAZIYOR'),
          alt: yol,
          renk: _sari,
          simge: e.tur == 'yeni'
              ? Icons.note_add_rounded
              : Icons.edit_note_rounded,
          ilerleme: t,
          rozet: ('+${(e.arti * t).round()}  −${(e.eksi * t).round()}', _yesil),
          satirlar: gorunen.length > 8
              ? gorunen.sublist(gorunen.length - 8)
              : gorunen,
        );
      case 'komut' || 'test':
        final komut = g['command'] as String? ?? a?.ozet ?? e.metin;
        final cikti = _satirlari(a?.cikti);
        final son = cikti.length > 5 ? cikti.sublist(cikti.length - 5) : cikti;
        return _Icerik(
          anahtar: e,
          baslik: e.tur != 'test'
              ? tx('KOMUT')
              : !bitti
              ? tx('TEST ÇALIŞIYOR')
              : hata
              ? tx('TEST KALDI')
              : tx('TEST GEÇTİ'),
          alt: '',
          renk: e.tur == 'test' ? _yesil : _mavi,
          simge: e.tur == 'test'
              ? Icons.fact_check_rounded
              : Icons.terminal_rounded,
          ilerleme: bitti ? 1 : null,
          rozet: sonuc,
          satirlar: [
            _Satir(komut.replaceAll('\n', ' '), tur: '\$'),
            for (final s in son.take(acik(son.length, hiz: 10)))
              _Satir(s, tur: hata ? '!' : ' '),
          ],
        );
      case 'web':
        final sorgu = g['query'] as String? ?? g['url'] as String? ?? a?.ozet;
        return _Icerik(
          anahtar: e,
          baslik: 'WEB',
          alt: sorgu ?? e.metin,
          renk: _gok,
          simge: Icons.travel_explore_rounded,
          ilerleme: bitti ? 1 : null,
          rozet: sonuc,
          satirlar: [
            for (final s in _satirlari(a?.cikti).take(acik(4, hiz: 12)))
              _Satir(s),
          ],
        );
      case 'yan':
        return _Icerik(
          anahtar: e,
          baslik: tx('YAN AJAN'),
          alt: a?.ozet ?? e.metin,
          renk: const Color(0xFFDCEFFF),
          simge: Icons.account_tree_rounded,
          rozet: sonuc,
        );
      default:
        return _Icerik(
          anahtar: e,
          baslik: a?.ad.toUpperCase() ?? tx('ARAÇ'),
          alt: a?.ozet ?? e.metin,
          renk: _mavi,
          simge: Icons.extension_rounded,
          rozet: sonuc,
        );
    }
  }
}

/// Başlıktaki simge: işin renginde, nabız gibi parlayan bir yuva.
class _Simge extends StatelessWidget {
  const _Simge({required this.renk, required this.simge, required this.nabiz});
  final Color renk;
  final IconData simge;
  final double nabiz;

  @override
  Widget build(BuildContext context) {
    final n = .5 + .5 * math.sin(nabiz * .08);
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: renk.withValues(alpha: .14),
        border: Border.all(color: renk.withValues(alpha: .5 + .4 * n)),
        boxShadow: [
          BoxShadow(
            color: renk.withValues(alpha: .25 + .3 * n),
            blurRadius: 14,
          ),
        ],
      ),
      child: Icon(simge, size: 18, color: renk),
    );
  }
}

class _Rozet extends StatelessWidget {
  const _Rozet(this.r);
  final (String, Color) r;

  @override
  Widget build(BuildContext context) {
    final (metin, renk) = r;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: renk.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: renk.withValues(alpha: .5)),
      ),
      child: Text(
        metin,
        style: TextStyle(
          color: renk,
          fontSize: 11,
          fontFamily: 'monospace',
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Turun sayaçları: okunan, aranan, düzenlenen, komut, test, web.
class TurSayaclari extends StatelessWidget {
  const TurSayaclari({super.key, required this.oyun});
  final SehirOyunu oyun;

  static List<(String, IconData, Color, String)> get _turler => [
    ('oku', Icons.visibility_rounded, const Color(0xFF62D0FF), tx('okundu')),
    ('ara', Icons.manage_search_rounded, const Color(0xFFA78BFA), tx('arama')),
    ('yaz', Icons.edit_note_rounded, const Color(0xFFFFD38A), tx('düzenleme')),
    ('yeni', Icons.note_add_rounded, const Color(0xFFFFD38A), tx('yeni')),
    ('komut', Icons.terminal_rounded, const Color(0xFF62D0FF), tx('komut')),
    ('test', Icons.fact_check_rounded, const Color(0xFF4ADE80), tx('test')),
    ('web', Icons.travel_explore_rounded, const Color(0xFF93C5FD), tx('web')),
    ('arac', Icons.extension_rounded, const Color(0xFF94A3B8), tx('araç')),
  ];

  @override
  Widget build(BuildContext context) {
    final aktif = oyun.simdiki?.tur;
    final ogeler = [
      for (final (tur, simge, renk, ad) in _turler)
        if ((oyun.sayac[tur] ?? 0) > 0) (tur, simge, renk, ad),
    ];
    if (ogeler.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      children: [
        for (final (tur, simge, renk, ad) in ogeler)
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: aktif == tur
                  ? renk.withValues(alpha: .2)
                  : const Color(0xC7090E1C),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: renk.withValues(alpha: aktif == tur ? .9 : .3),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(simge, size: 13, color: renk),
                const SizedBox(width: 5),
                Text(
                  '${oyun.sayac[tur]}',
                  style: TextStyle(
                    color: renk,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  ad,
                  style: const TextStyle(
                    color: Color(0xFF8D9BBB),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
