import 'dart:typed_data';

import 'package:fixmate/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('French translation covers marketplace copy and interpolated text', () {
    final state = AppState()..language = 'Français';

    expect(state.tr('Page unavailable'), 'Page indisponible');
    expect(state.tr('Available now'), 'Disponible maintenant');
    expect(
      state.tr('Rate {provider}', params: {'provider': 'Awa'}),
      'Évaluer Awa',
    );
    expect(
      state.tr('Purchased {count} product(s)', params: {'count': '2'}),
      '2 produit(s) acheté(s)',
    );
    expect(state.tr('Request accepted'), 'Demande acceptée');
    expect(
      state.tr('Payment request failed. Please try again.'),
      'La demande de paiement a échoué. Veuillez réessayer.',
    );
    expect(
      state.tr(
        'Supabase rejected this password because of its password settings. Set the minimum length to 6 and disable character requirements in Supabase Auth.',
      ),
      'Supabase a refusé ce mot de passe à cause de ses paramètres. Réglez la longueur minimale sur 6 et désactivez les exigences de caractères dans Supabase Auth.',
    );
    expect(
      state.tr(
        'Supabase could not save the new account. Check the project auth trigger and profiles table.',
      ),
      'Supabase n’a pas pu enregistrer le nouveau compte. Vérifiez le déclencheur d’authentification et la table des profils du projet.',
    );
    expect(
      state.trError('An unexpected server detail in English'),
      'Une erreur est survenue. Veuillez réessayer.',
    );
    const auditedKeys = [
      'A cart item is unavailable for online checkout. Remove it and add a listed product.',
      'A separate certificate or license is required for every selected service.',
      'Added to cart.',
      'Admin changes are checked against your Supabase Admin profile.',
      'Awaiting customer payment.',
      'Back',
      'Back to edit signup details',
      'Changes requested',
      'Choose the product categories you supply.',
      'Choose your services and location',
      'Company',
      'Company documents are required after signup and admin review may take up to 24 hours.',
      'Could not open the Fapshi payment page.',
      'Could not open the payment page. Tap CHECKOUT to check payment status or try opening the link again.',
      'Could not start checkout. Please try again.',
      'Customers will find you by skill and town.',
      'Documents submitted',
      'In stock',
      'Payment failed. No payment was confirmed.',
      'Payment is still pending.',
      'Phone',
      'Products and business location',
      'REOPEN PAYMENT PAGE',
      'RESUME CHECKOUT',
      'Review business documents',
      'Review technician and supplier verification applications.',
      'Review your details',
      'Secure your account',
      'Sign out',
      'Step {step} of {count}: {title}',
      'We could not check your company approval. Access stays limited until verification status can be confirmed.',
      'Where can customers find you?',
      'Your location helps us show nearby services.',
      'Your pending checkout was restored.',
      'You have a checkout in progress. Restore it to check payment or reopen the payment page.',
    ];
    for (final key in auditedKeys) {
      expect(
        state.tr(key),
        isNot(key),
        reason: 'Missing French translation: $key',
      );
    }
  });

  test('only business roles with unexpired subscriptions are active', () {
    final state = AppState()
      ..userRole = 'Technician'
      ..subscriptionExpiresAt = DateTime.now().add(const Duration(days: 1));
    expect(state.hasActiveBusinessSubscription, isTrue);

    state.subscriptionExpiresAt = DateTime.now().subtract(
      const Duration(seconds: 1),
    );
    expect(state.hasActiveBusinessSubscription, isFalse);

    state
      ..userRole = 'Customer'
      ..subscriptionExpiresAt = DateTime.now().add(const Duration(days: 1));
    expect(state.hasActiveBusinessSubscription, isFalse);
  });

  test('blue verification requires approved documents and an active plan', () {
    final state = AppState()
      ..userRole = 'Technician'
      ..subscriptionExpiresAt = DateTime.now().add(const Duration(days: 1))
      ..businessVerificationStatus = 'submitted';
    expect(state.isBusinessVerified, isFalse);

    state.businessVerificationStatus = 'approved';
    expect(state.isBusinessVerified, isTrue);

    state.subscriptionExpiresAt = DateTime.now().subtract(
      const Duration(seconds: 1),
    );
    expect(state.isBusinessVerified, isFalse);

    state
      ..userRole = 'Supplier'
      ..subscriptionExpiresAt = DateTime.now().add(const Duration(days: 1))
      ..businessVerificationStatus = 'approved';
    expect(state.isBusinessVerified, isTrue);
  });

  test(
    'subscription and review state changes immediately remove the badge',
    () {
      final state = AppState()
        ..userRole = 'Supplier'
        ..subscriptionExpiresAt = DateTime.now().add(const Duration(days: 1))
        ..businessVerificationStatus = 'approved';
      expect(state.isBusinessVerified, isTrue);

      state.businessVerificationStatus = 'rejected';
      expect(state.isBusinessVerified, isFalse);

      state
        ..businessVerificationStatus = 'approved'
        ..subscriptionExpiresAt = DateTime.now();
      expect(state.isBusinessVerified, isFalse);
    },
  );

  test('verification file type must match its content signature', () {
    expect(
      verificationDocumentMimeType(
        fileName: 'certificate.pdf',
        bytes: Uint8List.fromList('%PDF-1.7'.codeUnits),
      ),
      'application/pdf',
    );
    expect(
      verificationDocumentMimeType(
        fileName: 'id.jpg',
        bytes: Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0]),
      ),
      'image/jpeg',
    );
    expect(
      verificationDocumentMimeType(
        fileName: 'plan.png',
        bytes: Uint8List.fromList([
          0x89,
          0x50,
          0x4e,
          0x47,
          0x0d,
          0x0a,
          0x1a,
          0x0a,
        ]),
      ),
      'image/png',
    );
    expect(
      verificationDocumentMimeType(
        fileName: 'plan.webp',
        bytes: Uint8List.fromList('RIFFxxxxWEBP'.codeUnits),
      ),
      'image/webp',
    );
    expect(
      () => verificationDocumentMimeType(
        fileName: 'id.png',
        bytes: Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0]),
      ),
      throwsFormatException,
    );
    expect(
      () => verificationDocumentMimeType(
        fileName: 'id.exe',
        bytes: Uint8List.fromList([0]),
      ),
      throwsFormatException,
    );
  });

  test('verification history and decision notifications parse from rows', () {
    final history = BusinessVerificationHistoryEntry.fromRow({
      'id': 'history-1',
      'event_type': 'rejected',
      'note': 'Provide a clearer ID image.',
      'actor_id': 'admin-1',
      'created_at': '2026-10-12T06:00:00Z',
    });
    final notification = AppNotification.fromRow({
      'id': 'notification-1',
      'title': 'Verification changes requested',
      'body': 'Provide a clearer ID image.',
      'notification_type': 'business_verification_rejected',
      'entity_id': 'provider-1',
      'created_at': '2026-10-12T06:00:00Z',
      'read_at': null,
    });

    expect(history.eventType, 'rejected');
    expect(history.note, 'Provide a clearer ID image.');
    expect(notification.type, 'business_verification_rejected');
    expect(notification.isRead, isFalse);
  });

  test('hidden listings stay out of the customer catalog', () {
    final listed = Product(
      id: 'listed',
      name: 'Listed',
      price: 100,
      isListed: true,
    );
    final hidden = Product(
      id: 'hidden',
      name: 'Hidden',
      price: 100,
      isListed: false,
    );
    final state = AppState()
      ..products = [listed, hidden]
      ..userRole = 'Customer';

    expect(state.catalogProducts, [listed]);

    state.userRole = 'Supplier';
    expect(state.catalogProducts, [listed, hidden]);
  });

  test(
    'paid checkout removes only quantities present in the checkout snapshot',
    () {
      final state = AppState();
      state.cartItems.add(
        CartItem(
          productId: 'product-1',
          name: 'Part',
          price: 500,
          supplierName: 'Supplier',
          quantity: 2,
        ),
      );
      state.setProductCheckoutCartSnapshot();
      state.cartItems.first.quantity += 1;
      state.cartItems.add(
        CartItem(
          productId: 'product-2',
          name: 'Tool',
          price: 700,
          supplierName: 'Supplier',
        ),
      );

      state.clearCartAfterPaidOrder();

      expect(state.cartItems, hasLength(2));
      expect(state.cartItems.first.productId, 'product-1');
      expect(state.cartItems.first.quantity, 1);
      expect(state.cartItems.last.productId, 'product-2');
    },
  );

  test('a restored paid checkout does not clear a new in-memory cart', () {
    final state = AppState();
    state.cartItems.add(
      CartItem(
        productId: 'new-product',
        name: 'New item',
        price: 900,
        supplierName: 'Supplier',
      ),
    );

    state.clearCartAfterPaidOrder();

    expect(state.cartItems, hasLength(1));
  });
}
