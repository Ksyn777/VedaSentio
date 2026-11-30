import 'package:flutter/material.dart';
import 'app.dart';
import 'config/app_config.dart';
import 'package:flutter/foundation.dart';

void main() {
  AppConfig.validateQaConfiguration(isDebugBuild: kDebugMode);
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VedaSentioApp());
}
