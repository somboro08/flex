import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/build_info.dart';
import '../config/google_config.dart';

/// Collects information that is safe to display and copy from a release build.
///
/// The Google sign-in sheet shows it when a login fails so a tester can report
/// the exact error and the installed APK fingerprint without `adb logcat`.
class DiagnosticsService {
  DiagnosticsService._();

  static const _channel = MethodChannel('flex/diagnostics');

  static Future<Map<String, String>> collect() async {
    final data = <String, String>{
      'build': BuildInfo.sha,
      'platform': defaultTargetPlatform.name,
      'webClientId': GoogleConfig.webClientId,
    };

    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final native = await _channel.invokeMapMethod<String, String>(
          'androidDiagnostics',
        );
        if (native != null) {
          data.addAll(native);
        }
      } catch (e) {
        data['nativeDiagnostics'] = 'indisponible: $e';
      }
    }

    return data;
  }

  static String format(
    Map<String, String> data, {
    String? error,
    String? technical,
  }) {
    final lines = <String>[];
    if (error != null && error.isNotEmpty) lines.add('message: $error');
    if (technical != null && technical.isNotEmpty) {
      lines.add('detail: $technical');
    }
    for (final entry in data.entries) {
      lines.add('${entry.key}: ${entry.value}');
    }
    return lines.join('\n');
  }
}
