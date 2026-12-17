import 'package:bett_box/common/common.dart';
import 'package:bett_box/common/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('VynBox brand identity and updater isolation', () {
    expect(AppIdentity.productName, 'VynBox');
    expect(AppIdentity.packageId, 'com.vynbox.client');
    expect(AppIdentity.displayName, 'VynBox');
    expect(AppIdentity.mainExecutableName, 'VynBox');
    expect(AppIdentity.coreExecutableName, 'VynBoxCore');
    expect(AppIdentity.tunDeviceName, 'VynBox');
    expect(WindowsHelperIdentity.serviceName, 'VynBoxHelperService');
    expect(WindowsHelperIdentity.pipeName, r'\\.\pipe\VynBox.Helper');
    expect(repository, isNot('appshubcc/Bettbox'));
    expect(repository, contains('VynBox'));
    expect(AppUpdater().assetName('v1.0.0'), startsWith('VynBox-1.0.0-'));
  });
}
