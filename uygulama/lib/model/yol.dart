/// Köprünün verdiği dosya yolları: Linux/Android'de `/home/…`, Windows'ta
/// `C:\Users\…` (ya da `C:/Users/…`). Ad, parça ve üst klasör her iki
/// ayırıcıyla da doğru bulunur.
extension Yol on String {
  static final _ayirici = RegExp(r'[\\/]');

  /// Yolun parçaları (boşlar atılır).
  Iterable<String> get yolParcalari =>
      split(_ayirici).where((p) => p.isNotEmpty);

  /// Son parça (dosya ya da klasör adı); parça yoksa yolun kendisi.
  String get yolAdi => yolParcalari.lastOrNull ?? this;

  /// Mutlak yol mu: `/…`, `C:\…`, `C:/…` ya da `\\sunucu\…`.
  bool get mutlakYol =>
      startsWith('/') ||
      startsWith(r'\\') ||
      RegExp(r'^[A-Za-z]:[\\/]').hasMatch(this);

  /// Üst klasör (ayırıcı yoksa boş).
  String get ustYol {
    final i = lastIndexOf(_ayirici);
    return i < 0 ? '' : substring(0, i);
  }
}
