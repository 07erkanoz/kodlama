import '../dil/dil.dart';
import '../arayuz/ortak.dart';
import 'calisma.dart';

/// Bağlı bir uygulamanın sorularını kimin yanıtlayacağı: makine, ajan, model ve
/// düşünme gücü. [makine] null ise uygulamanın bağlı olduğu makine.
class UygulamaSecimi {
  const UygulamaSecimi({
    this.makine,
    this.makineAd,
    this.ajan,
    this.model,
    String? modelAdi,
    this.effort,
    // Model seçilmediyse ad da saklanmaz: ajanın varsayılanı sonradan değişir.
  }) : modelAdi = model == null ? null : modelAdi;

  factory UygulamaSecimi.oku(Map<String, dynamic> x) => UygulamaSecimi(
    makine: x['makine'] as String?,
    makineAd: x['makine_ad'] as String?,
    ajan: (x['ajan'] ?? x['etkin_ajan']) as String?,
    model: (x['model'] ?? x['etkin_model']) as String?,
    modelAdi: x['model_adi'] as String?,
    effort: (x['effort'] ?? x['etkin_effort']) as String?,
  );

  final String? makine, makineAd, ajan, model, modelAdi, effort;

  /// Ajansız seçim: modeli uygulamanın kendisi seçer.
  Map<String, dynamic> get istek => ajan == null
      ? {'uygulama_secsin': true, 'makine': makine ?? ''}
      : {
          'makine': makine ?? '',
          'ajan': ajan,
          'model': model ?? '',
          'model_adi': modelAdi ?? '',
          'effort': effort ?? '',
        };

  /// "Gemini 4 Neon"; model seçilmediyse ajanın varsayılanı.
  String modelYazisi(Calisma c) {
    final liste = makine == null ? c.modeller[ajan] : null;
    final m = liste
        ?.where(
          (m) => model == null ? m['varsayilan'] == true : m['id'] == model,
        )
        .firstOrNull;
    return modelAdi ?? m?['ad'] as String? ?? model ?? tx('Varsayılan model');
  }
}

/// Bir makinedeki ajanlar ve modelleri: bu köprününkiler ya da onun tanıdığı
/// öteki makineninkiler. Gelenler saklanır.
class ModelKaynagi {
  ModelKaynagi(this.c);
  final Calisma c;
  final _ajanlar = <String?, Future<List<String>>>{};
  final _modeller = <(String?, String), Future<AjanModelleri>>{};

  Future<Map<String, dynamic>> _sor(String? makine, String? ajan) =>
      makine == null
      ? c.istemci.iste(ajan == null ? 'durum' : 'modeller', {'ajan': ?ajan})
      : c.istemci.iste('dis_makine', {'makine': makine, 'ajan': ?ajan});

  Future<T> _sakla<K, T>(Map<K, Future<T>> d, K k, Future<T> Function() is_) =>
      d[k] ??= is_().onError((e, s) {
        d.remove(k); // ulaşılamadı: yeniden denenebilsin
        return Future.error(e!, s);
      });

  /// Öteki makineler; köprü bilmiyorsa boş.
  Future<List<({String kimlik, String ad})>> makineler() async {
    if (!c.yetenek('dis_ajan')) return const [];
    try {
      final r = await c.istemci.iste('dis_makineler');
      return [
        for (final x in (r['makineler'] as List?) ?? const [])
          if (x is Map) (kimlik: '${x['kimlik']}', ad: '${x['ad']}'),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// İş verilebilen ajanlar.
  Future<List<String>> ajanlar(String? makine) => _sakla(
    _ajanlar,
    makine,
    () async => [
      for (final a
          in ((await _sor(makine, null))['ajanlar'] as List?) ?? const [])
        if (a is Map && ajanHazir(a.cast<String, dynamic>())) '${a['ad']}',
    ],
  );

  Future<AjanModelleri> modeller(String? makine, String ajan) =>
      _sakla(_modeller, (makine, ajan), () async {
        final r = await _sor(makine, ajan);
        return (
          modeller: [
            for (final m in (r['modeller'] as List?) ?? const [])
              if (m is Map) m.cast<String, dynamic>(),
          ],
          effortlar: {
            for (final e in ((r['effort_adlari'] as Map?) ?? const {}).entries)
              '${e.key}': '${e.value}',
          },
        );
      });
}

typedef AjanModelleri = ({
  List<Map<String, dynamic>> modeller,
  Map<String, String> effortlar,
});
