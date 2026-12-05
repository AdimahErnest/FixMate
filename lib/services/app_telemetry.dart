import 'package:flutter/foundation.dart';

class AppTelemetry {
  const AppTelemetry._();

  static void logEvent(String name, [Map<String, Object?> parameters = const {}]) {
    if (kReleaseMode) return;
    debugPrint('Telemetry event: $name $parameters');
  }

  static void recordError(String operation, Object error, [StackTrace? stack]) {
    if (kReleaseMode) return;
    debugPrint('Telemetry error: $operation: $error');
    if (stack != null) debugPrintStack(stackTrace: stack, label: operation);
  }
}
