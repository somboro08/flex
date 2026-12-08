import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config/firebase_config.dart';
import '../core/notifications/notification_routes.dart';
import '../repositories/notification_repository.dart';
import 'auth_service.dart';
import 'message_center.dart';
import 'notification_center.dart';

/// Runs when a data message arrives while the app is terminated/background.
/// Kept minimal: the system already displays the notification payload.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (!FirebaseConfig.enabled) return;
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('FCM background initialization failed: $e');
  }
}

/// Wires Firebase Cloud Messaging to Flex.
///
/// Responsibilities:
/// - request notification permission (Android 13+/iOS);
/// - register the app with FCM and send its Firebase Installation ID to the
///   backend;
/// - refresh the in-app badge when a foreground push arrives;
/// - route the user to the right screen when a notification is tapped.
///
/// The whole service is a no-op when `FCM_ENABLED` is false or when Firebase
/// itself cannot initialize (missing `google-services.json`).
class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  /// Must be called from `main()` before `runApp` so a terminated app can
  /// receive background messages.
  static void registerBackgroundHandler() {
    if (!FirebaseConfig.enabled) return;
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }

  final NotificationRepository _repo = NotificationRepository();

  String? _installationId;
  Completer<String>? _registrationCompleter;
  bool _initialized = false;
  void Function(String route)? _onOpen;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> initialize({
    required void Function(String route) onOpen,
    void Function(String title, String body, String route)? onForegroundMessage,
  }) async {
    if (_initialized || !FirebaseConfig.enabled || !_supported) return;
    _onOpen = onOpen;

    // Release the device token while the JWT is still available on sign out.
    AuthService().beforeSignOut = unregister;

    try {
      await Firebase.initializeApp();
      // Mark initialized only after Firebase itself is ready. If initialization
      // fails (for example, a temporarily unavailable configuration), a later
      // login/startup sync can retry instead of being permanently blocked.
      _initialized = true;

      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('Push notifications denied by the user');
        return;
      }

      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      // The Firebase Installation ID is the modern direct-send target.
      messaging.onRegistered.listen(
        (fid) {
          _installationId = fid;
          final completer = _registrationCompleter;
          if (completer != null && !completer.isCompleted) {
            completer.complete(fid);
          }
          _registerIfLoggedIn();
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('FCM installation registration failed: $error');
        },
      );

      await _ensureRegistered(messaging);

      FirebaseMessaging.onMessage.listen((message) {
        NotificationCenter.instance.refresh();
        MessageCenter.instance.refresh();
        final title = message.notification?.title ?? 'Flex';
        final body = message.notification?.body ?? '';
        if (body.isNotEmpty) {
          onForegroundMessage?.call(title, body, _routeFor(message));
        }
      });

      FirebaseMessaging.onMessageOpenedApp.listen(_handleMessage);

      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        // Let the router finish mounting before navigating.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _handleMessage(initial),
        );
      }
    } catch (e) {
      debugPrint('Push notifications unavailable: $e');
    }
  }

  /// Called after a successful login when registration happened before the
  /// user had a session.
  Future<void> syncToken() async {
    if (!_initialized || !_supported) return;
    try {
      await _ensureRegistered(FirebaseMessaging.instance);
    } catch (e) {
      debugPrint('Unable to register for push: $e');
    }
    await _registerIfLoggedIn();
  }

  /// Removes the current installation from the backend. Used on sign out.
  Future<void> unregister() async {
    final installationId = _installationId;
    if (installationId == null || !AuthService().isLoggedIn) return;
    await _repo.unregisterDeviceToken(installationId);
  }

  Future<String?> _ensureRegistered(FirebaseMessaging messaging) async {
    if (_installationId != null) return _installationId;

    _registrationCompleter ??= Completer<String>();
    try {
      await messaging.register();
      return await _registrationCompleter!.future.timeout(
        const Duration(seconds: 15),
      );
    } on TimeoutException {
      debugPrint('FCM registration timed out');
      return null;
    }
  }

  Future<void> _registerIfLoggedIn() async {
    final installationId = _installationId;
    if (installationId == null || !AuthService().isLoggedIn) return;

    final platform =
        defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
    await _repo.registerDeviceToken(installationId, platform: platform);
  }

  void _handleMessage(RemoteMessage message) {
    _onOpen?.call(_routeFor(message));
  }

  String _routeFor(RemoteMessage message) {
    final type = message.data['type']?.toString() ?? '';
    final refId = message.data['refId']?.toString();
    return NotificationRoutes.routeFor(type, refId) ?? '/notifications';
  }
}
