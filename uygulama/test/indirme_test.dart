// Güncelleme indirmesi: kopan ve takılan bağlantıda kaldığı yerden sürer.
import 'dart:async';
import 'dart:io';

import 'package:atolye/servis/guncelleme_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final veri = List<int>.generate(300000, (i) => (i * 31 + 7) % 256);

  Future<(HttpServer, List<String>)> sunucu() async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final aralik = <String>[];
    var istek = 0;
    s.listen((r) async {
      if (r.uri.path == '/apk') {
        // GitHub gibi: önce depolamaya yönlendir
        r.response
          ..statusCode = 302
          ..headers.set('location', '/depo/apk');
        await r.response.close();
        return;
      }
      istek++;
      final rng = r.headers.value('range');
      aralik.add(rng ?? '-');
      final bas = rng == null
          ? 0
          : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(rng)!.group(1)!);
      r.response
        ..statusCode = rng == null ? 200 : 206
        ..contentLength = veri.length - bas;
      if (rng != null) {
        r.response.headers.set(
          'content-range',
          'bytes $bas-${veri.length - 1}/${veri.length}',
        );
      }
      if (istek == 1) {
        // ilk bağlantı yarıda kopar
        final k = await r.response.detachSocket(writeHeaders: false);
        k.write(
          'HTTP/1.1 200 OK\r\ncontent-length: ${veri.length}\r\n\r\n',
        );
        k.add(veri.sublist(0, 100000));
        await k.flush();
        k.destroy();
        return;
      }
      if (istek == 2) {
        // ikinci bağlantı biraz verip takılır
        r.response.add(veri.sublist(bas, bas + 50000));
        await r.response.flush();
        await Future<void>.delayed(const Duration(seconds: 3));
        try {
          await r.response.close();
        } catch (_) {}
        return;
      }
      r.response.add(veri.sublist(bas));
      await r.response.close();
    });
    return (s, aralik);
  }

  test('kopan ve takılan bağlantıda kaldığı yerden sürer', () async {
    final (s, aralik) = await sunucu();
    final d = await Directory.systemTemp.createTemp('indir');
    final f = File('${d.path}/a.apk');
    final oranlar = <double?>[];
    await surdurerekIndir(
      Uri.parse('http://127.0.0.1:${s.port}/apk'),
      f,
      ilerleme: oranlar.add,
      sessizlik: const Duration(milliseconds: 500),
      bekleme: const Duration(milliseconds: 10),
    );
    expect(await f.readAsBytes(), veri);
    expect(aralik.first, '-');
    expect(aralik.skip(1).every((x) => x.startsWith('bytes=')), isTrue);
    expect(aralik.length, 3);
    expect(oranlar.last, 1);
    await s.close(force: true);
    await d.delete(recursive: true);
  });
}
