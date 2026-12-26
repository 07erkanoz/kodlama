import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:atolye/servis/ws_ac_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// Yavaş hat: iki yönü de saniyede [hiz] baytla sınırlar; [dondu] ise ağ
/// değişmiş gibi hiçbir şey geçirmez ama bağlantıyı da kapatmaz.
class YavasHat {
  YavasHat(this.hedef, this.hiz);
  final int hedef;
  final int hiz;
  bool dondu = false;
  late ServerSocket _s;
  int get port => _s.port;

  Future<void> ac() async {
    _s = await ServerSocket.bind('127.0.0.1', 0);
    _s.listen((a) async {
      final b = await Socket.connect('127.0.0.1', hedef);
      unawaited(_pompa(a, b));
      unawaited(_pompa(b, a));
    });
  }

  Future<void> _pompa(Socket a, Socket b) async {
    try {
      await for (final p in a) {
        for (var i = 0; i < p.length; i += 4096) {
          while (dondu) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          final son = min(i + 4096, p.length);
          b.add(Uint8List.sublistView(p, i, son));
          await b.flush();
          await Future<void>.delayed(
            Duration(microseconds: (son - i) * 1000000 ~/ hiz),
          );
        }
      }
    } catch (_) {}
    b.destroy();
  }

  Future<void> kapat() => _s.close();
}

void main() {
  late HttpServer sunucu;
  late YavasHat hat;
  final r = Random(1);
  Uint8List veri(int n) =>
      Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));

  setUp(() async {
    hatYoklama = const Duration(milliseconds: 300);
    sunucu = await HttpServer.bind('127.0.0.1', 0);
    sunucu.listen((i) async {
      final ws = await WebSocketTransformer.upgrade(i);
      // Köprü ek gelirken sık yoklar (Hat); burada onun yerine geçer.
      final yokla = Timer.periodic(
        const Duration(milliseconds: 150),
        (_) => ws.pingInterval = const Duration(milliseconds: 100),
      );
      unawaited(ws.done.whenComplete(yokla.cancel));
      ws.listen((m) => ws.add(m is String ? veri(int.parse(m)) : 'aldım'));
    });
    hat = YavasHat(sunucu.port, 400 * 1024);
    await hat.ac();
  });
  tearDown(() async {
    hatYoklama = const Duration(seconds: 15);
    hat.dondu = false;
    await hat.kapat();
    await sunucu.close(force: true);
  });

  Uri adres() => Uri(scheme: 'ws', host: '127.0.0.1', port: hat.port);

  test('yavaş hatta büyük veri inerken bağlantı kesilmez', () async {
    final k = wsAc(adres());
    await k.ready;
    k.sink.add('1000000'); // 2,5 sn sürer; eskiden 0,6 sn'de kapanırdı
    final y = await k.stream.first.timeout(const Duration(seconds: 15));
    expect((y as List<int>).length, 1000000);
    expect(k.closeCode, isNull);
    await k.sink.close();
  });

  test('yavaş hatta büyük ek giderken bağlantı kesilmez', () async {
    final k = wsAc(adres());
    await k.ready;
    k.sink.add(veri(1000000));
    expect(await k.stream.first.timeout(const Duration(seconds: 15)), 'aldım');
    await k.sink.close();
  });

  test('ölen hat yine fark edilir', () async {
    final k = wsAc(adres());
    await k.ready;
    final bitti = Completer<void>();
    k.stream.listen((_) {}, onDone: bitti.complete);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(bitti.isCompleted, isFalse); // boşta duran sağlam hat kapanmaz
    hat.dondu = true;
    await bitti.future.timeout(const Duration(seconds: 12));
    expect(sonHareket(k), isNotNull);
  });
}
