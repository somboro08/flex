import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/api_client.dart';
import '../../services/auth_service.dart';
import '../../services/diagnostics_service.dart';
import '../../theme/flex_theme.dart';
import 'google_g_mark.dart';

/// Opens the branded bottom sheet that launches the native Google account
/// chooser. Returns `true` once the Google account is connected.
///
/// When [link] is true the sheet attaches Google to the already authenticated
/// Flex account instead of creating a new session.
Future<bool> showGoogleSignInSheet(
  BuildContext context, {
  bool link = false,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => GoogleSignInSheet(link: link),
  );
  return result ?? false;
}

class GoogleSignInSheet extends StatefulWidget {
  final bool link;

  const GoogleSignInSheet({super.key, this.link = false});

  @override
  State<GoogleSignInSheet> createState() => _GoogleSignInSheetState();
}

class _GoogleSignInSheetState extends State<GoogleSignInSheet> {
  bool _isLoading = false;
  bool _succeeded = false;
  bool _cancelled = false;
  bool _isConfigError = false;
  bool _showDetails = false;
  int _attempts = 0;
  String? _error;
  String? _technical;
  Map<String, String> _diagnostics = const {};
  Timer? _autoStart;

  @override
  void initState() {
    super.initState();
    // Let the sheet finish sliding in, then immediately open Google's native
    // account picker. The timer is cancelled as soon as an attempt starts.
    _autoStart = Timer(const Duration(milliseconds: 320), () {
      if (mounted && !_isLoading && !_succeeded) {
        _start();
      }
    });
  }

  @override
  void dispose() {
    _autoStart?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    if (_isLoading || _succeeded) return;
    _autoStart?.cancel();

    // Any attempt after the first one is a retry: force the native plugin to
    // forget the previously selected account so the chooser really reopens.
    final isRetry = _attempts > 0;

    setState(() {
      _attempts++;
      _isLoading = true;
      _error = null;
      _technical = null;
      _isConfigError = false;
      _showDetails = false;
      _cancelled = false;
    });

    try {
      final auth = context.read<AuthService>();
      final success = widget.link
          ? await auth.linkGoogleAccount(forceAccountPicker: isRetry)
          : await auth.signInWithGoogle(forceAccountPicker: isRetry);
      if (!mounted) return;

      if (success) {
        setState(() {
          _isLoading = false;
          _succeeded = true;
        });
        await Future.delayed(const Duration(milliseconds: 650));
        if (mounted) {
          Navigator.of(context).pop(true);
        }
        return;
      }

      setState(() {
        _isLoading = false;
        _cancelled = true;
      });
    } catch (error) {
      final unavailable = error is GoogleSignInUnavailable ? error : null;
      final fallback = widget.link
          ? 'Association Google impossible. Réessayez.'
          : 'Connexion Google impossible. Réessayez.';
      final diagnostics = await DiagnosticsService.collect();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _cancelled = false;
        _error = unavailable?.message ??
            ApiClient.errorMessage(error, fallback: fallback);
        _technical = unavailable?.technical ?? error.toString();
        _isConfigError = unavailable?.kind == GoogleAuthErrorKind.configuration;
        _diagnostics = diagnostics;
      });
    }
  }

  String get _diagnosticText => DiagnosticsService.format(_diagnostics,
      error: _error, technical: _technical);

  Future<void> _copyDiagnostics() async {
    await Clipboard.setData(ClipboardData(text: _diagnosticText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Diagnostic copié. Collez-le dans la conversation avec le support.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? FlexColors.neutral800 : Colors.white;
    final border = isDark ? FlexColors.neutral700 : FlexColors.neutral200;
    final titleColor = isDark ? FlexColors.neutral0 : FlexColors.neutral800;
    final softColor = isDark ? FlexColors.neutral400 : FlexColors.neutral500;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final retry = _cancelled || _error != null;

    return PopScope(
      canPop: !_isLoading,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.18),
                blurRadius: 32,
                offset: const Offset(0, -8),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark
                              ? FlexColors.neutral600
                              : FlexColors.neutral300,
                          borderRadius: BorderRadius.circular(FlexRadius.full),
                        ),
                      ),
                      const SizedBox(height: 22),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: 66,
                        height: 66,
                        decoration: BoxDecoration(
                          color: _succeeded
                              ? FlexColors.success.withValues(alpha: 0.12)
                              : (isDark ? FlexColors.neutral700 : Colors.white),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _succeeded
                                ? FlexColors.success.withValues(alpha: 0.35)
                                : border,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.3 : 0.08,
                              ),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Center(
                          child: _succeeded
                              ? const Icon(
                                  Icons.check_rounded,
                                  color: FlexColors.success,
                                  size: 32,
                                )
                              : _isLoading
                                  ? const SizedBox(
                                      width: 26,
                                      height: 26,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.6,
                                        color: FlexColors.primary500,
                                      ),
                                    )
                                  : const GoogleGMark(size: 30),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _succeeded
                            ? widget.link
                                ? 'Compte Google associé'
                                : 'Connexion réussie'
                            : widget.link
                                ? 'Associer Google'
                                : 'Continuer avec Google',
                        style: FlexTextStyles.h2.copyWith(color: titleColor),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Text(
                          _statusText,
                          key: ValueKey(_statusText),
                          style: FlexTextStyles.body.copyWith(
                            color: softColor,
                            height: 1.45,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      if (_error != null || _cancelled) ...[
                        const SizedBox(height: 14),
                        _StatusBanner(
                          isError: _error != null,
                          message: _error ??
                              'Aucun compte sélectionné. Choisissez un compte Google pour continuer.',
                        ),
                      ],
                      if (_isConfigError) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Cette erreur vient de la configuration Google de l\'application, pas de votre compte. Elle doit être corrigée par l\'équipe Flex.',
                          style: FlexTextStyles.caption.copyWith(
                            color: softColor,
                            height: 1.4,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        if ((_diagnostics['sha1'] ?? '').isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? FlexColors.neutral900
                                  : FlexColors.neutral100,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: border),
                            ),
                            child: SelectableText(
                              'Package : ${_diagnostics['packageName'] ?? 'com.example.flex'}\n'
                              'SHA-1 : ${_diagnostics['sha1']}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                height: 1.45,
                                color: titleColor,
                              ),
                            ),
                          ),
                        ],
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 4),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _showDetails = !_showDetails),
                          icon: Icon(
                            _showDetails
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _showDetails
                                ? 'Masquer les détails'
                                : 'Afficher les détails',
                          ),
                        ),
                        if (_showDetails) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? FlexColors.neutral900
                                  : FlexColors.neutral100,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: border),
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 180),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  _diagnosticText,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    height: 1.45,
                                    color: titleColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          TextButton.icon(
                            onPressed: _copyDiagnostics,
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: const Text('Copier le diagnostic'),
                          ),
                        ],
                      ],
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          onPressed: _isLoading || _succeeded ? null : _start,
                          style: OutlinedButton.styleFrom(
                            backgroundColor:
                                isDark ? FlexColors.neutral700 : Colors.white,
                            foregroundColor: titleColor,
                            disabledBackgroundColor: isDark
                                ? FlexColors.neutral700
                                : FlexColors.neutral50,
                            disabledForegroundColor: softColor,
                            side: BorderSide(color: border),
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            // A single spinner is already displayed in the
                            // Google badge above: keep this button text-only so
                            // the sheet never shows two spinners at once.
                            child: _isLoading
                                ? const Text(
                                    'Connexion en cours…',
                                    key: ValueKey('loading'),
                                  )
                                : Row(
                                    key: ValueKey(retry ? 'retry' : 'idle'),
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const GoogleGMark(size: 20),
                                      const SizedBox(width: 10),
                                      Text(
                                        retry
                                            ? 'Réessayer avec Google'
                                            : widget.link
                                                ? 'Choisir le compte à associer'
                                                : 'Choisir un compte Google',
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 14,
                            color: softColor,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              widget.link
                                  ? 'Association sécurisée par Google. Vous pourrez ensuite vous connecter sans mot de passe.'
                                  : 'Connexion sécurisée par Google. Aucun mot de passe nécessaire.',
                              style: FlexTextStyles.caption.copyWith(
                                color: softColor,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: _isLoading
                            ? null
                            : () => Navigator.of(context).pop(false),
                        child: Text(
                          'Annuler',
                          style: TextStyle(
                            color: softColor,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String get _statusText {
    if (_succeeded) {
      return widget.link
          ? 'Votre compte Google est maintenant associé à Flex.'
          : 'Votre compte Google est maintenant connecté à Flex.';
    }
    if (_isLoading) {
      return 'Ouverture du sélecteur de comptes Google…';
    }
    if (_error != null) {
      return widget.link
          ? 'L\'association n\'a pas abouti. Vous pouvez réessayer.'
          : 'La connexion n\'a pas abouti. Vous pouvez réessayer.';
    }
    if (_cancelled) {
      return 'Aucun compte sélectionné pour le moment.';
    }
    return widget.link
        ? 'Choisissez le compte Google à associer à votre compte Flex.'
        : 'Choisissez le compte Google à utiliser pour vous connecter à Flex.';
  }
}

class _StatusBanner extends StatelessWidget {
  final bool isError;
  final String message;

  const _StatusBanner({required this.isError, required this.message});

  @override
  Widget build(BuildContext context) {
    final color = isError ? FlexColors.error : FlexColors.info;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: FlexTextStyles.caption.copyWith(
                color: color,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
