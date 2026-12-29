import 'dart:io';

import 'package:alpha_wmt/data/api/trusted_roots.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TrustedRoots', () {
    test('adds every bundled root to an empty context', () {
      final context = SecurityContext(withTrustedRoots: false);
      expect(TrustedRoots.addTo(context), TrustedRoots.certificates.length);
    });

    test('does not throw when the roots are already trusted', () {
      final context = SecurityContext(withTrustedRoots: true);
      TrustedRoots.addTo(context);
      expect(() => TrustedRoots.addTo(context), returnsNormally);
    });
  });
}
