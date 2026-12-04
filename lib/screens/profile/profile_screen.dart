import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../theme/flex_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/api_client.dart';
import '../../core/auth/auth_gate.dart';
import '../../core/responsive/breakpoints.dart';
import '../../core/responsive/content_container.dart';
import '../../shared/widgets/adaptive_overlay.dart';
import '../../shared/widgets/adaptive_dialog_content.dart';
import '../../widgets/auth/google_sign_in_sheet.dart';
import '../../widgets/auth/google_g_mark.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  /// Image de fond du bandeau supérieur (couvre aussi l'AppBar).
  static const _bannerUrl =
      'https://images.unsplash.com/photo-1600585154340-be6161a56a0c?w=1200&auto=format&fit=crop&q=80';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = context.watch<AuthService>();
    final user = auth.currentUser;

    return Scaffold(
      backgroundColor: isDark ? FlexColors.neutral900 : FlexColors.neutral50,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text('Profil', style: FlexTextStyles.h3),
        centerTitle: !context.isDesktop,
        automaticallyImplyLeading: false,
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: Colors.white,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        flexibleSpace: IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.50),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        actions: [
          Tooltip(
            message: 'Paramètres',
            child: IconButton(
              icon: const Icon(Icons.settings_outlined, color: Colors.white),
              onPressed: () => context.push('/settings'),
            ),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _ProfileBanner(isDark: isDark)),
          SliverToBoxAdapter(
            child: AdaptiveContentContainer(
              maxWidth: 800,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (user == null) ...[
                    _buildGuestCard(context, isDark),
                    const SizedBox(height: 8),
                    _buildMenuSection(context, isDark, null),
                  ] else ...[
                    _buildProfileCard(context, isDark, user),
                    const SizedBox(height: 8),
                    _buildRoleActions(context, isDark, user),
                    const SizedBox(height: 8),
                    _buildMenuSection(context, isDark, user),
                  ],
                  const SizedBox(height: 32),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Carte invité ──────────────────────────────────────────
  Widget _buildGuestCard(BuildContext context, bool isDark) {
    return _SurfaceCard(
      isDark: isDark,
      child: Column(
        children: [
          const CircleAvatar(
            radius: 32,
            backgroundColor: FlexColors.primary100,
            child: Icon(Icons.person_outline_rounded,
                color: FlexColors.primary500, size: 28),
          ),
          const SizedBox(height: 12),
          Text(
            'Vous explorez en invité',
            textAlign: TextAlign.center,
            style: FlexTextStyles.h2.copyWith(
              color: isDark ? FlexColors.neutral0 : FlexColors.neutral800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Parcourez librement les logements. Connectez-vous seulement '
            'lorsque vous voulez réserver, contacter un hôte ou gérer vos annonces.',
            textAlign: TextAlign.center,
            style: FlexTextStyles.body.copyWith(
              color: FlexColors.neutral500,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => context.push('/auth'),
              child: const Text('Se connecter / S\'inscrire'),
            ),
          ),
        ],
      ),
    );
  }

  // ── Carte profil en 3 lignes ──────────────────────────────
  Widget _buildProfileCard(BuildContext context, bool isDark, FlexUser user) {
    final fullName = user.fullName.trim().isEmpty ? '—' : user.fullName;
    final initials =
        fullName.length >= 2 ? fullName.substring(0, 2).toUpperCase() : '?';

    return _SurfaceCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Ligne 1 — avatar + identité (le nom passe sur 2 lignes max).
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: FlexColors.primary100,
                    child: Text(
                      initials,
                      style: FlexTextStyles.h2
                          .copyWith(color: FlexColors.primary500),
                    ),
                  ),
                  if (user.isVerified)
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          color: FlexColors.success,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.check,
                            size: 10, color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fullName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: FlexTextStyles.h2.copyWith(
                        color: isDark
                            ? FlexColors.neutral0
                            : FlexColors.neutral800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _RoleBadge(label: user.roleLabel),
                        if (user.isVerified)
                          const _RoleBadge(
                            label: 'Vérifié',
                            color: FlexColors.success,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Ligne 2 — coordonnées, une info par ligne avec ellipse.
          if (user.telephone.isNotEmpty)
            _InfoLine(icon: Icons.phone_outlined, text: user.telephone),
          if (user.email != null && user.email!.isNotEmpty) ...[
            const SizedBox(height: 6),
            _InfoLine(icon: Icons.email_outlined, text: user.email!),
          ],
          const SizedBox(height: 16),
          // Connexion Google : permet aux comptes existants (téléphone ou
          // autre e-mail) de se connecter sans mot de passe.
          if (user.googleLinked)
            Row(
              children: [
                const Icon(Icons.check_circle_rounded,
                    size: 18, color: FlexColors.success),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Compte Google associé — connexion sans mot de passe',
                    style: FlexTextStyles.caption.copyWith(
                      color: FlexColors.neutral500,
                    ),
                  ),
                ),
              ],
            )
          else
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _linkGoogleAccount(context),
                icon: const GoogleGMark(size: 18),
                label: const Text('Associer mon compte Google'),
              ),
            ),
          const SizedBox(height: 10),
          // Ligne 3 — action pleine largeur (plus de compression du nom).
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _showEditProfileDialog(context, user),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Modifier mon profil'),
            ),
          ),
        ],
      ),
    );
  }

  // ── Actions selon le rôle ─────────────────────────────────
  Widget _buildRoleActions(BuildContext context, bool isDark, FlexUser user) {
    if (user.role == UserRole.hote) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: FlexSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: _RoleActionCard(
                icon: Icons.dashboard_rounded,
                label: 'Tableau de bord',
                onTap: () => context.push('/hote-dashboard'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _RoleActionCard(
                icon: Icons.home_work_rounded,
                label: 'Logements',
                onTap: () => context.push('/hote-rentals'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _RoleActionCard(
                icon: Icons.event_available_rounded,
                label: 'Visites',
                onTap: () => context.push('/hote-visits'),
              ),
            ),
          ],
        ),
      );
    }

    if (user.role == UserRole.agent) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: FlexSpacing.md),
        child: _RoleActionCard(
          icon: Icons.fact_check_rounded,
          label: 'Audit terrain',
          onTap: () => ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text(
                    'Sélectionnez un logement en attente depuis la liste des annonces')),
          ),
        ),
      );
    }

    // Voyageur → proposition de devenir propriétaire.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FlexSpacing.md),
      child: GestureDetector(
        onTap: () => _confirmBecomeHote(context),
        child: Container(
          padding: const EdgeInsets.all(FlexSpacing.md),
          decoration: BoxDecoration(
            color: FlexColors.primary500.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(FlexRadius.lg),
            border: Border.all(color: FlexColors.primary500.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: FlexColors.primary500,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.home_work_rounded,
                    color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Devenir propriétaire',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    SizedBox(height: 2),
                    Text('Publiez vos logements et gérez vos locations',
                        style: TextStyle(
                            fontSize: 11, color: FlexColors.neutral500)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: FlexColors.primary500),
            ],
          ),
        ),
      ),
    );
  }

  // ── Menu dépendant de la session et du rôle ───────────────
  Widget _buildMenuSection(BuildContext context, bool isDark, FlexUser? user) {
    final isGuest = user == null;
    final isHote = user?.role == UserRole.hote;
    final isAgent = user?.role == UserRole.agent;

    Future<void> goProtected(String route, String reason) async {
      if (isGuest) {
        await AuthGate.requireLogin(context, reason: reason);
      } else {
        context.push(route);
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FlexSpacing.md),
      child: Column(
        children: [
          _MenuTile(
            icon: Icons.verified_outlined,
            title: 'Vérification d\'identité',
            subtitle: isGuest
                ? 'Connectez-vous pour vérifier votre identité'
                : 'Passez à la vérification pour plus de confiance',
            onTap: () => goProtected('/identity-verification',
                'Connectez-vous pour vérifier votre identité.'),
          ),
          _MenuTile(
            icon: Icons.favorite_border_rounded,
            title: 'Mes favoris',
            subtitle: isGuest
                ? 'Connectez-vous pour retrouver vos favoris'
                : 'Consultez vos logements sauvegardés',
            onTap: () => goProtected('/favorites',
                'Connectez-vous pour accéder à vos favoris.'),
          ),
          _MenuTile(
            icon: Icons.home_work_rounded,
            title: 'Mes locations',
            subtitle: isGuest
                ? 'Connectez-vous pour suivre vos locations'
                : 'Gérez vos locations, paiements et renouvellements',
            onTap: () => goProtected('/locataire-rentals',
                'Connectez-vous pour accéder à vos locations.'),
          ),
          _MenuTile(
            icon: Icons.receipt_long_outlined,
            title: 'Mes réservations',
            subtitle: isGuest
                ? 'Connectez-vous pour voir vos réservations'
                : 'Historique de vos séjours',
            onTap: () async {
              if (isGuest) {
                await AuthGate.requireLogin(context,
                    reason: 'Connectez-vous pour voir vos réservations.');
              } else {
                context.go('/bookings');
              }
            },
          ),
          if (isHote || isAgent) ...[
            _MenuTile(
              icon: Icons.dashboard_rounded,
              title: 'Espace propriétaire',
              subtitle: 'Tableau de bord, logements, visites',
              onTap: () => context.push('/hote-dashboard'),
            ),
            _MenuTile(
              icon: Icons.add_home_work_outlined,
              title: 'Publier un logement',
              subtitle: 'Ajoutez une nouvelle annonce',
              onTap: () => context.push('/create-listing'),
            ),
            _MenuTile(
              icon: Icons.event_note_rounded,
              title: 'Demandes de visite',
              subtitle: 'Répondez aux demandes des voyageurs',
              onTap: () => context.push('/hote-visits'),
            ),
          ],
          _MenuTile(
            icon: Icons.support_outlined,
            title: 'Support',
            subtitle: 'Aide et assistance',
            onTap: () => context.push('/support'),
          ),
          _MenuTile(
            icon: Icons.info_outline,
            title: 'À propos de Flex',
            subtitle: 'Version 1.0.0',
            onTap: () => showAboutDialog(
              context: context,
              applicationName: 'Flex',
              applicationVersion: '1.0.0',
              applicationLegalese: '© 2026 Flex — Tous droits réservés',
            ),
          ),
          if (isGuest) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => context.push('/auth'),
                child: const Text('Se connecter'),
              ),
            ),
          ],
          if (user != null) ...[
            const SizedBox(height: 16),
            context.isDesktop
                ? OutlinedButton.icon(
                    icon: const Icon(Icons.logout_rounded,
                        color: FlexColors.error),
                    label: const Text('Se déconnecter',
                        style: TextStyle(
                            color: FlexColors.error,
                            fontWeight: FontWeight.w600)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: FlexColors.error),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(FlexRadius.md)),
                    ),
                    onPressed: () => _confirmSignOut(context),
                  )
                : SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.logout_rounded,
                          color: FlexColors.error),
                      label: const Text('Se déconnecter',
                          style: TextStyle(
                              color: FlexColors.error,
                              fontWeight: FontWeight.w600)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: FlexColors.error),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(FlexRadius.md)),
                      ),
                      onPressed: () => _confirmSignOut(context),
                    ),
                  ),
          ],
        ],
      ),
    );
  }

  void _confirmBecomeHote(BuildContext context) {
    AdaptiveOverlay.show(
      context: context,
      child: AdaptiveDialogContent(
        title: 'Devenir propriétaire',
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler')),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              try {
                await context.read<AuthService>().becomeHote();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content:
                              Text('Vous êtes maintenant propriétaire !')));
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(ApiClient.errorMessage(e,
                          fallback: 'Impossible de changer de rôle'))));
                }
              }
            },
            child: const Text('Continuer'),
          ),
        ],
        child: const Text(
            'Vous pourrez publier vos logements sur Flex et gérer vos locations. Voulez-vous continuer ?'),
      ),
    );
  }

  void _showEditProfileDialog(BuildContext context, FlexUser user) {
    final nomCtrl = TextEditingController(text: user.nom);
    final prenomCtrl = TextEditingController(text: user.prenom);
    final phoneCtrl = TextEditingController(text: user.telephone);
    final emailCtrl = TextEditingController(text: user.email ?? '');
    var saving = false;

    AdaptiveOverlay.show(
      context: context,
      child: StatefulBuilder(
        builder: (ctx, setState) => AdaptiveDialogContent(
          title: 'Modifier mon profil',
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      setState(() => saving = true);
                      try {
                        await context.read<AuthService>().updateProfile(
                              nom: nomCtrl.text.trim(),
                              prenom: prenomCtrl.text.trim(),
                              telephone: phoneCtrl.text.trim(),
                              email: emailCtrl.text.trim(),
                            );
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                  content: Text('Profil mis à jour !')));
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setState(() => saving = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                              content: Text(ApiClient.errorMessage(e,
                                  fallback:
                                      'Erreur lors de la mise à jour'))));
                        }
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Enregistrer'),
            ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                    controller: prenomCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Prénom')),
                const SizedBox(height: 8),
                TextField(
                    controller: nomCtrl,
                    decoration: const InputDecoration(labelText: 'Nom')),
                const SizedBox(height: 8),
                TextField(
                    controller: phoneCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Téléphone'),
                    keyboardType: TextInputType.phone),
                const SizedBox(height: 8),
                TextField(
                    controller: emailCtrl,
                    decoration:
                        const InputDecoration(labelText: 'E-mail'),
                    keyboardType: TextInputType.emailAddress),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _linkGoogleAccount(BuildContext context) async {
    final linked = await showGoogleSignInSheet(context, link: true);
    if (!context.mounted || !linked) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Compte Google associé. Vous pouvez maintenant vous connecter sans mot de passe.',
        ),
      ),
    );
  }

  void _confirmSignOut(BuildContext context) {
    AdaptiveOverlay.show(
      context: context,
      child: AdaptiveDialogContent(
        title: 'Se déconnecter',
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler')),
          ElevatedButton(
            style:
                ElevatedButton.styleFrom(backgroundColor: FlexColors.error),
            onPressed: () async {
              Navigator.pop(context);
              await context.read<AuthService>().logout();
              if (context.mounted) {
                // Retour à l'accueil en mode invité (pas d'écran de login forcé).
                context.go('/home');
              }
            },
            child: const Text('Se déconnecter',
                style: TextStyle(color: Colors.white)),
          ),
        ],
        child: const Text('Voulez-vous vraiment vous déconnecter ?'),
      ),
    );
  }
}

// ── Bandeau image ───────────────────────────────────────────
class _ProfileBanner extends StatelessWidget {
  final bool isDark;
  const _ProfileBanner({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? FlexColors.neutral900 : FlexColors.neutral50;
    return SizedBox(
      height: 215,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.network(
            ProfileScreen._bannerUrl,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              return Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [FlexColors.primary500, FlexColors.primary700],
                  ),
                ),
              );
            },
            errorBuilder: (_, __, ___) => Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [FlexColors.primary500, FlexColors.primary700],
                ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.30),
                  Colors.black.withValues(alpha: 0.10),
                  bg,
                ],
                stops: const [0.0, 0.55, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Petits composants ───────────────────────────────────────
class _SurfaceCard extends StatelessWidget {
  final bool isDark;
  final Widget child;
  const _SurfaceCard({required this.isDark, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(FlexSpacing.md),
      padding: const EdgeInsets.all(FlexSpacing.lg),
      decoration: BoxDecoration(
        color: isDark ? FlexColors.neutral800 : Colors.white,
        borderRadius: BorderRadius.circular(FlexRadius.lg),
        border: Border.all(
            color: isDark ? FlexColors.neutral700 : FlexColors.neutral200),
      ),
      child: child,
    );
  }
}

class _RoleBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _RoleBadge({required this.label, this.color = FlexColors.primary500});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: FlexColors.neutral400),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: FlexTextStyles.caption.copyWith(color: FlexColors.neutral500),
          ),
        ),
      ],
    );
  }
}

class _RoleActionCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _RoleActionCard({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          decoration: BoxDecoration(
            color: isDark ? FlexColors.neutral800 : Colors.white,
            borderRadius: BorderRadius.circular(FlexRadius.lg),
            border: Border.all(
                color: isDark ? FlexColors.neutral700 : FlexColors.neutral200),
          ),
          child: Column(
            children: [
              Icon(icon, color: FlexColors.primary500, size: 22),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? FlexColors.neutral0 : FlexColors.neutral700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _MenuTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        hoverColor: FlexColors.primary500.withOpacity(0.05),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: FlexColors.primary500.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: FlexColors.primary500, size: 20),
        ),
        title: Text(
          title,
          style: FlexTextStyles.label.copyWith(
            color: isDark ? FlexColors.neutral0 : FlexColors.neutral700,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: FlexTextStyles.caption.copyWith(color: FlexColors.neutral400),
        ),
        trailing: const Icon(Icons.chevron_right_rounded,
            color: FlexColors.neutral400),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FlexRadius.md)),
      ),
    );
  }
}
