import 'dart:math';
import 'dart:ui' as ui;

import 'package:atolye/model/terminal_oturumu.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

class _Kopru extends KopruIstemci {
  _Kopru() : super(port: 1, token: 'x');
  final istenen = <String>[];
  Map<String, dynamic> gecmis = {'canli': true};
  Object? gecmisHatasi;
  Future<void>? bekle;

  List<String> al() {
    final l = [...istenen];
    istenen.clear();
    return l;
  }

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async {
    istenen.add(switch (op) {
      'terminal_boyut' ||
      'terminal_ac' => '$op ${params['sutun']}x${params['satir']}',
      'terminal_yaz' => '${params['veri']}',
      _ => op,
    });
    if (op == 'terminal_ac') {
      await bekle;
      return {'tid': 't1'};
    }
    if (op == 'terminal_gecmis') {
      if (gecmisHatasi case final h?) throw h;
      return gecmis;
    }
    return {};
  }
}

const _tamEkran = '\x1b[?1049h\x1b[?1000h\x1b[?1002h\x1b[?1003h\x1b[?1006h';

void main() {
  Future<void> ciz(WidgetTester t, Terminal terminal, Size boy) async {
    await t.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(size: boy, child: TerminalView(terminal)),
        ),
      ),
    );
  }

  testWidgets('kabuk ekranın gerçek boyutunu öğrenir', (t) async {
    final k = _Kopru();
    final o = TerminalOturumu(k, '');
    addTearDown(o.dispose);
    // Sayfa önce kabuğu ister, sonra çizilir; yanıt daha geç gelir.
    k.bekle = Future.delayed(const Duration(milliseconds: 300));
    final acilis = o.baslat();
    await ciz(t, o.terminal, const Size(400, 500));
    await t.pump(const Duration(milliseconds: 400));
    await acilis;
    final v = o.terminal;
    expect(k.al(), [
      'terminal_ac 80x24',
      'terminal_boyut ${v.viewWidth}x${v.viewHeight}',
    ]);

    // Klavye açılırken her kare değil, yalnız son boyut gider.
    for (var i = 1; i <= 10; i++) {
      await ciz(t, o.terminal, Size(400, 500 - i * 25));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pump(const Duration(milliseconds: 100));
    expect(k.al(), ['terminal_boyut ${v.viewWidth}x${v.viewHeight}']);

    // Aynı anda yazılanlar sırası bozulmadan tek iletiyle gider.
    o
      ..yaz('a')
      ..yaz('b');
    await t.pump();
    expect(k.al(), ['ab']);
  });

  test(
    'ajanın hazırladığı terminal: hat koparsa yeniden ona bağlanır',
    () async {
      final k = _Kopru();
      final o = TerminalOturumu(k, '', tid: 'ajanin');
      addTearDown(o.dispose);
      k.gecmisHatasi = KopruHatasi('bağlantı koptu', ulasmadi: true);
      await o.baslat();
      expect(o.hata, 'bağlantı koptu');
      k.gecmisHatasi = null;
      await o.baslat();
      expect(o.hata, isNull);
      expect(k.istenen, isNot(contains(startsWith('terminal_ac'))));
      // terminal köprüde kalmadıysa sonraki deneme yeni kabuk açar
      final k2 = _Kopru()..gecmisHatasi = KopruHatasi('terminal yok');
      final o2 = TerminalOturumu(k2, '', tid: 'ajanin');
      addTearDown(o2.dispose);
      await o2.baslat();
      await o2.baslat();
      expect(k2.istenen, contains(startsWith('terminal_ac')));
    },
  );

  testWidgets('hat yenilenince ekran ve boyut toparlanır', (t) async {
    final k = _Kopru();
    final o = TerminalOturumu(k, '');
    addTearDown(o.dispose);
    await ciz(t, o.terminal, const Size(400, 500));
    await t.pump(const Duration(milliseconds: 100));
    await o.baslat();
    k.al();
    final v = o.terminal;
    final boyut = 'terminal_boyut ${v.viewWidth}x${v.viewHeight}';

    void kopBaglan({required bool devam}) {
      k.durum.value = BaglantiDurumu.kapali;
      k.devam = devam;
      k.durum.value = BaglantiDurumu.bagli;
    }

    // Kaçan çıktı geldiyse yalnız boyut söylenir.
    kopBaglan(devam: true);
    await t.pump();
    expect(k.al(), [boyut]);

    // Gelmediyse ekran baştan yazılır; içindeki eski sorular (ESC[c) yanıtsız.
    v.write('${_tamEkran}eski ekran');
    k.gecmis = {'canli': true, 'sira': 50, 'veri': '\x1b[cyeni ekran'};
    kopBaglan(devam: false);
    await t.pump();
    expect(k.al(), ['terminal_gecmis', boyut]);
    expect(v.isUsingAltBuffer, isFalse);
    expect(v.buffer.getText(), contains('yeni ekran'));
    expect(v.buffer.getText(), isNot(contains('eski ekran')));

    // Başı atılmış geçmiş: program boyut değişince baştan çizer.
    k.gecmis = {'canli': true, 'kesik': true, 'veri': '${_tamEkran}yarım'};
    kopBaglan(devam: false);
    await t.pump();
    expect(v.isUsingAltBuffer, isTrue);
    await t.pump(const Duration(milliseconds: 250));
    expect(k.al(), [
      'terminal_gecmis',
      'terminal_boyut ${v.viewWidth}x${v.viewHeight - 1}',
      boyut,
    ]);

    // Geçmiş alınırken hat yine koptu: sonraki bağlantı yalnız yeni çıktıyı
    // getirse de ekran baştan alınır.
    k.gecmisHatasi = KopruHatasi('koptu', ulasmadi: true);
    kopBaglan(devam: false);
    await t.pump();
    expect(o.canli, isTrue);
    k
      ..gecmisHatasi = null
      ..gecmis = {'canli': true, 'veri': 'tam ekran'}
      ..al();
    kopBaglan(devam: true);
    await t.pump();
    expect(k.al(), ['terminal_gecmis', boyut]);
    expect(v.buffer.getText(), contains('tam ekran'));

    // Hat yokken sayfa yeniden açılınca çalışan kabuğun yerine yenisi
    // açılmaz; hat gelince uyarı kendiliğinden kalkar.
    k.gecmisHatasi = KopruHatasi('koptu', ulasmadi: true);
    await o.baslat();
    expect((o.hata, o.canli), ('koptu', true));
    expect(k.al(), ['terminal_gecmis']);
    expect(v.buffer.getText(), isNot(contains('yeni kabuk')));
    k.gecmisHatasi = null;
    kopBaglan(devam: true);
    await t.pump();
    expect(o.hata, isNull);
    expect(k.al(), [boyut]);

    // Köprü yeniden başlamış: kabuk yok, yenisi açılabilir.
    k.gecmisHatasi = KopruHatasi('terminal yok');
    kopBaglan(devam: false);
    await t.pump();
    expect(o.canli, isFalse);
    expect(v.isUsingAltBuffer, isFalse);
  });

  testWidgets('tam ekran programda parmak ve tekerlek kaydırır', (t) async {
    final giden = <String>[];
    final v = Terminal(onOutput: giden.add);
    await ciz(t, v, const Size(600, 400));
    v.write(_tamEkran);
    await t.pump();
    final yer = find.byType(TerminalView);

    List<String> kodlar() {
      final l = [
        for (final m in RegExp(r'\x1b\[<(\d+);').allMatches(giden.join()))
          m.group(1)!,
      ];
      giden.clear();
      return l;
    }

    await t.timedDrag(
      yer,
      const Offset(0, 120),
      const Duration(milliseconds: 300),
    );
    await t.pumpAndSettle();
    expect(kodlar().toSet(), {'64'}); // 68 "Shift+tekerlek" olurdu
    await t.timedDrag(
      yer,
      const Offset(0, -120),
      const Duration(milliseconds: 300),
    );
    await t.pumpAndSettle();
    expect(kodlar().toSet(), {'65'});

    final fare = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(t.getCenter(yer));
    await t.sendEventToBinding(fare.scroll(const Offset(0, 53)));
    await t.pumpAndSettle();
    expect(kodlar(), everyElement('65'));

    // Programdan çıkıp yeniden girince ilk kaydırma sıçramaz.
    v.write('\x1b[?1049l');
    await t.pump();
    v.write(_tamEkran);
    await t.pump();
    await t.sendEventToBinding(fare.scroll(const Offset(0, -53)));
    await t.pumpAndSettle();
    final son = kodlar();
    expect(son.toSet(), {'64'});
    expect(son.length, lessThan(6));
  });

  testWidgets('saklanan satırlar baştan çizilenle aynı görünür', (t) async {
    final v = Terminal(maxLines: 200);
    final sinir = GlobalKey();
    Future<List<int>> resim(Key anahtar) async {
      await t.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: sinir,
            child: TerminalView(v, key: anahtar),
          ),
        ),
      );
      await t.pump();
      return (await t.runAsync(() async {
        final r =
            sinir.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final g = await r.toImage();
        final d = await g.toByteData(format: ui.ImageByteFormat.rawRgba);
        g.dispose();
        return d!.buffer.asUint8List();
      }))!;
    }

    final r = Random(7);
    const parcalar = [
      'merhaba',
      'ğüşıöç',
      '✅',
      '⚠️', // genişliği 0 olan ek: çizim burada takılıp kalıyordu
      '\x1b[1;31m',
      '\x1b[4m',
      '\x1b[7m',
      '\x1b[2;3m',
      '\x1b[48;5;24m',
      '\x1b[38;2;9;200;90m',
      '\x1b[0m',
      '│─┌',
      '   ',
      '\r\n',
      '\x1b[2K',
      '\x1b[3M',
      '\x1b[2L',
      '\x1b[5P',
    ];
    await resim(const ValueKey('sakli'));
    for (var tur = 0; tur < 12; tur++) {
      for (var i = 0; i < 40; i++) {
        if (r.nextInt(4) == 0) {
          v.write('\x1b[${r.nextInt(30) + 1};${r.nextInt(60) + 1}H');
        }
        v.write(parcalar[r.nextInt(parcalar.length)]);
      }
      final sakli = await resim(const ValueKey('sakli'));
      final yeni = await resim(ValueKey('yeni$tur'));
      expect(sakli, yeni, reason: 'tur $tur');
      await resim(const ValueKey('sakli'));
    }
  });
}
