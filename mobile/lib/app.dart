import 'package:flutter/material.dart';
import 'screens/auth_gate.dart';
import 'config/app_config.dart';
import 'theme/veda_theme.dart';

class VedaSentioApp extends StatelessWidget {
  const VedaSentioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VedaSentio',
      debugShowCheckedModeBanner: false,
      theme: buildVedaTheme(),
      builder: (context, child) => ColoredBox(
        color: VedaColors.background,
        child: Center(
            child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: AppConfig.labPush
              ? Banner(
                  message: 'TEST FCM',
                  location: BannerLocation.topEnd,
                  child: child!,
                )
              : child!,
        )),
      ),
      home: const AuthGate(),
    );
  }
}
