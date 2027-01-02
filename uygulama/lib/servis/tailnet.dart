import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Bu cihazın Tailscale ağındaki yeri. [ad] tam addır
/// (`tablet.tail123.ts.net`); yalnız [ip] biliniyorsa ad servisi kapalıdır.
typedef TailnetDurumu = ({String? ip, String? ad});

/// Telefonda Tailscale'in komutu yok, uygulaması da ağdaki makineleri başka
/// uygulamalara vermiyor. Ama ağın ad sunucusu (100.100.100.100) bu cihazın
/// adını ve yazılan adın ağda olup olmadığını söyler.
class Tailnet {
  static const _adSunucusu = '100.100.100.100';

  /// Testler değiştirir.
  static Future<TailnetDurumu> Function() durum = _oku;
  static Future<bool?> Function(String ad) agdaVar = _agdaVar;
  static Future<String> Function(String adres) yol = _yol;

  /// `tablet.tail123.ts.net` → `tail123.ts.net`
  static String? alan(String? ad) {
    if (ad == null || !ad.endsWith('.ts.net')) return null;
    final i = ad.indexOf('.');
    final a = ad.substring(i + 1);
    return a == 'ts.net' ? null : a;
  }

  static bool tailscaleIp(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    return p.length == 4 &&
        p.every((x) => x != null && x >= 0 && x < 256) &&
        p[0] == 100 &&
        p[1]! >= 64 &&
        p[1]! < 128;
  }

  /// Kullanıcının yazdığı → bağlanılacak ad: kısa ad ağın adıyla tamamlanır
  /// (`ofis` → `ofis.tail123.ts.net`).
  static String tamamla(String yazilan, String? alan) {
    // "ofis:9000": portu [portu] okur.
    var a = yazilan
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^[a-z]+://'), '')
        .replaceFirst(RegExp(r'[:/].*$'), '')
        .replaceAll(RegExp(r'\.+$'), '')
        .replaceAll(RegExp(r'\s+'), '-');
    if (a.isNotEmpty && !a.contains('.') && alan != null) a = '$a.$alan';
    return a;
  }

  /// Elle yazılan "ofis:9000"daki port; yazılmamışsa köprünün her zamanki portu.
  static int portu(String yazilan) =>
      int.tryParse(
        RegExp(r':(\d{2,5})/?$').firstMatch(yazilan.trim())?[1] ?? '',
      ) ??
      8765;

  /// Tailscale IP'sinin ağdaki adı; bilinmiyorsa null.
  static Future<String?> adi(String ip) async {
    final y = await _sor(
      '${ip.split('.').reversed.join('.')}.in-addr.arpa',
      _ptr,
    );
    return y?.ad;
  }

  static Future<TailnetDurumu> _oku() async {
    String? ip;
    try {
      for (final a in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      )) {
        for (final x in a.addresses) {
          if (!tailscaleIp(x.address)) continue;
          // Mobil operatörler de 100.64/10 dağıtır: kesin kanıt addır.
          final ad = await adi(x.address);
          if (ad != null) return (ip: x.address, ad: ad);
          if (_vpnAdi.hasMatch(a.name)) {
            ip = x.address;
          }
        }
      }
    } catch (_) {} // arayüzler okunamadı
    return (ip: ip, ad: null);
  }

  static Future<bool?> _agdaVar(String ad) async {
    final y = await _sor(ad, _a);
    return switch (y?.kod) {
      0 => true,
      3 => false, // böyle bir ad yok
      _ => null,
    };
  }

  /// Bağlanılacak adres: ad cihazda çözülüyorsa ad (IP yazıldıysa onun adı),
  /// çözülmüyorsa ağın ad sunucusundan IP. Bazı cihazlar VPN'in ad servisini
  /// kullanmaz; IP ile yine bağlanılır.
  static Future<String> _yol(String adres) async {
    final ip = tailscaleIp(adres) ? adres : null;
    final ad = ip == null ? adres : await adi(ip);
    if (ad == null || ip == null && !ad.endsWith('.ts.net')) return adres;
    try {
      final l = await InternetAddress.lookup(ad)
          .timeout(const Duration(seconds: 4));
      if (l.isNotEmpty) return ad;
    } catch (_) {}
    return ip ?? (await _sor(ad, _a))?.ip ?? adres;
  }

  /// Cihazda Tailscale'in VPN'i açık mı. Adres aralığı yetmez: operatörler ve
  /// ortak ağlar da 100.64/10 dağıtabilir; VPN'in arayüzü olmalı.
  static Future<bool> Function() vpn = _vpn;

  static Future<bool> _vpn() async {
    try {
      final l = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return l.any(
        (a) =>
            _vpnAdi.hasMatch(a.name) &&
            a.addresses.any((x) => tailscaleIp(x.address)),
      );
    } catch (_) {
      return false;
    }
  }

  static final _vpnAdi = RegExp('^(tun|utun|tailscale)', caseSensitive: false);

  /// Adresin Tailscale ağındaki IP'si; ağın dışına çıkıyorsa null.
  static Future<String?> ipsi(String adres) async {
    bool agda(String x) =>
        tailscaleIp(x) || x.toLowerCase().startsWith('fd7a:115c:a1e0:');
    if (agda(adres)) return adres;
    try {
      final l = await InternetAddress.lookup(adres)
          .timeout(const Duration(seconds: 4));
      return l.map((x) => x.address).where(agda).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  static const _a = 1, _ptr = 12;

  static Future<({int kod, String? ad, String? ip})?> _sor(
    String ad,
    int tur,
  ) async {
    final no = DateTime.now().microsecondsSinceEpoch & 0xffff;
    final soru = BytesBuilder()
      ..add([no >> 8, no & 255, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    for (final p in ad.split('.')) {
      final b = p.codeUnits;
      if (b.isEmpty || b.length > 63 || b.any((x) => x > 127)) return null;
      soru
        ..addByte(b.length)
        ..add(b);
    }
    soru.add([0, 0, tur, 0, 1]);
    final paket = soru.toBytes();
    RawDatagramSocket? s;
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final sonuc = Completer<Uint8List?>();
      final abone = s.listen(
        (olay) {
          if (olay != RawSocketEvent.read) return;
          final d = s?.receive()?.data;
          if (d == null ||
              d.length < 12 ||
              d[0] != paket[0] ||
              d[1] != paket[1]) {
            return;
          }
          if (!sonuc.isCompleted) sonuc.complete(d);
        },
        onError: (_) {
          if (!sonuc.isCompleted) sonuc.complete(null);
        },
      );
      Uint8List? y;
      for (var i = 0; i < 2 && y == null; i++) {
        s.send(paket, InternetAddress(_adSunucusu), 53);
        y = await sonuc.future.timeout(
          const Duration(milliseconds: 1500),
          onTimeout: () => null,
        );
      }
      await abone.cancel();
      return y == null ? null : yanitiCoz(y, paket.length);
    } catch (_) {
      return null; // Tailscale kapalı
    } finally {
      s?.close();
    }
  }

  /// DNS yanıtı: durum kodu, ilk PTR kaydının adı ya da ilk A kaydının IP'si. [soruSonu]: sorunun
  /// bittiği, yanıtların başladığı yer.
  static ({int kod, String? ad, String? ip}) yanitiCoz(
    Uint8List d,
    int soruSonu,
  ) {
    final kod = d[3] & 15;
    final adet = d[6] << 8 | d[7];
    try {
      var i = soruSonu;
      for (var n = 0; n < adet; n++) {
        i = _adOku(d, i).$2;
        final tur = d[i] << 8 | d[i + 1];
        final boy = d[i + 8] << 8 | d[i + 9];
        i += 10;
        if (tur == _ptr) {
          return (kod: kod, ad: _adOku(d, i).$1.toLowerCase(), ip: null);
        }
        if (tur == _a && boy == 4) {
          return (kod: kod, ad: null, ip: d.sublist(i, i + 4).join('.'));
        }
        i += boy;
      }
    } on RangeError catch (_) {} // yarım yanıt
    return (kod: kod, ad: null, ip: null);
  }

  static (String, int) _adOku(Uint8List d, int i) {
    final p = <String>[];
    int? son;
    for (var adim = 0; adim < 64; adim++) {
      final b = d[i];
      if (b == 0) return (p.join('.'), son ?? i + 1);
      if (b & 0xc0 == 0xc0) {
        son ??= i + 2; // sıkıştırılmış: adın devamı başka yerde
        i = (b & 0x3f) << 8 | d[i + 1];
        continue;
      }
      p.add(String.fromCharCodes(d, i + 1, i + 1 + b));
      i += 1 + b;
    }
    throw RangeError('döngü');
  }
}
