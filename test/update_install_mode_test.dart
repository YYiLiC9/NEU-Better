import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/update_installer.dart';

void main() {
  test('detects Inno marker or complete legacy uninstaller pair', () {
    final dir = Directory.systemTemp.createTempSync('update_mode_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;

    expect(UpdateInstaller.isSetupInstalledIn(dir.path), isFalse);
    File('${dir.path}${sep}unins000.exe').writeAsBytesSync(const [0x4D, 0x5A]);
    if (Platform.isWindows) {
      expect(UpdateInstaller.isSetupInstalledIn(dir.path), isFalse);
      File('${dir.path}${sep}unins000.dat').writeAsBytesSync(const [1, 2, 3]);
      expect(UpdateInstaller.isSetupInstalledIn(dir.path), isTrue);
      File('${dir.path}${sep}unins000.exe').deleteSync();
      File('${dir.path}${sep}unins000.dat').deleteSync();
      expect(UpdateInstaller.isSetupInstalledIn(dir.path), isFalse);
      File('${dir.path}$sep.neu-setup-install').writeAsStringSync('setup');
      expect(UpdateInstaller.isSetupInstalledIn(dir.path), isTrue);
    }
  });
}
