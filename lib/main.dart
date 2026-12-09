import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'theme/flex_theme.dart';
import 'theme/theme_provider.dart';
import 'services/auth_service.dart';
import 'services/app_control_service.dart';
import 'services/message_center.dart';
import 'services/notification_center.dart';
import 'services/push_notification_service.dart';
import 'core/router/app_router.dart';
import 'shared/widgets/flex_app_control_overlay.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PushNotificationService.registerBackgroundHandler();
  await initializeDateFormatting('fr', null);

  final authService = AuthService();
  await authService.init();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => authService),
      ],
      child: FlexApp(authService: authService),
    ),
  );
}

class FlexApp extends StatefulWidget {
  final AuthService authService;
  const FlexApp({super.key, required this.authService});

  @override
  State<FlexApp> createState() => _FlexAppState();
}

class _FlexAppState extends State<FlexApp> with WidgetsBindingObserver {
  late final GoRouter _router = createAppRouter(widget.authService);
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  bool _wasLoggedIn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasLoggedIn = widget.authService.isLoggedIn;
    widget.authService.addListener(_onAuthChanged);
    _startCenters();
    // Remote control is public: fetch it for guests too so a maintenance
    // block also applies before the user signs in.
    AppControlService.instance.start();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initPush());
  }

  void _startCenters() {
    if (widget.authService.isLoggedIn) {
      NotificationCenter.instance.start();
      MessageCenter.instance.start();
    } else {
      NotificationCenter.instance.stop();
      MessageCenter.instance.stop();
    }
  }

  Future<void> _initPush() async {
    await PushNotificationService.instance.initialize(
      onOpen: (route) => _router.push(route),
      onForegroundMessage: (title, body, route) {
        final messenger = _messengerKey.currentState;
        if (messenger == null) return;
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 6),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (body.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(body),
                  ),
              ],
            ),
            action: SnackBarAction(
              label: 'Voir',
              onPressed: () => _router.push(route),
            ),
          ),
        );
      },
    );
    if (widget.authService.isLoggedIn) {
      await PushNotificationService.instance.syncToken();
    }
  }

  void _onAuthChanged() {
    final loggedIn = widget.authService.isLoggedIn;
    if (loggedIn == _wasLoggedIn) return;
    _wasLoggedIn = loggedIn;
    _startCenters();
    AppControlService.instance.refresh();
    if (loggedIn) {
      // Re-runs initialization if the first attempt failed before Firebase was
      // ready; otherwise only refreshes the permission and registration.
      _initPush();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      AppControlService.instance.refresh();
      NotificationCenter.instance.refresh();
      MessageCenter.instance.refresh();
      // The user may have enabled notifications in the Android settings while
      // the app was in the background.
      PushNotificationService.instance.refreshPermission();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.authService.removeListener(_onAuthChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();

    return MaterialApp.router(
      title: 'Flex',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messengerKey,
      theme: flexLightTheme(),
      darkTheme: flexDarkTheme(),
      themeMode: themeProvider.themeMode,
      routerConfig: _router,
      // The gate sits above the navigator so a maintenance block or a forced
      // update covers every page, including dialogs and bottom sheets.
      builder: (context, child) => FlexAppControlGate(
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }
}
