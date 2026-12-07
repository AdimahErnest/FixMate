// FixMate — entry point: Supabase init, providers, and MaterialApp

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_router.dart';
import 'app_state.dart';
import 'l10n/app_localizations.dart';
import 'config/app_environment.dart';
import 'controllers/cart_controller.dart';
import 'services/app_telemetry.dart';
import 'theme.dart';

String? bootstrapError;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final environment = AppEnvironment.current;
    if (!environment.isConfigured) {
      throw StateError(
        'Missing dart defines: ${environment.missingConfiguration}',
      );
    }
    await Supabase.initialize(
      url: environment.supabaseUrl,
      publishableKey: environment.supabasePublishableKey,
    );
    AppTelemetry.logEvent('supabase_initialized');
  } catch (error, stack) {
    bootstrapError = error.toString().replaceFirst('StateError: ', '');
    AppTelemetry.recordError('supabase_initialization', error, stack);
  }
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => CartController()),
        ChangeNotifierProxyProvider<CartController, AppState>(
          create: (context) =>
              AppState(cartController: context.read<CartController>()),
          update: (_, cart, appState) =>
              appState ?? AppState(cartController: cart),
        ),
      ],
      child: const FixMateApp(),
    ),
  );
}

class FixMateApp extends StatefulWidget {
  const FixMateApp({super.key});

  @override
  State<FixMateApp> createState() => _FixMateAppState();
}

class _FixMateAppState extends State<FixMateApp> with WidgetsBindingObserver {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (bootstrapError == null) {
      final state = context.read<AppState>();
      _router = createAppRouter(state);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        state.loadSettings();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    context.read<AppState>().updateTechnicianPresence(
      lifecycleState == AppLifecycleState.resumed,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (bootstrapError != null) {
      final state = context.read<AppState>();
      final t = state.tr;
      final startupMessage = bootstrapError!.startsWith('Missing dart defines:')
          ? '${t('Missing dart defines:')} ${bootstrapError!.substring('Missing dart defines:'.length).trim()}'
          : state.trError(bootstrapError!);
      return MaterialApp(
        title: 'FixMate',
        debugShowCheckedModeBanner: false,
        theme: FixMateTheme.lightTheme,
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 48),
                    const SizedBox(height: 16),
                    Text(
                      t('FixMate could not start'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 12),
                    Text(startupMessage, textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Consumer<AppState>(
      builder: (context, state, _) {
        return MaterialApp.router(
          title: 'FixMate',
          debugShowCheckedModeBanner: false,
          themeMode: state.themeMode,
          theme: FixMateTheme.lightTheme,
          darkTheme: FixMateTheme.darkTheme,
          locale: state.isFrench ? const Locale('fr') : const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          routerConfig: _router,
          builder: (context, child) => DecoratedBox(
            decoration: BoxDecoration(
              gradient: FixMateTheme.backgroundGradient(
                Theme.of(context).brightness,
              ),
            ),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}
