import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_client.dart';
import '../config/google_config.dart';
import '../models/models.dart';

/// Why the native Google flow could not complete. The UI uses this to show an
/// actionable message instead of a generic failure.
enum GoogleAuthErrorKind {
  /// Google sign-in is not available on this platform.
  unsupportedPlatform,

  /// No OAuth client id was compiled into the app.
  notConfigured,

  /// Google could not be reached.
  network,

  /// The Android package / signing SHA-1 is not registered in Google Cloud.
  configuration,

  /// The Flex backend rejected the Google token or the session.
  server,

  /// Anything else.
  unknown,
}

/// Raised when the native Google flow cannot start or returns no usable token.
/// A `false` return value from [AuthService.signInWithGoogle] means the user
/// cancelled the account chooser.
class GoogleSignInUnavailable implements Exception {
  final String message;
  final GoogleAuthErrorKind kind;
  final Object? cause;

  /// Raw technical detail (plugin code, HTTP status, body). Shown only in the
  /// collapsible diagnostic panel so a tester can send it to the developer.
  final String? technical;

  const GoogleSignInUnavailable(
    this.message, {
    this.kind = GoogleAuthErrorKind.unknown,
    this.cause,
    this.technical,
  });

  @override
  String toString() => message;
}

class AuthService extends ChangeNotifier {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  final _api = ApiClient();

  /// Optional cleanup run by [signOut] while the JWT is still valid. The push
  /// service uses it to unregister the device token.
  Future<void> Function()? beforeSignOut;

  /// Single native Google client. Reusing it lets the plugin keep a coherent
  /// account state; [forceAccountPicker] resets it before a retry.
  GoogleSignIn? _googleSignIn;

  bool get isLoggedIn => _accessToken != null;

  String? _accessToken;
  FlexUser? _currentUser;

  FlexUser? get currentUser => _currentUser;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _accessToken = prefs.getString('access_token');
    if (_accessToken != null && _accessToken!.isNotEmpty) {
      try {
        await fetchProfile();
      } catch (e) {
        debugPrint('Failed to fetch profile at startup: $e');
        _accessToken = null;
        await ApiClient.clearSession();
      }
    }
  }

  /// Restores a persisted session and returns whether the user is logged in.
  ///
  /// Kept as a compatibility helper for splash/router code.
  Future<bool> restoreSession() async {
    await init();
    return isLoggedIn;
  }

  /// Connexion avec numéro de téléphone + mot de passe (backend Go).
  Future<bool> login(String telephone, String password) async {
    try {
      final response = await _api.dio.post('/auth/login', data: {
        'telephone': telephone,
        'password': password,
      });

      if (response.statusCode == 200) {
        await _storeSession(response.data['data']);
        return true;
      }
    } catch (e) {
      debugPrint('Login error: $e');
      rethrow;
    }
    return false;
  }

  /// Inscription (backend Go). L'utilisateur est connecté automatiquement.
  Future<bool> register({
    required String nom,
    required String prenom,
    required String telephone,
    required String password,
    String? email,
    String? role,
  }) async {
    try {
      final response = await _api.dio.post('/auth/register', data: {
        'nom': nom,
        'prenom': prenom,
        'telephone': telephone,
        'password': password,
        if (email != null && email.isNotEmpty) 'email': email,
        'role': role ?? 'voyageur',
      });

      if (response.statusCode == 201) {
        await _storeSession(response.data['data']);
        return true;
      }
    } catch (e) {
      debugPrint('Registration error: $e');
      rethrow;
    }
    return false;
  }

  /// Connexion native avec Google.
  ///
  /// Ouvre le sélecteur de compte Android/iOS (aucune redirection navigateur),
  /// récupère l'ID token puis l'échange contre des JWT Flex via
  /// `POST /auth/google`.
  ///
  /// [forceAccountPicker] signs the native Google session out before opening
  /// the chooser. The sheet sets it on retry: without it the plugin can replay
  /// the previously selected account and the same error would repeat forever.
  ///
  /// Retourne `false` si l'utilisateur ferme le sélecteur de compte, et lève
  /// une [GoogleSignInUnavailable] en cas de problème.
  Future<bool> signInWithGoogle({bool forceAccountPicker = false}) async {
    final idToken = await _requestGoogleIdToken(
      forceAccountPicker: forceAccountPicker,
    );
    if (idToken == null) {
      return false;
    }

    try {
      final response = await _api.dio.post(
        '/auth/google',
        data: {'idToken': idToken},
      );

      if (response.statusCode == 200) {
        await _storeSession(response.data['data']);
        if (!isLoggedIn) {
          throw const GoogleSignInUnavailable(
            'Le serveur n\'a pas renvoyé de session Flex. Réessayez.',
            kind: GoogleAuthErrorKind.server,
          );
        }
        return true;
      }
    } on GoogleSignInUnavailable {
      rethrow;
    } on DioException catch (error) {
      throw _googleServerFailure(error, action: 'Connexion');
    }

    throw const GoogleSignInUnavailable(
      'Connexion Google refusée par le serveur.',
      kind: GoogleAuthErrorKind.server,
    );
  }

  /// Associe un compte Google au compte Flex actuellement connecté.
  ///
  /// Utile pour les comptes créés avec un numéro de téléphone (ou un autre
  /// e-mail) : ils peuvent ensuite se connecter avec Google sans mot de passe.
  /// Retourne `false` si l'utilisateur ferme le sélecteur de compte.
  Future<bool> linkGoogleAccount({bool forceAccountPicker = false}) async {
    final idToken = await _requestGoogleIdToken(
      forceAccountPicker: forceAccountPicker,
    );
    if (idToken == null) {
      return false;
    }

    try {
      final response = await _api.dio.post(
        '/auth/google/link',
        data: {'idToken': idToken},
      );

      if (response.statusCode == 200) {
        final userMap = response.data['data'];
        if (userMap is Map<String, dynamic>) {
          _currentUser = FlexUser.fromMap(userMap);
        } else {
          await fetchProfile();
        }
        notifyListeners();
        return true;
      }
    } on GoogleSignInUnavailable {
      rethrow;
    } on DioException catch (error) {
      throw _googleServerFailure(error, action: 'Association');
    }

    throw const GoogleSignInUnavailable(
      'Association Google refusée par le serveur.',
      kind: GoogleAuthErrorKind.server,
    );
  }

  /// Builds a readable failure for a rejected `/auth/google` request. The raw
  /// status/body is kept in [GoogleSignInUnavailable.technical] for diagnosis.
  GoogleSignInUnavailable _googleServerFailure(
    DioException error, {
    required String action,
  }) {
    final status = error.response?.statusCode;
    final data = error.response?.data;

    String? apiDetails;
    String? apiMessage;
    if (data is Map) {
      final apiError = data['error'];
      if (apiError is Map && apiError['details'] != null) {
        apiDetails = apiError['details'].toString();
      }
      if (data['message'] != null) {
        apiMessage = data['message'].toString();
      }
    }

    final message = apiDetails ??
        apiMessage ??
        (status == 401
            ? 'Le serveur a refusé le jeton Google (401). Vérifiez GOOGLE_CLIENT_ID sur le backend.'
            : status == 503
                ? 'La connexion Google n\'est pas configurée sur le serveur (503).'
                : status == 409
                    ? 'Ce compte Google est déjà associé à un autre compte Flex.'
                    : '$action Google refusée par le serveur.');

    return GoogleSignInUnavailable(
      message,
      kind: GoogleAuthErrorKind.server,
      cause: error,
      technical: 'HTTP ${status ?? '?'} ${error.requestOptions.method} '
          '${error.requestOptions.path} -> $data',
    );
  }

  /// Opens the native Google account picker and returns a fresh ID token, or
  /// `null` when the user dismisses the picker.
  Future<String?> _requestGoogleIdToken({
    bool forceAccountPicker = false,
  }) async {
    if (!GoogleConfig.isNativePlatform) {
      throw const GoogleSignInUnavailable(
        'La connexion Google native est disponible sur Android et iOS.',
        kind: GoogleAuthErrorKind.unsupportedPlatform,
      );
    }
    if (!GoogleConfig.isConfigured) {
      throw const GoogleSignInUnavailable(
        'La connexion Google n\'est pas configurée sur cette version de l\'application.',
        kind: GoogleAuthErrorKind.notConfigured,
      );
    }

    final googleSignIn = _googleClient();

    if (forceAccountPicker) {
      try {
        // Reset the account cached by the native plugin so the chooser is
        // really shown again (instead of replaying the failing account).
        await googleSignIn.signOut();
      } catch (e) {
        debugPrint('Google pre-retry sign-out ignored: $e');
      }
    }

    try {
      final account = await googleSignIn.signIn();
      if (account == null) {
        return null;
      }

      final authentication = await account.authentication;
      final idToken = authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw const GoogleSignInUnavailable(
          'Google n\'a pas fourni de jeton. Le client OAuth Android ou son empreinte SHA-1 est probablement mal configuré.',
          kind: GoogleAuthErrorKind.configuration,
          technical: 'idToken is null or empty; '
              'serverClientId=${GoogleConfig.webClientId}',
        );
      }
      return idToken;
    } on GoogleSignInUnavailable {
      rethrow;
    } catch (error, stack) {
      debugPrint('Google native sign-in error: $error');
      debugPrintStack(stackTrace: stack);
      final mapped = _mapGoogleError(error);
      if (mapped == null) {
        return null; // The user dismissed the account chooser.
      }
      throw mapped;
    }
  }

  GoogleSignIn _googleClient() {
    final iosClientId = GoogleConfig.iosClientId.trim();
    return _googleSignIn ??= GoogleSignIn(
      scopes: const ['email', 'profile'],
      serverClientId: GoogleConfig.webClientId.trim(),
      clientId: !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.iOS &&
              iosClientId.isNotEmpty
          ? iosClientId
          : null,
    );
  }

  /// Maps raw plugin/platform errors to actionable failures. Returns `null`
  /// when the user simply dismissed the account chooser.
  GoogleSignInUnavailable? _mapGoogleError(Object error) {
    final code = error is PlatformException ? error.code.toLowerCase() : '';
    final details = error is PlatformException
        ? '${error.message ?? ''} ${error.details ?? ''}'.toLowerCase()
        : error.toString().toLowerCase();
    final blob = '$code $details';
    final technical = error is PlatformException
        ? 'PlatformException(${error.code}) '
            'message=${error.message} details=${error.details}'
        : error.toString();

    // User dismissed the chooser (Android 12501 / iOS sign_in_canceled).
    if (code == 'sign_in_canceled' ||
        code == 'sign_in_required' ||
        blob.contains('12501') ||
        blob.contains('user_cancel') ||
        blob.contains('canceled') ||
        blob.contains('cancelled')) {
      return null;
    }

    if (code == 'network_error' || blob.contains('network')) {
      return GoogleSignInUnavailable(
        'Impossible de joindre Google. Vérifiez votre connexion internet.',
        kind: GoogleAuthErrorKind.network,
        cause: error,
        technical: technical,
      );
    }

    // 10 = DEVELOPER_ERROR: the package name or signing SHA-1 is missing from
    // the Android OAuth client in Google Cloud.
    if (blob.contains('apiexception: 10') || blob.contains('developer_error')) {
      return GoogleSignInUnavailable(
        'Google refuse cette version de l\'application : son empreinte SHA-1 de signature n\'est pas autorisée. Enregistrez-la dans le client OAuth Android du projet Google Cloud, puis réinstallez l\'application.',
        kind: GoogleAuthErrorKind.configuration,
        cause: error,
        technical: technical,
      );
    }

    // 12500 = SIGN_IN_FAILED. Usually the OAuth consent screen or the Android
    // client configuration is incomplete.
    if (blob.contains('12500')) {
      return GoogleSignInUnavailable(
        'Google n\'a pas pu valider la connexion. Vérifiez le client OAuth Android (package + SHA-1) et l\'écran de consentement Google Cloud.',
        kind: GoogleAuthErrorKind.configuration,
        cause: error,
        technical: technical,
      );
    }

    if (blob.contains('12502') || blob.contains('currently_in_progress')) {
      return GoogleSignInUnavailable(
        'Une connexion Google est déjà en cours. Patientez quelques secondes puis réessayez.',
        kind: GoogleAuthErrorKind.unknown,
        cause: error,
        technical: technical,
      );
    }

    return GoogleSignInUnavailable(
      'Connexion Google impossible. Réessayez dans un instant.',
      kind: GoogleAuthErrorKind.unknown,
      cause: error,
      technical: technical,
    );
  }

  Future<void> _storeSession(Map<String, dynamic> data) async {
    final tokens = data['tokens'] ?? data;
    final accessToken = tokens['accessToken'];
    final refreshToken = tokens['refreshToken'];
    final userMap = data['user'];

    if (accessToken == null) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('access_token', accessToken);
    if (refreshToken != null) {
      await prefs.setString('refresh_token', refreshToken);
    }
    _accessToken = accessToken;

    if (userMap != null) {
      _currentUser = FlexUser.fromMap(userMap);
      await prefs.setString('user_id', _currentUser!.id);
    }
    notifyListeners();
  }

  Future<void> fetchProfile() async {
    try {
      final response = await _api.dio.get('/me');
      if (response.statusCode == 200) {
        final userMap = response.data['data'];
        _currentUser = FlexUser.fromMap(userMap);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Fetch profile error: $e');
      rethrow;
    }
  }

  /// L'utilisateur devient propriétaire (hote) — profil adapté au type.
  Future<void> becomeHote() async {
    try {
      final response = await _api.dio.put('/me/role', data: {'role': 'hote'});
      if (response.statusCode == 200) {
        final userMap = response.data['data'];
        _currentUser = FlexUser.fromMap(userMap);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Become hote error: $e');
      rethrow;
    }
  }

  /// Changement de mot de passe (authentifié).
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    try {
      await _api.dio.put('/auth/password', data: {
        'oldPassword': oldPassword,
        'newPassword': newPassword,
      });
    } catch (e) {
      debugPrint('Change password error: $e');
      rethrow;
    }
  }

  /// Envoie un code OTP de réinitialisation par SMS.
  Future<void> sendPasswordResetOtp(String telephone) async {
    try {
      await _api.dio.post('/auth/otp/send', data: {
        'identifier': telephone,
        'purpose': 'password_reset',
      });
    } catch (e) {
      debugPrint('Send password reset OTP error: $e');
      rethrow;
    }
  }

  /// Réinitialise le mot de passe avec le code OTP reçu par SMS.
  ///
  /// The backend verifies and consumes the code in this single request.
  Future<void> resetPassword({
    required String identifier,
    required String otpCode,
    required String newPassword,
  }) async {
    try {
      await _api.dio.post('/auth/password/reset', data: {
        'identifier': identifier,
        'otpCode': otpCode,
        'newPassword': newPassword,
      });
    } catch (e) {
      debugPrint('Reset password error: $e');
      rethrow;
    }
  }

  /// Révoque toutes les sessions actives de l'utilisateur.
  Future<void> logoutAll() async {
    try {
      await _api.dio.post('/auth/logout/all');
    } catch (e) {
      debugPrint('Logout all error: $e');
    } finally {
      await ApiClient.clearSession();
      _accessToken = null;
      _currentUser = null;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final refreshToken = prefs.getString('refresh_token');
      await _api.dio.post('/auth/logout', data: {
        'refreshToken': refreshToken,
      });
    } catch (e) {
      debugPrint('Logout error on backend: $e');
    } finally {
      // Release push tokens before the access token is cleared.
      try {
        await beforeSignOut?.call();
      } catch (e) {
        debugPrint('Sign-out cleanup ignored: $e');
      }

      // Clear the native Google session too, so the next login can pick a
      // different account instead of silently reusing the previous one.
      try {
        await _googleSignIn?.signOut();
      } catch (e) {
        debugPrint('Google sign-out ignored: $e');
      } finally {
        _googleSignIn = null;
      }

      await ApiClient.clearSession();
      _accessToken = null;
      _currentUser = null;
      notifyListeners();
    }
  }

  /// Alias for signOut — called by ProfileScreen
  Future<void> logout() => signOut();

  Future<void> updateProfile({
    String? nom,
    String? prenom,
    String? telephone,
    String? email,
    String? photoUrl,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (nom != null && nom.isNotEmpty) body['nom'] = nom;
      if (prenom != null && prenom.isNotEmpty) body['prenom'] = prenom;
      if (telephone != null && telephone.isNotEmpty) {
        body['telephone'] = telephone;
      }
      if (email != null) body['email'] = email;
      if (photoUrl != null) body['photoUrl'] = photoUrl;

      final response = await _api.dio.put('/me', data: body);
      if (response.statusCode == 200) {
        final userMap = response.data['data'];
        _currentUser = FlexUser.fromMap(userMap);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Update profile error: $e');
      rethrow;
    }
  }

  Future<void> submitIdentity({
    required String idCardUrl,
    String? birthCertificateUrl,
  }) async {
    try {
      await _api.dio.put('/me/identity', data: {
        'idCardUrl': idCardUrl,
        if (birthCertificateUrl != null)
          'birthCertificateUrl': birthCertificateUrl,
      });
      await fetchProfile();
    } catch (e) {
      debugPrint('Submit identity error: $e');
      rethrow;
    }
  }
}
