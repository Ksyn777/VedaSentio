import 'package:flutter/material.dart';
import 'screens/auth_gate.dart';
import 'theme/veda_theme.dart';

class VedaSentioApp extends StatelessWidget {
  const VedaSentioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VedaSentio',
      debugShowCheckedModeBanner: false,
      theme: buildVedaTheme(),
      home: const AuthGate(),
    );
  }
}
