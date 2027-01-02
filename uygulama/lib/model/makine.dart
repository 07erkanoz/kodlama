import 'dart:async';

import 'package:flutter/foundation.dart';

import '../servis/kopru_istemci.dart';
import '../dil/dil.dart';

/// Etkin olmayan bir makinenin köprüsüne arka planda açık tutulan bağlantı:
/// "Bu cihaz" (başka bir profil etkinken) ya da bir köprü profili (Ofis PC,
/// sunucu). Kenar çubuğu onun sohbetlerini, uygulama onaylarını ve bildirimlerini
/// gösterebilsin diye sohbet listesini, bekleyen onayları ve kotaları izler.
/// Sohbetin kendisi açılınca o makine etkin olur (Calisma'nın asıl bağlantısı).
class Makine extends ChangeNotifier {
  Makine({
    required this.id,
    required this.ad,
    required this.tunel,
    this.baglaninca,
    this.durumGeldi,
  });

  /// Bağlanınca, köprünün yetenekleriyle: cihaz kaydı burada yapılır.
  final Future<void> Function(KopruIstemci i, Set<String> yetenekler)?
  baglaninca;

  /// Köprünün `durum` yanıtı geldi (makinenin adı değişmiş olabilir).
  final void Function(Map<String, dynamic> durum)? durumGeldi;

  /// 'yerel' ya da profil kimliği.
  final String id;
  String ad;

  /// Bağlanılacak port ve anahtar: yerelde doğrudan, profilde bu cihazın
  /// köprüsünün açtığı tünelin ucu.
  final Future<({String host, int port, String token})> Function() tunel;

  KopruIstemci? istemci;
  StreamSubscription? _abone;
  bool _kapandi = false;
  String? hata;

  List<Map<String, dynamic>> oturumlar = [];
  Map<String, List<dynamic>> kotalar = {};

  /// Köprüsündeki ajanlar (kurulu mu, girişi var mı).
  List<Map<String, dynamic>> ajanlar = [];
  Set<String> yetenekler = const {};

  /// Köprüsünün bu bağlantıda okunan sürümü; kopukken null.
  String? surum;

  /// Oturum → bekleyen onaylar (sırayla).
  final onaylar = <String, List<Map<String, dynamic>>>{};

  /// Her olay (makine kimliğiyle): bildirimler bunu dinler.
  final _olaylar = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get olaylar => _olaylar.stream;

  BaglantiDurumu get baglanti => istemci?.durum.value ?? BaglantiDurumu.kapali;
  bool get calisiyor => oturumlar.any((o) => o['durum'] == 'calisiyor');
  int get onaySayisi => onaylar.values.fold(0, (t, l) => t + l.length);

  /// Bağlanmaya başlandı mı; başlanmadıysa listesi önceki bağlantıdandır.
  bool basladi = false;

  Future<void> baslat() async {
    basladi = true;
    _kapandi = false;
    try {
      final h = await tunel();
      if (_kapandi) return;
      final i = istemci;
      if (i == null ||
          i.port != h.port ||
          i.token != h.token ||
          i.host != h.host) {
        await _birak();
        final yeni = KopruIstemci(port: h.port, token: h.token, host: h.host);
        istemci = yeni;
        yeni.durum.addListener(_durumDegisti);
        _abone = yeni.olaylar.listen(_olay);
      }
      hata = null;
      await istemci!.baglan();
    } catch (e) {
      // Tünel açılamadı (bu cihazın köprüsü henüz bağlanmadı, makine kapalı):
      // biraz sonra yeniden dene.
      hata = '$e';
      notifyListeners();
      _yeniden?.cancel();
      if (!_kapandi) _yeniden = Timer(const Duration(seconds: 15), baslat);
    }
  }

  Timer? _yeniden;

  Future<void> _birak() async {
    final i = istemci;
    istemci = null;
    await _abone?.cancel();
    _abone = null;
    if (i != null) {
      i.durum.removeListener(_durumDegisti);
      await i.kapat();
    }
  }

  Future<void> kapat() async {
    _kapandi = true;
    _yeniden?.cancel();
    await _birak();
    await _olaylar.close();
  }

  void _durumDegisti() {
    // Kopukken köprü güncellenmiş olabilir: eskisine bakıp geri döndürülmesin.
    surum = null;
    if (baglanti == BaglantiDurumu.bagli) {
      onaylar.clear();
      for (final o in istemci?.acikOnaylar ?? const <Map<String, dynamic>>[]) {
        final oid = o['oturum'] as String?;
        if (oid != null) (onaylar[oid] ??= []).add(o);
      }
      unawaited(tazele());
    }
    notifyListeners();
  }

  Future<void> tazele() async {
    final i = istemci;
    if (i == null || i.durum.value != BaglantiDurumu.bagli) return;
    try {
      final o = await i.iste('oturumlar');
      if (_kapandi || !identical(i, istemci)) return;
      oturumlar = ((o['oturumlar'] as List?) ?? const [])
          .cast<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      final d = await i.iste('durum');
      if (_kapandi || !identical(i, istemci)) return;
      kotalar = ((d['kotalar'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k as String, v as List),
      );
      hata = null;
      ajanlar = ((d['ajanlar'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
      yetenekler = {...((d['yetenekler'] as List?) ?? const []).cast<String>()};
      surum = d['surum'] as String?;
      durumGeldi?.call(d);
      unawaited(baglaninca?.call(i, yetenekler));
    } catch (e) {
      hata = '$e';
    }
    notifyListeners();
  }

  Timer? _tazeleZamani;

  void _olay(Map<String, dynamic> e) {
    _olaylar.add(e);
    final oid = e['oturum'] as String?;
    switch (e['ev']) {
      case 'onay' when oid != null && e['rid'] != null:
        final l = onaylar[oid] ??= [];
        if (!l.any((x) => x['rid'] == e['rid'])) l.add(e);
      case 'onay_kapandi' when oid != null:
        onaylar[oid]?.removeWhere((x) => x['rid'] == e['rid']);
        if (onaylar[oid]?.isEmpty ?? false) onaylar.remove(oid);
      case 'bitti' when oid != null:
        onaylar.remove(oid);
      case 'kota':
        kotalar = {...kotalar, e['ajan'] as String: e['pencereler'] as List};
      case 'cihaz_adi':
        durumGeldi?.call({'makine': e['ad'], 'adi_verildi': e['verildi']});
      case 'durum' when oid != null:
        final i = oturumlar.indexWhere((o) => o['id'] == oid);
        if (i >= 0) oturumlar[i] = {...oturumlar[i], 'durum': e['durum']};
      case 'oturum' when oid != null && e['ozet'] is Map:
        final ozet = (e['ozet'] as Map).cast<String, dynamic>();
        final i = oturumlar.indexWhere((o) => o['id'] == oid);
        if (i >= 0) {
          oturumlar[i] = ozet;
        } else {
          oturumlar = [ozet, ...oturumlar];
        }
      default:
        // Tanınmayan bir oturumun olayı (başka yerden açılmış): listeyi
        // biraz sonra bir kez tazele.
        if (oid != null && !oturumlar.any((o) => o['id'] == oid)) {
          _tazeleZamani?.cancel();
          _tazeleZamani = Timer(const Duration(seconds: 2), tazele);
        }
        return;
    }
    notifyListeners();
  }

  String baslik(String? oturum) {
    final o = oturumlar.where((x) => x['id'] == oturum).firstOrNull;
    final b = (o?['baslik'] as String?)?.trim();
    return b == null || b.isEmpty ? tx('Oturum') : b;
  }

  /// Bırakılan makinenin geciken yanıtları kimseye haber vermez.
  @override
  void notifyListeners() {
    if (!_kapandi) super.notifyListeners();
  }

  @override
  void dispose() {
    _tazeleZamani?.cancel();
    unawaited(kapat());
    super.dispose();
  }
}
