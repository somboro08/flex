import 'package:flutter/material.dart';
import '../../models/models.dart';

/// Métadonnées partagées entre l'accueil et les pages catégories.
///
/// La même image est ainsi utilisée pour la carte de catégorie de l'accueil
/// et pour le bandeau (hero) en haut de la page correspondante.
class ListingCategory {
  final String label;
  final IconData icon;
  final String count;
  final String route;
  final String imageUrl;
  final String heroSubtitle;
  final bool isBudget;
  final TypeLogement? type;
  final double? maxPrice;

  const ListingCategory({
    required this.label,
    required this.icon,
    required this.count,
    required this.route,
    required this.imageUrl,
    required this.heroSubtitle,
    this.isBudget = false,
    this.type,
    this.maxPrice,
  });
}

class ListingCategories {
  static const location = ListingCategory(
    label: 'Location',
    icon: Icons.home_rounded,
    count: '120+',
    route: 'location',
    imageUrl:
        'https://images.unsplash.com/photo-1522708323590-d24dbb6b0267?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Des logements certifiés près de chez vous',
  );

  static const cohabitation = ListingCategory(
    label: 'Cohabitation',
    icon: Icons.people_rounded,
    count: '45+',
    route: 'cohabitation',
    imageUrl:
        'https://images.unsplash.com/photo-1529156069898-49953e39b3ac?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Partagez un logement et divisez le loyer par 2',
    type: TypeLogement.cohabitation,
  );

  static const courtSejour = ListingCategory(
    label: 'Court séjour',
    icon: Icons.flash_on_rounded,
    count: '80+',
    route: 'court_sejour',
    imageUrl:
        'https://images.unsplash.com/photo-1566073771259-6a8506099945?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Réservation express à prix réduit',
    maxPrice: 10000,
  );

  static const petitBudget = ListingCategory(
    label: '~ 10 000 FCFA',
    icon: Icons.monetization_on_rounded,
    count: '200+',
    route: 'petit_budget',
    imageUrl:
        'https://images.unsplash.com/photo-1598928506311-c55ded91a20c?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Des offres qui respectent votre budget',
    maxPrice: 10000,
  );

  static const villa = ListingCategory(
    label: 'Villa',
    icon: Icons.villa_rounded,
    count: '25+',
    route: 'villa',
    imageUrl:
        'https://images.unsplash.com/photo-1613977257363-707ba9348227?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Villas et logements haut standing',
    type: TypeLogement.villa,
  );

  static const espace = ListingCategory(
    label: 'Espace',
    icon: Icons.event_rounded,
    count: '15+',
    route: 'espace',
    imageUrl:
        'https://images.unsplash.com/photo-1519167758481-83f550bb49b3?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Salles et espaces événementiels certifiés',
    type: TypeLogement.espace,
  );

  static const club = ListingCategory(
    label: 'Club',
    icon: Icons.nightlife_rounded,
    count: '10+',
    route: 'club',
    imageUrl:
        'https://images.unsplash.com/photo-1572116469696-31de0f17cc34?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Clubs et lieux de divertissement',
    type: TypeLogement.club,
  );

  static const budget = ListingCategory(
    label: 'Mon budget',
    icon: Icons.calculate_rounded,
    count: '??',
    route: 'budget',
    imageUrl:
        'https://images.unsplash.com/photo-1554224155-8d04cb21cd6c?w=900&auto=format&fit=crop&q=80',
    heroSubtitle: 'Indiquez votre budget, on trouve les offres adaptées',
    isBudget: true,
  );

  static const all = <ListingCategory>[
    location,
    cohabitation,
    courtSejour,
    petitBudget,
    villa,
    espace,
    club,
    budget,
  ];

  /// Retrouve la catégorie à partir du libellé utilisé dans l'URL.
  static ListingCategory? byLabel(String label) {
    final normalized = label.trim().toLowerCase();
    for (final category in all) {
      if (category.label.toLowerCase() == normalized) return category;
    }
    return null;
  }

  /// Image d'illustration utilisée quand un logement n'a pas de photo.
  static String imageForType(TypeLogement type) {
    switch (type) {
      case TypeLogement.cohabitation:
        return cohabitation.imageUrl;
      case TypeLogement.villa:
        return villa.imageUrl;
      case TypeLogement.espace:
        return espace.imageUrl;
      case TypeLogement.club:
        return club.imageUrl;
      case TypeLogement.chambre:
      case TypeLogement.studio:
      case TypeLogement.appartement:
      case TypeLogement.autre:
        return location.imageUrl;
    }
  }

  static String imageForListing(Listing listing) =>
      imageForType(listing.typeLogement);
}
