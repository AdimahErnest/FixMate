// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appTitle => 'FixMate';

  @override
  String get welcome => 'Bienvenue sur FixMate';

  @override
  String get trustedMarketplace =>
      'Votre marketplace de confiance pour les techniciens';

  @override
  String get login => 'Connexion';

  @override
  String get logout => 'Deconnexion';

  @override
  String get retry => 'Reessayer';

  @override
  String get pageUnavailable => 'La page demandee est introuvable.';

  @override
  String get goToStart => 'Retourner au debut';

  @override
  String get cart => 'Panier';

  @override
  String get checkout => 'Paiement';

  @override
  String get orderPlaced => 'Commande enregistree ! Merci.';

  @override
  String get paymentFailed =>
      'Paiement echoue. Aucun paiement n\'a ete confirme.';

  @override
  String get paymentPending => 'Le paiement est toujours en attente.';

  @override
  String get companyVerificationRequired =>
      'Nous n\'avons pas pu verifier l\'approbation de votre entreprise. L\'acces reste limite jusqu\'a confirmation.';

  @override
  String get missingConfiguration =>
      'Configuration de l\'application manquante';
}
