import 'package:package_info_plus/package_info_plus.dart';

class PackageInfoService {
  PackageInfo? _packageInfo;

  Future<PackageInfo> get packageInfo async {
    return _packageInfo ??= await PackageInfo.fromPlatform();
  }
}
