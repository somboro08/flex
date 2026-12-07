import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_control_service.dart';
import '../../theme/flex_theme.dart';

/// Home card used for announcements, feature news and promotions.
class FlexPromoCard extends StatelessWidget {
  final String title;
  final String body;
  final String? imageUrl;
  final String? ctaLabel;
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;

  const FlexPromoCard({
    super.key,
    required this.title,
    required this.body,
    this.imageUrl,
    this.ctaLabel,
    this.onTap,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isDark ? FlexColors.neutral800 : Colors.white,
        borderRadius: BorderRadius.circular(FlexRadius.lg),
        border: Border.all(
          color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: InkWell(
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (imageUrl != null && imageUrl!.isNotEmpty)
              SizedBox(
                width: 104,
                child: CachedNetworkImage(
                  imageUrl: imageUrl!,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => Container(
                    color: FlexColors.primary100,
                    child: const Icon(
                      Icons.campaign_rounded,
                      color: FlexColors.primary500,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: FlexTextStyles.label.copyWith(
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? FlexColors.neutral0
                                  : FlexColors.neutral800,
                            ),
                          ),
                        ),
                        if (onDismiss != null)
                          InkResponse(
                            onTap: onDismiss,
                            radius: 18,
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: FlexColors.neutral400,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: FlexTextStyles.caption.copyWith(
                        color: FlexColors.neutral500,
                      ),
                    ),
                    if (ctaLabel != null && ctaLabel!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        ctaLabel!,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: FlexColors.primary500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Reads the remote configuration and displays the highest priority home card.
class HomePromoBanner extends StatefulWidget {
  const HomePromoBanner({super.key});

  @override
  State<HomePromoBanner> createState() => _HomePromoBannerState();
}

class _HomePromoBannerState extends State<HomePromoBanner> {
  final Set<String> _dismissed = {};

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppControlService.instance,
      builder: (context, _) {
        final cards = AppControlService.instance.cards
            .where((m) => !_dismissed.contains(m.id))
            .toList();
        if (cards.isEmpty) return const SizedBox.shrink();
        final card = cards.first;

        return Padding(
          padding: const EdgeInsets.only(bottom: FlexSpacing.md),
          child: FlexPromoCard(
            title: card.title,
            body: card.body,
            imageUrl: card.imageUrl,
            ctaLabel: card.ctaLabel,
            onTap: () => _open(context, card.ctaRoute),
            onDismiss: () => setState(() => _dismissed.add(card.id)),
          ),
        );
      },
    );
  }

  Future<void> _open(BuildContext context, String? route) async {
    if (route == null || route.trim().isEmpty) return;
    final target = route.trim();
    if (target.startsWith('/')) {
      context.push(target);
      return;
    }
    final uri = Uri.tryParse(target);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}
