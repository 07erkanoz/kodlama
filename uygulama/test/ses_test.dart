import 'package:atolye/model/sesli_konusma.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('kısa kapatma sözleri konuşmayı bitirir', () {
    for (final s in [
      'Kapat',
      'tamam kapatabilirsin',
      'Yeter!',
      'Görüşürüz',
      'sus artık',
      'Dur.',
      'hoşça kal',
      'bu kadar yeter',
      'kapatır mısın',
      'konuşmayı kapat',
      'tamam teşekkürler görüşürüz',
    ]) {
      expect(durdurmaSozu(s), isTrue, reason: s);
    }
  });
  test('uzun cümleler ve benzer kelimeler bitirmez', () {
    for (final s in [
      'projenin durumu ne',
      'şu dosyayı kapatmadan önce testleri çalıştır ve sonucu bana söyle lütfen',
      'merhaba',
      'iş bitti mi',
      'derleme bitti mi?',
      'sunucu durdu mu',
      'kapattın mı',
      'dosyayı kapat',
      'bir dakika dur',
      'testleri bitir',
      'kapalı mı',
      '',
    ]) {
      expect(durdurmaSozu(s), isFalse, reason: s);
    }
  });
}
