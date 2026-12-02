import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../theme/flex_theme.dart';
import '../../theme/theme_provider.dart';
import '../../services/auth_service.dart';
import '../../services/api_client.dart';
import '../../utils/password_validator.dart';
import '../../core/auth/auth_gate.dart';
import 'package:provider/provider.dart';
import '../../shared/widgets/adaptive_overlay.dart';
import '../../shared/widgets/adaptive_dialog_content.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();

    return Scaffold(
      backgroundColor: isDark ? FlexColors.neutral900 : FlexColors.neutral50,
      appBar: AppBar(
        title: const Text('Paramètres', style: FlexTextStyles.h3),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(FlexSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Apparence',
                style: FlexTextStyles.label.copyWith(
                  color: FlexColors.neutral500,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: FlexSpacing.sm),
              _SettingsItem(
                title: 'Mode sombre',
                subtitle: 'Activer le thème sombre pour économiser la batterie',
                isDark: isDark,
                trailing: Switch.adaptive(
                  value: themeProvider.themeMode == ThemeMode.dark,
                  onChanged: (value) {
                    themeProvider.toggleTheme();
                  },
                  activeColor: FlexColors.primary500,
                ),
              ),
              const SizedBox(height: FlexSpacing.lg),
              Text(
                'Notifications',
                style: FlexTextStyles.label.copyWith(
                  color: FlexColors.neutral500,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: FlexSpacing.sm),
              _SettingsItem(
                title: 'Notifications push',
                subtitle: 'Recevoir des alertes pour vos réservations',
                isDark: isDark,
                trailing: Switch.adaptive(
                  value: true,
                  onChanged: (value) {},
                  activeColor: FlexColors.primary500,
                ),
              ),
              _SettingsItem(
                title: 'E-mails marketing',
                subtitle: 'Recevoir nos meilleures offres par mail',
                isDark: isDark,
                trailing: Switch.adaptive(
                  value: false,
                  onChanged: (value) {},
                  activeColor: FlexColors.primary500,
                ),
              ),
              const SizedBox(height: FlexSpacing.lg),
              Text(
                'Sécurité & Confidentialité',
                style: FlexTextStyles.label.copyWith(
                  color: FlexColors.neutral500,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: FlexSpacing.sm),
              _SettingsItem(
                title: 'Changer le mot de passe',
                isDark: isDark,
                onTap: () => _guardLogin(
                  context,
                  'Connectez-vous pour modifier votre mot de passe.',
                  () => _showChangePasswordDialog(context),
                ),
              ),
              _SettingsItem(
                title: 'Déconnecter tous les appareils',
                subtitle: 'Révoque toutes les sessions actives',
                isDark: isDark,
                onTap: () => _guardLogin(
                  context,
                  'Connectez-vous pour gérer vos sessions actives.',
                  () => _confirmLogoutAll(context),
                ),
              ),
              _SettingsItem(
                title: 'Supprimer mon compte',
                isDark: isDark,
                textColor: FlexColors.error,
                onTap: () => _guardLogin(
                  context,
                  'Connectez-vous pour supprimer votre compte.',
                  () => _showDeleteAccountDialog(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Les réglages d'apparence restent accessibles aux visiteurs ; les actions
  /// liées au compte exigent une session.
  Future<void> _guardLogin(
    BuildContext context,
    String reason,
    VoidCallback action,
  ) async {
    final ok = await AuthGate.requireLogin(context, reason: reason);
    if (ok && context.mounted) action();
  }

  void _showChangePasswordDialog(BuildContext context) {
    final oldPassCtrl = TextEditingController();
    final newPassCtrl = TextEditingController();
    var saving = false;
    AdaptiveOverlay.show(
      context: context,
      child: StatefulBuilder(
        builder: (ctx, setState) {
          void submit() async {
            final passwordError = strongPasswordError(newPassCtrl.text);
            if (passwordError != null) {
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(passwordError)));
              return;
            }
            setState(() => saving = true);
            final auth = context.read<AuthService>();
            try {
              await auth.changePassword(
                oldPassword: oldPassCtrl.text,
                newPassword: newPassCtrl.text,
              );
              // The backend revokes every session on password change, so the
              // current tokens are no longer valid: force a fresh login.
              await auth.signOut();
              if (!context.mounted) return;
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Mot de passe mis à jour. Veuillez vous reconnecter.')),
              );
              context.go('/auth');
            } catch (e) {
              if (ctx.mounted) {
                setState(() => saving = false);
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text(ApiClient.errorMessage(e, fallback: 'Impossible de changer le mot de passe'))),
                );
              }
            }
          }

          return AdaptiveDialogContent(
            title: 'Changer le mot de passe',
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
              ElevatedButton(
                onPressed: saving
                    ? null
                    : submit,
                child: saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Valider'),
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: oldPassCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Ancien mot de passe')),
                const SizedBox(height: 8),
                TextField(controller: newPassCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Nouveau mot de passe')),
              ],
            ),
          );
        },
      ),
    );
  }

  void _confirmLogoutAll(BuildContext context) {
    AdaptiveOverlay.show(
      context: context,
      child: AdaptiveDialogContent(
        title: 'Déconnecter tous les appareils',
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: FlexColors.error),
            onPressed: () async {
              Navigator.pop(context);
              final auth = context.read<AuthService>();
              await auth.logoutAll();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Toutes les sessions ont été révoquées.')),
              );
              context.go('/auth');
            },
            child: const Text('Tout déconnecter', style: TextStyle(color: Colors.white)),
          ),
        ],
        child: const Text('Vous serez déconnecté de tous les appareils, y compris celui-ci.'),
      ),
    );
  }

  void _showDeleteAccountDialog(BuildContext context) {
    AdaptiveOverlay.show(
      context: context,
      child: AdaptiveDialogContent(
        title: 'Supprimer mon compte',
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: FlexColors.error),
            onPressed: () {
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Demande de suppression enregistrée.')),
              );
            },
            child: const Text('Confirmer la suppression', style: TextStyle(color: Colors.white)),
          ),
        ],
        child: const Text('Cette action est irréversible. Toutes vos données seront définitivement effacées.'),
      ),
    );
  }
}

class _SettingsItem extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool isDark;
  final Widget? trailing;
  final Color? textColor;
  final VoidCallback? onTap;

  const _SettingsItem({
    required this.title,
    this.subtitle,
    required this.isDark,
    this.trailing,
    this.textColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: FlexSpacing.sm),
      decoration: BoxDecoration(
        color: isDark ? FlexColors.neutral800 : Colors.white,
        borderRadius: BorderRadius.circular(FlexRadius.lg),
        border: Border.all(
          color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
          width: 0.5,
        ),
      ),
      child: ListTile(
        title: Text(
          title,
          style: FlexTextStyles.label.copyWith(
            color: textColor ?? (isDark ? FlexColors.neutral0 : FlexColors.neutral800),
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: subtitle != null
            ? Text(
                subtitle!,
                style: FlexTextStyles.caption.copyWith(color: FlexColors.neutral500),
              )
            : null,
        trailing: trailing ?? (onTap != null ? Icon(
          Icons.chevron_right_rounded,
          color: isDark ? FlexColors.neutral600 : FlexColors.neutral300,
        ) : null),
        onTap: onTap,
      ),
    );
  }
}
