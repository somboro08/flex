import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../theme/flex_theme.dart';

/// Branded loading screen shown between the native splash and the home page.
///
/// "FLEX" is centered, then five circles fill one after another with the
/// listing categories (house, villa, apartment, ...). Once the last circle is
/// filled the app opens the home page.
class AppLoaderScreen extends StatefulWidget {
  const AppLoaderScreen({super.key});

  @override
  State<AppLoaderScreen> createState() => _AppLoaderScreenState();
}

class _AppLoaderScreenState extends State<AppLoaderScreen>
    with SingleTickerProviderStateMixin {
  static const _icons = <IconData>[
    Icons.home_rounded,
    Icons.villa_rounded,
    Icons.holiday_village_rounded,
    Icons.apartment_rounded,
    Icons.key_rounded,
  ];

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return;
      await _controller.forward();
      if (!mounted) return;
      context.go('/home');
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background =
        isDark ? FlexColors.neutral900 : FlexColors.neutral50;
    final foreground =
        isDark ? FlexColors.neutral0 : FlexColors.neutral900;

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(flex: 3),
            FadeTransition(
              opacity: CurvedAnimation(
                parent: _controller,
                curve: const Interval(0.0, 0.2, curve: Curves.easeOut),
              ),
              child: Text(
                'FLEX',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 64,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 6,
                  color: foreground,
                  height: 1,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Votre logement, partout.',
              style: FlexTextStyles.caption.copyWith(
                color: FlexColors.neutral400,
                letterSpacing: 0.4,
              ),
            ),
            const Spacer(flex: 2),
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final progress = _controller.value * _icons.length;
                final filled = progress.floor();
                final active = filled < _icons.length ? filled : -1;
                final local = progress - filled;

                return Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(_icons.length, (index) {
                        final isFilled = index < filled ||
                            (index == _icons.length - 1 &&
                                _controller.isCompleted);
                        final isActive = index == active;
                        // Two pulses while the circle is "blinking" before
                        // it gets filled.
                        final pulse = isActive
                            ? 1 + 0.14 * math.sin(local * math.pi * 4).abs()
                            : 1.0;

                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Transform.scale(
                            scale: pulse,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isFilled
                                    ? FlexColors.primary500
                                    : FlexColors.primary500
                                        .withValues(alpha: isDark ? 0.18 : 0.10),
                                border: Border.all(
                                  color: isFilled
                                      ? FlexColors.primary500
                                      : FlexColors.primary500
                                          .withValues(alpha: 0.28),
                                  width: 1.5,
                                ),
                              ),
                              child: Icon(
                                _icons[index],
                                size: 22,
                                color: isFilled
                                    ? Colors.white
                                    : FlexColors.primary500
                                        .withValues(alpha: 0.55),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      filled >= _icons.length
                          ? 'Prêt !'
                          : 'Chargement des logements…',
                      style: FlexTextStyles.caption.copyWith(
                        color: FlexColors.neutral400,
                      ),
                    ),
                  ],
                );
              },
            ),
            const Spacer(flex: 2),
          ],
        ),
      ),
    );
  }
}
