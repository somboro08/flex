import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/api_client.dart';
import '../../services/auth_service.dart';
import '../../theme/flex_theme.dart';
import '../../utils/password_validator.dart';

/// Opens the "mot de passe oublié" flow.
///
/// The identifier can be the account phone number **or** its e-mail address.
/// The backend sends the same one-time code through SMS and e-mail whenever
/// the account has both, so the user can use whichever arrives first.
///
/// Returns `true` when the password was successfully reset.
Future<bool?> showForgotPasswordDialog(
  BuildContext context, {
  String? initialPhone,
  String? initialEmail,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ForgotPasswordDialog(
      initialIdentifier: (initialPhone?.trim().isNotEmpty ?? false)
          ? initialPhone
          : initialEmail,
    ),
  );
}

class ForgotPasswordDialog extends StatefulWidget {
  final String? initialIdentifier;

  const ForgotPasswordDialog({super.key, this.initialIdentifier});

  @override
  State<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<ForgotPasswordDialog> {
  late final TextEditingController _identifierController;
  final _otpController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _sending = false;
  bool _resetting = false;
  bool _codeSent = false;
  bool _obscure = true;
  String? _error;
  String? _info;

  @override
  void initState() {
    super.initState();
    _identifierController =
        TextEditingController(text: widget.initialIdentifier ?? '');
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _otpController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Returns an error message when the identifier is neither a plausible
  /// e-mail nor a plausible phone number.
  String? _validateIdentifier(String identifier) {
    if (identifier.isEmpty) {
      return 'Entrez votre numéro de téléphone ou votre e-mail.';
    }
    if (identifier.contains('@')) {
      final emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
      if (!emailPattern.hasMatch(identifier)) {
        return 'Entrez une adresse e-mail valide.';
      }
      return null;
    }

    final digits = identifier.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length < 8) {
      return 'Entrez un numéro de téléphone valide.';
    }
    return null;
  }

  Future<void> _sendCode() async {
    final identifier = _identifierController.text.trim();
    final validationError = _validateIdentifier(identifier);
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
      _info = null;
    });

    try {
      await AuthService().sendPasswordResetOtp(identifier);
      if (!mounted) return;
      setState(() {
        _sending = false;
        _codeSent = true;
        _info = identifier.contains('@')
            ? 'Code envoyé par e-mail. Il expire dans 10 minutes.'
            : 'Code envoyé par SMS et par e-mail (si votre compte en possède un). Il expire dans 10 minutes.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = ApiClient.errorMessage(
          e,
          fallback: "Impossible d'envoyer le code.",
        );
      });
    }
  }

  Future<void> _resetPassword() async {
    final identifier = _identifierController.text.trim();
    final code = _otpController.text.trim();
    final password = _passwordController.text;

    final validationError = _validateIdentifier(identifier);
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    if (code.length != 6) {
      setState(() => _error = 'Entrez le code à 6 chiffres.');
      return;
    }
    final passwordError = strongPasswordError(password);
    if (passwordError != null) {
      setState(() => _error = 'Mot de passe : $passwordError');
      return;
    }

    setState(() {
      _resetting = true;
      _error = null;
      _info = null;
    });

    try {
      await AuthService().resetPassword(
        identifier: identifier,
        otpCode: code,
        newPassword: password,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resetting = false;
        _error = ApiClient.errorMessage(
          e,
          fallback: 'Impossible de réinitialiser le mot de passe.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? FlexColors.neutral0 : FlexColors.neutral800;

    return AlertDialog(
      title: const Text('Mot de passe oublié'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Recevez un code par SMS et par e-mail, puis choisissez un nouveau mot de passe.',
                style: TextStyle(fontSize: 13, color: FlexColors.neutral500),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _identifierController,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Téléphone ou e-mail',
                  hintText: 'ex. +229 97000000 ou vous@exemple.com',
                  prefixIcon: Icon(Icons.alternate_email_outlined),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _sending ? null : _sendCode,
                icon: _sending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_outlined, size: 18),
                label: Text(_codeSent ? 'Renvoyer le code' : 'Envoyer le code'),
              ),
              if (_codeSent) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _otpController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Code reçu',
                    prefixIcon: Icon(Icons.pin_outlined),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passwordController,
                  obscureText: _obscure,
                  style: TextStyle(color: textColor),
                  decoration: InputDecoration(
                    labelText: 'Nouveau mot de passe',
                    helperText:
                        '8+ caractères, majuscule, minuscule, chiffre, spécial',
                    helperMaxLines: 2,
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
              ],
              if (_info != null) ...[
                const SizedBox(height: 12),
                Text(
                  _info!,
                  style: const TextStyle(color: Colors.green, fontSize: 12),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(color: FlexColors.error, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: (_sending || _resetting)
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Annuler'),
        ),
        if (_codeSent)
          ElevatedButton(
            onPressed: _resetting ? null : _resetPassword,
            child: _resetting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Réinitialiser'),
          ),
      ],
    );
  }
}
