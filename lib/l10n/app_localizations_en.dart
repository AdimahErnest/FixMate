// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'FixMate';

  @override
  String get welcome => 'Welcome to FixMate';

  @override
  String get trustedMarketplace => 'Your trusted technician marketplace';

  @override
  String get login => 'Login';

  @override
  String get logout => 'Logout';

  @override
  String get retry => 'Retry';

  @override
  String get pageUnavailable => 'The requested page could not be found.';

  @override
  String get goToStart => 'Go to start';

  @override
  String get cart => 'Cart';

  @override
  String get checkout => 'Checkout';

  @override
  String get orderPlaced => 'Order placed! Thank you.';

  @override
  String get paymentFailed => 'Payment failed. No payment was confirmed.';

  @override
  String get paymentPending => 'Payment is still pending.';

  @override
  String get companyVerificationRequired =>
      'We could not check your company approval. Access stays limited until verification status can be confirmed.';

  @override
  String get missingConfiguration => 'Missing application configuration';
}
