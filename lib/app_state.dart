// FixMate — app-wide state, data models, and demo data
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'controllers/cart_controller.dart';
export 'controllers/cart_controller.dart' show CartItem;
import 'services/app_telemetry.dart';
import 'services/phone_auth_service.dart';
import 'widgets/signup_helpers.dart';

SupabaseClient get supabase => Supabase.instance.client;

String productImageMimeType(XFile image) {
  final extension = image.name.split('.').last.toLowerCase();
  return switch (extension) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => throw Exception('Use JPEG, PNG, or WebP product photos.'),
  };
}

String verificationDocumentMimeType({
  required String fileName,
  required Uint8List bytes,
}) {
  final extension = fileName.split('.').last.toLowerCase();
  final hasSignature = switch (extension) {
    'pdf' =>
      bytes.length >= 5 && String.fromCharCodes(bytes.take(5)) == '%PDF-',
    'jpg' || 'jpeg' =>
      bytes.length >= 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[2] == 0xff,
    'png' =>
      bytes.length >= 8 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4e &&
          bytes[3] == 0x47 &&
          bytes[4] == 0x0d &&
          bytes[5] == 0x0a &&
          bytes[6] == 0x1a &&
          bytes[7] == 0x0a,
    'webp' =>
      bytes.length >= 12 &&
          String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
          String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP',
    _ => false,
  };
  if (!hasSignature) {
    throw const FormatException(
      'Choose a valid PDF, JPEG, PNG, or WebP verification document.',
    );
  }
  return switch (extension) {
    'pdf' => 'application/pdf',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => throw const FormatException(
      'Choose a valid PDF, JPEG, PNG, or WebP verification document.',
    ),
  };
}

class AccountSuspendedException implements Exception {
  const AccountSuspendedException();

  String get message => 'This account is suspended. Contact FixMate support.';

  @override
  String toString() => message;
}

class AppState extends ChangeNotifier {
  AppState({CartController? cartController})
    : cart = cartController ?? CartController();

  final CartController cart;
  ThemeMode themeMode = ThemeMode.light;
  String language = 'English';
  String userRole = '';
  bool loggedIn = false;
  String loginIdentifier = '';
  List<CartItem> get cartItems => cart.items;
  List<Product> products = kReleaseMode
      ? <Product>[]
      : List<Product>.from(shopProducts);
  List<String> activities = [];
  List<String> supplierNotifications = [];
  List<AppNotification> notifications = [];
  StreamSubscription<List<Map<String, dynamic>>>? _notificationSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _presenceSubscription;
  Timer? _presenceHeartbeat;
  Timer? _presenceFreshnessTimer;
  Map<String, Map<String, dynamic>> _technicianPresence = {};
  bool technicianAvailable = true;
  String profileName = 'FixMate User';
  String profileEmail = 'example@gmail.com';
  String profilePhone = '+237 6XX XXX XXX';
  String profileLocation = 'Douala';
  double profileRating = 0;
  int profileRatingCount = 0;
  DateTime? subscriptionExpiresAt;
  bool subscriptionLoading = false;
  bool subscriptionLoadFailed = false;
  bool subscriptionReminderLoadFailed = false;
  Map<String, dynamic>? _pendingSignup;
  bool businessVerificationLoading = false;
  bool businessVerificationLoadFailed = false;
  String businessVerificationStatus = 'not_started';
  String businessVerificationRole = '';
  String? businessVerificationReviewNote;
  String? businessTaxIdentificationNumber;
  List<String> verificationRequiredServices = [];
  Map<String, String> businessVerificationDocuments = {};
  List<BusinessVerificationHistoryEntry> businessVerificationHistory = [];

  bool get hasActiveBusinessSubscription =>
      (userRole == 'Technician' || userRole == 'Supplier') &&
      subscriptionExpiresAt != null &&
      subscriptionExpiresAt!.isAfter(DateTime.now());
  bool get hasApprovedBusinessDocuments =>
      businessVerificationStatus == 'approved';
  bool get isBusinessVerified =>
      hasActiveBusinessSubscription && hasApprovedBusinessDocuments;
  Uint8List? profileImageBytes;
  String? profileImageUrl;

  bool get isFrench => language == 'Français';
  ImageProvider? get profileImage {
    if (profileImageBytes != null) return MemoryImage(profileImageBytes!);
    final url = profileImageUrl;
    if (url != null && url.isNotEmpty) return NetworkImage(url);
    return null;
  }

  List<Product> get catalogProducts => userRole == 'Supplier'
      ? products
      : products.where((product) => product.isListed).toList();

  List<TechnicianData> technicianList = [];
  bool techniciansLoading = false;
  bool showingDemoTechnicians = false;

  Future<void> loadTechnicians() async {
    techniciansLoading = true;
    notifyListeners();
    try {
      final rows = await supabase
          .from('technician_directory')
          .select()
          .order('rating', ascending: false);

      final activeRows = await supabase
          .from('active_business_profiles')
          .select('provider_id,verified')
          .eq('role', 'Technician');
      final verifiedById = {
        for (final row in activeRows)
          row['provider_id'] as String: row['verified'] == true,
      };
      final activeTechnicianIds = activeRows
          .map((row) => row['provider_id'] as String)
          .toSet();

      try {
        final presenceRows = await supabase
            .from('technician_presence')
            .select('user_id,is_online,is_available,is_busy,last_seen_at');
        _technicianPresence = {
          for (final row in presenceRows)
            row['user_id'] as String: Map<String, dynamic>.from(row),
        };
      } catch (e) {
        debugPrint('Load technician presence error: $e');
      }

      final loaded = <TechnicianData>[];
      for (final row in rows.where(
        (row) => activeTechnicianIds.contains(row['id']),
      )) {
        loaded.add(
          TechnicianData(
            id: row['id'] as String?,
            name: (row['name'] as String?) ?? 'Technician',
            services: List<String>.from(row['services'] ?? const []),
            region: (row['region'] as String?) ?? '',
            town: (row['town'] as String?) ?? '',
            rating: (row['rating'] as num?)?.toDouble() ?? 0,
            jobs: (row['jobs'] as num?)?.toInt() ?? 0,
            certified: false,
            imagePath: '',
            imageUrl: row['image_url'] as String?,
          ),
        );
      }

      List<dynamic> ratings = [];
      try {
        ratings = await supabase
            .from('business_rating_summary')
            .select('provider_id,average_rating,rating_count');
      } catch (e) {
        debugPrint('Load technician ratings error: $e');
      }
      final ratingById = {
        for (final row in ratings)
          row['provider_id'] as String: row['average_rating'] as num,
      };
      final countById = {
        for (final row in ratings)
          row['provider_id'] as String: (row['rating_count'] as num).toInt(),
      };
      final liveTechnicians = [
        for (final tech in loaded)
          _applyTechnicianPresence(
            TechnicianData(
              id: tech.id,
              name: tech.name,
              services: tech.services,
              region: tech.region,
              town: tech.town,
              rating: ratingById[tech.id]?.toDouble() ?? 0,
              ratingCount: countById[tech.id] ?? 0,
              jobs: tech.jobs,
              certified: verifiedById[tech.id] ?? false,
              imagePath: tech.imagePath,
              imageUrl: tech.imageUrl,
            ),
            _technicianPresence[tech.id],
          ),
      ];
      showingDemoTechnicians = loaded.isEmpty && !kReleaseMode;
      technicianList = loaded.isEmpty
          ? (kReleaseMode
                ? []
                : technicians
                      .map(
                        (technician) => technician.copyWith(certified: false),
                      )
                      .toList())
          : liveTechnicians;
    } catch (e) {
      debugPrint('Load technicians error: $e');
      if (technicianList.isEmpty && !kReleaseMode) {
        showingDemoTechnicians = true;
        technicianList = technicians
            .map((technician) => technician.copyWith(certified: false))
            .toList();
      }
    }
    techniciansLoading = false;
    notifyListeners();
  }

  List<ServiceRequestData> serviceRequests = [];
  bool requestsLoading = false;
  bool requestsFailed = false;

  Future<void> loadServiceRequests() async {
    requestsLoading = true;
    requestsFailed = false;
    notifyListeners();
    try {
      final rows = await supabase
          .from('service_request_details')
          .select()
          .order('created_at', ascending: false);
      final requestIds = rows.map((row) => row['id'] as String).toList();
      final detailsById = <String, Map<String, dynamic>>{};
      if (requestIds.isNotEmpty) {
        final quoteRows = await supabase
            .from('service_requests')
            .select('id,quote_amount,quote_note,quote_status,scheduled_at')
            .inFilter('id', requestIds);
        detailsById.addEntries(
          quoteRows.map(
            (row) =>
                MapEntry(row['id'] as String, Map<String, dynamic>.from(row)),
          ),
        );
      }
      serviceRequests = [
        for (final row in rows)
          ServiceRequestData.fromRow({
            ...Map<String, dynamic>.from(row),
            ...?detailsById[row['id'] as String],
          }),
      ];
      final user = supabase.auth.currentUser;
      final completed = serviceRequests
          .where(
            (request) =>
                userRole == 'Customer' &&
                request.customerId == user?.id &&
                request.status == 'completed',
          )
          .map((request) => request.id)
          .toList();
      if (completed.isNotEmpty) {
        final reviews = await supabase
            .from('business_ratings')
            .select('source_id')
            .eq('source_type', 'service_request')
            .inFilter('source_id', completed);
        final reviewedIds = reviews
            .map((row) => row['source_id'] as String)
            .toSet();
        for (final request in serviceRequests) {
          request.hasReview = reviewedIds.contains(request.id);
        }
      }
    } catch (e) {
      debugPrint('Load requests error: $e');
      requestsFailed = true;
    }
    requestsLoading = false;
    notifyListeners();
  }

  Future<bool> updateRequestStatus(String id, String status) async {
    try {
      if (userRole == 'Technician' &&
          (status == 'accepted' || status == 'completed') &&
          !hasActiveBusinessSubscription) {
        return false;
      }
      await supabase.rpc(
        'update_service_request_status',
        params: {'p_request_id': id, 'p_status': status},
      );

      final index = serviceRequests.indexWhere((r) => r.id == id);
      if (index >= 0) serviceRequests[index].status = status;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Update request error: $e');
      return false;
    }
  }

  Future<bool> proposeServiceDetails({
    required String requestId,
    required double quoteAmount,
    required DateTime scheduledAt,
    String? note,
  }) async {
    try {
      await supabase.rpc(
        'propose_service_request_details',
        params: {
          'p_request_id': requestId,
          'p_quote_amount': quoteAmount,
          'p_scheduled_at': scheduledAt.toUtc().toIso8601String(),
          'p_quote_note': note,
        },
      );
      await loadServiceRequests();
      return true;
    } catch (e) {
      debugPrint('Propose service details error: $e');
      return false;
    }
  }

  Future<bool> respondToServiceQuote({
    required String requestId,
    required bool accept,
  }) async {
    try {
      await supabase.rpc(
        'respond_to_service_quote',
        params: {'p_request_id': requestId, 'p_accept': accept},
      );
      await loadServiceRequests();
      return true;
    } catch (e) {
      debugPrint('Respond to service quote error: $e');
      return false;
    }
  }

  bool productsLoading = false;
  bool productsLoaded = false;
  bool showingDemoProducts = false;

  Future<void> loadProducts() async {
    productsLoading = true;
    notifyListeners();
    try {
      final catalogRows = await supabase
          .from('product_catalog')
          .select()
          .order('created_at', ascending: false);
      final rowsById = <String, Map<String, dynamic>>{
        for (final row in catalogRows)
          row['id'] as String: Map<String, dynamic>.from(row),
      };
      final currentUserId = supabase.auth.currentUser?.id;
      if (userRole == 'Supplier' && currentUserId != null) {
        final ownedRows = await supabase
            .from('products')
            .select()
            .eq('supplier_id', currentUserId);
        for (final row in ownedRows) {
          final id = row['id'] as String;
          rowsById[id] = {
            ...?rowsById[id],
            ...Map<String, dynamic>.from(row),
            'supplier_name': profileName,
            'supplier_certified': false,
          };
        }
      }
      final rows = rowsById.values.toList();

      final activeSupplierRows = await supabase
          .from('active_business_profiles')
          .select('provider_id,verified')
          .eq('role', 'Supplier');
      final verifiedSupplierIds = activeSupplierRows
          .where((row) => row['verified'] == true)
          .map((row) => row['provider_id'] as String)
          .toSet();
      final activeSupplierIds = activeSupplierRows
          .map((row) => row['provider_id'] as String)
          .toSet();

      final productGallery = <String, List<String>>{};
      final listedProductIds = <String>{};
      final listedStateById = <String, bool>{};
      final catalogProductIds = rows
          .map((row) => row['id'] as String?)
          .whereType<String>()
          .toList();
      if (catalogProductIds.isNotEmpty) {
        try {
          final imageRows = await supabase.rpc(
            'get_public_product_gallery',
            params: {'p_product_ids': catalogProductIds},
          );
          for (final row in imageRows) {
            final id = row['product_id'] as String?;
            if (id != null) {
              final urls = (row['image_urls'] as List<dynamic>? ?? [])
                  .whereType<String>()
                  .toList();
              productGallery[id] = urls;
              final isListed = row['is_listed'] == true;
              listedStateById[id] = isListed;
              if (isListed) listedProductIds.add(id);
            }
          }
        } catch (e) {
          debugPrint('Load product images error: $e');
        }
      }

      final loaded = <Product>[];
      for (final sourceRow in rows.where(
        (row) =>
            (activeSupplierIds.contains(row['supplier_id']) &&
                listedProductIds.contains(row['id'])) ||
            (userRole == 'Supplier' && row['supplier_id'] == currentUserId),
      )) {
        final row = {
          ...sourceRow,
          'supplier_certified': verifiedSupplierIds.contains(
            sourceRow['supplier_id'],
          ),
        };
        final category = (row['category'] as String?) ?? '';
        loaded.add(
          Product(
            id: row['id'] as String?,
            supplierId: row['supplier_id'] as String?,
            name: (row['name'] as String?) ?? '',
            price: double.tryParse('${row['price']}') ?? 0,
            supplierName: (row['supplier_name'] as String?) ?? 'Supplier',
            supplierCertified: (row['supplier_certified'] as bool?) ?? false,
            category: category,
            description: (row['description'] as String?) ?? '',
            inStock: (row['in_stock'] as bool?) ?? true,
            stockQuantity: (row['stock_quantity'] as num?)?.toInt() ?? 0,
            imageUrls: productGallery[row['id']] ?? const [],
            imageUrl: productGallery[row['id']]?.isNotEmpty == true
                ? productGallery[row['id']]!.first
                : (row['image_url'] as String?),
            isListed:
                listedStateById[row['id']] ??
                (row['is_listed'] as bool? ?? true),
            icon: iconForCategory(category),
          ),
        );
      }

      Map<String, Map<String, num>> supplierRatings = {};
      try {
        final ratingRows = await supabase
            .from('business_rating_summary')
            .select('provider_id,average_rating,rating_count')
            .eq('provider_role', 'Supplier');
        supplierRatings = {
          for (final row in ratingRows)
            row['provider_id'] as String: {
              'average': row['average_rating'] as num,
              'count': row['rating_count'] as num,
            },
        };
      } catch (e) {
        debugPrint('Load supplier ratings error: $e');
      }
      for (var index = 0; index < loaded.length; index++) {
        final product = loaded[index];
        final summary = supplierRatings[product.supplierId];
        if (summary != null) {
          loaded[index] = Product(
            id: product.id,
            supplierId: product.supplierId,
            name: product.name,
            price: product.price,
            supplierName: product.supplierName,
            supplierCertified: product.supplierCertified,
            category: product.category,
            description: product.description,
            inStock: product.inStock,
            stockQuantity: product.stockQuantity,
            imageUrl: product.imageUrl,
            imageUrls: product.imageUrls,
            isListed: product.isListed,
            icon: product.icon,
            supplierRating: summary['average']!.toDouble(),
            supplierRatingCount: summary['count']!.toInt(),
          );
        }
      }

      showingDemoProducts = loaded.isEmpty && !kReleaseMode;
      products = loaded.isEmpty
          ? (kReleaseMode ? <Product>[] : List<Product>.from(shopProducts))
          : loaded;
    } catch (e) {
      debugPrint('Load products error: $e');
      if (products.isEmpty && !kReleaseMode) {
        products = List<Product>.from(shopProducts);
        showingDemoProducts = true;
      }
    }
    productsLoading = false;
    productsLoaded = true;
    notifyListeners();
  }

  Future<bool> publishProduct({
    required String name,
    required double price,
    required String category,
    String description = '',
    int stockQuantity = 1,
    List<XFile> images = const [],
  }) async {
    final uploadedPaths = <String>[];
    String? productId;
    try {
      final user = supabase.auth.currentUser;
      if (user == null) return false;
      if (!hasActiveBusinessSubscription) return false;

      if (images.length > 5) throw Exception('Add no more than five photos.');
      final inserted = await supabase
          .from('products')
          .insert({
            'supplier_id': user.id,
            'name': name,
            'price': price,
            'stock_quantity': stockQuantity,
            'in_stock': stockQuantity > 0,
            'category': category.isEmpty ? null : category,
            'description': description.isEmpty ? null : description,
            'is_listed': true,
          })
          .select('id')
          .single();
      productId = inserted['id'] as String;
      var sortOrder = 0;
      for (final image in images) {
        final bytes = await image.readAsBytes();
        if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
          throw Exception('Product images must be smaller than 5 MB each.');
        }
        final extension = image.name.split('.').last.toLowerCase();
        final mime = productImageMimeType(image);
        final path =
            '${user.id}/$productId/${DateTime.now().microsecondsSinceEpoch}.$extension';
        await supabase.storage
            .from('product-images')
            .uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: mime, upsert: false),
            );
        uploadedPaths.add(path);
        final imageUrl = supabase.storage
            .from('product-images')
            .getPublicUrl(path);
        await supabase.from('product_images').insert({
          'product_id': productId,
          'supplier_id': user.id,
          'image_url': imageUrl,
          'storage_path': path,
          'sort_order': sortOrder++,
        });
      }
      if (uploadedPaths.isNotEmpty) {
        final firstUrl = supabase.storage
            .from('product-images')
            .getPublicUrl(uploadedPaths.first);
        await supabase
            .from('products')
            .update({'image_url': firstUrl})
            .eq('id', productId);
      }
      activities.add('Posted $name for sale');
      await loadProducts();
      return true;
    } catch (e) {
      debugPrint('Publish product error: $e');
      if (productId != null) {
        try {
          await supabase.from('products').delete().eq('id', productId);
        } catch (cleanupError) {
          debugPrint('Product record cleanup error: $cleanupError');
        }
      }
      if (uploadedPaths.isNotEmpty) {
        try {
          await supabase.storage.from('product-images').remove(uploadedPaths);
        } catch (cleanupError) {
          debugPrint('Product image cleanup error: $cleanupError');
        }
      }
      return false;
    }
  }

  Future<void> updateSupplierProduct({
    required Product product,
    required String name,
    required double price,
    required String category,
    required String description,
    required int stockQuantity,
    required bool isListed,
    required List<XFile> newImages,
    required List<String> removedImageUrls,
  }) async {
    final user = supabase.auth.currentUser;
    if (user == null || user.id != product.supplierId) {
      throw Exception('You can only edit your own products.');
    }
    if (!hasActiveBusinessSubscription) {
      throw Exception('An active supplier subscription is required.');
    }
    if (newImages.length + product.imageUrls.length - removedImageUrls.length >
        5) {
      throw Exception('A product can have no more than five photos.');
    }

    final uploadedPaths = <String>[];
    var saved = false;
    try {
      var order = product.imageUrls
          .where((url) => !removedImageUrls.contains(url))
          .length;
      for (final image in newImages) {
        final bytes = await image.readAsBytes();
        if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
          throw Exception('Product images must be smaller than 5 MB each.');
        }
        final extension = image.name.split('.').last.toLowerCase();
        final mime = productImageMimeType(image);
        final path =
            '${user.id}/${product.id}/${DateTime.now().microsecondsSinceEpoch}.$extension';
        await supabase.storage
            .from('product-images')
            .uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: mime, upsert: false),
            );
        uploadedPaths.add(path);
        await supabase.from('product_images').insert({
          'product_id': product.id,
          'supplier_id': user.id,
          'image_url': supabase.storage
              .from('product-images')
              .getPublicUrl(path),
          'storage_path': path,
          'sort_order': order++,
        });
      }

      final remainingUrls = <String>[
        ...product.imageUrls.where((url) => !removedImageUrls.contains(url)),
        ...uploadedPaths.map(
          (path) => supabase.storage.from('product-images').getPublicUrl(path),
        ),
      ];
      final rows = await supabase
          .from('products')
          .update({
            'name': name,
            'price': price,
            'category': category,
            'description': description,
            'stock_quantity': stockQuantity,
            'in_stock': stockQuantity > 0,
            'is_listed': isListed,
            'image_url': remainingUrls.isEmpty ? null : remainingUrls.first,
          })
          .eq('id', product.id!)
          .eq('supplier_id', user.id)
          .select('id');
      if (rows.isEmpty) throw Exception('The product could not be updated.');
      saved = true;

      final removedPaths = product.imageUrls
          .where((url) => removedImageUrls.contains(url))
          .map(_productStoragePathFromUrl)
          .whereType<String>()
          .toList();
      if (removedImageUrls.contains(product.imageUrl)) {
        final oldPath = _productStoragePathFromUrl(product.imageUrl);
        if (oldPath != null && !removedPaths.contains(oldPath)) {
          removedPaths.add(oldPath);
        }
      }
      if (removedImageUrls.isNotEmpty) {
        try {
          await supabase
              .from('product_images')
              .delete()
              .eq('product_id', product.id!)
              .inFilter('image_url', removedImageUrls);
          if (removedPaths.isNotEmpty) {
            await supabase.storage.from('product-images').remove(removedPaths);
          }
        } catch (cleanupError) {
          debugPrint('Removed product photo cleanup failed: $cleanupError');
        }
      }
      await loadProducts();
    } catch (_) {
      if (!saved) {
        for (final path in uploadedPaths) {
          try {
            await supabase
                .from('product_images')
                .delete()
                .eq('storage_path', path);
            await supabase.storage.from('product-images').remove([path]);
          } catch (cleanupError) {
            debugPrint('Product image rollback failed: $cleanupError');
          }
        }
      }
      rethrow;
    }
  }

  String? _productStoragePathFromUrl(String? url) {
    if (url == null) return null;
    final segments = Uri.tryParse(url)?.pathSegments;
    if (segments == null) return null;
    final marker = segments.indexOf('product-images');
    if (marker < 0 || marker + 1 >= segments.length) return null;
    return segments.skip(marker + 1).join('/');
  }

  Future<bool> deleteProduct(String id) async {
    try {
      final images = await supabase
          .from('product_images')
          .select('storage_path')
          .eq('product_id', id);
      final paths = images
          .map((row) => row['storage_path'] as String?)
          .whereType<String>()
          .toList();
      final legacy = await supabase
          .from('products')
          .select('image_url')
          .eq('id', id)
          .maybeSingle();
      final legacyPath = _productStoragePathFromUrl(
        legacy?['image_url'] as String?,
      );
      if (legacyPath != null && !paths.contains(legacyPath)) {
        paths.add(legacyPath);
      }
      final rows = await supabase
          .from('products')
          .delete()
          .eq('id', id)
          .select('id');
      if (rows.isEmpty) return false; // the database refused
      if (paths.isNotEmpty) {
        try {
          await supabase.storage.from('product-images').remove(paths);
        } catch (e) {
          debugPrint('Deleted product photo cleanup failed: $e');
        }
      }
      await loadProducts();
      return true;
    } catch (e) {
      debugPrint('Delete product error: $e');
      return false;
    }
  }

  int get unreadNotificationCount =>
      notifications.where((notification) => !notification.isRead).length;

  void startNotificationStream() {
    stopNotificationStream();
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return;
    _notificationSubscription = supabase
        .from('user_notifications')
        .stream(primaryKey: ['id'])
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(50)
        .listen(
          (rows) {
            notifications = rows.map(AppNotification.fromRow).toList();
            if (notifications.any(
              (notification) => notification.type == 'service_request',
            )) {
              loadServiceRequests();
            }
            notifyListeners();
          },
          onError: (Object error, StackTrace stack) {
            debugPrint('Notification stream failed: $error');
          },
        );
  }

  void stopNotificationStream() {
    _notificationSubscription?.cancel();
    _notificationSubscription = null;
  }

  void startTechnicianPresenceStream() {
    stopTechnicianPresenceStream();
    if (!loggedIn) return;
    _presenceFreshnessTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => notifyListeners(),
    );
    _presenceSubscription = supabase
        .from('technician_presence')
        .stream(primaryKey: ['user_id'])
        .listen(
          (rows) {
            _technicianPresence = {
              for (final row in rows)
                row['user_id'] as String: Map<String, dynamic>.from(row),
            };
            technicianList = technicianList
                .map(
                  (technician) => technician.copyWith(
                    isOnline:
                        _technicianPresence[technician.id]?['is_online'] ==
                        true,
                    isAvailable:
                        _technicianPresence[technician.id]?['is_available'] !=
                        false,
                    isBusy:
                        _technicianPresence[technician.id]?['is_busy'] == true,
                    lastSeenAt: DateTime.tryParse(
                      '${_technicianPresence[technician.id]?['last_seen_at']}',
                    ),
                    clearPresence: _technicianPresence[technician.id] == null,
                  ),
                )
                .toList();
            notifyListeners();
          },
          onError: (Object error, StackTrace stack) {
            debugPrint('Technician presence stream failed: $error');
          },
        );
  }

  void stopTechnicianPresenceStream() {
    _presenceSubscription?.cancel();
    _presenceSubscription = null;
    _presenceFreshnessTimer?.cancel();
    _presenceFreshnessTimer = null;
  }

  Future<void> setTechnicianAvailable(bool available) async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null || userRole != 'Technician') return;
    final previous = technicianAvailable;
    technicianAvailable = available;
    notifyListeners();
    try {
      await supabase.from('technician_presence').upsert({
        'user_id': userId,
        'is_online': true,
        'is_available': available,
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'user_id');
    } catch (e) {
      technicianAvailable = previous;
      debugPrint('Update technician availability error: $e');
      notifyListeners();
    }
  }

  TechnicianData _applyTechnicianPresence(
    TechnicianData technician,
    Map<String, dynamic>? presence,
  ) => technician.copyWith(
    isOnline: presence?['is_online'] == true,
    isAvailable: presence?['is_available'] != false,
    isBusy: presence?['is_busy'] == true,
    lastSeenAt: DateTime.tryParse('${presence?['last_seen_at']}'),
    clearPresence: presence == null,
  );

  Future<void> updateTechnicianPresence(bool foreground) async {
    if (userRole != 'Technician' || !loggedIn) return;
    _presenceHeartbeat?.cancel();
    _presenceHeartbeat = null;
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return;
    try {
      await supabase.from('technician_presence').upsert({
        'user_id': userId,
        'is_online': foreground,
        'is_available': technicianAvailable,
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'user_id');
    } catch (e) {
      debugPrint('Technician presence update error: $e');
    }
    if (foreground) {
      _presenceHeartbeat = Timer.periodic(
        const Duration(seconds: 45),
        (_) => updateTechnicianPresence(true),
      );
    }
  }

  @override
  void dispose() {
    _notificationSubscription?.cancel();
    _presenceSubscription?.cancel();
    _presenceHeartbeat?.cancel();
    _presenceFreshnessTimer?.cancel();
    super.dispose();
  }

  Future<void> markNotificationRead(AppNotification notification) async {
    if (notification.isRead) return;
    await supabase.rpc(
      'mark_notification_read',
      params: {'p_notification_id': notification.id},
    );
    notification.isRead = true;
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> adminLoadProducts() async =>
      (await supabase.rpc(
        'admin_list_product_moderation',
      )).cast<Map<String, dynamic>>();

  Future<List<Map<String, dynamic>>> adminLoadReports() async =>
      (await supabase.rpc(
        'admin_list_product_reports',
      )).cast<Map<String, dynamic>>();

  Future<List<Map<String, dynamic>>> adminLoadAccounts() async =>
      (await supabase.rpc('admin_list_accounts')).cast<Map<String, dynamic>>();

  Future<List<Map<String, dynamic>>> adminLoadBusinessVerifications() async =>
      (await supabase.rpc(
        'admin_list_business_verifications',
      )).cast<Map<String, dynamic>>();

  Future<List<Map<String, dynamic>>>
  adminLoadBusinessVerificationAudit() async => (await supabase.rpc(
    'admin_list_business_verification_audit',
  )).cast<Map<String, dynamic>>();

  Future<String> adminCreateVerificationDocumentUrl(String path) async =>
      (await _createAuditedVerificationDocumentUrl(path)).toString();

  Future<String> _createAuditedVerificationDocumentUrl(String path) async {
    await supabase.rpc(
      'audit_business_verification_document_access',
      params: {'p_storage_path': path},
    );
    return supabase.storage
        .from('business-verification')
        .createSignedUrl(path, 300);
  }

  Future<void> adminReviewBusinessVerification(
    String userId,
    String decision, {
    String? note,
  }) async {
    await supabase.rpc(
      'admin_review_business_verification',
      params: {'p_user_id': userId, 'p_decision': decision, 'p_note': note},
    );
  }

  Future<void> adminSetProductListing(String productId, bool isListed) async {
    await supabase.rpc(
      'admin_set_product_listing',
      params: {'p_product_id': productId, 'p_is_listed': isListed},
    );
    await loadProducts();
  }

  Future<void> adminReviewProductReport(String reportId, String status) async {
    await supabase.rpc(
      'admin_review_product_report',
      params: {'p_report_id': reportId, 'p_status': status},
    );
  }

  Future<void> adminSetAccountStatus(String userId, String status) async {
    await supabase.rpc(
      'admin_set_account_status',
      params: {'p_user_id': userId, 'p_status': status},
    );
  }

  Future<void> reportProduct(String productId, String reason) async {
    final user = supabase.auth.currentUser;
    if (user == null || userRole != 'Customer') {
      throw Exception('Sign in as a customer to report a product.');
    }
    try {
      await supabase.from('product_reports').insert({
        'product_id': productId,
        'reporter_id': user.id,
        'reason': reason.trim(),
      });
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        throw Exception('You have already reported this product.');
      }
      rethrow;
    }
  }

  List<SupplierOrderItem> supplierOrders = [];
  bool supplierOrdersLoading = false;
  bool supplierOrdersFailed = false;

  Future<void> loadSupplierOrders() async {
    supplierOrdersLoading = true;
    supplierOrdersFailed = false;
    notifyListeners();
    try {
      final rows = await supabase
          .from('supplier_order_items')
          .select()
          .order('created_at', ascending: false);
      supplierOrders = [for (final row in rows) SupplierOrderItem.fromRow(row)];
    } catch (e) {
      debugPrint('Load supplier orders error: $e');
      supplierOrdersFailed = true;
    }
    supplierOrdersLoading = false;
    notifyListeners();
  }

  Future<bool> updateOrderItemStatus(String id, String status) async {
    try {
      if (!hasActiveBusinessSubscription) return false;
      final rows = await supabase
          .from('order_items')
          .update({'fulfillment_status': status})
          .eq('id', id)
          .select('id');
      // An empty result means the database refused the change
      if (rows.isEmpty) return false;

      final index = supplierOrders.indexWhere((o) => o.id == id);
      if (index >= 0) supplierOrders[index].status = status;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Update order item error: $e');
      return false;
    }
  }

  List<CustomerOrder> customerOrders = [];
  bool customerOrdersLoading = false;
  bool customerOrdersFailed = false;

  Future<void> loadCustomerOrders() async {
    customerOrdersLoading = true;
    customerOrdersFailed = false;
    notifyListeners();
    try {
      final rows = await supabase
          .from('customer_order_items')
          .select()
          .order('order_created_at', ascending: false);

      final supplierByOrderItem = <String, String>{};
      final orderItemIds = rows.map((row) => row['id'] as String).toList();
      if (orderItemIds.isNotEmpty) {
        try {
          final orderItemRows = await supabase
              .from('order_items')
              .select('id,product_id')
              .inFilter('id', orderItemIds);
          final productIds = orderItemRows
              .map((row) => row['product_id'] as String?)
              .whereType<String>()
              .toSet()
              .toList();
          if (productIds.isNotEmpty) {
            final productRows = await supabase
                .from('products')
                .select('id,supplier_id')
                .inFilter('id', productIds);
            final supplierByProduct = {
              for (final row in productRows)
                row['id'] as String: row['supplier_id'] as String,
            };
            for (final row in orderItemRows) {
              final productId = row['product_id'] as String?;
              final supplierId = productId == null
                  ? null
                  : supplierByProduct[productId];
              if (supplierId != null) {
                supplierByOrderItem[row['id'] as String] = supplierId;
              }
            }
          }
        } catch (e) {
          debugPrint('Load order supplier ids error: $e');
        }
      }

      final byOrder = <String, CustomerOrder>{};
      for (final row in rows) {
        final orderId = row['order_id'] as String;
        final order = byOrder.putIfAbsent(
          orderId,
          () => CustomerOrder(
            id: orderId,
            createdAt:
                DateTime.tryParse('${row['order_created_at']}')?.toLocal() ??
                DateTime.now(),
            total: double.tryParse('${row['total_amount']}') ?? 0,
            paymentStatus: (row['payment_status'] as String?) ?? 'unpaid',
            items: [],
          ),
        );
        order.items.add(
          CustomerOrderItem(
            id: row['id'] as String,
            productName: (row['product_name'] as String?) ?? '',
            quantity: (row['quantity'] as num?)?.toInt() ?? 1,
            price: double.tryParse('${row['price']}') ?? 0,
            status: (row['fulfillment_status'] as String?) ?? 'pending',
            supplierName: (row['supplier_name'] as String?) ?? '',
            supplierPhone: (row['supplier_phone'] as String?) ?? '',
            supplierId:
                supplierByOrderItem[row['id'] as String] ??
                row['supplier_id'] as String?,
          ),
        );
      }
      customerOrders = byOrder.values.toList();
      final deliveredItemIds = customerOrders
          .expand((order) => order.items)
          .where((item) => userRole == 'Customer' && item.status == 'delivered')
          .map((item) => item.id)
          .toList();
      if (deliveredItemIds.isNotEmpty) {
        final reviews = await supabase
            .from('business_ratings')
            .select('source_id')
            .eq('source_type', 'order_item')
            .inFilter('source_id', deliveredItemIds);
        final reviewedIds = reviews
            .map((row) => row['source_id'] as String)
            .toSet();
        for (final order in customerOrders) {
          for (final item in order.items) {
            item.hasReview = reviewedIds.contains(item.id);
          }
        }
      }
    } catch (e) {
      debugPrint('Load customer orders error: $e');
      customerOrdersFailed = true;
    }
    customerOrdersLoading = false;
    notifyListeners();
  }

  String authError = '';

  String _friendlyAuthError(Object e) {
    final normalizedText = e.toString().toLowerCase();
    if (normalizedText.contains('profiles_phone_cm_unique_idx') ||
        (normalizedText.contains('duplicate key') &&
            normalizedText.contains('phone'))) {
      return 'This phone number is already registered.';
    }
    if (e is AuthException) {
      final msg = e.message.toLowerCase();
      if (msg.contains('invalid login credentials')) {
        return 'Incorrect email or password.';
      }
      if (msg.contains('email not confirmed')) {
        return 'Please confirm your email first. Check your inbox.';
      }
      if (msg.contains('already registered') ||
          msg.contains('already been registered')) {
        return 'An account with this email already exists.';
      }
      if (msg.contains('password') &&
          (msg.contains('at least') || msg.contains('weak'))) {
        return 'Password must be at least 8 characters.';
      }
      if (msg.contains('rate limit') || msg.contains('too many')) {
        return 'Too many attempts. Please wait a moment and try again.';
      }
      if (msg.contains('invalid') && msg.contains('email')) {
        return 'Please enter a valid email address.';
      }
      return e.message;
    }
    final text = e.toString().toLowerCase();
    if (text.contains('socketexception') ||
        text.contains('failed host lookup') ||
        text.contains('clientexception') ||
        text.contains('network')) {
      return 'No internet connection. Please check your network.';
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _applyProfile(String userId, String email) async {
    final profile = await supabase
        .from('profiles')
        .select()
        .eq('id', userId)
        .single();
    if (profile['account_status'] == 'suspended') {
      await supabase.auth.signOut();
      stopNotificationStream();
      notifications = [];
      loggedIn = false;
      throw const AccountSuspendedException();
    }
    userRole = profile['role'] ?? 'Customer';
    profileName = profile['full_name'] ?? 'FixMate User';
    profileEmail = profile['email'] ?? email;
    profilePhone = profile['phone'] ?? '';
    profileLocation = profile['location'] ?? 'Douala';
    profileImageUrl = profile['profile_image_url'];
    loginIdentifier = email;
    loggedIn = true;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('userRole', userRole);
    await prefs.setString('loginIdentifier', loginIdentifier);
    await loadBusinessVerification();
    await loadBusinessSubscription();
    await loadProfileRating();
    startNotificationStream();
    startTechnicianPresenceStream();
    if (userRole == 'Technician') {
      try {
        final presence = await supabase
            .from('technician_presence')
            .select('is_available')
            .eq('user_id', userId)
            .maybeSingle();
        technicianAvailable = presence?['is_available'] != false;
      } catch (e) {
        debugPrint('Load own technician presence error: $e');
      }
      await updateTechnicianPresence(true);
    }
  }

  Future<void> loadBusinessVerification() async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null ||
        (userRole != 'Technician' && userRole != 'Supplier')) {
      businessVerificationStatus = 'not_started';
      businessVerificationRole = '';
      businessVerificationReviewNote = null;
      businessTaxIdentificationNumber = null;
      verificationRequiredServices = [];
      businessVerificationDocuments = {};
      businessVerificationHistory = [];
      businessVerificationLoadFailed = false;
      businessVerificationLoading = false;
      notifyListeners();
      return;
    }

    businessVerificationLoading = true;
    businessVerificationLoadFailed = false;
    notifyListeners();
    try {
      await supabase.rpc('initialize_business_verification');
      final row = await supabase
          .from('business_verifications')
          .select()
          .eq('user_id', userId)
          .maybeSingle();
      if (row == null) {
        throw StateError('Business verification record was not created.');
      }
      final documents = await supabase
          .from('business_verification_documents')
          .select('document_key,storage_path')
          .eq('user_id', userId);
      final history = await supabase
          .from('business_verification_history')
          .select('id,event_type,note,actor_id,created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false)
          .limit(20);
      businessVerificationStatus = row['status'] as String? ?? 'not_started';
      businessVerificationRole = row['role'] as String? ?? userRole;
      businessVerificationReviewNote = row['review_note'] as String?;
      businessTaxIdentificationNumber =
          row['tax_identification_number'] as String?;
      verificationRequiredServices =
          (row['required_services'] as List<dynamic>? ?? const [])
              .whereType<String>()
              .toList();
      businessVerificationDocuments = {
        for (final document in documents)
          document['document_key'] as String:
              document['storage_path'] as String,
      };
      businessVerificationHistory = history
          .map(BusinessVerificationHistoryEntry.fromRow)
          .toList();
    } catch (e) {
      debugPrint('Load business verification error: $e');
      businessVerificationLoadFailed = true;
    } finally {
      businessVerificationLoading = false;
      notifyListeners();
    }
  }

  Future<bool> submitBusinessVerification(
    List<VerificationDocumentFile> files, {
    String? taxIdentificationNumber,
    void Function(String documentKey, VerificationUploadState state)?
    onUploadStateChanged,
  }) async {
    authError = '';
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) {
      authError = 'Sign in to submit verification documents.';
      return false;
    }
    try {
      for (final file in files) {
        final extension = file.fileName.split('.').last.toLowerCase();
        final contentType = verificationDocumentMimeType(
          fileName: file.fileName,
          bytes: file.bytes,
        );
        if (file.bytes.length > 15 * 1024 * 1024) {
          throw StateError('Each verification file must be 15 MB or smaller.');
        }
        final safeKey = file.documentKey.replaceAll(
          RegExp(r'[^a-zA-Z0-9_-]'),
          '_',
        );
        final path = '$userId/$safeKey.$extension';
        onUploadStateChanged?.call(
          file.documentKey,
          VerificationUploadState.uploading,
        );
        try {
          await supabase.storage
              .from('business-verification')
              .uploadBinary(
                path,
                file.bytes,
                fileOptions: FileOptions(
                  contentType: contentType,
                  upsert: true,
                ),
              );
          final previousPath = businessVerificationDocuments[file.documentKey];
          await supabase.from('business_verification_documents').upsert({
            'user_id': userId,
            'document_key': file.documentKey,
            'document_type': file.documentType,
            'service_name': file.serviceName,
            'storage_path': path,
          }, onConflict: 'user_id,document_key');
          businessVerificationDocuments[file.documentKey] = path;
          notifyListeners();
          onUploadStateChanged?.call(
            file.documentKey,
            VerificationUploadState.uploaded,
          );
          if (previousPath != null && previousPath != path) {
            try {
              await supabase.storage.from('business-verification').remove([
                previousPath,
              ]);
            } catch (e) {
              debugPrint('Old verification file cleanup failed: $e');
            }
          }
        } catch (_) {
          onUploadStateChanged?.call(
            file.documentKey,
            VerificationUploadState.failed,
          );
          rethrow;
        }
      }
      await supabase.rpc(
        'submit_business_verification',
        params: {'p_tax_identification_number': taxIdentificationNumber},
      );
      await loadBusinessVerification();
      return true;
    } catch (e) {
      debugPrint('Submit business verification error: $e');
      authError = e.toString().replaceFirst('Bad state: ', '');
      return false;
    }
  }

  Future<void> loadBusinessSubscription() async {
    if (userRole != 'Technician' && userRole != 'Supplier') {
      subscriptionExpiresAt = null;
      subscriptionLoading = false;
      subscriptionLoadFailed = false;
      notifyListeners();
      return;
    }
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) {
      subscriptionExpiresAt = null;
      subscriptionLoadFailed = false;
      subscriptionLoading = false;
      notifyListeners();
      return;
    }
    subscriptionLoading = true;
    subscriptionLoadFailed = false;
    subscriptionReminderLoadFailed = false;
    notifyListeners();
    try {
      final rows = await supabase
          .from('subscriptions')
          .select('expires_at')
          .eq('user_id', userId)
          .eq('role', userRole)
          .eq('status', 'active')
          .order('expires_at', ascending: false)
          .limit(1);
      subscriptionExpiresAt = rows.isEmpty
          ? null
          : DateTime.tryParse(rows.first['expires_at'] as String)?.toLocal();
      try {
        await supabase.rpc('create_subscription_expiry_reminders');
      } catch (error) {
        debugPrint('Create subscription expiry reminders failed: $error');
        subscriptionReminderLoadFailed = true;
      }
    } catch (e) {
      debugPrint('Load subscription error: $e');
      subscriptionLoadFailed = true;
      subscriptionExpiresAt = null;
    } finally {
      subscriptionLoading = false;
      notifyListeners();
    }
  }

  Future<void> loadProfileRating() async {
    final user = supabase.auth.currentUser;
    if (user == null || (userRole != 'Technician' && userRole != 'Supplier')) {
      profileRating = 0;
      profileRatingCount = 0;
      return;
    }
    try {
      final rows = await supabase
          .from('business_rating_summary')
          .select('average_rating,rating_count')
          .eq('provider_id', user.id)
          .maybeSingle();
      profileRating = (rows?['average_rating'] as num?)?.toDouble() ?? 0;
      profileRatingCount = (rows?['rating_count'] as num?)?.toInt() ?? 0;
    } catch (e) {
      debugPrint('Load profile rating error: $e');
      profileRating = 0;
      profileRatingCount = 0;
    }
    notifyListeners();
  }

  Future<bool> submitBusinessRating({
    required String providerId,
    required String sourceType,
    required String sourceId,
    required int rating,
    String comment = '',
  }) async {
    try {
      await supabase.rpc(
        'submit_business_rating',
        params: {
          'p_provider_id': providerId,
          'p_source_type': sourceType,
          'p_source_id': sourceId,
          'p_rating': rating,
          'p_comment': comment.trim().isEmpty ? null : comment.trim(),
        },
      );
      await loadTechnicians();
      await loadProfileRating();
      return true;
    } catch (e) {
      debugPrint('Submit business rating error: $e');
      return false;
    }
  }

  Future<bool> signInSupabase(String identifier, String password) async {
    authError = '';
    try {
      final response = identifier.contains('@')
          ? await supabase.auth.signInWithPassword(
              email: identifier,
              password: password,
            )
          : await supabase.auth.setSession(
              await const PhoneAuthService().signIn(
                phone: identifier,
                password: password,
              ),
            );
      final user = response.user;
      if (user == null) {
        authError = 'Incorrect email or phone number, or password.';
        return false;
      }
      await _applyProfile(user.id, user.email ?? identifier);
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Sign in error: $e');
      authError = e is AccountSuspendedException
          ? e.message
          : identifier.contains('@')
          ? _friendlyAuthError(e)
          : e is PhoneAuthException
          ? e.message
          : 'Incorrect email or phone number, or password.';
      return false;
    }
  }

  Future<bool> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final user = supabase.auth.currentUser;

    if (user == null) {
      stopNotificationStream();
      stopTechnicianPresenceStream();
      _presenceHeartbeat?.cancel();
      _presenceHeartbeat = null;
      userRole = '';
      loggedIn = false;
      loginIdentifier = '';
      await prefs.remove('userRole');
      await prefs.remove('loginIdentifier');
      notifyListeners();
      return false;
    }

    try {
      await _applyProfile(user.id, user.email ?? '');
    } catch (e) {
      debugPrint('Restore session error: $e');
      if (e is AccountSuspendedException) {
        stopNotificationStream();
        notifications = [];
        loggedIn = false;
        userRole = '';
        loginIdentifier = '';
        await prefs.remove('userRole');
        await prefs.remove('loginIdentifier');
        notifyListeners();
        return false;
      }
      final cachedRole = prefs.getString('userRole') ?? '';
      if (cachedRole.isEmpty) return false;
      userRole = cachedRole;
      loginIdentifier = user.email ?? '';
      loggedIn = true;
      subscriptionExpiresAt = null;
      profileRating = 0;
      profileRatingCount = 0;
    }
    notifyListeners();
    return loggedIn;
  }

  Future<bool> beginSignupVerification({
    required String email,
    required String password,
    required String role,
    required String fullName,
    required String verificationMethod,
    String? phone,
    String? region,
    String? town,
    List<String>? services,
    List<String>? categories,
    String? additionalPhone,
  }) async {
    authError = '';
    final passwordValidation = validateSignupPassword(
      password: password,
      confirmPassword: password,
    );
    if (passwordValidation != null) {
      authError = passwordValidation;
      return false;
    }
    final normalizedEmail = email.trim().toLowerCase();
    final normalizedPhone = phone?.trim() ?? '';
    final normalizedRegion = region?.trim() ?? '';
    final normalizedTown = town?.trim() ?? '';
    final normalizedAdditionalPhone = additionalPhone?.trim() ?? '';
    final details = <String, dynamic>{
      'email': normalizedEmail,
      'password': password,
      'role': role,
      'full_name': fullName,
      if (normalizedPhone.isNotEmpty) 'phone': normalizedPhone,
      if (normalizedRegion.isNotEmpty) 'region': normalizedRegion,
      if (normalizedTown.isNotEmpty) 'town': normalizedTown,
      if (normalizedRegion.isNotEmpty && normalizedTown.isNotEmpty)
        'location': '$normalizedTown, $normalizedRegion',
      'services': services ?? const [],
      'categories': categories ?? const [],
      if (normalizedAdditionalPhone.isNotEmpty)
        'additional_phone': normalizedAdditionalPhone,
    };
    _pendingSignup = {...details, 'verification_method': verificationMethod};

    try {
      if (verificationMethod == 'email') {
        final response = await supabase.auth.signUp(
          email: normalizedEmail,
          password: password,
          data: {
            'role': role,
            'full_name': fullName,
            if (normalizedPhone.isNotEmpty) 'phone': normalizedPhone,
            if (normalizedRegion.isNotEmpty) 'region': normalizedRegion,
            if (normalizedTown.isNotEmpty) 'town': normalizedTown,
            if (normalizedRegion.isNotEmpty && normalizedTown.isNotEmpty)
              'location': '$normalizedTown, $normalizedRegion',
            'services': services ?? const [],
            'categories': categories ?? const [],
            if (normalizedAdditionalPhone.isNotEmpty)
              'additional_phone': normalizedAdditionalPhone,
          },
        );
        if (response.user == null ||
            (response.user!.identities?.isEmpty ?? false)) {
          _pendingSignup = null;
          authError =
              'Could not send a code. Check the email address or sign in if you already have an account.';
          return false;
        }
        if (response.session != null) {
          await supabase.auth.signOut();
          _pendingSignup = null;
          authError =
              'Email verification is not enabled. Please contact support.';
          return false;
        }
        return true;
      }

      _pendingSignup = null;
      authError = 'Please choose a valid verification method.';
      return false;
    } catch (e) {
      _pendingSignup = null;
      debugPrint('Signup verification request failed: $e');
      authError = e is PhoneAuthException ? e.message : _friendlyAuthError(e);
      return false;
    }
  }

  Future<bool> verifySignupCode(String code) async {
    authError = '';
    final details = _pendingSignup;
    if (details == null) {
      authError = 'Signup has expired. Please start again.';
      return false;
    }

    try {
      User? user;
      if (details['verification_method'] == 'email') {
        final response = await supabase.auth.verifyOTP(
          email: details['email'] as String,
          token: code,
          type: OtpType.signup,
        );
        user = response.user;
      } else {
        authError = 'Please restart signup and choose email verification.';
        return false;
      }

      if (user == null) {
        authError = 'Could not verify the code. Please try again.';
        return false;
      }
      await _applyProfile(user.id, details['email'] as String);
      _pendingSignup = null;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Signup verification failed: $e');
      authError = e is PhoneAuthException
          ? e.message
          : e is AuthException
          ? e.message
          : _friendlyAuthError(e);
      return false;
    }
  }

  Future<bool> resendSignupCode() async {
    authError = '';
    final details = _pendingSignup;
    if (details == null) {
      authError = 'Signup has expired. Please start again.';
      return false;
    }
    try {
      if (details['verification_method'] == 'email') {
        await supabase.auth.resend(
          type: OtpType.signup,
          email: details['email'] as String,
        );
      } else {
        authError = 'Please restart signup and choose a verification method.';
        return false;
      }
      return true;
    } catch (e) {
      debugPrint('Resend signup verification failed: $e');
      authError = e is PhoneAuthException ? e.message : _friendlyAuthError(e);
      return false;
    }
  }

  Future<bool> sendPasswordResetCode(String email) async {
    authError = '';
    try {
      await supabase.auth.resetPasswordForEmail(email);
      return true;
    } catch (e) {
      debugPrint('Reset email error: $e');
      authError = _friendlyAuthError(e);
      return false;
    }
  }

  Future<bool> resetPasswordWithCode({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    authError = '';
    var recoveryVerified = false;
    try {
      await supabase.auth.verifyOTP(
        email: email,
        token: code,
        type: OtpType.recovery,
      );
      recoveryVerified = true;
      await supabase.auth.updateUser(UserAttributes(password: newPassword));
      return true;
    } catch (e) {
      debugPrint('Reset password error: $e');
      final text = e.toString().toLowerCase();
      if (e is AuthException &&
          (text.contains('expired') ||
              text.contains('invalid') ||
              text.contains('token'))) {
        authError = 'The code is invalid or has expired.';
      } else {
        authError = _friendlyAuthError(e);
      }
      return false;
    } finally {
      if (recoveryVerified) {
        try {
          await supabase.auth.signOut();
        } catch (e) {
          debugPrint('Sign out after password recovery failed: $e');
        }
      }
    }
  }

  Future<void> signOutSupabase() async {
    if (userRole == 'Technician') {
      await updateTechnicianPresence(false);
    }
    stopNotificationStream();
    stopTechnicianPresenceStream();
    _presenceHeartbeat?.cancel();
    _presenceHeartbeat = null;
    notifications = [];
    await supabase.auth.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('userRole');
    await prefs.remove('loginIdentifier');
    userRole = '';
    loggedIn = false;
    technicianAvailable = true;
    loginIdentifier = '';
    cart.clear();
    profileName = 'FixMate User';
    profileEmail = 'example@gmail.com';
    profilePhone = '+237 6XX XXX XXX';
    profileImageBytes = null;
    profileImageUrl = null;
    subscriptionExpiresAt = null;
    businessVerificationStatus = 'not_started';
    businessVerificationRole = '';
    businessVerificationReviewNote = null;
    businessTaxIdentificationNumber = null;
    verificationRequiredServices = [];
    businessVerificationDocuments = {};
    businessVerificationHistory = [];
    businessVerificationLoadFailed = false;
    businessVerificationLoading = false;
    profileRating = 0;
    profileRatingCount = 0;
    activities.clear();
    serviceRequests = [];
    supplierOrders = [];
    customerOrders = [];
    notifyListeners();
  }

  Future<void> uploadProfileImageSupabase(Uint8List bytes) async {
    try {
      final user = supabase.auth.currentUser;
      if (user == null) return;
      final path = '${user.id}/profile.jpg';
      await supabase.storage
          .from('profile-images')
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(upsert: true),
          );
      final url = supabase.storage.from('profile-images').getPublicUrl(path);
      await supabase
          .from('profiles')
          .update({'profile_image_url': url})
          .eq('id', user.id);
      profileImageUrl = url;
      profileImageBytes = bytes;
      notifyListeners();
    } catch (e) {
      debugPrint('Upload error: $e');
    }
  }

  Future<bool> createServiceRequestSupabase({
    required String technicianId,
    required String service,
    required String description,
  }) async {
    try {
      final user = supabase.auth.currentUser;
      if (user == null) return false;
      await supabase.from('service_requests').insert({
        'customer_id': user.id,
        'technician_id': technicianId,
        'service_type': service,
        'description': description,
        'status': 'pending',
      });
      activities.add('Requested $service');
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Service request error: $e');
      return false;
    }
  }

  Map<String, int>? _productCheckoutCartSnapshot;

  void setProductCheckoutCartSnapshot() {
    _productCheckoutCartSnapshot = {
      for (final item in cartItems)
        if (item.productId != null) item.productId!: item.quantity,
    };
  }

  void discardProductCheckoutCartSnapshot() {
    _productCheckoutCartSnapshot = null;
  }

  void clearCartAfterPaidOrder() {
    final purchasedQuantities = _productCheckoutCartSnapshot;
    _productCheckoutCartSnapshot = null;
    if (purchasedQuantities == null) return;

    for (final entry in purchasedQuantities.entries) {
      final index = cartItems.indexWhere((item) => item.productId == entry.key);
      if (index < 0) continue;
      final item = cartItems[index];
      if (item.quantity <= entry.value) {
        cartItems.removeAt(index);
      } else {
        item.quantity -= entry.value;
      }
    }
    activities.add('Completed product order payment');
    notifyListeners();
  }

  // ----------------------------------------------------------
  // ORIGINAL METHODS (KEPT INTACT FOR UI COMPATIBILITY)
  // ----------------------------------------------------------
  String tr(String key, {Map<String, String>? params}) {
    final Map<String, String> french = {
      'English': 'English',
      'Français': 'Français',
      'Select': 'Sélectionner',
      'Home': 'Accueil',
      'Shop': 'Boutique',
      'Subscription': 'Abonnement',
      'Profile': 'Profil',
      'Technicians': 'Techniciens',
      'Available now': 'Disponible maintenant',
      'Serving a customer': 'En intervention',
      'Not accepting requests': "N'accepte pas de demandes",
      'Accepting new requests': 'Accepter de nouvelles demandes',
      'Turn off to appear unavailable while online.':
          'Désactivez cette option pour apparaître indisponible lorsque vous êtes en ligne.',
      'Scheduled': 'Planifiée',
      'In service': 'En intervention',
      'Propose a quote': 'Proposer un devis',
      'Amount (FCFA)': 'Montant (FCFA)',
      'Continue': 'Continuer',
      'Quote and schedule sent.': 'Devis et rendez-vous envoyés.',
      'Could not send the quote.': "Impossible d'envoyer le devis.",
      'Quote accepted.': 'Devis accepté.',
      'Quote declined.': 'Devis refusé.',
      'Could not update the quote.': 'Impossible de mettre à jour le devis.',
      'Propose quote and time': 'Proposer un devis et un créneau',
      'Start service': "Démarrer l'intervention",
      'Waiting for customer to review the quote.':
          'En attente de la réponse du client au devis.',
      'Accept quote': 'Accepter le devis',
      'Decline quote': 'Refuser le devis',
      'Quote': 'Devis',
      'Awaiting approval': 'En attente de validation',
      'Scheduled for': 'Prévue le',
      'Customer': 'Client',
      'Technician': 'Technicien',
      'Supplier': 'Fournisseur',
      'Admin': 'Administrateur',
      'Dashboard': 'Tableau de bord',
      'Platform overview': 'Vue d’ensemble de la plateforme',
      'Manage platform operations and approvals.':
          'Gérez les opérations et validations de la plateforme.',
      'Pending approvals': 'Approbations en attente',
      'Active technicians': 'Techniciens actifs',
      'Monthly revenue': 'Revenu mensuel',
      'Open disputes': 'Litiges ouverts',
      'Review supplier requests': 'Vérifier les demandes fournisseurs',
      'Verify technician profiles': 'Vérifier les profils techniciens',
      'Resolve customer complaints': 'Traiter les plaintes clients',
      'View analytics': 'Voir les statistiques',
      'Recent platform activity': 'Activité récente de la plateforme',
      'New supplier onboarding': 'Nouvelle inscription fournisseur',
      'Technician verification complete': 'Vérification du technicien terminée',
      'Payment dispute escalated': 'Litige de paiement escaladé',
      'Campaign promotion approved': 'Campagne promotionnelle approuvée',
      'Approve': 'Approuver',
      'Quick actions': 'Actions rapides',
      'Welcome to FixMate': 'Bienvenue sur FixMate',
      'Your trusted technician marketplace':
          'Votre plateforme de techniciens de confiance',
      'Email, phone number or name': 'E-mail, numéro de téléphone ou nom',
      'Email': 'E-mail',
      'Phone number': 'Numéro de téléphone',
      'Password': 'Mot de passe',
      'Forgot password?': 'Mot de passe oublié ?',
      'LOG IN': 'SE CONNECTER',
      "Don't have an account?": "Vous n'avez pas de compte ?",
      'Sign up': "S'inscrire",
      'Please enter your email, phone number or name.':
          'Veuillez entrer votre e-mail, numéro de téléphone ou nom.',
      'Please enter your password.': 'Veuillez entrer votre mot de passe.',
      'Password reset instructions sent.':
          'Instructions de réinitialisation du mot de passe envoyées.',
      'Subscription request received.': 'Demande d abonnement reçue.',
      'Select account type': 'Sélectionnez le type de compte',
      'Until Firebase authentication is connected, select the type of account you want to test.':
          "En attendant la connexion de Firebase Authentication, sélectionnez le type de compte que vous souhaitez tester.",
      'Find technicians and purchase products.':
          'Trouver des techniciens et acheter des produits.',
      'Offer services and receive customer requests.':
          'Proposer des services et recevoir des demandes de clients.',
      'Sell tools, parts and equipment.':
          'Vendre des outils, pièces et équipements.',
      'Create your account': 'Créez votre compte',
      'I want to register as:': "Je veux m'inscrire en tant que :",
      'Request technicians and purchase products.':
          "Demander l'intervention de techniciens et acheter des produits.",
      'Provide professional repair and maintenance services.':
          'Fournir des services professionnels de réparation et de maintenance.',
      'Sell tools, equipment, spare parts and materials.':
          'Vendre des outils, équipements, pièces détachées et matériaux.',
      'Customer Registration': 'Inscription client',
      'Create customer account': 'Créer un compte client',
      'Find trusted technicians and buy products on FixMate.':
          'Trouvez des techniciens de confiance et achetez des produits sur FixMate.',
      'First name': 'Prénom',
      'Last name': 'Nom',
      'Confirm password': 'Confirmer le mot de passe',
      'At least 8 characters.': 'Au moins 8 caractères.',
      'Choose a password with at least 8 characters.':
          'Choisissez un mot de passe de 8 caractères minimum.',
      'Use at least 8 characters.': 'Utilisez au moins 8 caractères.',
      'Verify account with': 'Vérifier le compte avec',
      'Email code': 'Code par e-mail',

      'Verify your account': 'Vérifiez votre compte',
      'Enter your verification code': 'Entrez votre code de vérification',
      'We sent a six-digit code to':
          'Nous avons envoyé un code à six chiffres à',
      'If you do not receive it, check the address or number and try again.':
          'Si vous ne le recevez pas, vérifiez l’adresse ou le numéro et réessayez.',
      '6-digit verification code': 'Code de vérification à 6 chiffres',
      'Enter the 6-digit verification code.':
          'Entrez le code de vérification à 6 chiffres.',
      'VERIFY AND CREATE ACCOUNT': 'VÉRIFIER ET CRÉER LE COMPTE',
      'A new verification code has been sent.':
          'Un nouveau code de vérification a été envoyé.',
      'Please enter a valid email address.':
          'Veuillez entrer une adresse e-mail valide.',
      'CREATE CUSTOMER ACCOUNT': 'CRÉER LE COMPTE CLIENT',
      'Technician Registration': 'Inscription technicien',
      'Create technician account': 'Créer un compte technicien',
      'Offer your professional services to customers.':
          'Proposez vos services professionnels aux clients.',
      'Services you provide': 'Services que vous proposez',
      'CREATE TECHNICIAN ACCOUNT': 'CRÉER LE COMPTE TECHNICIEN',
      'Please select at least one service.':
          'Veuillez sélectionner au moins un service.',
      'Supplier Registration': 'Inscription fournisseur',
      'Create supplier account': 'Créer un compte fournisseur',
      'Sell tools, equipment, spare parts and materials..':
          'Vendez des outils, équipements, pièces détachées et matériaux..',
      'Company name': "Nom de l'entreprise",
      'Additional phone number': 'Numéro de téléphone supplémentaire',
      'Items you supply': 'Articles que vous fournissez',
      'Location': 'Localisation',
      'Region': 'Région',
      'Town': 'Ville',
      'Your location': 'Votre emplacement',
      'Select a region first, then choose your town.':
          'Sélectionnez d’abord une région, puis choisissez votre ville.',
      'Please select your region.': 'Veuillez sélectionner votre région.',
      'Please select a town in your region.':
          'Veuillez sélectionner une ville de votre région.',
      'Adamawa': 'Adamaoua',
      'West': 'Ouest',
      'Southwest': 'Sud-Ouest',
      'Northwest': 'Nord-Ouest',
      'South': 'Sud',
      'East': 'Est',
      'North': 'Nord',
      'Far North': 'Extrême-Nord',
      'Business verification documents can be submitted after registration.':
          "Les documents de vérification de l'entreprise peuvent être soumis après l'inscription.",
      'CREATE SUPPLIER ACCOUNT': 'CRÉER LE COMPTE FOURNISSEUR',
      'Please select at least one item category.':
          "Veuillez sélectionner au moins une catégorie d'articles.",
      'Passwords do not match.': 'Les mots de passe ne correspondent pas.',
      'Your trusted technician marketplace.':
          'Votre plateforme de techniciens de confiance.',
      'Find technicians, buy tools and equipment, and get your problems solved.':
          'Trouvez des techniciens, achetez des outils et équipements et faites résoudre vos problèmes.',
      'Need a technician?': "Besoin d'un technicien ?",
      'Find a professional near you.':
          'Trouvez un professionnel près de chez vous.',
      'Find a Technician': 'Trouver un technicien',
      'Popular Services': 'Services populaires',
      'Electricity': 'Électricité',
      'Plumbing': 'Plomberie',
      'AC & Refrigeration': 'Climatisation et réfrigération',
      'Phone Repair': 'Réparation de téléphones',
      'Computer Repair': 'Réparation informatique',
      'Solar': 'Solaire',
      'Auto Repair': 'Réparation automobile',
      'Appliances': 'Électroménager',
      'How FixMate works': 'Comment fonctionne FixMate',
      'Find': 'Trouver',
      'Find a technician or product.': 'Trouvez un technicien ou un produit.',
      'Request': 'Demander',
      'Describe your problem and location.':
          'Décrivez votre problème et votre localisation.',
      'Get it fixed': 'Faites réparer',
      'Your technician comes to you.': 'Votre technicien vient chez vous.',
      'Rate': 'Évaluer',
      'Rate your experience.': 'Évaluez votre expérience.',
      'Search technician': 'Rechercher un technicien',
      'service': 'service',
      'town': 'ville',
      'region': 'région',
      'Service': 'Service',
      'Rating': 'Note',
      'Distance': 'Distance',
      'Sort': 'Trier',
      'Certified': 'Certifié',
      'jobs completed': 'interventions terminées',
      'VIEW PROFILE': 'VOIR LE PROFIL',
      'FixMate Shop': 'Boutique FixMate',
      'Search products': 'Rechercher des produits',
      'tools': 'outils',
      'suppliers': 'fournisseurs',
      'categories': 'catégories',
      'Products & Tools': 'Produits et outils',
      'ADD TO CART': 'AJOUTER AU PANIER',
      'POST PRODUCT': 'PUBLIER UN PRODUIT',
      'No technicians found.': 'Aucun technicien trouvé.',
      'All services': 'Tous les services',
      'Digital Multimeter': 'Multimètre numérique',
      'Electric Drill': 'Perceuse électrique',
      'Soldering Station': 'Station de soudage',
      'Tool Set': "Jeu d'outils",
      'Voltage Tester': 'Testeur de tension',
      'Solar Controller': 'Régulateur solaire',
      'My Cart': 'Mon panier',
      'Your cart is empty.': 'Votre panier est vide.',
      'Add products from the shop.': 'Ajoutez des produits depuis la boutique.',
      'Total': 'Total',
      'CHECKOUT': 'PASSER LA COMMANDE',
      'Order placed! Thank you.': 'Commande passée ! Merci.',
      'FixMate Subscription': 'Abonnement FixMate',
      'Your technician account includes a 7-day free trial.':
          'Votre compte technicien comprend un essai gratuit de 7 jours.',
      'Choose the plan that works best for your business.':
          'Choisissez le forfait qui convient le mieux à votre activité.',
      'Monthly': 'Mensuel',
      'Flexible monthly subscription.': 'Abonnement mensuel flexible.',
      'month': 'mois',
      'Annual': 'Annuel',
      'Best value for long-term users.':
          'Meilleur rapport qualité-prix pour une utilisation à long terme.',
      'year': 'an',
      'RECOMMENDED': 'RECOMMANDÉ',
      'Payment methods': 'Modes de paiement',
      'MTN Mobile Money': 'MTN Mobile Money',
      'Orange Money': 'Orange Money',
      'Visa / Card': 'Visa / Carte',
      'Bank': 'Banque',
      'SUBSCRIBE': "S'ABONNER",
      'Please choose a subscription plan.':
          'Veuillez choisir un forfait d abonnement.',
      'Please choose a payment method.':
          'Veuillez choisir un mode de paiement.',
      'My Profile': 'Mon profil',
      'FixMate User': 'Utilisateur FixMate',
      'Edit Profile': 'Modifier le profil',
      'Phone Numbers': 'Numéros de téléphone',
      'Change Password': 'Modifier le mot de passe',
      'Verification & Documents': 'Vérification et documents',
      'My Ratings': 'Mes évaluations',
      'My Activity': 'Mon activité',
      'LOG OUT': 'SE DÉCONNECTER',
      'Services provided': 'Services proposés',
      'Request this technician': 'Demander ce technicien',
      'Describe the service you need.':
          'Décrivez le service dont vous avez besoin.',
      'Please describe the service you need.':
          'Veuillez décrire le service dont vous avez besoin.',
      'Service request sent successfully.':
          'Demande de service envoyée avec succès.',
      'REQUEST SERVICE': 'DEMANDER LE SERVICE',
      'Choose profile picture': 'Choisir une photo de profil',
      'Choose from device': 'Choisir depuis l appareil',
      'Take a photo': 'Prendre une photo',
      'Light mode': 'Mode clair',
      'Dark mode': 'Mode sombre',
      'Language': 'Langue',
      'Search...': 'Rechercher...',
      'Refrigeration & Air Conditioning': 'Réfrigération et climatisation',
      'Phone Repairs': 'Réparation de téléphones',
      'Carpentry': 'Menuiserie',
      'Painting': 'Peinture',
      'Welding': 'Soudure',
      'Masonry': 'Maçonnerie',
      'Tiling': 'Carrelage',
      'Fenestration': 'Fenêtres et portes',
      'Home Appliance Repair': "Réparation d'appareils électroménagers",
      'Computer & IT Tools Repair': 'Réparation informatique et équipements IT',
      'Audio Repair': 'Réparation audio',
      'Electronics Repair': 'Réparation électronique',
      'Solar Maintenance & Repair': 'Maintenance et réparation solaire',
      'Electrical Materials': 'Matériel électrique',
      'Plumbing Materials': 'Matériel de plomberie',
      'Refrigeration Equipment': 'Équipement de réfrigération',
      'Air Conditioning Equipment': 'Équipement de climatisation',
      'Phone Parts': 'Pièces de téléphone',
      'Carpentry Materials': 'Matériaux de menuiserie',
      'Paint': 'Peinture',
      'Welding Equipment': 'Équipement de soudage',
      'Masonry Materials': 'Matériaux de maçonnerie',
      'Tiles': 'Carrelage',
      'Windows & Doors': 'Fenêtres et portes',
      'Auto Parts': 'Pièces automobiles',
      'Home Appliances': 'Appareils électroménagers',
      'Computers': 'Ordinateurs',
      'IT Equipment': 'Équipement informatique',
      'Audio Equipment': 'Équipement audio',
      'Electronic Components': 'Composants électroniques',
      'Solar Equipment': 'Équipement solaire',
      'Tools': 'Outils',
      'Safety Equipment': 'Équipement de sécurité',
      'Other': 'Autre',
      'No products found.': 'Aucun produit trouvé.',
      'Filter products': 'Filtrer les produits',
      'All categories': 'Toutes les catégories',
      'In stock only': 'En stock uniquement',
      'Minimum supplier rating': 'Note minimale du fournisseur',
      'Any rating': 'Toutes les notes',
      'Price range': 'Fourchette de prix',
      'Clear filters': 'Effacer les filtres',
      'Apply': 'Appliquer',
      'Filters': 'Filtres',
      'Edit product': 'Modifier le produit',
      'Save changes': 'Enregistrer les modifications',
      'Product updated.': 'Produit mis à jour.',
      'Listing visible in shop': 'Annonce visible dans la boutique',
      'Listing hidden': 'Annonce masquée',
      'Stock quantity': 'Quantité en stock',
      'A product can have no more than five photos.':
          'Un produit ne peut pas avoir plus de cinq photos.',
      'Choose images smaller than 5 MB each.':
          'Choisissez des images de moins de 5 Mo chacune.',
      'Add more product photos': 'Ajouter des photos du produit',
      'Description': 'Description',
      'No description provided.': 'Aucune description fournie.',
      'Report this product': 'Signaler ce produit',
      'Tell us what is wrong': 'Décrivez le problème',
      'Submit report': 'Envoyer le signalement',
      'Thank you. The product was reported.':
          'Merci. Le produit a été signalé.',
      'You have already reported this product.':
          'Vous avez déjà signalé ce produit.',
      'Notifications': 'Notifications',
      'No notifications yet.': 'Aucune notification pour le moment.',
      'Admin tools': 'Outils d’administration',
      'Products': 'Produits',
      'Reports': 'Signalements',
      'Accounts': 'Comptes',
      'Search accounts': 'Rechercher des comptes',
      'No accounts found.': 'Aucun compte trouvé.',
      'No reports found.': 'Aucun signalement trouvé.',
      'Product listings': 'Annonces de produits',
      'Open reports': 'Signalements ouverts',
      'Suspended accounts': 'Comptes suspendus',
      'Management': 'Gestion',
      'Moderate product listings': 'Modérer les annonces de produits',
      'Hide or restore marketplace listings.':
          'Masquer ou rétablir les annonces de la boutique.',
      'Review product reports': 'Examiner les signalements de produits',
      'Investigate customer reports.': 'Examiner les signalements des clients.',
      'Manage accounts': 'Gérer les comptes',
      'Search, suspend, or restore user accounts.':
          'Rechercher, suspendre ou rétablir des comptes.',
      'Listing hidden.': 'Annonce masquée.',
      'Listing restored.': 'Annonce rétablie.',
      'Report dismissed.': 'Signalement rejeté.',
      'Report reviewed.': 'Signalement examiné.',
      'Mark reviewed': 'Marquer comme examiné',
      'Dismiss': 'Rejeter',
      'Hide': 'Masquer',
      'Restore': 'Rétablir',
      'Active': 'Actif',
      'Suspended': 'Suspendu',
      'Suspend account': 'Suspendre le compte',
      'Restore account': 'Rétablir le compte',
      'Account suspended.': 'Compte suspendu.',
      'Account restored.': 'Compte rétabli.',
      'Stock': 'Stock',
      'Reported by': 'Signalé par',
      'Enter a product name, a valid price, and a stock quantity of zero or more.':
          'Entrez un nom de produit, un prix valide et un stock égal ou supérieur à zéro.',
      'Use JPEG, PNG, or WebP product photos.':
          'Utilisez des photos de produit au format JPEG, PNG ou WebP.',
      'An active supplier subscription is required.':
          'Un abonnement fournisseur actif est requis.',
      'You can only edit your own products.':
          'Vous ne pouvez modifier que vos propres produits.',
      'My Orders': 'Mes commandes',
      'Sold by': 'Vendu par',
      'Your orders will appear here after checkout.':
          'Vos commandes apparaîtront ici après le paiement.',
      'General': 'Général',
      'My Requests': 'Mes demandes',
      'Orders received': 'Commandes reçues',
      'No orders yet.': 'Aucune commande pour le moment.',
      'Confirmed': 'Confirmée',
      'Shipped': 'Expédiée',
      'Delivered': 'Livrée',
      'Confirm': 'Confirmer',
      'Mark as shipped': 'Marquer comme expédiée',
      'Mark as delivered': 'Marquer comme livrée',
      'Decline this item?': 'Refuser cet article ?',
      'Item updated.': 'Article mis à jour.',
      'Could not update the item.': "Impossible de mettre à jour l'article.",
      'Could not load orders.': 'Impossible de charger les commandes.',
      'Payment': 'Paiement',
      'Unpaid': 'Non payé',
      'Paid': 'Payé',
      'Refunded': 'Remboursé',
      'No requests yet.': 'Aucune demande pour le moment.',
      'Delete this product?': 'Supprimer ce produit ?',
      'Product deleted.': 'Produit supprimé.',
      'Could not delete the product.': 'Impossible de supprimer le produit.',
      'Product posted.': 'Produit publié.',
      'Could not post the product. Please try again.':
          "Impossible de publier le produit. Veuillez réessayer.",
      'Please choose a category.': 'Veuillez choisir une catégorie.',
      'Add product photo': 'Ajouter une photo du produit',
      'Change product photo': 'Changer la photo du produit',
      'Remove photo': 'Supprimer la photo',
      'Choose an image smaller than 5 MB.':
          'Choisissez une image de moins de 5 Mo.',
      'Could not select that image. Please try again.':
          'Impossible de sélectionner cette image. Veuillez réessayer.',
      'Product name': 'Nom du produit',
      'Price (FCFA)': 'Prix (FCFA)',
      'Category': 'Catégorie',
      'Description (optional)': 'Description (facultatif)',
      'Post product': 'Publier un produit',
      'Cancel': 'Annuler',
      'POST': 'PUBLIER',
      'Out of stock': 'Rupture de stock',
      'Your product': 'Votre produit',
      'Showing demo products. Real products appear once suppliers post them.':
          'Produits de démonstration affichés. Les vrais produits apparaîtront dès que les fournisseurs en publieront.',
      'Pending': 'En attente',
      'Accepted': 'Acceptée',
      'Declined': 'Refusée',
      'Completed': 'Terminée',
      'Cancelled': 'Annulée',
      'Accept': 'Accepter',
      'Decline': 'Refuser',
      'Mark as completed': 'Marquer comme terminée',
      'Cancel request': 'Annuler la demande',
      'Decline this request?': 'Refuser cette demande ?',
      'Cancel this request?': 'Annuler cette demande ?',
      'Request updated.': 'Demande mise à jour.',
      'Could not update the request.':
          'Impossible de mettre à jour la demande.',
      'Could not load your requests.': 'Impossible de charger vos demandes.',
      'Retry': 'Réessayer',
      'Yes': 'Oui',
      'No': 'Non',
      'New': 'Nouveau',
      'Showing demo technicians. Real technicians appear here once they sign up.':
          'Techniciens de démonstration affichés. Les vrais techniciens apparaîtront ici après leur inscription.',
      'This is a demo profile. Requests can only be sent to real technicians.':
          'Ceci est un profil de démonstration. Les demandes ne peuvent être envoyées qu’à de vrais techniciens.',
      'Could not send your request. Please try again.':
          "Impossible d'envoyer votre demande. Veuillez réessayer.",
      'Removed from cart': 'Retiré du panier',
      'UNDO': 'ANNULER',
      'Increase': 'Augmenter',
      'Decrease': 'Diminuer',
      'Remove': 'Retirer',
      'Could not place your order. Please try again.':
          "Impossible de passer votre commande. Veuillez réessayer.",
      'Reset password': 'Réinitialiser le mot de passe',
      'Enter your email and we will send you a code.':
          'Entrez votre e-mail et nous vous enverrons un code.',
      'Use the newest code sent to your inbox. Check spam if it is missing.':
          'Utilisez le code le plus récent reçu par e-mail. Vérifiez les courriers indésirables si nécessaire.',
      'SEND CODE': 'ENVOYER LE CODE',
      'Resend code': 'Renvoyer le code',
      'Use a different email': 'Utiliser une autre adresse e-mail',
      'Code from your email': 'Code reçu par e-mail',
      'Enter the 6 to 8 digit code from the latest email.':
          'Entrez le code de 6 à 8 chiffres du dernier e-mail reçu.',
      'Show password': 'Afficher le mot de passe',
      'Hide password': 'Masquer le mot de passe',
      'New password': 'Nouveau mot de passe',
      'RESET PASSWORD': 'RÉINITIALISER',
      'Please enter the code from your email.':
          'Veuillez entrer le code reçu par e-mail.',
      'If an account exists for this email, a code has been sent.':
          'Si un compte existe pour cet e-mail, un code a été envoyé.',
      'The code is invalid or has expired.':
          'Le code est invalide ou a expiré.',
      'Password changed. Please log in.':
          'Mot de passe modifié. Veuillez vous connecter.',
      'Password must be at least 6 characters.':
          'Le mot de passe doit contenir au moins 6 caractères.',
      'Name': 'Nom',
      'Please enter your email and password.':
          'Veuillez entrer votre e-mail et votre mot de passe.',
      'Incorrect email or password.': 'E-mail ou mot de passe incorrect.',
      'Email or phone number': 'E-mail ou numéro de téléphone',
      'Please enter your email or phone number and password.':
          'Veuillez entrer votre e-mail ou numéro de téléphone et votre mot de passe.',
      'Incorrect email or phone number, or password.':
          'E-mail, numéro de téléphone ou mot de passe incorrect.',
      'Phone sign-in is not configured.':
          'La connexion par téléphone n’est pas configurée.',
      'Please confirm your email first. Check your inbox.':
          'Veuillez d’abord confirmer votre e-mail. Vérifiez votre boîte de réception.',
      'An account with this email already exists.':
          'Un compte avec cet e-mail existe déjà.',
      'An account with this email or phone number already exists.':
          'Un compte avec cet e-mail ou ce numéro existe déjà.',

      'Wait a minute before requesting another code.':
          'Attendez une minute avant de demander un autre code.',
      'Could not complete signup. Please try again.':
          'Impossible de terminer l’inscription. Veuillez réessayer.',
      'Signup has expired. Please start again.':
          'L’inscription a expiré. Veuillez recommencer.',
      'Email verification is not enabled. Please contact support.':
          'La vérification par e-mail n’est pas activée. Contactez le support.',
      'Password must be at least 8 characters.':
          'Le mot de passe doit comporter au moins 8 caractères.',
      'Password is too weak. Use at least 6 characters.':
          'Mot de passe trop faible. Utilisez au moins 6 caractères.',
      'Too many attempts. Please wait a moment and try again.':
          'Trop de tentatives. Veuillez patienter un instant et réessayer.',
      'No internet connection. Please check your network.':
          'Pas de connexion internet. Vérifiez votre réseau.',
      'Something went wrong. Please try again.':
          'Une erreur est survenue. Veuillez réessayer.',
      'Signup failed. Please try again.':
          "L'inscription a échoué. Veuillez réessayer.",
      'Account created! Please confirm your email, then log in.':
          'Compte créé ! Veuillez confirmer votre e-mail, puis vous connecter.',
      'SAVE': 'ENREGISTRER',
      'No activity yet.': 'Aucune activité pour le moment.',
      'New password (optional)': 'Nouveau mot de passe (facultatif)',
      'Profile updated successfully.': 'Profil mis à jour avec succès.',
      'Could not save your changes.':
          "Impossible d'enregistrer vos modifications.",
      'Password must be at least 6 characters. ':
          'Le mot de passe doit contenir au moins 6 caractères.',
      'Profile saved, but the password could not be changed.':
          "Profil enregistré, mais le mot de passe n'a pas pu être modifié.",
      'Electricity/Solar': 'Électricité/Solaire',
      'Plumbing/Masonry': 'Plomberie/Maçonnerie',
      'Phone Repairs/Electronics': 'Réparation de téléphones/Électronique',
    };
    final Map<String, String> additionalFrench = {
      'Page unavailable': 'Page indisponible',
      'The requested page could not be found.':
          'La page demandée est introuvable.',
      'Go to start': 'Retour à l’accueil',
      'FixMate could not start': 'FixMate n’a pas pu démarrer',
      'Missing dart defines:': 'Définitions Dart manquantes :',
      'FixMate API Test': 'Test de l’API FixMate',
      'Not tested yet': 'Pas encore testé',
      'Connecting to FixMate API...': 'Connexion à l’API FixMate…',
      'Connection successful!': 'Connexion réussie !',
      'Response': 'Réponse',
      'Connection failed:': 'Échec de la connexion :',
      'Connection failed. Please check your setup and try again.':
          'Échec de la connexion. Vérifiez votre configuration et réessayez.',
      'Testing...': 'Test en cours…',
      'Test API Connection': 'Tester la connexion à l’API',
      'Request changes': 'Demander des modifications',
      'Explain what needs correction': 'Expliquez les corrections nécessaires',
      'Name each document and describe the correction needed.':
          'Nommez chaque document et décrivez la correction nécessaire.',
      'Send request': 'Envoyer la demande',
      'Business document reviews': 'Vérification des documents professionnels',
      'No business documents need review.':
          'Aucun document professionnel à vérifier.',
      'Identity and criminal-record documents are private. Review them only for verification and do not share or download them unnecessarily.':
          'Les pièces d’identité et extraits de casier judiciaire sont privés. Consultez-les uniquement pour la vérification et ne les partagez pas ni ne les téléchargez sans nécessité.',
      'Recent verification audit': 'Historique récent des vérifications',
      'No verification audit events yet.':
          'Aucun événement de vérification pour le moment.',
      'Business account': 'Compte professionnel',
      'Status': 'Statut',
      'submitted': 'soumis',
      'approved': 'approuvé',
      'rejected': 'rejeté',
      'Submitted': 'Soumis le',
      'Tax identification number: {number}':
          'Numéro d’identification fiscale : {number}',
      'Previous note: {note}': 'Note précédente : {note}',
      'Waiting for the provider to resubmit corrected documents. Review actions are disabled until then.':
          'En attente de nouveaux documents corrigés par le prestataire. Les actions de vérification sont désactivées jusque-là.',
      'Open secure document': 'Ouvrir le document sécurisé',
      'Approve documents': 'Approuver les documents',
      'Business documents approved.': 'Documents professionnels approuvés.',
      'Could not open this private document.':
          'Impossible d’ouvrir ce document privé.',
      'Could not open this private document:':
          'Impossible d’ouvrir ce document privé :',
      'Could not select the file.': 'Impossible de sélectionner le fichier.',
      'Certificate of registration': 'Certificat d’immatriculation',
      'Business location plan': 'Plan de localisation de l’entreprise',
      'Certificate or license: {service}': 'Certificat ou licence : {service}',
      'Criminal record document': 'Extrait de casier judiciaire',
      'Government ID card (front)': 'Pièce d’identité (recto)',
      'Government ID card (back)': 'Pièce d’identité (verso)',
      'Photo of you holding your government ID':
          'Photo de vous tenant votre pièce d’identité',
      'Photo holding government ID': 'Photo tenant une pièce d’identité',
      'Location plan': 'Plan de localisation',
      'Tax identification document': 'Document d’identification fiscale',
      'Could not determine the selected file size.':
          'Impossible de déterminer la taille du fichier sélectionné.',
      'Each verification file must be 15 MB or smaller.':
          'Chaque fichier de vérification doit faire 15 Mo ou moins.',
      'Could not select the file:': 'Impossible de sélectionner le fichier :',
      'Your registered services could not be loaded. Please contact support.':
          'Impossible de charger vos services enregistrés. Contactez le support.',
      'Enter your company tax identification number.':
          'Saisissez le numéro d’identification fiscale de votre entreprise.',
      'Please provide every required document.':
          'Veuillez fournir tous les documents requis.',
      'Documents submitted. Admin review may take up to 24 hours.':
          'Documents envoyés. La vérification administrative peut prendre jusqu’à 24 heures.',
      'Documents submitted. Your blue verified badge appears after approval and an active subscription.':
          'Documents envoyés. Le badge bleu de vérification apparaîtra après approbation et activation de votre abonnement.',
      'Company verification': 'Vérification de l’entreprise',
      'Get verified': 'Faire vérifier mon compte',
      'Could not load your verification status.':
          'Impossible de charger votre statut de vérification.',
      'Skip for now': 'Ignorer pour le moment',
      'Documents under review': 'Documents en cours de vérification',
      'Your documents were submitted. Please allow up to 24 hours for admin review. You can use the app after your company is approved.':
          'Vos documents ont été envoyés. La vérification administrative peut prendre jusqu’à 24 heures. Vous pourrez utiliser l’application après l’approbation de votre entreprise.',
      'Your documents are being reviewed. You can use the app, but the verified badge appears only after approval and an active subscription.':
          'Vos documents sont en cours de vérification. Vous pouvez utiliser l’application, mais le badge apparaîtra après approbation et activation de l’abonnement.',
      'Check review status': 'Vérifier le statut',
      'Documents approved': 'Documents approuvés',
      'Your business is verified.': 'Votre entreprise est vérifiée.',
      'Your documents are approved. Subscribe to display your verified blue badge.':
          'Vos documents sont approuvés. Abonnez-vous pour afficher votre badge bleu de vérification.',
      'Continue into FixMate': 'Continuer vers FixMate',
      'Submit your company documents to access supplier features. Admin review takes up to 24 hours.':
          'Envoyez les documents de votre entreprise pour accéder aux fonctions fournisseur. La vérification prend jusqu’à 24 heures.',
      'Documents are optional for now. Submit every item below for admin review and a verified badge when your subscription is active.':
          'Les documents sont facultatifs pour le moment. Envoyez tous les éléments ci-dessous pour vérification et obtenir un badge lorsque votre abonnement sera actif.',
      'After you tap Submit, each completed upload is saved privately. If interrupted, retry the submission; completed files will remain saved.':
          'Après avoir appuyé sur Envoyer, chaque fichier téléversé est enregistré de manière privée. En cas d’interruption, recommencez l’envoi ; les fichiers déjà enregistrés seront conservés.',
      'Please correct and resubmit: {note}':
          'Veuillez corriger et renvoyer : {note}',
      'No registered services were found. Please sign out and contact support before submitting documents.':
          'Aucun service enregistré n’a été trouvé. Déconnectez-vous et contactez le support avant d’envoyer vos documents.',
      'Company tax identification number':
          'Numéro d’identification fiscale de l’entreprise',
      'Uploading securely…': 'Téléversement sécurisé…',
      'Submit for review': 'Envoyer pour vérification',
      'Upload failed. Tap Submit to retry.':
          'Échec du téléversement. Appuyez sur Envoyer pour réessayer.',
      'Saved privately': 'Enregistré de manière privée',
      'Required': 'Obligatoire',
      'Remove selected file': 'Retirer le fichier sélectionné',
      'Choose document': 'Choisir un document',
      'Replace selected document': 'Remplacer le document sélectionné',
      'Verification history': 'Historique de vérification',
      'Subscription Plans': 'Formules d’abonnement',
      'Choose your plan': 'Choisissez votre formule',
      'Supplier Account Pricing (USD)': 'Tarifs fournisseur (USD)',
      'Technician Account Pricing (USD)': 'Tarifs technicien (USD)',
      'Could not check your subscription status.':
          'Impossible de vérifier votre abonnement.',
      'Subscription active until {date}.': 'Abonnement actif jusqu’au {date}.',
      'Your subscription expired on {date}. Renew to restore access and listing eligibility.':
          'Votre abonnement a expiré le {date}. Renouvelez-le pour rétablir l’accès et l’éligibilité de vos annonces.',
      'An active subscription is required to publish products or manage service work.':
          'Un abonnement actif est nécessaire pour publier des produits ou gérer des interventions.',
      'Could not create subscription reminders.':
          'Impossible de créer les rappels d’abonnement.',
      'Monthly Plan': 'Formule mensuelle',
      'Yearly Plan': 'Formule annuelle',
      '/month': '/mois',
      '/year': '/an',
      'Save 17%': 'Économisez 17 %',
      'Complete payment in the secure checkout, then check its status here.':
          'Effectuez le paiement dans la page sécurisée, puis vérifiez son statut ici.',
      'Could not open the secure Fapshi checkout.':
          'Impossible d’ouvrir la page de paiement sécurisée Fapshi.',
      'Please wait a few seconds before checking again.':
          'Veuillez patienter quelques secondes avant de vérifier à nouveau.',
      'Payment confirmed. Your subscription is active.':
          'Paiement confirmé. Votre abonnement est actif.',
      'Payment failed. You can start a new payment.':
          'Échec du paiement. Vous pouvez en démarrer un nouveau.',
      'This payment link expired. Start a new payment to subscribe.':
          'Ce lien de paiement a expiré. Démarrez un nouveau paiement pour vous abonner.',
      'Payment is still pending. Complete checkout, then check again.':
          'Le paiement est toujours en attente. Terminez le paiement puis vérifiez à nouveau.',
      'Open checkout': 'Ouvrir la page de paiement',
      'Check payment status': 'Vérifier le statut du paiement',
      'Proceed to secure payment': 'Passer au paiement sécurisé',
      'Rate supplier': 'Évaluer le fournisseur',
      'Rate technician': 'Évaluer le technicien',
      'Rating submitted': 'Évaluation envoyée',
      'Could not submit your rating. Please try again.':
          'Impossible d’envoyer votre évaluation. Veuillez réessayer.',
      'Rate {provider}': 'Évaluer {provider}',
      '{count} stars': '{count} étoiles',
      'Comment (optional)': 'Commentaire (facultatif)',
      'Submit rating': 'Envoyer l’évaluation',
      'View subscription plans': 'Voir les formules d’abonnement',
      'An active subscription is required to manage orders.':
          'Un abonnement actif est nécessaire pour gérer les commandes.',
      'I understand how my verification documents are handled.':
          'Je comprends comment mes documents de vérification sont traités.',
      'Only authorized FixMate admins can review identity, criminal-record, registration, and tax documents. They are private, used only for verification, and are not shown on your public profile.':
          'Seuls les administrateurs autorisés de FixMate peuvent consulter les pièces d’identité, extraits de casier judiciaire, documents d’immatriculation et documents fiscaux. Ils restent privés, servent uniquement à la vérification et ne figurent pas sur votre profil public.',
      'Posted {name} for sale': 'Annonce publiée : {name}',
      'Requested {service}': 'Demande envoyée : {service}',
      'Completed product order payment': 'Paiement de la commande terminé',
      'Purchased {count} product(s)': '{count} produit(s) acheté(s)',
      'Added {product} from {supplier} to cart':
          '{product} de {supplier} ajouté au panier',
      'New purchase: {quantity} × {product} from {supplier}':
          'Nouvel achat : {quantity} × {product} chez {supplier}',
      'Updated profile information': 'Informations du profil mises à jour',
      'Changed password': 'Mot de passe modifié',
      'Updated profile picture': 'Photo de profil mise à jour',
      'New paid order': 'Nouvelle commande payée',
      'A customer paid for: {products}': 'Un client a payé : {products}',
      'Order status updated': 'Statut de la commande mis à jour',
      '{product} is now {status}.': '{product} est maintenant : {status}.',
      'Verification documents approved': 'Documents de vérification approuvés',
      'Verification changes requested':
          'Modifications de vérification demandées',
      'Your business documents were approved. An active subscription is required to display your verified badge.':
          'Vos documents professionnels ont été approuvés. Un abonnement actif est nécessaire pour afficher votre badge de vérification.',
      'Please update and resubmit your documents. Admin note: {note}':
          'Veuillez mettre à jour et renvoyer vos documents. Note de l’administration : {note}',
      'Subscription expired': 'Abonnement expiré',
      'Subscription expires soon': 'Votre abonnement expire bientôt',
      'Subscription renewal reminder': 'Rappel de renouvellement',
      'Your technician subscription has expired. Renew your plan to restore access and listing eligibility.':
          'Votre abonnement technicien a expiré. Renouvelez-le pour rétablir l’accès et l’éligibilité de vos annonces.',
      'Your supplier subscription has expired. Renew your plan to restore access and listing eligibility.':
          'Votre abonnement fournisseur a expiré. Renouvelez-le pour rétablir l’accès et l’éligibilité de vos annonces.',
      'Your technician subscription expires within 24 hours. Renew to avoid losing access or listing eligibility.':
          'Votre abonnement technicien expire dans les 24 heures. Renouvelez-le pour conserver l’accès et l’éligibilité de vos annonces.',
      'Your supplier subscription expires within 24 hours. Renew to avoid losing access or listing eligibility.':
          'Votre abonnement fournisseur expire dans les 24 heures. Renouvelez-le pour conserver l’accès et l’éligibilité de vos annonces.',
      'Your technician subscription expires within 7 days. Renew to avoid losing access or listing eligibility.':
          'Votre abonnement technicien expire dans les 7 jours. Renouvelez-le pour conserver l’accès et l’éligibilité de vos annonces.',
      'Your supplier subscription expires within 7 days. Renew to avoid losing access or listing eligibility.':
          'Votre abonnement fournisseur expire dans les 7 jours. Renouvelez-le pour conserver l’accès et l’éligibilité de vos annonces.',
      'New service request': 'Nouvelle demande d’intervention',
      'A customer sent you a service request.':
          'Un client vous a envoyé une demande d’intervention.',
      'Request accepted': 'Demande acceptée',
      'The technician accepted your request.':
          'Le technicien a accepté votre demande.',
      'Request declined': 'Demande refusée',
      'The technician cannot take this request.':
          'Le technicien ne peut pas prendre cette demande.',
      'Service scheduled': 'Intervention planifiée',
      'Your appointment has been scheduled.':
          'Votre rendez-vous a été planifié.',
      'Service started': 'Intervention commencée',
      'Your technician has started the service.':
          'Le technicien a commencé l’intervention.',
      'Service completed': 'Intervention terminée',
      'Your service request is complete.':
          'Votre demande d’intervention est terminée.',
      'Job completed': 'Travail terminé',
      'The service request has been marked complete.':
          'La demande d’intervention a été marquée comme terminée.',
      'Request cancelled': 'Demande annulée',
      'A service request was cancelled.':
          'Une demande d’intervention a été annulée.',
      'Quote and time proposed': 'Devis et créneau proposés',
      'Review the technician quote and proposed appointment.':
          'Consultez le devis du technicien et le rendez-vous proposé.',
      'Quote accepted': 'Devis accepté',
      'The customer accepted your quote.': 'Le client a accepté votre devis.',
      'Quote declined': 'Devis refusé',
      'The customer declined your quote.': 'Le client a refusé votre devis.',
      'Search services': 'Rechercher des services',
      'No services match your search.':
          'Aucun service ne correspond à votre recherche.',
      'Select every service for which you work.':
          'Sélectionnez tous les services que vous proposez.',
      'Search product categories': 'Rechercher des catégories de produits',
      'No categories match your search.':
          'Aucune catégorie ne correspond à votre recherche.',
      'Select all the types of products you supply.':
          'Sélectionnez tous les types de produits que vous fournissez.',
      'CREATE CUSTOMER ACCOUNT': 'CRÉER UN COMPTE CLIENT',
      'CREATE TECHNICIAN ACCOUNT': 'CRÉER UN COMPTE TECHNICIEN',
      'CREATE SUPPLIER ACCOUNT': 'CRÉER UN COMPTE FOURNISSEUR',
      'Enter a valid Cameroon phone number.':
          'Saisissez un numéro de téléphone camerounais valide.',
      'Enter a valid additional phone number.':
          'Saisissez un numéro de téléphone supplémentaire valide.',
      'Add at least one uppercase letter.':
          'Ajoutez au moins une lettre majuscule.',
      'Add at least one lowercase letter.':
          'Ajoutez au moins une lettre minuscule.',
      'Add at least one number.': 'Ajoutez au moins un chiffre.',
      'Could not update notification status. Please try again.':
          'Impossible de mettre à jour la notification. Veuillez réessayer.',
      'The checkout service returned an invalid response.':
          'Le service de paiement a renvoyé une réponse invalide.',
      'The checkout service returned an invalid payment link.':
          'Le service de paiement a renvoyé un lien invalide.',
      'The payment service returned an invalid status.':
          'Le service de paiement a renvoyé un statut invalide.',
      'The checkout service returned an invalid recovery response.':
          'Le service de paiement a renvoyé une réponse de récupération invalide.',
      'The payment service is not configured.':
          'Le service de paiement n’est pas configuré.',
      'Payment request failed. Please try again.':
          'La demande de paiement a échoué. Veuillez réessayer.',
      'The payment service is unavailable. Please check your connection and try again.':
          'Le service de paiement est indisponible. Vérifiez votre connexion et réessayez.',
      'paid': 'payé',
      'unpaid': 'non payé',
      'refunded': 'remboursé',
      'pending': 'en attente',
      'confirmed': 'confirmé',
      'shipped': 'expédié',
      'delivered': 'livré',
      'cancelled': 'annulé',
      'in progress': 'en cours',
      'A cart item is unavailable for online checkout. Remove it and add a listed product.':
          'Un article du panier n’est pas disponible pour le paiement en ligne. Retirez-le et ajoutez un produit en vente.',
      'A separate certificate or license is required for every selected service.':
          'Un certificat ou une licence distincte est requis pour chaque service sélectionné.',
      'Added to cart.': 'Ajouté au panier.',
      'Admin changes are checked against your Supabase Admin profile.':
          'Les autorisations d’administration sont vérifiées avec votre profil Admin Supabase.',
      'Awaiting customer payment.': 'En attente du paiement du client.',
      'Back': 'Retour',
      'Back to edit signup details':
          'Retour à la modification des informations',
      'Changes requested': 'Modifications demandées',
      'Choose the product categories you supply.':
          'Choisissez les catégories de produits que vous fournissez.',
      'Choose your services and location':
          'Choisissez vos services et votre emplacement',
      'Company': 'Entreprise',
      'Company documents are required after signup and admin review may take up to 24 hours.':
          'Les documents de l’entreprise sont requis après l’inscription. La vérification administrative peut prendre jusqu’à 24 heures.',
      'Could not open the Fapshi payment page.':
          'Impossible d’ouvrir la page de paiement Fapshi.',
      'Could not open the payment page. Tap CHECKOUT to check payment status or try opening the link again.':
          'Impossible d’ouvrir la page de paiement. Appuyez sur PASSER AU PAIEMENT pour vérifier le statut ou réessayez d’ouvrir le lien.',
      'Could not start checkout. Please try again.':
          'Impossible de démarrer le paiement. Veuillez réessayer.',
      'Customers will find you by skill and town.':
          'Les clients vous trouveront selon vos compétences et votre ville.',
      'Documents submitted': 'Documents envoyés',
      'In stock': 'En stock',
      'Payment failed. No payment was confirmed.':
          'Le paiement a échoué. Aucun paiement n’a été confirmé.',
      'Payment is still pending.': 'Le paiement est toujours en attente.',
      'Phone': 'Téléphone',
      'Products and business location':
          'Produits et emplacement de l’entreprise',
      'REOPEN PAYMENT PAGE': 'RÉOUVRIR LA PAGE DE PAIEMENT',
      'RESUME CHECKOUT': 'REPRENDRE LE PAIEMENT',
      'Review business documents': 'Vérifier les documents professionnels',
      'Review technician and supplier verification applications.':
          'Vérifier les demandes de vérification des techniciens et fournisseurs.',
      'Review your details': 'Vérifiez vos informations',
      'Secure your account': 'Sécurisez votre compte',
      'Sign out': 'Se déconnecter',
      'Step {step} of {count}: {title}': 'Étape {step} sur {count} : {title}',
      'We could not check your company approval. Access stays limited until verification status can be confirmed.':
          'Impossible de vérifier l’approbation de votre entreprise. L’accès restera limité jusqu’à confirmation du statut.',
      'Where can customers find you?':
          'Où les clients peuvent-ils vous trouver ?',
      'Your location helps us show nearby services.':
          'Votre emplacement nous aide à afficher les services à proximité.',
      'Your pending checkout was restored.':
          'Votre paiement en attente a été restauré.',
      'You have a checkout in progress. Restore it to check payment or reopen the payment page.':
          'Un paiement est en cours. Restaurez-le pour vérifier le paiement ou rouvrir la page de paiement.',
    };
    String result = language == 'Français'
        ? (french[key] ?? additionalFrench[key] ?? key)
        : key;
    params?.forEach((name, value) {
      result = result.replaceAll('{$name}', value);
    });
    return result;
  }

  String trError(String message) {
    final translated = tr(message);
    if (isFrench && translated == message) {
      return tr('Something went wrong. Please try again.');
    }
    return translated;
  }

  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    themeMode = (prefs.getBool('darkMode') ?? false)
        ? ThemeMode.dark
        : ThemeMode.light;
    language = prefs.getString('language') ?? 'English';
    notifyListeners();
  }

  Future<void> toggleTheme() async {
    themeMode = themeMode == ThemeMode.light ? ThemeMode.dark : ThemeMode.light;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('darkMode', themeMode == ThemeMode.dark);
    notifyListeners();
  }

  Future<void> toggleLanguage() async {
    language = language == 'English' ? 'Français' : 'English';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('language', language);
    notifyListeners();
  }

  void login(String role) {
    userRole = role;
    loggedIn = true;
    profileName = role == 'Supplier'
        ? 'FixMate Supplies'
        : role == 'Technician'
        ? 'Jean Michel Mbarga'
        : role == 'Admin'
        ? 'FixMate Admin'
        : 'FixMate User';
    SharedPreferences.getInstance().then((prefs) async {
      await prefs.setString('userRole', userRole);
      await prefs.setString('loginIdentifier', loginIdentifier);
    });
    notifyListeners();
  }

  void logout() {
    userRole = '';
    loggedIn = false;
    loginIdentifier = '';
    cart.clear();
    SharedPreferences.getInstance().then((prefs) async {
      await prefs.remove('userRole');
      await prefs.remove('loginIdentifier');
    });
    notifyListeners();
  }

  int get cartCount => cart.count;
  double get cartTotal => cart.total;

  void completePurchase() {
    if (cartItems.isEmpty) return;
    for (final item in cartItems) {
      supplierNotifications.add(
        'New purchase: ${item.quantity} × ${item.name} from ${item.supplierName}',
      );
    }
    activities.add('Purchased ${cartItems.length} product(s)');
    cart.clear();
    notifyListeners();
  }

  Future<bool> updateProfile({
    required String name,
    required String phone,
    required String location,
  }) async {
    try {
      final user = supabase.auth.currentUser;
      if (user == null) return false;

      await supabase
          .from('profiles')
          .update({'full_name': name, 'phone': phone, 'location': location})
          .eq('id', user.id);

      profileName = name;
      profilePhone = phone;
      profileLocation = location;
      activities.add('Updated profile information');
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Update profile error: $e');
      return false;
    }
  }

  Future<bool> changePassword(String newPassword) async {
    try {
      await supabase.auth.updateUser(UserAttributes(password: newPassword));
      activities.add('Changed password');
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Change password error: $e');
      return false;
    }
  }

  void updateProfileImage(Uint8List bytes) {
    profileImageBytes = bytes;
    activities.add('Updated profile picture');
    notifyListeners();
  }

  void recordActivity(String activity) {
    activities.add(activity);
    AppTelemetry.logEvent('app_activity', {'activity': activity});
    notifyListeners();
  }

  void addToCart(Product product) {
    cart.add(
      productId: product.id,
      name: product.name,
      price: product.price,
      supplierName: product.supplierName,
    );
    activities.add(
      'Added ${product.name} from ${product.supplierName} to cart',
    );
    notifyListeners();
  }

  void removeFromCart(String key) {
    cart.remove(key);
    notifyListeners();
  }

  void increaseQuantity(String key) {
    cart.increase(key);
    notifyListeners();
  }

  void decreaseQuantity(String key) {
    cart.decrease(key);
    notifyListeners();
  }

  void restoreCartItem(CartItem item, int index) {
    cart.restore(item, index);
    notifyListeners();
  }
}

class VerificationDocumentFile {
  final String documentKey;
  final String documentType;
  final String? serviceName;
  final String fileName;
  final Uint8List bytes;

  const VerificationDocumentFile({
    required this.documentKey,
    required this.documentType,
    this.serviceName,
    required this.fileName,
    required this.bytes,
  });
}

enum VerificationUploadState { uploading, uploaded, failed }

class Product {
  final String? id;
  final String? supplierId;
  final String name;
  final double price;
  final String supplierName;
  final bool supplierCertified;
  final String category;
  final String description;
  final bool inStock;
  final int stockQuantity;
  final String? imageUrl;
  final List<String> imageUrls;
  final bool isListed;
  final IconData icon;
  final double supplierRating;
  final int supplierRatingCount;

  Product({
    this.id,
    this.supplierId,
    required this.name,
    required this.price,
    this.supplierName = 'FixMate Supplies',
    this.supplierCertified = false,
    this.category = '',
    this.description = '',
    this.inStock = true,
    this.stockQuantity = 0,
    this.imageUrl,
    this.imageUrls = const [],
    this.isListed = true,
    this.icon = Icons.build,
    this.supplierRating = 0,
    this.supplierRatingCount = 0,
  });
}

class AppNotification {
  final String id;
  final String title;
  final String body;
  final String type;
  final String? entityId;
  final DateTime createdAt;
  bool isRead;

  AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    required this.entityId,
    required this.createdAt,
    required this.isRead,
  });

  factory AppNotification.fromRow(Map<String, dynamic> row) {
    return AppNotification(
      id: row['id'] as String,
      title: row['title'] as String,
      body: row['body'] as String,
      type: row['notification_type'] as String,
      entityId: row['entity_id'] as String?,
      createdAt:
          DateTime.tryParse('${row['created_at']}')?.toLocal() ??
          DateTime.now(),
      isRead: row['read_at'] != null,
    );
  }
}

class BusinessVerificationHistoryEntry {
  final String id;
  final String eventType;
  final String? note;
  final DateTime createdAt;

  const BusinessVerificationHistoryEntry({
    required this.id,
    required this.eventType,
    required this.note,
    required this.createdAt,
  });

  factory BusinessVerificationHistoryEntry.fromRow(Map<String, dynamic> row) =>
      BusinessVerificationHistoryEntry(
        id: row['id'] as String,
        eventType: row['event_type'] as String,
        note: row['note'] as String?,
        createdAt:
            DateTime.tryParse('${row['created_at']}')?.toLocal() ??
            DateTime.now(),
      );
}

const List<String> productCategories = [
  'Electrical Materials',
  'Plumbing Materials',
  'Refrigeration Equipment',
  'Air Conditioning Equipment',
  'Phone Parts',
  'Carpentry Materials',
  'Paint',
  'Welding Equipment',
  'Masonry Materials',
  'Tiles',
  'Windows & Doors',
  'Auto Parts',
  'Home Appliances',
  'Computers',
  'IT Equipment',
  'Audio Equipment',
  'Electronic Components',
  'Solar Equipment',
  'Tools',
  'Safety Equipment',
  'Other',
];

IconData iconForCategory(String category) {
  switch (category) {
    case 'Electrical Materials':
    case 'Electronic Components':
      return Icons.electrical_services;
    case 'Plumbing Materials':
      return Icons.plumbing;
    case 'Refrigeration Equipment':
    case 'Air Conditioning Equipment':
      return Icons.ac_unit;
    case 'Phone Parts':
      return Icons.phone_android;
    case 'Carpentry Materials':
      return Icons.carpenter;
    case 'Paint':
      return Icons.format_paint;
    case 'Welding Equipment':
      return Icons.precision_manufacturing;
    case 'Masonry Materials':
      return Icons.foundation;
    case 'Tiles':
      return Icons.grid_view;
    case 'Windows & Doors':
      return Icons.door_front_door;
    case 'Auto Parts':
      return Icons.directions_car;
    case 'Home Appliances':
      return Icons.kitchen;
    case 'Computers':
    case 'IT Equipment':
      return Icons.computer;
    case 'Audio Equipment':
      return Icons.speaker;
    case 'Solar Equipment':
      return Icons.solar_power;
    case 'Tools':
      return Icons.handyman;
    case 'Safety Equipment':
      return Icons.health_and_safety;
    default:
      return Icons.build;
  }
}

final List<Product> shopProducts = [
  Product(
    name: 'Digital Multimeter',
    price: 18500,
    supplierName: 'ElectroPro Cameroon',
    icon: Icons.electrical_services,
  ),
  Product(
    name: 'Electric Drill',
    price: 45000,
    supplierName: 'BuildRight Tools',
    icon: Icons.handyman,
  ),
  Product(
    name: 'Soldering Station',
    price: 25000,
    supplierName: 'ElectroPro Cameroon',
    icon: Icons.precision_manufacturing,
  ),
  Product(
    name: 'Tool Set',
    price: 35000,
    supplierName: 'BuildRight Tools',
    icon: Icons.handyman_outlined,
  ),
  Product(
    name: 'Voltage Tester',
    price: 8500,
    supplierName: 'TechParts Douala',
    icon: Icons.bolt,
  ),
  Product(
    name: 'Solar Controller',
    price: 28000,
    supplierName: 'Solar Solutions CM',
    icon: Icons.solar_power,
  ),
  Product(
    name: 'Pipe Wrench',
    price: 12000,
    supplierName: 'BuildRight Tools',
    icon: Icons.plumbing,
  ),
  Product(
    name: 'Cordless Screwdriver',
    price: 32000,
    supplierName: 'ElectroPro Cameroon',
    icon: Icons.power,
  ),
  Product(
    name: 'Refrigerant Gauge Set',
    price: 42000,
    supplierName: 'CoolTech Supplies',
    icon: Icons.ac_unit,
  ),
  Product(
    name: 'Network Cable Tester',
    price: 15000,
    supplierName: 'TechParts Douala',
    icon: Icons.router,
  ),
  Product(
    name: 'Automotive Diagnostic Scanner',
    price: 65000,
    supplierName: 'AutoPro Cameroon',
    icon: Icons.directions_car,
  ),
  Product(
    name: 'Solar Installation Kit',
    price: 78000,
    supplierName: 'Solar Solutions CM',
    icon: Icons.wb_sunny,
  ),
  Product(
    name: 'Safety Helmet',
    price: 9000,
    supplierName: 'SafeWork Supplies',
    icon: Icons.health_and_safety,
  ),
];

class ServiceRequestData {
  final String id;
  final String customerId;
  final String technicianId;
  final String serviceType;
  final String description;
  String status;
  final DateTime createdAt;
  final String customerName;
  final String customerPhone;
  final String technicianName;
  final String technicianPhone;
  final double? quoteAmount;
  final String? quoteNote;
  final String quoteStatus;
  final DateTime? scheduledAt;
  bool hasReview;

  ServiceRequestData({
    required this.id,
    required this.customerId,
    required this.technicianId,
    required this.serviceType,
    required this.description,
    required this.status,
    required this.createdAt,
    required this.customerName,
    required this.customerPhone,
    required this.technicianName,
    required this.technicianPhone,
    this.quoteAmount,
    this.quoteNote,
    this.quoteStatus = 'none',
    this.scheduledAt,
    this.hasReview = false,
  });

  factory ServiceRequestData.fromRow(Map<String, dynamic> row) {
    return ServiceRequestData(
      id: row['id'] as String,
      customerId: row['customer_id'] as String,
      technicianId: row['technician_id'] as String,
      serviceType: (row['service_type'] as String?) ?? '',
      description: (row['description'] as String?) ?? '',
      status: (row['status'] as String?) ?? 'pending',
      createdAt:
          DateTime.tryParse((row['created_at'] as String?) ?? '')?.toLocal() ??
          DateTime.now(),
      customerName: (row['customer_name'] as String?) ?? '',
      customerPhone: (row['customer_phone'] as String?) ?? '',
      technicianName: (row['technician_name'] as String?) ?? '',
      technicianPhone: (row['technician_phone'] as String?) ?? '',
      quoteAmount: (row['quote_amount'] as num?)?.toDouble(),
      quoteNote: row['quote_note'] as String?,
      quoteStatus: (row['quote_status'] as String?) ?? 'none',
      scheduledAt: DateTime.tryParse('${row['scheduled_at']}')?.toLocal(),
    );
  }
}

class SupplierOrderItem {
  final String id;
  final String orderId;
  final String productName;
  final int quantity;
  final double price;
  String status;
  final String paymentStatus;
  final DateTime createdAt;
  final String customerName;
  final String customerPhone;

  SupplierOrderItem({
    required this.id,
    required this.orderId,
    required this.productName,
    required this.quantity,
    required this.price,
    required this.status,
    required this.paymentStatus,
    required this.createdAt,
    required this.customerName,
    required this.customerPhone,
  });

  double get subtotal => price * quantity;

  factory SupplierOrderItem.fromRow(Map<String, dynamic> row) {
    return SupplierOrderItem(
      id: row['id'] as String,
      orderId: row['order_id'] as String,
      productName: (row['product_name'] as String?) ?? '',
      quantity: (row['quantity'] as num?)?.toInt() ?? 1,
      price: double.tryParse('${row['price']}') ?? 0,
      status: (row['fulfillment_status'] as String?) ?? 'pending',
      paymentStatus: (row['payment_status'] as String?) ?? 'unpaid',
      createdAt:
          DateTime.tryParse((row['created_at'] as String?) ?? '')?.toLocal() ??
          DateTime.now(),
      customerName: (row['customer_name'] as String?) ?? '',
      customerPhone: (row['customer_phone'] as String?) ?? '',
    );
  }
}

class CustomerOrderItem {
  final String id;
  final String productName;
  final int quantity;
  final double price;
  final String status;
  final String supplierName;
  final String supplierPhone;
  final String? supplierId;
  bool hasReview;

  CustomerOrderItem({
    required this.id,
    required this.productName,
    required this.quantity,
    required this.price,
    required this.status,
    required this.supplierName,
    required this.supplierPhone,
    this.supplierId,
    this.hasReview = false,
  });

  double get subtotal => price * quantity;
}

class CustomerOrder {
  final String id;
  final DateTime createdAt;
  final double total;
  final String paymentStatus;
  final List<CustomerOrderItem> items;

  CustomerOrder({
    required this.id,
    required this.createdAt,
    required this.total,
    required this.paymentStatus,
    required this.items,
  });
}

class TechnicianData {
  final String? id;
  final String name;
  final List<String> services;
  final String region;
  final String town;
  final double rating;
  final int ratingCount;
  final int jobs;
  final bool certified;
  final String imagePath;
  final String? imageUrl;
  final bool isOnline;
  final bool isAvailable;
  final bool isBusy;
  final DateTime? lastSeenAt;

  const TechnicianData({
    this.id,
    required this.name,
    required this.services,
    required this.region,
    required this.town,
    required this.rating,
    this.ratingCount = 0,
    required this.jobs,
    required this.certified,
    required this.imagePath,
    this.imageUrl,
    this.isOnline = false,
    this.isAvailable = true,
    this.isBusy = false,
    this.lastSeenAt,
  });

  bool get isCurrentlyOnline {
    final seen = lastSeenAt;
    if (!isOnline || seen == null) return false;
    final age = DateTime.now().toUtc().difference(seen.toUtc());
    return age >= Duration.zero && age <= const Duration(minutes: 2);
  }

  bool get isCurrentlyAvailable => isCurrentlyOnline && isAvailable && !isBusy;

  TechnicianData copyWith({
    bool? certified,
    bool? isOnline,
    bool? isAvailable,
    bool? isBusy,
    DateTime? lastSeenAt,
    bool clearPresence = false,
  }) => TechnicianData(
    id: id,
    name: name,
    services: services,
    region: region,
    town: town,
    rating: rating,
    ratingCount: ratingCount,
    jobs: jobs,
    certified: certified ?? this.certified,
    imagePath: imagePath,
    imageUrl: imageUrl,
    isOnline: clearPresence ? false : isOnline ?? this.isOnline,
    isAvailable: clearPresence ? true : isAvailable ?? this.isAvailable,
    isBusy: clearPresence ? false : isBusy ?? this.isBusy,
    lastSeenAt: clearPresence ? null : lastSeenAt ?? this.lastSeenAt,
  );

  ImageProvider? get image {
    final url = imageUrl;
    if (url != null && url.isNotEmpty) return NetworkImage(url);
    if (imagePath.isNotEmpty) return AssetImage(imagePath);
    return null;
  }
}

final List<TechnicianData> technicians = [
  const TechnicianData(
    name: 'Jean Michel Mbarga',
    services: ['Electricity', 'Solar', 'Electronics Repair'],
    region: 'Littoral',
    town: 'Douala',
    rating: 4.8,
    jobs: 132,
    certified: true,
    imagePath: 'assets/images/images (2).jpg',
  ),
  const TechnicianData(
    name: 'Philippe Njoya',
    services: ['Plumbing', 'Masonry'],
    region: 'Centre',
    town: 'Yaoundé',
    rating: 4.6,
    jobs: 87,
    certified: true,
    imagePath: 'assets/images/images (29).jpg',
  ),
  const TechnicianData(
    name: 'Armand Tchoumi',
    services: ['Phone Repairs', 'Electronics'],
    region: 'Southwest',
    town: 'Buea',
    rating: 4.7,
    jobs: 64,
    certified: false,
    imagePath: 'assets/images/images (4).jpg',
  ),
  const TechnicianData(
    name: 'Claude Essomba',
    services: ['Refrigeration & Air Conditioning'],
    region: 'Littoral',
    town: 'Douala',
    rating: 4.9,
    jobs: 151,
    certified: true,
    imagePath: 'assets/images/images (5).jpg',
  ),
  const TechnicianData(
    name: 'Boris Fongang',
    services: ['Carpentry', 'Tiling', 'Painting'],
    region: 'West',
    town: 'Bafoussam',
    rating: 4.5,
    jobs: 73,
    certified: false,
    imagePath: 'assets/images/images (6).jpg',
  ),
  const TechnicianData(
    name: 'Nicolas Mballa',
    services: ['Computer & IT Tools Repair'],
    region: 'Centre',
    town: 'Yaoundé',
    rating: 4.8,
    jobs: 96,
    certified: true,
    imagePath: 'assets/images/images (7).jpg',
  ),
  const TechnicianData(
    name: 'Emmanuel Tabi',
    services: ['Auto Repair'],
    region: 'Southwest',
    town: 'Limbe',
    rating: 4.4,
    jobs: 58,
    certified: false,
    imagePath: 'assets/images/images (21).jpg',
  ),
  const TechnicianData(
    name: 'Romain Abena',
    services: ['Painting', 'Masonry'],
    region: 'Centre',
    town: 'Mbalmayo',
    rating: 4.6,
    jobs: 49,
    certified: false,
    imagePath: 'assets/images/images (9).jpg',
  ),
  const TechnicianData(
    name: 'Patrick Kouassi',
    services: ['Welding'],
    region: 'Littoral',
    town: 'Nkongsamba',
    rating: 4.7,
    jobs: 81,
    certified: true,
    imagePath: 'assets/images/images (10).jpg',
  ),
  const TechnicianData(
    name: 'Mathurin Talla',
    services: ['Home Appliance Repair'],
    region: 'West',
    town: 'Dschang',
    rating: 4.5,
    jobs: 62,
    certified: false,
    imagePath: 'assets/images/images (11).jpg',
  ),
  const TechnicianData(
    name: 'Serge Mvondo',
    services: ['Electricity', 'Electronics'],
    region: 'East',
    town: 'Bertoua',
    rating: 4.3,
    jobs: 44,
    certified: false,
    imagePath: 'assets/images/images (12).jpg',
  ),
  const TechnicianData(
    name: 'Etienne Ngono',
    services: ['Solar', 'Electricity'],
    region: 'North',
    town: 'Garoua',
    rating: 4.8,
    jobs: 104,
    certified: true,
    imagePath: 'assets/images/images (13).jpg',
  ),
  const TechnicianData(
    name: 'Lucien Fon',
    services: ['Plumbing'],
    region: 'Northwest',
    town: 'Bamenda',
    rating: 4.6,
    jobs: 71,
    certified: true,
    imagePath: 'assets/images/images (15).jpg',
  ),
  const TechnicianData(
    name: 'Aline Mengue',
    services: ['Phone Repairs'],
    region: 'South',
    town: 'Ebolowa',
    rating: 4.4,
    jobs: 38,
    certified: false,
    imagePath: 'assets/images/images (14).jpg',
  ),
  const TechnicianData(
    name: 'Didier Atem',
    services: ['Carpentry'],
    region: 'Southwest',
    town: 'Kumba',
    rating: 4.5,
    jobs: 67,
    certified: false,
    imagePath: 'assets/images/images (16).jpg',
  ),
  const TechnicianData(
    name: 'Grace Nono',
    services: ['Tiling', 'Painting', 'Masonry'],
    region: 'Littoral',
    town: 'Douala',
    rating: 4.7,
    jobs: 91,
    certified: true,
    imagePath: 'assets/images/images (17).jpg',
  ),
  const TechnicianData(
    name: 'Hervé Ngassa',
    services: ['Refrigeration & Air Conditioning'],
    region: 'Littoral',
    town: 'Edéa',
    rating: 4.6,
    jobs: 77,
    certified: false,
    imagePath: 'assets/images/images (30).jpg',
  ),
  const TechnicianData(
    name: 'Marie Fotsa',
    services: ['Masonry'],
    region: 'West',
    town: 'Bafoussam',
    rating: 4.2,
    jobs: 35,
    certified: false,
    imagePath: 'assets/images/images (18).jpg',
  ),
  const TechnicianData(
    name: 'Alain Owona',
    services: ['Computer & IT Tools Repair', 'Electronics', 'Audio Repair'],
    region: 'Centre',
    town: 'Yaoundé',
    rating: 4.9,
    jobs: 118,
    certified: true,
    imagePath: 'assets/images/images (19).jpg',
  ),
  const TechnicianData(
    name: 'Solange Bika',
    services: ['Auto Repair'],
    region: 'Littoral',
    town: 'Douala',
    rating: 4.5,
    jobs: 83,
    certified: false,
    imagePath: 'assets/images/images (20).jpg',
  ),
  const TechnicianData(
    name: 'Fabrice Nkem',
    services: ['Welding', 'Carpentry'],
    region: 'Adamawa',
    town: 'Ngaoundéré',
    rating: 4.3,
    jobs: 47,
    certified: false,
    imagePath: 'assets/images/images (24).jpg',
  ),
  const TechnicianData(
    name: 'Chantal Yondo',
    services: ['Electricity'],
    region: 'South',
    town: 'Kribi',
    rating: 4.7,
    jobs: 69,
    certified: true,
    imagePath: 'assets/images/images (22).jpg',
  ),
  const TechnicianData(
    name: 'André Biloa',
    services: ['Plumbing'],
    region: 'East',
    town: 'Bertoua',
    rating: 4.4,
    jobs: 55,
    certified: false,
    imagePath: 'assets/images/images (25).jpg',
  ),
  const TechnicianData(
    name: 'Florence Tchinda',
    services: ['Solar'],
    region: 'North',
    town: 'Maroua',
    rating: 4.8,
    jobs: 88,
    certified: true,
    imagePath: 'assets/images/images (23).jpg',
  ),
  const TechnicianData(
    name: 'Seraphin Etoa',
    services: ['Masonry', 'Tiling'],
    region: 'Centre',
    town: 'Obala',
    rating: 4.1,
    jobs: 29,
    certified: false,
    imagePath: 'assets/images/images (26).jpg',
  ),
  const TechnicianData(
    name: 'Rebecca Manka',
    services: ['Home Appliance Repair'],
    region: 'Northwest',
    town: 'Bamenda',
    rating: 4.6,
    jobs: 74,
    certified: true,
    imagePath: 'assets/images/images (3).jpg',
  ),
  const TechnicianData(
    name: 'Michel Ndongo',
    services: ['Painting'],
    region: 'Littoral',
    town: 'Douala',
    rating: 4.2,
    jobs: 41,
    certified: false,
    imagePath: 'assets/images/images (31).jpg',
  ),
  const TechnicianData(
    name: 'Joséphine Ewane',
    services: ['Electronics'],
    region: 'Southwest',
    town: 'Buea',
    rating: 4.7,
    jobs: 63,
    certified: true,
    imagePath: 'assets/images/images (8).jpg',
  ),
  const TechnicianData(
    name: 'Thomas Wamba',
    services: ['Auto Repair', 'Welding'],
    region: 'West',
    town: 'Bamendjou',
    rating: 4.5,
    jobs: 57,
    certified: false,
    imagePath: 'assets/images/images (28).jpg',
  ),
  const TechnicianData(
    name: 'Hélène Abanda',
    services: ['Refrigeration & Air Conditioning', 'Electricity', 'Solar'],
    region: 'Centre',
    town: 'Yaoundé',
    rating: 4.8,
    jobs: 109,
    certified: true,
    imagePath: 'assets/images/images (18).jpg',
  ),
];
