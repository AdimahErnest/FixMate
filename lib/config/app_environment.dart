import 'package:flutter/foundation.dart';

class AppEnvironment {
  const AppEnvironment._({
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.apiUrl,
  });

  final String supabaseUrl;
  final String supabasePublishableKey;
  final String apiUrl;

  static AppEnvironment get current {
    final configuredUrl =
        const String.fromEnvironment('FIXMATE_SUPABASE_URL');
    final configuredKey =
        const String.fromEnvironment('FIXMATE_SUPABASE_PUBLISHABLE_KEY');
    final configuredApi = const String.fromEnvironment('FIXMATE_API_URL');

    if (kReleaseMode) {
      return AppEnvironment._(
        supabaseUrl: configuredUrl,
        supabasePublishableKey: configuredKey,
        apiUrl: configuredApi,
      );
    }

    return AppEnvironment._(
      supabaseUrl: configuredUrl.isEmpty
          ? 'https://bxfekcnibpzybsuqtvfw.supabase.co'
          : configuredUrl,
      supabasePublishableKey: configuredKey.isEmpty
          ? 'sb_publishable_iD82G2crN4l-_AwwFhEV2g_JlTt71W0'
          : configuredKey,
      apiUrl: configuredApi.isEmpty
          ? 'http://localhost:3000'
          : configuredApi,
    );
  }

  bool get isConfigured =>
      supabaseUrl.isNotEmpty &&
      supabasePublishableKey.isNotEmpty &&
      (kReleaseMode ? apiUrl.isNotEmpty : true);

  String get missingConfiguration {
    final missing = <String>[];
    if (supabaseUrl.isEmpty) {
      missing.add('FIXMATE_SUPABASE_URL');
    }
    if (supabasePublishableKey.isEmpty) {
      missing.add('FIXMATE_SUPABASE_PUBLISHABLE_KEY');
    }
    if (apiUrl.isEmpty) {
      missing.add('FIXMATE_API_URL');
    }
    return missing.join(', ');
  }
}
