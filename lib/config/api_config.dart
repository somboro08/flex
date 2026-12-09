import 'package:flutter/foundation.dart' show kIsWeb;

/// Central configuration for the Flex Go API.
///
/// Override at build/run time without changing source code:
/// flutter run --dart-define=API_BASE_URL=https://api.example.com
/// flutter build apk --dart-define=API_BASE_URL=https://api.example.com
///
/// When no override is supplied:
/// - Flutter Web uses the deployed production API, because a web build has no
///   local backend and `localhost` in the browser would point at the visitor's
///   machine.
/// - Mobile debug builds keep using the local backend (emulator/simulator).
class ApiConfig {
  ApiConfig._();

  static const String _configuredBaseUrl =
      String.fromEnvironment('API_BASE_URL');

  /// Public API used by web builds when `API_BASE_URL` is not provided.
  static const String productionBaseUrl =
      'https://flex-1wlr.onrender.com/api/v1';

  /// Local backend used by mobile debug builds when no URL is provided.
  static const String localBaseUrl = 'http://localhost:8080/api/v1';

  static String get baseUrl {
    final configured = _configuredBaseUrl.trim();
    final value = configured.isNotEmpty
        ? configured
        : (kIsWeb ? productionBaseUrl : localBaseUrl);
    return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
  }

  static bool get isConfiguredForProduction =>
      Uri.tryParse(baseUrl)?.scheme == 'https';
}
