import 'package:alpha_wmt/app_const.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late String software;

  setUp(() {
    software = AppConst.softwareVersion;
    AppConst.softwareVersion = '1.0.0';
  });

  tearDown(() {
    AppConst.softwareVersion = software;
  });

  test('software version 1.0.0 matches this build', () {
    expect(AppConst.softwareVersion, '1.0.0');
    expect(AppConst.needsSoftwareUpdate, isFalse);
  });

  test('software version must match this build', () {
    expect(AppConst.installedSoftwareVersion, '1.0.0');

    AppConst.softwareVersion = '1.0.0';
    expect(AppConst.needsSoftwareUpdate, isFalse);

    AppConst.softwareVersion = '9.9.9';
    expect(AppConst.needsSoftwareUpdate, isTrue);
  });

  test('apply reads software version and ignores stored update links', () {
    AppConst.apply({
      'software_version': '1.0.0',
      'windows_update_url': 'https://example.com/windows',
      'macos_update_url': 'https://example.com/macos',
    });
    expect(AppConst.softwareVersion, '1.0.0');
    expect(
      AppConst.softwareUpdateUrl,
      'https://thealphaagency-1e87c.web.app',
    );
  });
}
