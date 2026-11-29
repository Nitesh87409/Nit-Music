import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/screens/login_page.dart';
import 'package:musify/utilities/app_utils.dart';

void main() {
  group('10-digit mobile validation', () {
    test('rejects letters, mixed strings, short numbers, and >10 digits', () {
      for (final invalid in [
        'abajkjj',
        'hahjdahkj',
        'abajkjj1234567890',
        '98a6543210',
        '+919876543210',
        '98765 43210',
        '987654321',
        '98765432101',
        '',
        '          ',
      ]) {
        expect(isValidTenDigitMobile(invalid), isFalse);
        expect(normalizeTenDigitMobileToE164(invalid), isNull);
      }
    });

    test('accepts exact 10 ASCII digits (trimmed) and formats E.164', () {
      expect(isValidTenDigitMobile('9876543210'), isTrue);
      expect(isValidTenDigitMobile(' 9876543210 '), isTrue);
      expect(isValidTenDigitMobile('0123456789'), isTrue);

      expect(normalizeTenDigitMobileToE164('9876543210'), '+919876543210');
      expect(normalizeTenDigitMobileToE164(' 0123456789 '), '+910123456789');
    });

    testWidgets('LoginPage TextField strips letters and enforces 10-digit max', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      final phoneFieldFinder = find.byType(TextField);
      expect(phoneFieldFinder, findsOneWidget);

      final textField = tester.widget<TextField>(phoneFieldFinder);
      expect(textField.maxLength, 10);
      expect(textField.decoration?.counterText, '');
      expect(
        textField.inputFormatters,
        containsAll([
          isA<FilteringTextInputFormatter>(),
          isA<LengthLimitingTextInputFormatter>(),
        ]),
      );

      await tester.enterText(phoneFieldFinder, 'abajkjj');
      expect(textField.controller?.text, '');

      await tester.enterText(phoneFieldFinder, 'hahjdahkj');
      expect(textField.controller?.text, '');

      await tester.enterText(phoneFieldFinder, '98ab7654321099');
      expect(textField.controller?.text, '9876543210');
    });
  });
}
