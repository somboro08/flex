import 'package:flutter/foundation.dart';
import '../services/api_client.dart';
import '../models/models.dart';

/// Petite entrée de cache en mémoire avec horodatage.
class _CacheEntry<T> {
  final T value;
  final DateTime savedAt;

  _CacheEntry(this.value) : savedAt = DateTime.now();

  bool get isFresh =>
      DateTime.now().difference(savedAt) < ListingRepository.cacheTtl;
}

class ListingRepository {
  final _api = ApiClient();

  /// Durée pendant laquelle les données sont considérées comme fraîches.
  /// Passé ce délai, la prochaine ouverture d'écran rafraîchit en arrière-plan.
  static const Duration cacheTtl = Duration(minutes: 5);

  // Caches partagés entre toutes les instances (les écrans créent leur propre
  // ListingRepository, on veut donc que le cache soit statique).
  static final Map<String, _CacheEntry<List<Listing>>> _listingsCache = {};
  static final Map<String, _CacheEntry<Map<String, dynamic>?>> _statsCache = {};
  static final Map<String, _CacheEntry<Listing>> _listingByIdCache = {};

  String _listingsKey({
    String? ville,
    String? search,
    double? prixMin,
    double? prixMax,
    bool? certifiedOnly,
    String? type,
  }) {
    return [
      ville ?? '',
      search ?? '',
      prixMin?.toString() ?? '',
      prixMax?.toString() ?? '',
      certifiedOnly == true ? '1' : '0',
      type ?? '',
    ].join('|');
  }

  /// Retourne immédiatement les logements déjà connus (même périmés), sans
  /// appel réseau. Utile pour afficher du contenu instantanément.
  List<Listing>? peekListings({
    String? ville,
    String? search,
    double? prixMin,
    double? prixMax,
    bool? certifiedOnly,
    String? type,
  }) {
    return _listingsCache[_listingsKey(
      ville: ville,
      search: search,
      prixMin: prixMin,
      prixMax: prixMax,
      certifiedOnly: certifiedOnly,
      type: type,
    )]?.value;
  }

  /// Indique si les données en cache sont encore fraîches (pas besoin de
  /// refaire un appel réseau).
  bool hasFreshListings({
    String? ville,
    String? search,
    double? prixMin,
    double? prixMax,
    bool? certifiedOnly,
    String? type,
  }) {
    return _listingsCache[_listingsKey(
          ville: ville,
          search: search,
          prixMin: prixMin,
          prixMax: prixMax,
          certifiedOnly: certifiedOnly,
          type: type,
        )]?.isFresh ??
        false;
  }

  /// Fetch all public listings with optional filters.
  ///
  /// Par défaut, un cache mémoire de [cacheTtl] est utilisé pour éviter de
  /// recharger les mêmes données à chaque retour sur un écran. Utiliser
  /// `forceRefresh: true` (tirer pour rafraîchir) pour forcer l'appel API.
  Future<List<Listing>> getListings({
    String? ville,
    String? search,
    double? prixMin,
    double? prixMax,
    bool? certifiedOnly,
    String? type,
    bool forceRefresh = false,
  }) async {
    final key = _listingsKey(
      ville: ville,
      search: search,
      prixMin: prixMin,
      prixMax: prixMax,
      certifiedOnly: certifiedOnly,
      type: type,
    );
    final cached = _listingsCache[key];
    if (!forceRefresh && cached != null && cached.isFresh) {
      return cached.value;
    }

    try {
      final queryParams = <String, dynamic>{};
      if (ville != null && ville.isNotEmpty) queryParams['ville'] = ville;
      if (search != null && search.isNotEmpty) queryParams['search'] = search;
      if (prixMin != null) queryParams['min_prix'] = prixMin;
      if (prixMax != null) queryParams['max_prix'] = prixMax;
      if (certifiedOnly == true) queryParams['certified'] = 'true';
      if (type != null && type.isNotEmpty) queryParams['type'] = type;

      final response = await _api.dio.get('/listings', queryParameters: queryParams);

      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is List) {
          final listings =
              data.map((item) => Listing.fromMap(_normalizeListingJson(item))).toList();
          _listingsCache[key] = _CacheEntry(listings);
          return listings;
        }
      }
      return cached?.value ?? [];
    } catch (e) {
      debugPrint('Error fetching listings: $e');
      // En cas d'erreur réseau, on garde les données périmées si disponibles.
      if (cached != null) return cached.value;
      rethrow;
    }
  }

  /// Statistiques publiques: counts par type + total
  Future<Map<String, dynamic>?> getStats({bool forceRefresh = false}) async {
    const key = 'stats';
    final cached = _statsCache[key];
    if (!forceRefresh && cached != null && cached.isFresh) {
      return cached.value;
    }
    try {
      final response = await _api.dio.get('/listings/stats');
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is Map) {
          final stats = Map<String, dynamic>.from(data);
          _statsCache[key] = _CacheEntry(stats);
          return stats;
        }
      }
      return cached?.value;
    } catch (e) {
      debugPrint('Error fetching listing stats: $e');
      if (cached != null) return cached.value;
      rethrow;
    }
  }

  /// Fetch a single listing by ID (mis en cache par identifiant).
  Future<Listing?> getListingById(String id, {bool forceRefresh = false}) async {
    final cached = _listingByIdCache[id];
    if (!forceRefresh && cached != null && cached.isFresh) {
      return cached.value;
    }
    try {
      final response = await _api.dio.get('/listings/$id');
      if (response.statusCode == 200) {
        final data = response.data['data'];
        final listing = Listing.fromMap(_normalizeListingJson(data));
        _listingByIdCache[id] = _CacheEntry(listing);
        return listing;
      }
      return cached?.value;
    } catch (e) {
      debugPrint('Error fetching listing: $e');
      if (cached != null) return cached.value;
      rethrow;
    }
  }

  /// Create a new listing (host only)
  Future<Listing?> createListing(Map<String, dynamic> listingData) async {
    try {
      final response = await _api.dio.post('/listings', data: listingData);
      if (response.statusCode == 201) {
        invalidateCache();
        return Listing.fromMap(_normalizeListingJson(response.data['data']));
      }
      return null;
    } catch (e) {
      debugPrint('Error creating listing: $e');
      rethrow;
    }
  }

  /// Update an existing listing
  Future<Listing?> updateListing(String id, Map<String, dynamic> data) async {
    try {
      final response = await _api.dio.put('/listings/$id', data: data);
      if (response.statusCode == 200) {
        invalidateCache();
        return Listing.fromMap(_normalizeListingJson(response.data['data']));
      }
      return null;
    } catch (e) {
      debugPrint('Error updating listing: $e');
      rethrow;
    }
  }

  /// Delete a listing
  Future<bool> deleteListing(String id) async {
    try {
      final response = await _api.dio.delete('/listings/$id');
      if (response.statusCode == 200) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Error deleting listing: $e');
      rethrow;
    }
  }

  /// Fetch host's own listings
  Future<List<Listing>> getMyListings() async {
    try {
      final response = await _api.dio.get('/listings/mine');
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is List) {
          return data.map((item) => Listing.fromMap(_normalizeListingJson(item))).toList();
        }
      }
      return [];
    } catch (e) {
      debugPrint('Error fetching my listings: $e');
      rethrow;
    }
  }

  /// Vide le cache (après création/modification/suppression d'un logement).
  void invalidateCache() {
    _listingsCache.clear();
    _statsCache.clear();
    _listingByIdCache.clear();
  }

  /// Normalize Go snake_case JSON keys to Flutter camelCase keys
  Map<String, dynamic> _normalizeListingJson(Map<String, dynamic> json) {
    return {
      'id': json['id'] ?? '',
      'hoteId': json['hoteId'] ?? json['hote_id'] ?? '',
      'titre': json['titre'] ?? '',
      'description': json['description'] ?? '',
      'typeLogement': json['typeLogement'] ?? json['type_logement'] ?? 'chambre',
      'ville': json['ville'] ?? '',
      'quartier': json['quartier'] ?? '',
      'adresse': json['adresse'] ?? '',
      'latitude': json['latitude'] ?? 0.0,
      'longitude': json['longitude'] ?? 0.0,
      'prixParNuit': json['prixParNuit'] ?? json['prix_par_nuit'] ?? 0.0,
      'nombreChambres': json['nombreChambres'] ?? json['nombre_chambres'] ?? 1,
      'photos': json['photos'] ?? [],
      'equipements': json['equipements'] ?? [],
      'certification': json['certification'] ?? 'pending',
      'note': json['note'] ?? 0.0,
      'nombreAvis': json['nombreAvis'] ?? json['nombre_avis'] ?? 0,
      'isDisponible': json['isDisponible'] ?? json['is_disponible'] ?? true,
      'createdAt': json['createdAt'] ?? json['created_at'] ?? '',
    };
  }
}
