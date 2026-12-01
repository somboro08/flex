import 'package:flutter/material.dart';
import '../../core/data/listing_categories.dart';
import '../../models/models.dart';
import '../../theme/flex_theme.dart';
import 'skeleton.dart';

/// Photo d'un logement avec repli automatique.
///
/// - utilise la première URL valide de [Listing.photos] ;
/// - si le logement n'a pas de photo, affiche l'image de sa catégorie ;
/// - affiche un squelette pendant le chargement ;
/// - affiche une icône si l'image distante est introuvable.
class ListingPhoto extends StatelessWidget {
  final Listing listing;
  final BoxFit fit;
  final IconData placeholderIcon;
  final BorderRadius? borderRadius;

  const ListingPhoto({
    super.key,
    required this.listing,
    this.fit = BoxFit.cover,
    this.placeholderIcon = Icons.home_rounded,
    this.borderRadius,
  });

  String get _imageUrl {
    for (final photo in listing.photos) {
      final url = photo.trim();
      if (url.isNotEmpty) return url;
    }
    return ListingCategories.imageForListing(listing);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget image = Image.network(
      _imageUrl,
      fit: fit,
      width: double.infinity,
      height: double.infinity,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const SkeletonBox(
          width: double.infinity,
          height: double.infinity,
          borderRadius: BorderRadius.zero,
        );
      },
      errorBuilder: (_, __, ___) => _placeholder(isDark),
    );

    if (borderRadius != null) {
      image = ClipRRect(borderRadius: borderRadius!, child: image);
    }
    return image;
  }

  Widget _placeholder(bool isDark) {
    return Container(
      color: isDark ? FlexColors.neutral700 : FlexColors.neutral100,
      child: Center(
        child: Icon(
          placeholderIcon,
          color: isDark ? FlexColors.neutral500 : FlexColors.neutral300,
          size: 28,
        ),
      ),
    );
  }
}
