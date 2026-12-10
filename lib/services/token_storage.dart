import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Central place for the JWT session.
///
/// Access and refresh tokens are kept in the platform secure store:
/// * Android: EncryptedSharedPreferences backed by the Keystore,
/// * iOS: Keychain,
/// * Web: WebCrypto-encrypted IndexedDB.
///
/// Older builds stored the same keys as plaintext in SharedPreferences. On the
/// first read the value is migrated into the secure store and removed from the
/// legacy location. If the secure store is unavailable (e.g. a desktop Linux
/// machine without a keyring) reads/writes transparently fall back to
/// SharedPreferences so development builds keep working.
class TokenStorage {
  TokenStorage._();

  static const _accessTokenKey = 'access_token';
  static const _refreshTokenKey = 'refresh_token';
  static const _userIdKey = 'user_id';

  static const FlutterSecureStorage _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      // A corrupted keystore entry must not brick the app: drop it and ask the
      // user to sign in again instead of throwing on every launch.
      resetOnError: true,
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    webOptions: WebOptions(
      dbName: 'flex_secure_storage',
      publicKey: 'flex_secure_storage_key',
    ),
  );

  static Future<String?> readAccessToken() => _read(_accessTokenKey);

  static Future<String?> readRefreshToken() => _read(_refreshTokenKey);

  static Future<void> saveTokens({
    required String accessToken,
    String? refreshToken,
  }) async {
    await _write(_accessTokenKey, accessToken);
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await _write(_refreshTokenKey, refreshToken);
    }
  }

  static Future<void> saveRefreshToken(String refreshToken) =>
      _write(_refreshTokenKey, refreshToken);

  static Future<void> saveUserId(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userIdKey, userId);
  }

  static Future<String?> readUserId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_userIdKey);
  }

  static Future<void> clear() async {
    for (final key in const [_accessTokenKey, _refreshTokenKey]) {
      try {
        await _secure.delete(key: key);
      } catch (e) {
        debugPrint('Secure storage delete failed for $key: $e');
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accessTokenKey);
    await prefs.remove(_refreshTokenKey);
    await prefs.remove(_userIdKey);
  }

  static Future<String?> _read(String key) async {
    try {
      final value = await _secure.read(key: key);
      if (value != null && value.isNotEmpty) {
        return value;
      }
    } catch (e) {
      debugPrint('Secure storage read failed for $key: $e');
    }

    // Legacy plaintext fallback + one-time migration.
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(key);
    if (legacy == null || legacy.isEmpty) {
      return null;
    }
    try {
      await _secure.write(key: key, value: legacy);
      await prefs.remove(key);
    } catch (e) {
      debugPrint('Secure storage migration failed for $key: $e');
    }
    return legacy;
  }

  static Future<void> _write(String key, String value) async {
    try {
      await _secure.write(key: key, value: value);
      // Never leave a duplicate plaintext copy behind.
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(key)) {
        await prefs.remove(key);
      }
      return;
    } catch (e) {
      debugPrint('Secure storage write failed for $key: $e');
    }

    // Last-resort fallback so a broken keyring does not log the user out on
    // every restart. Tokens are still better protected than not persisted.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }
}
