// Claude'un önerisi ve bağlam doluluğu: öneri yeni turda kalkar, bağlam özette de durur.
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('öneri yeni turda kalkar, bağlam güncellenir', () async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'd',
      'cwd': '/p',
      'baglam': {'kullanilan': 1000, 'ust': 200000, 'yuzde': 1},
    });
    expect(s.baglam?['yuzde'], 1);
    s.isle({'ev': 'oneri', 'metin': 'Testleri çalıştır'});
    s.isle({
      'ev': 'baglam',
      'kullanilan': 50000,
      'ust': 1000000,
      'yuzde': 5,
      'sikistirma': 967000,
    });
    expect(s.oneri, 'Testleri çalıştır');
    expect(s.baglam?['yuzde'], 5);
    s.isle({'ev': 'kullanici', 'metin': 'devam'});
    expect(s.oneri, isNull);
  });
}
