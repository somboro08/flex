import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../theme/flex_theme.dart';
import '../../repositories/notification_repository.dart';
import '../../core/auth/auth_gate.dart';
import '../../core/notifications/notification_routes.dart';
import '../../services/api_client.dart';
import '../../services/native_notification_service.dart';
import '../../services/notification_center.dart';
import '../../services/push_notification_service.dart';
import '../../shared/widgets/auth_required_view.dart';

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  final _notifRepo = NotificationRepository();
  List<AppNotification> _notifications = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    if (AuthGate.isGuest) {
      _isLoading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    if (AuthGate.isGuest) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    setState(() => _isLoading = true);
    try {
      final list = await _notifRepo.getMyNotifications();
      if (mounted) {
        setState(() {
          _notifications = list;
          _isLoading = false;
        });
      }
      NotificationCenter.instance.refresh();
    } catch (e) {
      debugPrint('Notif error: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _markAllRead() async {
    await _notifRepo.markAllRead();
    if (mounted) {
      setState(() {
        _notifications = _notifications.map((n) => n.asRead()).toList();
      });
    }
    NotificationCenter.instance.refresh();
  }

  void _openDiagnostics() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _PushDiagnosticsSheet(),
    );
  }

  Future<void> _openNotification(AppNotification notification) async {
    if (!notification.isRead) {
      await _notifRepo.markRead(notification.id);
      NotificationCenter.instance.decrement();
      if (mounted) {
        setState(() {
          _notifications = _notifications
              .map((n) => n.id == notification.id ? n.asRead() : n)
              .toList();
        });
      }
    }

    final route = NotificationRoutes.routeFor(
      notification.type,
      notification.refId,
    );
    if (route != null && mounted) {
      context.push(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? FlexColors.neutral900 : FlexColors.neutral50,
      appBar: AppBar(
        title: const Text('Notifications', style: FlexTextStyles.h3),
        leading: const BackButton(),
        actions: [
          if (!AuthGate.isGuest) ...[
            TextButton(
              onPressed: _markAllRead,
              child: const Text('Tout lu', style: TextStyle(fontSize: 13)),
            ),
            IconButton(
              tooltip: 'Diagnostic push',
              icon: const Icon(Icons.wifi_tethering_rounded),
              onPressed: _openDiagnostics,
            ),
          ],
        ],
      ),
      body: AuthGate.isGuest
          ? AuthRequiredView(
              icon: Icons.notifications_none_rounded,
              title: 'Connexion requise',
              message:
                  'Connectez-vous pour recevoir les alertes de vos réservations et messages.',
              actionLabel: 'Se connecter',
              onAction: () => context.push('/auth'),
            )
          : _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _notifications.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.notifications_none_rounded,
                              size: 64, color: FlexColors.neutral300),
                          const SizedBox(height: 16),
                          Text('Aucune notification',
                              style: FlexTextStyles.h3
                                  .copyWith(color: FlexColors.neutral400)),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(FlexSpacing.md),
                        itemCount: _notifications.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final n = _notifications[i];
                          return _NotifCard(
                            notif: n,
                            isDark: isDark,
                            onTap: () => _openNotification(n),
                          );
                        },
                      ),
                    ),
    );
  }
}

class _NotifCard extends StatelessWidget {
  final AppNotification notif;
  final bool isDark;
  final VoidCallback onTap;
  const _NotifCard(
      {required this.notif, required this.isDark, required this.onTap});

  static const _typeIcons = <String, IconData>{
    'booking_confirmed': Icons.check_circle_rounded,
    'booking_cancelled': Icons.cancel_rounded,
    'visit_confirmed': Icons.calendar_today_rounded,
    'visit_cancelled': Icons.event_busy_rounded,
    'new_message': Icons.message_rounded,
    'new_listing': Icons.home_work_rounded,
    'listing_certified': Icons.verified_rounded,
    'review_received': Icons.star_rounded,
    'system': Icons.info_rounded,
  };

  static const _typeColors = <String, Color>{
    'booking_confirmed': FlexColors.success,
    'booking_cancelled': FlexColors.error,
    'visit_confirmed': FlexColors.info,
    'visit_cancelled': FlexColors.error,
    'new_message': FlexColors.primary500,
    'new_listing': FlexColors.primary500,
    'listing_certified': FlexColors.success,
    'review_received': FlexColors.warning,
    'system': FlexColors.neutral400,
  };

  @override
  Widget build(BuildContext context) {
    final icon = _typeIcons[notif.type] ?? Icons.notifications_rounded;
    final color = _typeColors[notif.type] ?? FlexColors.neutral400;
    final isUnread = !notif.isRead;
    final route = NotificationRoutes.routeFor(notif.type, notif.refId);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(FlexSpacing.md),
        decoration: BoxDecoration(
          color: isUnread
              ? color.withValues(alpha: 0.05)
              : (isDark ? FlexColors.neutral800 : Colors.white),
          borderRadius: BorderRadius.circular(FlexRadius.lg),
          border: Border.all(
            color: isUnread
                ? color.withValues(alpha: 0.2)
                : (isDark ? FlexColors.neutral700 : FlexColors.neutral200),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: Text(notif.title,
                              style: FlexTextStyles.label.copyWith(
                                fontWeight: isUnread
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ))),
                      if (isUnread)
                        Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                                color: FlexColors.primary500,
                                shape: BoxShape.circle)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(notif.body,
                      style: FlexTextStyles.caption
                          .copyWith(color: FlexColors.neutral500)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        _timeAgo(notif.createdAt),
                        style: const TextStyle(
                          fontSize: 10,
                          color: FlexColors.neutral400,
                        ),
                      ),
                      const Spacer(),
                      if (route != null)
                        SizedBox(
                          height: 30,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              backgroundColor: color.withValues(alpha: 0.1),
                              foregroundColor: color,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                              minimumSize: const Size(0, 30),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: onTap,
                            child: Text(
                              notif.type == 'new_listing'
                                  ? 'Voir le logement'
                                  : 'Voir',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _timeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 60) return 'Il y a ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'Il y a ${diff.inHours}h';
    return 'Il y a ${diff.inDays}j';
  }
}

/// Push diagnostic tool: everything needed to understand why a notification
/// does not reach the phone notification bar, without `adb logcat`.
class _PushDiagnosticsSheet extends StatefulWidget {
  const _PushDiagnosticsSheet();

  @override
  State<_PushDiagnosticsSheet> createState() => _PushDiagnosticsSheetState();
}

class _PushDiagnosticsSheetState extends State<_PushDiagnosticsSheet> {
  final _notifRepo = NotificationRepository();
  Map<String, String> _local = const {};
  Map<String, dynamic>? _server;
  String? _serverError;
  Map<String, dynamic>? _testResult;
  String? _testError;
  bool _loading = true;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _serverError = null;
      });
    }
    await PushNotificationService.instance.refreshPermission();
    final local = PushNotificationService.instance.diagnostics();

    Map<String, dynamic>? server;
    String? error;
    try {
      server = await _notifRepo.getPushStatus();
    } catch (e) {
      error = ApiClient.errorMessage(
        e,
        fallback: 'Impossible de joindre le serveur.',
      );
    }

    if (!mounted) return;
    setState(() {
      _local = local;
      _server = server;
      _serverError = error;
      _loading = false;
    });
  }

  Future<void> _sendTest() async {
    setState(() {
      _testing = true;
      _testError = null;
      _testResult = null;
    });
    try {
      final result = await _notifRepo.sendTestPush();
      if (!mounted) return;
      setState(() {
        _testResult = result;
        _local = PushNotificationService.instance.diagnostics();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testError = ApiClient.errorMessage(
          e,
          fallback: 'Le test push a échoué.',
        );
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  String _reportText() {
    final buffer = StringBuffer('Flex — diagnostic notifications\n\n');
    buffer.writeln('[Appareil]');
    _local.forEach((key, value) => buffer.writeln('$key : $value'));

    buffer.writeln('\n[Serveur]');
    if (_serverError != null) {
      buffer.writeln('Erreur : $_serverError');
    }
    final server = _server;
    if (server != null) {
      buffer.writeln('Push configuré : ${server['pushConfigured']}');
      buffer.writeln('Projet Firebase : ${server['projectId']}');
      buffer.writeln('Appareils enregistrés : ${server['deviceCount']}');
      final devices = (server['devices'] as List?) ?? const [];
      for (final device in devices) {
        if (device is Map) {
          buffer.writeln(
            '  - ${device['platform']} ${device['token']} '
            '(maj ${device['updatedAt']})',
          );
        }
      }
    }

    final test = _testResult;
    if (test != null) {
      buffer.writeln('\n[Résultat du test]');
      buffer.writeln('Projet : ${test['projectId']}');
      final results = (test['results'] as List?) ?? const [];
      for (final result in results) {
        if (result is Map) {
          buffer.writeln(
            '  - ${result['success'] == true ? 'OK' : 'ÉCHEC'} '
            '${result['platform']} ${result['token']}'
            '${result['error'] == null ? '' : ' : ${result['error']}'}',
          );
        }
      }
    }
    if (_testError != null) {
      buffer.writeln('\n[Résultat du test]\nErreur : $_testError');
    }
    return buffer.toString();
  }

  Future<void> _copyReport() async {
    await Clipboard.setData(ClipboardData(text: _reportText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Diagnostic copié. Collez-le pour le support.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final height = MediaQuery.sizeOf(context).height * 0.82;

    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FlexSpacing.md,
                vertical: 4,
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.wifi_tethering_rounded,
                    color: FlexColors.primary500,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Diagnostic des notifications',
                      style: FlexTextStyles.h3,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Rafraîchir',
                    onPressed: _loading ? null : _refresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  FlexSpacing.md,
                  4,
                  FlexSpacing.md,
                  FlexSpacing.md,
                ),
                children: [
                  _sectionTitle('Cet appareil'),
                  _card(
                    isDark,
                    Column(
                      children: _local.entries
                          .map(
                            (entry) => _statusRow(
                              context,
                              entry.key,
                              entry.value,
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: FlexSpacing.md),
                  _sectionTitle('Serveur Flex'),
                  _card(
                    isDark,
                    _serverContent(context),
                  ),
                  if (_testResult != null || _testError != null) ...[
                    const SizedBox(height: FlexSpacing.md),
                    _sectionTitle('Résultat du test'),
                    _card(isDark, _testContent(context)),
                  ],
                  const SizedBox(height: FlexSpacing.md),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _loading || _testing ? null : _sendTest,
                        icon: _testing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.send_rounded, size: 18),
                        label: const Text('Envoyer un test'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            NativeNotificationService.instance.openSettings(),
                        icon: const Icon(Icons.settings_rounded, size: 18),
                        label: const Text('Réglages'),
                      ),
                      TextButton.icon(
                        onPressed: _copyReport,
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copier'),
                      ),
                    ],
                  ),
                  const SizedBox(height: FlexSpacing.md),
                  Text(
                    'Le test envoie une vraie notification. Si elle arrive ici '
                    'mais pas dans la barre du téléphone, vérifiez la permission '
                    'système et les restrictions batterie du constructeur.',
                    style: FlexTextStyles.caption.copyWith(
                      color: FlexColors.neutral500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _serverContent(BuildContext context) {
    if (_serverError != null) {
      return Text(_serverError!,
          style: const TextStyle(color: FlexColors.error));
    }
    final server = _server;
    if (server == null) {
      return Text(
        'Aucune donnée serveur.',
        style: FlexTextStyles.caption.copyWith(color: FlexColors.neutral500),
      );
    }

    final configured = server['pushConfigured'] == true;
    final deviceCount = (server['deviceCount'] as num?)?.toInt() ?? 0;
    final devices = (server['devices'] as List?) ?? const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _statusRow(
          context,
          'Push configuré',
          configured ? 'oui' : 'non',
          forcedColor: configured ? FlexColors.success : FlexColors.error,
        ),
        _statusRow(context, 'Projet Firebase', '${server['projectId'] ?? '—'}'),
        _statusRow(
          context,
          'Appareils enregistrés',
          '$deviceCount',
          forcedColor: deviceCount > 0 ? FlexColors.success : FlexColors.error,
        ),
        if (!configured)
          _hint(
            'Le serveur n\'a pas de clé Firebase (FIREBASE_CREDENTIALS_JSON) : '
            'aucun push ne peut partir.',
            FlexColors.error,
          )
        else if (deviceCount == 0)
          _hint(
            'Aucun appareil enregistré pour ce compte : ouvrez l\'app sur le '
            'téléphone, connectez-vous, puis relancez ce diagnostic.',
            FlexColors.warning,
          ),
        if (devices.isNotEmpty) ...[
          const SizedBox(height: 8),
          ...devices.map((device) {
            final map = device is Map ? device : const {};
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '• ${map['platform'] ?? 'android'} · ${map['token'] ?? ''}',
                style: FlexTextStyles.caption.copyWith(
                  color: FlexColors.neutral500,
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _testContent(BuildContext context) {
    if (_testError != null) {
      return Text(_testError!, style: const TextStyle(color: FlexColors.error));
    }
    final results = (_testResult?['results'] as List?) ?? const [];
    if (results.isEmpty) {
      return Text(
        'Le serveur n\'a renvoyé aucun résultat.',
        style: FlexTextStyles.caption.copyWith(color: FlexColors.neutral500),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: results.map((result) {
        final map = result is Map ? result : const {};
        final ok = map['success'] == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    ok ? Icons.check_circle_rounded : Icons.error_rounded,
                    size: 16,
                    color: ok ? FlexColors.success : FlexColors.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${map['platform'] ?? 'android'} · ${map['token'] ?? ''}',
                      style: FlexTextStyles.caption,
                    ),
                  ),
                ],
              ),
              if (!ok && map['error'] != null)
                Padding(
                  padding: const EdgeInsets.only(left: 22, top: 2),
                  child: Text(
                    '${map['error']}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: FlexColors.error,
                    ),
                  ),
                ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: FlexTextStyles.label.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _card(bool isDark, Widget child) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(FlexSpacing.md),
      decoration: BoxDecoration(
        color: isDark ? FlexColors.neutral800 : Colors.white,
        borderRadius: BorderRadius.circular(FlexRadius.lg),
        border: Border.all(
          color: isDark ? FlexColors.neutral700 : FlexColors.neutral200,
        ),
      ),
      child: child,
    );
  }

  Widget _statusRow(
    BuildContext context,
    String label,
    String value, {
    Color? forcedColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const bad = {
      'non',
      'désactivé',
      'désactivées',
      'refusée',
      'absent',
    };
    const warn = {'non demandée', 'provisoire'};

    Color color = forcedColor ??
        (bad.contains(value)
            ? FlexColors.error
            : warn.contains(value)
                ? FlexColors.warning
                : isDark
                    ? Colors.white
                    : FlexColors.neutral800);
    if (forcedColor == null && label == 'Dernière erreur') {
      color = value == 'aucune' ? FlexColors.success : FlexColors.error;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: FlexTextStyles.caption.copyWith(
                color: FlexColors.neutral500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: FlexTextStyles.caption.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hint(String message, Color color) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        message,
        style: TextStyle(fontSize: 11.5, color: color),
      ),
    );
  }
}
