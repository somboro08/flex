import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../theme/flex_theme.dart';

/// A reusable modal that can be shown above any page. Its content comes from
/// the remote app configuration (announcements, promotions, feature news).
class FlexModal {
  FlexModal._();

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String body,
    String? imageUrl,
    String? ctaLabel,
    VoidCallback? onCta,
    bool dismissible = true,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: dismissible,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        return Dialog(
          backgroundColor:
              isDark ? FlexColors.neutral800 : FlexColors.neutral0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FlexRadius.xl),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (imageUrl != null && imageUrl.isNotEmpty)
                    ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(FlexRadius.xl),
                      ),
                      child: CachedNetworkImage(
                        imageUrl: imageUrl,
                        height: 180,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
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
                                onPressed: () =>
                                    Navigator.of(dialogContext).pop(),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          body,
                          style: FlexTextStyles.body.copyWith(
                            color: FlexColors.neutral500,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (dismissible)
                              TextButton(
                                onPressed: () =>
                                    Navigator.of(dialogContext).pop(),
                                child: const Text('Plus tard'),
                              ),
                            if (ctaLabel != null && ctaLabel.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: () {
                                  Navigator.of(dialogContext).pop();
                                  onCta?.call();
                                },
                                child: Text(ctaLabel),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
