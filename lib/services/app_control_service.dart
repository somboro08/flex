import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_client.dart';
import '../services/auth_service.dart';

/// Remote app control: maintenance/block state, forced updates and in-app
/// messages (modal, bottom sheet, home card).
///
/// The last server response is cached locally so the block state also applies
/// when the device is offline (the user cannot bypass it by disconnecting).
class AppControlService extends ChangeNotifier {
  AppControlService._();

  static final AppControlService instance = AppControlService._();

  static const appVersion = '1.0.0';

  static const _cacheKey = 'app_config_cache_v1';
  static const _seenKey = 'app_message_seen_ids_v1';

  final _api = ApiClient();

  AppControlConfig control = AppControlConfig.empty();
  List<AppMessageData> messages = [];

  Timer? _timer;
  bool _started = false;
  bool _loading = false;

  bool get isLoading => _loading;

  /// True when the user must be blocked from using the app: an explicit
  /// maintenance block, or a forced update to a newer version.
  bool get isBlocked =>
      control.blocked ||
      (control.forceUpdate && _isOlder(appVersion, control.minVersion));

  List<AppMessageData> get cards =>
      messages.where((m) => m.kind == 'card').toList();

  Future<void> start() async {
    if (_started) {
      await refresh();
      return;
    }
    _started = true;
    await _loadCache();
    await refresh();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 2), (_) => refresh());
  }

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    try {
      final response = await _api.dio.get('/app/config');
      final data = response.data['data'];
      if (data is Map<String, dynamic>) {
        _apply(data);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, jsonEncode(data));
      }
    } catch (e) {
      debugPrint('Unable to refresh app config: $e');
    } finally {
      _loading = false;
    }
  }

  Future<void> _loadCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return;
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic>) _apply(data);
    } catch (e) {
      debugPrint('Unable to load cached app config: $e');
    }
  }

  void _apply(Map<String, dynamic> data) {
    final rawControl = data['control'];
    if (rawControl is Map<String, dynamic>) {
      control = AppControlConfig.fromMap(rawControl);
    }

    final rawMessages = data['messages'];
    if (rawMessages is List) {
      final signedIn = AuthService().isLoggedIn;
      messages = rawMessages
          .whereType<Map>()
          .map((e) => AppMessageData.fromMap(Map<String, dynamic>.from(e)))
          .where((m) => m.isActive && _matchesAudience(m.audience, signedIn))
          .toList();
    }
    notifyListeners();
  }

  static bool _matchesAudience(String audience, bool signedIn) {
    if (audience == 'all' || audience.isEmpty) return true;
    return audience == (signedIn ? 'authenticated' : 'guests');
  }

  /// Returns the first message of [kind] not shown yet, and marks it seen.
  Future<AppMessageData?> takeNext(String kind) async {
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getStringList(_seenKey) ?? const [];
    for (final message in messages.where((m) => m.kind == kind)) {
      if (seen.contains(message.id)) continue;
      final updated = [...seen, message.id];
      await prefs.setStringList(_seenKey, updated);
      return message;
    }
    return null;
  }

  static bool _isOlder(String current, String minimum) {
    if (minimum.trim().isEmpty) return false;
    final a = current.split('.').map(int.tryParse).toList();
    final b = minimum.split('.').map(int.tryParse).toList();
    final length = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final av = i < a.length ? (a[i] ?? 0) : 0;
      final bv = i < b.length ? (b[i] ?? 0) : 0;
      if (av < bv) return true;
      if (av > bv) return false;
    }
    return false;
  }
}

class AppControlConfig {
  final bool blocked;
  final bool forceUpdate;
  final String minVersion;
  final String title;
  final String message;
  final String storeUrl;

  const AppControlConfig({
    required this.blocked,
    required this.forceUpdate,
    required this.minVersion,
    required this.title,
    required this.message,
    required this.storeUrl,
  });

  factory AppControlConfig.empty() => const AppControlConfig(
        blocked: false,
        forceUpdate: false,
        minVersion: '',
        title: 'Flex',
        message: '',
        storeUrl: '',
      );

  factory AppControlConfig.fromMap(Map<String, dynamic> map) {
    return AppControlConfig(
      blocked: map['blocked'] == true,
      forceUpdate: map['forceUpdate'] == true || map['force_update'] == true,
      minVersion: (map['minVersion'] ?? map['min_version'] ?? '').toString(),
      title: (map['title'] ?? 'Flex').toString(),
      message: (map['message'] ?? '').toString(),
      storeUrl: (map['storeUrl'] ?? map['store_url'] ?? '').toString(),
    );
  }
}

class AppMessageData {
  final String id;
  final String kind;
  final String title;
  final String body;
  final String? imageUrl;
  final String? ctaLabel;
  final String? ctaRoute;
  final String audience;
  final bool isActive;
  final int priority;

  const AppMessageData({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.imageUrl,
    this.ctaLabel,
    this.ctaRoute,
    this.audience = 'all',
    this.isActive = true,
    this.priority = 0,
  });

  factory AppMessageData.fromMap(Map<String, dynamic> map) {
    return AppMessageData(
      id: (map['id'] ?? '').toString(),
      kind: (map['kind'] ?? 'card').toString(),
      title: (map['title'] ?? '').toString(),
      body: (map['body'] ?? '').toString(),
      imageUrl: map['imageUrl'] as String? ?? map['image_url'] as String?,
      ctaLabel: map['ctaLabel'] as String? ?? map['cta_label'] as String?,
      ctaRoute: map['ctaRoute'] as String? ?? map['cta_route'] as String?,
      audience: (map['audience'] ?? 'all').toString(),
      isActive: map['isActive'] == true || map['is_active'] == true,
      priority: (map['priority'] as num?)?.toInt() ?? 0,
    );
  }
}
