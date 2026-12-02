import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../shared/widgets/adaptive_overlay.dart';
import '../../shared/widgets/adaptive_dialog_content.dart';

/// Règles d'accès centralisées liées à la session et au rôle.
///
/// Un visiteur (non connecté) peut naviguer librement dans l'application,
/// mais toute action nécessitant une identité (réserver, contacter, payer,
/// publier, etc.) doit passer par [requireLogin]. Les écrans réservés aux
/// propriétaires passent par [requireOwner].
class AuthGate {
  AuthGate._();

  static AuthService get _auth => AuthService();

  static bool get isGuest => !_auth.isLoggedIn;
  static FlexUser? get user => _auth.currentUser;
  static bool get isHote => user?.role == UserRole.hote;
  static bool get isAgent => user?.role == UserRole.agent;
  static bool get isOwner => isHote || isAgent;

  static String _currentLocation(BuildContext context) {
    try {
      return GoRouterState.of(context).uri.toString();
    } catch (_) {
      return '/home';
    }
  }

  /// Renvoie `true` si l'utilisateur est connecté.
  ///
  /// Sinon, affiche une invitation à se connecter puis redirige vers /auth
  /// en conservant la destination courante pour y revenir après connexion.
  static Future<bool> requireLogin(
    BuildContext context, {
    String? reason,
    String? redirect,
  }) async {
    if (_auth.isLoggedIn) return true;

    final target = redirect ?? _currentLocation(context);
    final go = await AdaptiveOverlay.show<bool>(
      context: context,
      child: AdaptiveDialogContent(
        title: 'Connexion requise',
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Plus tard'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Se connecter'),
          ),
        ],
        child: Text(
          reason ??
              'Créez un compte ou connectez-vous pour effectuer cette action.',
        ),
      ),
    );

    if (go == true && context.mounted) {
      context.push('/auth?redirect=${Uri.encodeComponent(target)}');
    }
    return false;
  }

  /// Vérifie qu'un utilisateur est connecté ET propriétaire (ou agent).
  static Future<bool> requireOwner(
    BuildContext context, {
    String? reason,
  }) async {
    if (!_auth.isLoggedIn) {
      return requireLogin(
        context,
        reason: reason ??
            'Connectez-vous avec un compte propriétaire pour gérer vos logements.',
      );
    }
    if (isOwner) return true;

    await AdaptiveOverlay.show<void>(
      context: context,
      child: AdaptiveDialogContent(
        title: 'Espace propriétaire',
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fermer'),
          ),
        ],
        child: Text(
          reason ??
              'Cet espace est réservé aux propriétaires. Activez le mode propriétaire depuis votre profil pour publier et gérer vos logements.',
        ),
      ),
    );
    return false;
  }
}
