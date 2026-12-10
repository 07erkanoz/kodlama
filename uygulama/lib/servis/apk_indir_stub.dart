import 'indirme_iptali.dart';

/// Web'de APK indirilip kurulamaz.
Future<String> apkIndir(
  Uri adres,
  String ad, {
  void Function(double? oran)? ilerleme,
  int? boyut,
  IndirmeIptali? iptal,
}) => throw UnsupportedError('APK yalnızca Android\'de kurulabilir');
