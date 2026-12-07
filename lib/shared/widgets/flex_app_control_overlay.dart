import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_control_service.dart';
import '../../theme/flex_theme.dart';

/// Wraps the whole app and covers it with a non-dismissible screen when the
/// backend blocks access or requires an update.
class FlexAppControlGate extends StatelessWidget {
  final Widget child;

  const FlexAppControlGate({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppControlService.instance,
      builder: (context, _) {
        final blocked = AppControlService.instance.isBlocked;
        return Stack(
          children: [
            child,
            if (blocked)
              Positioned.fill(
                child: _BlockScreen(
                  config: AppControlService.instance.control,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _BlockScreen extends StatelessWidget {
  final AppControlConfig config;

  const _BlockScreen({required this.config});

  @override
  Widget build(BuildContext context) {
    final isUpdate = config.forceUpdate &&
        !config.blocked;

    return PopScope(
      canPop: false,
      child: Material(
        color: FlexColors.neutral900,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(FlexSpacing.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: FlexColors.primary500.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Icon(
                        isUpdate
                            ? Icons.system_update_alt_rounded
                            : Icons.lock_clock_rounded,
                        color: FlexColors.primary500,
                        size: 42,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      config.title.isEmpty ? 'Flex' : config.title,
                      textAlign: TextAlign.center,
                      style: FlexTextStyles.h2.copyWith(color: Colors.white),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      config.message.isEmpty
                          ? 'Flex est momentanément indisponible. Merci de réessayer plus tard.'
                          : config.message,
                      textAlign: TextAlign.center,
                      style: FlexTextStyles.body.copyWith(
                        color: FlexColors.neutral300,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () => _action(context, isUpdate: isUpdate),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: FlexColors.primary500,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(FlexRadius.full),
                          ),
                        ),
                        child: Text(
                          isUpdate
                              ? 'Mettre à jour maintenant'
                              : 'Réessayer',
                          style: FlexTextStyles.button,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Version ${AppControlService.appVersion}',
                      style: FlexTextStyles.caption.copyWith(
                        color: FlexColors.neutral500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _action(BuildContext context, {required bool isUpdate}) async {
    if (isUpdate && config.storeUrl.trim().isNotEmpty) {
      final uri = Uri.tryParse(config.storeUrl.trim());
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }
    await AppControlService.instance.refresh();
  }
}
