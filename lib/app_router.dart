import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'app_state.dart';
import 'pages/forgot_password.dart';
import 'pages/login.dart';
import 'pages/navigation.dart';
import 'pages/role_selection.dart';
import 'pages/signup.dart';
import 'pages/splash.dart';

GoRouter createAppRouter(AppState appState) {
  return GoRouter(
    initialLocation: '/',
    refreshListenable: appState,
    redirect: (context, routerState) {
      final location = routerState.matchedLocation;
      final isSplash = location == '/';
      final isPublic =
          location == '/login' ||
          location == '/roles/login' ||
          location == '/roles/signup' ||
          location.startsWith('/signup/') ||
          location == '/forgot-password';

      if (isSplash) return null;
      if (!appState.loggedIn && location == '/app') {
        return '/login';
      }
      if (appState.loggedIn && (isPublic || location == '/login')) {
        return '/app';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/login', builder: (context, state) => const LoginPage()),
      GoRoute(
        path: '/roles/login',
        builder: (context, state) => const RoleSelectionForLoginPage(),
      ),
      GoRoute(
        path: '/roles/signup',
        builder: (context, state) => const SignupRoleSelectionPage(),
      ),
      GoRoute(
        path: '/forgot-password',
        builder: (context, state) => const ForgotPasswordPage(),
      ),
      GoRoute(
        path: '/signup/:role',
        builder: (context, routerState) {
          final role = routerState.pathParameters['role'];
          return switch (role) {
            'technician' => const TechnicianSignupPage(),
            'supplier' => const SupplierSignupPage(),
            _ => const CustomerSignupPage(),
          };
        },
      ),
      GoRoute(
        path: '/app',
        builder: (context, state) => const MainNavigation(),
      ),
    ],
    errorBuilder: (context, routerState) => Scaffold(
      appBar: AppBar(title: Text(appState.tr('Page unavailable'))),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(appState.tr('The requested page could not be found.')),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => context.go('/'),
              child: Text(appState.tr('Go to start')),
            ),
          ],
        ),
      ),
    ),
  );
}
