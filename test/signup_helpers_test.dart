import 'package:flutter_test/flutter_test.dart';
import 'package:fixmate/widgets/signup_helpers.dart';

void main() {
  group('Cameroon signup phone normalization', () {
    test('normalizes supported local and international formats', () {
      expect(normalizeSignupPhone('+237 677 12 34 56'), '677123456');
      expect(normalizeSignupPhone('0677123456'), '677123456');
      expect(normalizeSignupPhone('677123456'), '677123456');
    });

    test('rejects incomplete and unsupported phone numbers', () {
      expect(normalizeSignupPhone('67712345'), isNull);
      expect(normalizeSignupPhone('123456789'), isNull);
    });
  });

  group('signup validation', () {
    test('accepts a valid contact and any password', () {
      expect(
        validateSignupFields(
          name: 'FixMate customer',
          email: 'customer@example.com',
          phone: '+237 677 12 34 56',
        ),
        isNull,
      );
      expect(isValidSignupEmail(' person@example.com '), isTrue);
      expect(isValidSignupEmail('missing-domain'), isFalse);
    });

    group('signup location validation', () {
      test('accepts a town in its selected region', () {
        expect(
          validateSignupLocation(region: 'Littoral', town: 'Douala'),
          isNull,
        );
        expect(
          validateSignupLocation(region: 'Far North', town: 'Maroua'),
          isNull,
        );
      });

      test('requires a known region and a town belonging to it', () {
        expect(
          validateSignupLocation(region: null, town: null),
          'Please select your region.',
        );
        expect(
          validateSignupLocation(region: 'Littoral', town: 'Yaoundé'),
          'Please select a town in your region.',
        );
        expect(
          validateSignupLocation(region: 'Unknown', town: 'Douala'),
          'Please select your region.',
        );
      });
    });

    test('allows any password and validates only other signup fields', () {
      expect(
        validateSignupFields(
          name: 'Customer',
          email: 'invalid-email',
          phone: '677123456',
        ),
        'Please enter a valid email address.',
      );
      expect(
        validateSignupFields(
          name: 'Customer',
          email: 'customer@example.com',
          phone: '677123456',
        ),
        isNull,
      );
    });

    test('requires a non-empty password and matching confirmation', () {
      expect(validateSignupPasswordFields(password: '', confirmation: ''), {
        'password': 'Please enter your password.',
      });
      expect(
        validateSignupPasswordFields(
          password: 'anything',
          confirmation: 'different',
        ),
        {'confirmPassword': 'Passwords do not match.'},
      );
      expect(
        validateSignupPasswordFields(
          password: 'anything',
          confirmation: 'anything',
        ),
        isEmpty,
      );
    });
  });

  group('password recovery code validation', () {
    test('accepts numeric six-to-eight digit email codes', () {
      expect(isValidRecoveryCode('123456'), isTrue);
      expect(isValidRecoveryCode('12345678'), isTrue);
    });

    test('rejects short, long, or non-numeric codes', () {
      expect(isValidRecoveryCode('12345'), isFalse);
      expect(isValidRecoveryCode('123456789'), isFalse);
      expect(isValidRecoveryCode('12ab56'), isFalse);
    });
  });
}
