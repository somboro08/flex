import 'package:flutter/foundation.dart';

/// Public Google OAuth configuration.
///
/// Values are injected at build time, for example:
///
/// ```sh
/// flutter run \
///   --dart-define=GOOGLE_WEB_CLIENT_ID=123-abc.apps.googleusercontent.com
/// ```
///
/// [webClientId] must be the **Web application** OAuth client id. On Android
/// it is passed as `serverClientId` so the native plugin returns an ID token
/// whose audience the Go backend can verify. No client secret is needed in the
/// mobile app.
class GoogleConfig {
  GoogleConfig._();

  // Public Google OAuth client id (safe to embed in the app binary). Override
  // with --dart-define=GOOGLE_WEB_CLIENT_ID=... to target another project.
  static const String webClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue:
        '585746809875-al66aupseloirdr8u3pa1ftds9nqfcv1.apps.googleusercontent.com',
  );

  static const String iosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue: '',
  );

  /// Google can only open its native account chooser on Android and iOS.
  static bool get isNativePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool get isConfigured => webClientId.trim().isNotEmpty;
}
