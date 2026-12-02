import 'package:flutter/material.dart';
import '../../theme/flex_theme.dart';

/// Vue affichée à la place du contenu privé quand l'utilisateur n'a pas
/// les droits nécessaires (visiteur non connecté ou rôle insuffisant).
class AuthRequiredView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  const AuthRequiredView({
    super.key,
    this.icon = Icons.lock_outline_rounded,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 430),
          padding: const EdgeInsets.all(FlexSpacing.xl),
          decoration: BoxDecoration(
            color: isDark ? FlexColors.neutral800 : Colors.white,
            borderRadius: BorderRadius.circular(FlexRadius.lg),
            border: Border.all(
              color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: FlexColors.primary500.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: FlexColors.primary500, size: 30),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: FlexTextStyles.h3.copyWith(
                  color: isDark ? FlexColors.neutral0 : FlexColors.neutral800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: FlexTextStyles.body.copyWith(
                  color: FlexColors.neutral500,
                  height: 1.4,
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: onAction,
                    child: Text(actionLabel!),
                  ),
                ),
              ],
              if (secondaryLabel != null && onSecondary != null) ...[
                const SizedBox(height: 4),
                TextButton(
                  onPressed: onSecondary,
                  child: Text(secondaryLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
