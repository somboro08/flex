import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_client.dart';
import '../config/google_config.dart';
import '../models/models.dart';

/// Raised when the native Google flow cannot start or returns no usable token.
/// A `false` return value from [AuthService.signInWithGoogle] means the user
/// cancelled the account chooser.
class GoogleSignInUnavailable implements Exception {
  final String message;
  const GoogleSignInUnavailable(this.message);

  @override
  String toString() => message;
}

class AuthService extends ChangeNotifier {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  final _api = ApiClient();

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
  /// Retourne `false` si l'utilisateur ferme le sélecteur de compte, et lève
  /// une [GoogleSignInUnavailable] (ou l'erreur réseau d'origine) en cas de
  /// problème.
  Future<bool> signInWithGoogle() async {
    final idToken = await _requestGoogleIdToken();
    if (idToken == null) {
      return false;
    }

    final response = await _api.dio.post(
      '/auth/google',
      data: {'idToken': idToken},
    );

    if (response.statusCode == 200) {
      await _storeSession(response.data['data']);
      return true;
    }

    throw const GoogleSignInUnavailable(
      'Connexion Google refusée par le serveur.',
    );
  }

  /// Associe un compte Google au compte Flex actuellement connecté.
  ///
  /// Utile pour les comptes créés avec un numéro de téléphone (ou un autre
  /// e-mail) : ils peuvent ensuite se connecter avec Google sans mot de passe.
  /// Retourne `false` si l'utilisateur ferme le sélecteur de compte.
  Future<bool> linkGoogleAccount() async {
    final idToken = await _requestGoogleIdToken();
    if (idToken == null) {
      return false;
    }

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

    throw const GoogleSignInUnavailable(
      'Association Google refusée par le serveur.',
    );
  }

  /// Opens the native Google account picker and returns a fresh ID token, or
  /// `null` when the user dismisses the picker.
  Future<String?> _requestGoogleIdToken() async {
    if (!GoogleConfig.isNativePlatform) {
      throw const GoogleSignInUnavailable(
        'La connexion Google native est disponible sur Android et iOS.',
      );
    }
    if (!GoogleConfig.isConfigured) {
      throw const GoogleSignInUnavailable(
        'La connexion Google n\'est pas configurée sur cette version de l\'application.',
      );
    }

    try {
      final iosClientId = GoogleConfig.iosClientId.trim();
      final googleSignIn = GoogleSignIn(
        scopes: const ['email', 'profile'],
        serverClientId: GoogleConfig.webClientId.trim(),
        clientId: !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.iOS &&
                iosClientId.isNotEmpty
            ? iosClientId
            : null,
      );

      // Ne pas appeler signOut() avant chaque tentative : Google affiche
      // directement le sélecteur de comptes et le flux reste fluide.
      final account = await googleSignIn.signIn();
      if (account == null) {
        return null;
      }

      final authentication = await account.authentication;
      final idToken = authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw const GoogleSignInUnavailable(
          'Google n\'a pas fourni de jeton. Vérifiez le client OAuth Android et son SHA-1.',
        );
      }
      return idToken;
    } on GoogleSignInUnavailable {
      rethrow;
    } catch (error) {
      debugPrint('Google native sign-in error: $error');
      final details = error.toString().toLowerCase();
      if (details.contains('cancel') || details.contains('sign_in_canceled')) {
        return null;
      }
      if (details.contains('network')) {
        throw const GoogleSignInUnavailable(
          'Impossible de joindre Google. Vérifiez votre connexion internet.',
        );
      }
      throw const GoogleSignInUnavailable(
        'Connexion Google impossible. Réessayez dans un instant.',
      );
    }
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
      // Clear the native Google session too, so the next login can pick a
      // different account instead of silently reusing the previous one.
      try {
        if (GoogleConfig.isNativePlatform && GoogleConfig.isConfigured) {
          await GoogleSignIn(
            serverClientId: GoogleConfig.webClientId.trim(),
          ).signOut();
        }
      } catch (e) {
        debugPrint('Google sign-out ignored: $e');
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
      if (telephone != null && telephone.isNotEmpty) body['telephone'] = telephone;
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
        if (birthCertificateUrl != null) 'birthCertificateUrl': birthCertificateUrl,
      });
      await fetchProfile();
    } catch (e) {
      debugPrint('Submit identity error: $e');
      rethrow;
    }
  }
}
