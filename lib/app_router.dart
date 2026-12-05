import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'app_state.dart';
import 'pages/forgot_password.dart';
import 'pages/login.dart';
import 'pages/navigation.dart';
import 'pages/role_selection.dart';
import 'pages/signup.dart';
import 'pages/splash.dart';

GoRouter createAppRouter(AppState state) {
  return GoRouter(
    initialLocation: '/',
    refreshListenable: state,
    redirect: (context, routerState) {
      final location = routerState.matchedLocation;
      final isSplash = location == '/';
      final isPublic = location == '/login' ||
          location == '/roles/login' ||
          location == '/roles/signup' ||
          location.startsWith('/signup/') ||
          location == '/forgot-password';

      if (isSplash) return null;
      if (!state.loggedIn && location == '/app') return '/login';
      if (state.loggedIn && (isPublic || location == '/login')) return '/app';
      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginPage(),
      ),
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
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('Page unavailable')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('The requested page could not be found.'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => context.go('/'),
              child: const Text('Go to start'),
            ),
          ],
        ),
      ),
    ),
  );
}
