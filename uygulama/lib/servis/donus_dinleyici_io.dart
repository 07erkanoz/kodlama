import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Hesap girişinden sonra tarayıcı `http://localhost:KAPI/…` adresine döner.
/// Orada bekleyen program köprünün makinesindedir; köprü başka bir makinedeyse
/// dönüşü burada, tarayıcının çalıştığı cihazda yakalarız.
class DonusDinleyici {
  var _sunucular = <HttpServer>[];

  /// Her açma ve kapama artırır: beklerken geçersiz kalan açış kendi kapısını
  /// kapatır.
  int _no = 0;

  /// Kapı doluysa false: bekleyen program bu cihazdadır, dönüşü kendisi alır.
  Future<bool> ac(
    int kapi,
    String yol,
    Future<void> Function(String adres) geldi, {
    required String sayfa,
  }) async {
    final no = ++_no;
    await _birak();
    final yeni = <HttpServer>[];
    try {
      yeni.add(await HttpServer.bind(InternetAddress.loopbackIPv4, kapi));
    } on SocketException {
      return false;
    }
    try {
      // "localhost" bazı cihazlarda önce buraya çözülür.
      yeni.add(await HttpServer.bind(InternetAddress.loopbackIPv6, kapi));
    } on SocketException catch (e) {
      // Doluysa bekleyen program yalnız burayı dinliyordur: dönüş ona kalsın.
      // (Linux, macOS, Windows "adres kullanımda" kodları.) Değilse IPv6 yoktur.
      if (const {98, 48, 10048}.contains(e.osError?.errorCode)) {
        await yeni.single.close(force: true);
        return false;
      }
    }
    if (no != _no) {
      for (final s in yeni) {
        await s.close(force: true);
      }
      return false;
    }
    _sunucular = yeni;
    for (final s in yeni) {
      s.listen((istek) => unawaited(_isle(istek, kapi, yol, geldi, sayfa)));
    }
    return true;
  }

  Future<void> _isle(
    HttpRequest istek,
    int kapi,
    String yol,
    Future<void> Function(String adres) geldi,
    String sayfa,
  ) async {
    final c = istek.response;
    try {
      final u = istek.uri;
      if (istek.method != 'GET' || u.path != yol || !u.hasQuery) {
        c.statusCode = HttpStatus.notFound;
        return;
      }
      await geldi('http://localhost:$kapi${u.path}?${u.query}');
      c.headers.contentType = ContentType.html;
      c.write(
        '<!doctype html><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width">'
        '<body style="font:18px system-ui;text-align:center;padding:30vh 24px">'
        '${const HtmlEscape().convert(sayfa)}',
      );
    } catch (_) {
      c.statusCode = HttpStatus.badGateway;
    } finally {
      try {
        await c.close();
      } catch (_) {}
    }
  }

  Future<void> kapat() {
    _no++;
    return _birak();
  }

  Future<void> _birak() async {
    final l = _sunucular;
    _sunucular = [];
    for (final s in l) {
      await s.close(); // verilmekte olan yanıt bitsin
    }
  }
}
