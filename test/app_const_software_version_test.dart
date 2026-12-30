import 'package:alpha_wmt/app_const.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late String software;

  setUp(() {
    software = AppConst.softwareVersion;
    AppConst.softwareVersion = AppConst.installedSoftwareVersion;
  });

  tearDown(() {
    AppConst.softwareVersion = software;
  });

  test('an unloaded software version does not require an update', () {
    AppConst.softwareVersion = '';
    expect(AppConst.needsSoftwareUpdate, isFalse);
  });

  test('software version matches this build', () {
    expect(AppConst.softwareVersion, AppConst.installedSoftwareVersion);
    expect(AppConst.needsSoftwareUpdate, isFalse);
  });

  test('software version must match this build', () {
    AppConst.softwareVersion = AppConst.installedSoftwareVersion;
    expect(AppConst.needsSoftwareUpdate, isFalse);

    AppConst.softwareVersion = '9.9.9';
    expect(AppConst.needsSoftwareUpdate, isTrue);
  });

  test('apply reads software version and ignores stored update links', () {
    AppConst.apply({
      'software_version': AppConst.installedSoftwareVersion,
      'windows_update_url': 'https://example.com/windows',
      'macos_update_url': 'https://example.com/macos',
    });
    expect(AppConst.softwareVersion, AppConst.installedSoftwareVersion);
    expect(
      AppConst.softwareUpdateUrl,
      'https://thealphaagency-1e87c.web.app',
    );
  });
}
