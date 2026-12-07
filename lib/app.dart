import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'features/home/home_screen.dart';
import 'services/app_settings.dart';
import 'ui/theme/living_flow_theme.dart';

class IrisLinkApp extends StatelessWidget {
  const IrisLinkApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppSettings.instance,
      builder: (context, _) {
        final isDesktopStudio = !kIsWeb &&
            (Platform.isWindows ||
                Platform.isLinux ||
                Platform.isMacOS ||
                defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux ||
                defaultTargetPlatform == TargetPlatform.macOS);

        final app = MaterialApp(
          title: 'IRIS Link',
          debugShowCheckedModeBanner: false,
          themeMode: AppSettings.instance.themeMode,
          theme: buildLivingFlowTheme(Brightness.light),
          darkTheme: buildLivingFlowTheme(Brightness.dark),
          home: const HomeScreen(),
        );

        // Desktop platforms render ColorOS 17 native studio chrome without
        // multi-pass Impeller shaders (maximizes FPS and ensures consistent Linux/Windows rendering).
        if (isDesktopStudio) {
          return app;
        }

        final glassTheme = GlassThemeData(
          style: GlassStyle.ios27,
          light: GlassThemeVariant(
            quality: GlassQuality.premium,
            glowColors: GlassGlowColors(
              primary: LivingFlowTokens.light.primaryAccent,
              secondary: LivingFlowTokens.light.secondaryAqua,
              success: LivingFlowTokens.light.success,
              warning: LivingFlowTokens.light.warning,
              danger: LivingFlowTokens.light.danger,
              glowBlurRadius: 8,
              glowOpacity: 0.78,
            ),
          ),
          dark: GlassThemeVariant(
            quality: GlassQuality.premium,
            glowColors: GlassGlowColors(
              primary: LivingFlowTokens.dark.primaryAccent,
              secondary: LivingFlowTokens.dark.secondaryAqua,
              success: LivingFlowTokens.dark.success,
              warning: LivingFlowTokens.dark.warning,
              danger: LivingFlowTokens.dark.danger,
              glowBlurRadius: 10,
              glowOpacity: 0.88,
            ),
          ),
        );

        return LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: glassTheme,
          child: app,
        );
      },
    );
  }
}
