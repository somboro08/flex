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
import 'native_notification_service.dart';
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
/// - mirror foreground pushes into the Android system tray (Android only
///   displays background notification messages by itself);
/// - refresh the in-app badge when a foreground push arrives;
/// - route the user to the right screen when a notification is tapped;
/// - expose a diagnostic snapshot so delivery problems can be reported from
///   inside the app, without `adb logcat`.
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
  AuthorizationStatus? _authorization;
  String? _lastError;
  bool _firebaseReady = false;
  bool _initialized = false;
  bool _initializing = false;
  bool _listenersAttached = false;
  bool _backendRegistered = false;
  bool _systemEnabled = true;
  void Function(String route)? _onOpen;
  void Function(String title, String body, String route)? _onForeground;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  String get _platform =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  bool get isInitialized => _initialized;

  String? get installationId => _installationId;

  bool get backendRegistered => _backendRegistered;

  String? get lastError => _lastError;

  Future<void> initialize({
    required void Function(String route) onOpen,
    void Function(String title, String body, String route)? onForegroundMessage,
  }) async {
    _onOpen = onOpen;
    if (onForegroundMessage != null) _onForeground = onForegroundMessage;

    if (!FirebaseConfig.enabled) {
      _lastError = 'FCM désactivé à la compilation (FCM_ENABLED=false).';
      return;
    }
    if (!_supported) {
      _lastError =
          'Notifications push non prises en charge sur cette plateforme.';
      return;
    }

    // Tapping a notification created by the native bridge returns its route.
    NativeNotificationService.instance.setOnTap((route) {
      if (route.isNotEmpty) _onOpen?.call(route);
    });

    // Release the device token while the JWT is still available on sign out.
    AuthService().beforeSignOut = unregister;

    if (_initialized) {
      await refreshPermission();
      return;
    }
    if (_initializing) return;

    _initializing = true;
    _lastError = null;
    try {
      if (!_firebaseReady) {
        await Firebase.initializeApp();
        _firebaseReady = true;
      }

      final messaging = FirebaseMessaging.instance;
      // Attach listeners before the permission check so foreground pushes are
      // still handled if the user enables notifications later from settings.
      _attachListeners(messaging);

      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      _authorization = settings.authorizationStatus;
      _systemEnabled =
          await NativeNotificationService.instance.areNotificationsEnabled();

      if (settings.authorizationStatus == AuthorizationStatus.denied ||
          settings.authorizationStatus ==
              AuthorizationStatus.deniedPermanently) {
        _lastError =
            'Permission refusée par le système. Activez les notifications dans les réglages.';
        // Do not keep prompting: the diagnostics panel opens the settings.
        _initialized = true;
        return;
      }

      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      // The Firebase Installation ID is the modern direct-send target.
      await _ensureRegistered(messaging);
      await _registerIfLoggedIn();

      _initialized = true;

      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        // Let the router finish mounting before navigating.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _handleMessage(initial),
        );
      }

      // A notification created by the native bridge may have launched the app
      // while it was terminated. Route to it once the UI is ready.
      final launchRoute =
          await NativeNotificationService.instance.consumeLaunchRoute();
      if (launchRoute != null && launchRoute.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _onOpen?.call(launchRoute),
        );
      }
    } catch (e) {
      _lastError = 'Initialisation Firebase impossible : $e';
      debugPrint('Push notifications unavailable: $e');
    } finally {
      _initializing = false;
    }
  }

  void _attachListeners(FirebaseMessaging messaging) {
    if (_listenersAttached) return;
    _listenersAttached = true;

    messaging.onRegistered.listen(
      _handleRegistered,
      onError: _handleRegistrationError,
    );
    messaging.onUnregistered.listen((fid) {
      if (_installationId == fid) {
        _installationId = null;
        _backendRegistered = false;
      }
    });

    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
    FirebaseMessaging.onMessageOpenedApp.listen(_handleMessage);
  }

  void _handleRegistered(String fid) {
    _installationId = fid;
    final completer = _registrationCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(fid);
    }
    unawaited(_registerIfLoggedIn());
  }

  void _handleRegistrationError(Object error, StackTrace stackTrace) {
    _lastError = 'Enregistrement FCM en erreur : $error';
    debugPrint(_lastError);
    final completer = _registrationCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(error, stackTrace);
    }
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    NotificationCenter.instance.refresh();
    MessageCenter.instance.refresh();

    final title = message.notification?.title ??
        message.data['title']?.toString() ??
        'Flex';
    final body =
        message.notification?.body ?? message.data['body']?.toString() ?? '';
    final route = _routeFor(message);

    // Android does not display notification messages while the app is in the
    // foreground: mirror the push into the system tray ourselves. This is what
    // makes a push visible in the phone notification bar even with Flex open.
    await NativeNotificationService.instance.show(
      title: title,
      body: body,
      route: route,
    );

    _onForeground?.call(title, body, route);
  }

  /// Called after a successful login when registration happened before the
  /// user had a session.
  Future<void> syncToken() async {
    if (!FirebaseConfig.enabled || !_supported || !_firebaseReady) return;
    try {
      await _ensureRegistered(FirebaseMessaging.instance);
      await _registerIfLoggedIn();
    } catch (e) {
      _lastError = 'Synchronisation push impossible : $e';
      debugPrint(_lastError);
    }
  }

  /// Re-reads the system permission and retries registration when needed.
  /// Called when the app returns to the foreground (the user may have enabled
  /// notifications from the Android settings in the meantime).
  Future<void> refreshPermission() async {
    if (!FirebaseConfig.enabled || !_supported) return;
    try {
      _systemEnabled =
          await NativeNotificationService.instance.areNotificationsEnabled();
      if (_firebaseReady) {
        final settings =
            await FirebaseMessaging.instance.getNotificationSettings();
        _authorization = settings.authorizationStatus;
      }

      if (_initialized && _systemEnabled && _installationId == null) {
        await _ensureRegistered(FirebaseMessaging.instance);
      }
      if (_installationId != null &&
          AuthService().isLoggedIn &&
          !_backendRegistered) {
        await _registerIfLoggedIn();
      }
    } catch (e) {
      debugPrint('Unable to refresh notification permission: $e');
    }
  }

  /// Removes the current installation from the backend. Used on sign out.
  Future<void> unregister() async {
    final installationId = _installationId;
    if (installationId == null || !AuthService().isLoggedIn) return;
    await _repo.unregisterDeviceToken(installationId);
    _backendRegistered = false;
  }

  Future<String?> _ensureRegistered(FirebaseMessaging messaging) async {
    if (_installationId != null) return _installationId;

    final completer = Completer<String>();
    _registrationCompleter = completer;
    try {
      await messaging.register();
      return await completer.future.timeout(
        const Duration(seconds: 20),
      );
    } on TimeoutException {
      _lastError =
          'Enregistrement FID expiré : jeton classique utilisé en secours.';
      debugPrint(_lastError);
    } catch (e) {
      _lastError =
          'Enregistrement FID impossible : jeton classique utilisé en secours ($e).';
      debugPrint(_lastError);
    } finally {
      if (identical(_registrationCompleter, completer)) {
        _registrationCompleter = null;
      }
    }

    // Fallback: legacy registration token. The backend sends the `token` FCM
    // field, which accepts both registration tokens and FIDs during the
    // migration, so either identifier is deliverable.
    try {
      // ignore: deprecated_member_use
      final legacy = await messaging.getToken();
      if (legacy != null && legacy.isNotEmpty) {
        _installationId = legacy;
        return legacy;
      }
    } catch (e) {
      debugPrint('Legacy FCM token unavailable: $e');
    }
    return null;
  }

  Future<void> _registerIfLoggedIn() async {
    final installationId = _installationId;
    if (installationId == null || !AuthService().isLoggedIn) return;

    final ok = await _repo.registerDeviceToken(
      installationId,
      platform: _platform,
    );
    _backendRegistered = ok;
    if (ok) {
      _lastError = null;
    } else {
      _lastError =
          'Enregistrement de l\'identifiant auprès du serveur Flex échoué.';
    }
  }

  void _handleMessage(RemoteMessage message) {
    _onOpen?.call(_routeFor(message));
  }

  String _routeFor(RemoteMessage message) {
    final type = message.data['type']?.toString() ?? '';
    final refId = message.data['refId']?.toString();
    return NotificationRoutes.routeFor(type, refId) ?? '/notifications';
  }

  /// Human-readable snapshot shown by the in-app diagnostics panel.
  Map<String, String> diagnostics() {
    return {
      'Build FCM': FirebaseConfig.enabled ? 'activé' : 'désactivé',
      'Firebase initialisé': _firebaseReady ? 'oui' : 'non',
      'Permission': _permissionLabel,
      'Notifications système': _systemEnabled ? 'activées' : 'désactivées',
      'Identifiant push': _maskFid(_installationId),
      'Enregistré côté serveur': _backendRegistered ? 'oui' : 'non',
      'Dernière erreur': _lastError ?? 'aucune',
      'Plateforme': defaultTargetPlatform.name,
    };
  }

  String get _permissionLabel => switch (_authorization) {
        AuthorizationStatus.authorized => 'accordée',
        AuthorizationStatus.denied => 'refusée',
        AuthorizationStatus.deniedPermanently => 'refusée définitivement',
        AuthorizationStatus.provisional => 'provisoire',
        AuthorizationStatus.notDetermined => 'non demandée',
        null => 'inconnue',
      };

  static String _maskFid(String? fid) {
    if (fid == null || fid.isEmpty) return 'absent';
    if (fid.length <= 12) return fid;
    return '${fid.substring(0, 6)}…${fid.substring(fid.length - 6)}';
  }
}
