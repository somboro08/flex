import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../theme/flex_theme.dart';

/// A reusable bottom sheet that can be shown above any page.
class FlexBottomSheet {
  FlexBottomSheet._();

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String body,
    String? imageUrl,
    String? ctaLabel,
    VoidCallback? onCta,
    bool dismissible = true,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: dismissible,
      isDismissible: dismissible,
      backgroundColor: isDark ? FlexColors.neutral800 : FlexColors.neutral0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(FlexRadius.xl),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: FlexColors.neutral300,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                if (imageUrl != null && imageUrl.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(FlexRadius.lg),
                    child: CachedNetworkImage(
                      imageUrl: imageUrl,
                      height: 170,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                if (imageUrl != null && imageUrl.isNotEmpty)
                  const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(title, style: FlexTextStyles.h3),
                    ),
                    if (dismissible)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  style: FlexTextStyles.body.copyWith(
                    color: FlexColors.neutral500,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    if (dismissible)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          child: const Text('Plus tard'),
                        ),
                      ),
                    if (dismissible && ctaLabel != null && ctaLabel.isNotEmpty)
                      const SizedBox(width: 12),
                    if (ctaLabel != null && ctaLabel.isNotEmpty)
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            onCta?.call();
                          },
                          child: Text(ctaLabel),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
