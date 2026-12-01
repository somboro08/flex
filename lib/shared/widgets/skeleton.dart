import 'package:flutter/material.dart';
import '../../theme/flex_theme.dart';
import '../../core/responsive/breakpoints.dart';

/// Bloc gris animé (effet "skeleton") sans dépendance externe.
class SkeletonBox extends StatefulWidget {
  final double? width;
  final double? height;
  final BorderRadiusGeometry? borderRadius;
  final BoxShape shape;

  const SkeletonBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
  });

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = isDark ? FlexColors.neutral700 : FlexColors.neutral200;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final alpha = 0.45 + (_controller.value * 0.35);
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: base.withValues(alpha: alpha),
            shape: widget.shape,
            borderRadius: widget.shape == BoxShape.rectangle
                ? (widget.borderRadius ?? BorderRadius.circular(8))
                : null,
          ),
        );
      },
    );
  }
}

/// Carte de logement factice affichée pendant le chargement.
class ListingCardSkeleton extends StatelessWidget {
  const ListingCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isDark ? FlexColors.neutral800 : FlexColors.neutral0,
        borderRadius: BorderRadius.circular(FlexRadius.lg),
        border: Border.all(
          color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Expanded(
            child: SkeletonBox(
              width: double.infinity,
              height: double.infinity,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(FlexRadius.lg),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(FlexSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                SkeletonBox(width: 170, height: 16),
                SizedBox(height: 8),
                SkeletonBox(width: 120, height: 12),
                SizedBox(height: 12),
                Row(
                  children: [
                    SkeletonBox(width: 56, height: 20),
                    SizedBox(width: 6),
                    SkeletonBox(width: 72, height: 20),
                  ],
                ),
                SizedBox(height: 16),
                Row(
                  children: [
                    SkeletonBox(width: 40, height: 14),
                    Spacer(),
                    SkeletonBox(width: 86, height: 30),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Grille responsive de cartes squelettes (accueil, recherche, catégories).
class ListingGridSkeleton extends StatelessWidget {
  final int count;
  final double childAspectRatio;
  final EdgeInsetsGeometry? padding;

  const ListingGridSkeleton({
    super.key,
    this.count = 4,
    this.childAspectRatio = 0.95,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final columns = context.isLargeDesktop
        ? 4
        : context.isDesktop
            ? 3
            : context.isTablet
                ? 2
                : 1;
    const spacing = FlexSpacing.md;

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = columns == 1
            ? constraints.maxWidth
            : (constraints.maxWidth - spacing * (columns - 1)) / columns;
        final itemHeight = itemWidth / childAspectRatio;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: List.generate(
            count,
            (_) => SizedBox(
              width: itemWidth,
              height: itemHeight,
              child: const ListingCardSkeleton(),
            ),
          ),
        );
      },
    );

    if (padding == null) return content;
    return Padding(padding: padding!, child: content);
  }
}

/// Ligne compacte factice (résultats budget, favoris, etc.).
class ListingTileSkeleton extends StatelessWidget {
  const ListingTileSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? FlexColors.neutral800 : Colors.white,
        borderRadius: BorderRadius.circular(FlexRadius.lg),
        border: Border.all(
          color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
        ),
      ),
      child: Row(
        children: const [
          SkeletonBox(
            width: 64,
            height: 64,
            borderRadius: BorderRadius.all(Radius.circular(10)),
          ),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 160, height: 14),
                SizedBox(height: 8),
                SkeletonBox(width: 110, height: 11),
                SizedBox(height: 8),
                SkeletonBox(width: 90, height: 14),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
