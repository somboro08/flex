import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_control_service.dart';
import 'flex_bottom_sheet.dart';
import 'flex_modal.dart';

/// Shows queued modal / bottom-sheet messages coming from the remote app
/// configuration, one after another, above the current page.
class AppMessagePresenter {
  AppMessagePresenter._();

  static bool _showing = false;

  static Future<void> presentNext(BuildContext context) async {
    if (_showing) return;

    final service = AppControlService.instance;
    if (service.isBlocked) return;

    final modal = await service.takeNext('modal');
    if (modal != null) {
      if (!context.mounted) return;
      _showing = true;
      try {
        await FlexModal.show(
          context,
          title: modal.title,
          body: modal.body,
          imageUrl: modal.imageUrl,
          ctaLabel: modal.ctaLabel,
          onCta: () => _open(context, modal.ctaRoute),
        );
      } finally {
        _showing = false;
      }
      if (context.mounted) await presentNext(context);
      return;
    }

    final sheet = await service.takeNext('bottomsheet');
    if (sheet != null) {
      if (!context.mounted) return;
      _showing = true;
      try {
        await FlexBottomSheet.show(
          context,
          title: sheet.title,
          body: sheet.body,
          imageUrl: sheet.imageUrl,
          ctaLabel: sheet.ctaLabel,
          onCta: () => _open(context, sheet.ctaRoute),
        );
      } finally {
        _showing = false;
      }
      if (context.mounted) await presentNext(context);
    }
  }

  static Future<void> _open(BuildContext context, String? route) async {
    if (route == null || route.trim().isEmpty) return;
    final target = route.trim();
    if (target.startsWith('/')) {
      GoRouter.of(context).push(target);
      return;
    }
    final uri = Uri.tryParse(target);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}
