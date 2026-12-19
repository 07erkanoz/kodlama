import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('onizleme olayı bir kez önizleme öğesi olur', () async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/home/u/proje',
    });
    final e = {
      'ev': 'onizleme',
      'id': 'a1',
      'baslik': 'Mockup',
      'yollar': ['/home/u/proje/m/1.html', '/home/u/proje/m/2.html'],
      'cihaz': 'katlanir_ic',
    };
    s.isle(e);
    s.isle(e);
    s.isle({'ev': 'onizleme', 'id': 'bos', 'yollar': <String>[]});
    final o = s.ogeler.whereType<OnizlemeOge>().toList();
    expect(o, hasLength(1));
    expect(o.single.yollar, hasLength(2));
    expect(o.single.cihaz, 'katlanir_ic');
    expect(o.single.baslik, 'Mockup');
  });
}
