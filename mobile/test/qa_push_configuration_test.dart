import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:vedasentio_mobile/services/token_storage.dart';
import 'package:vedasentio_mobile/config/app_config.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/services/vedasentio_push_notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('QA uses a separate token key; normal builds keep the existing key', () {
    expect(
        AppConfig.tokenStorageKey,
        AppConfig.qaDisablePush
            ? 'vedasentio_qa_access_token'
            : 'vedasentio_access_token');
  });

  test('QA session writes and clears only its configured storage key',
      () async {
    const storage = FlutterSecureStorage();
    final otherKey = AppConfig.qaDisablePush
        ? 'vedasentio_access_token'
        : 'vedasentio_qa_access_token';
    FlutterSecureStorage.setMockInitialValues({otherKey: 'unrelated-session'});
    final tokens = TokenStorage();
    await tokens.save('synthetic-session');
    expect(await tokens.read(), 'synthetic-session');
    expect(await storage.read(key: otherKey), 'unrelated-session');
    await tokens.clear();
    expect(await tokens.read(), isNull);
    expect(await storage.read(key: otherKey), 'unrelated-session');
  });

  test('QA requires explicit debug and local API; default config is preserved',
      () {
    expect(
        AppConfig.apiBaseUrl,
        const String.fromEnvironment('VEDASENTIO_API_BASE_URL',
            defaultValue: 'http://127.0.0.1:8080'));
    for (final url in ['http://127.0.0.1:18080', 'http://10.0.2.2:18080']) {
      expect(
          () => AppConfig.validateQaConfiguration(
              isDebugBuild: true, disablePush: true, baseUrl: url),
          returnsNormally);
    }
    for (final url in [
      'https://example.com',
      'http://127.0.0.1.evil.test',
      'http://user:password@127.0.0.1',
      'http://127.0.0.1/api'
    ]) {
      expect(
          () => AppConfig.validateQaConfiguration(
              isDebugBuild: true, disablePush: true, baseUrl: url),
          throwsStateError);
    }
    expect(
        () => AppConfig.validateQaConfiguration(
            isDebugBuild: false,
            disablePush: true,
            baseUrl: 'http://127.0.0.1:18080'),
        throwsStateError);
    expect(
        () => AppConfig.validateQaConfiguration(
            isDebugBuild: false,
            disablePush: false,
            baseUrl: 'https://production.example.com'),
        returnsNormally);
  });
  test('explicit QA does not initialize or read mobile push tokens', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var tokenReads = 0;
    final service =
        VedaSentioPushNotificationService(currentTokenReader: () async {
      tokenReads++;
      throw StateError('QA must not request Firebase tokens');
    });
    addTearDown(service.dispose);
    await service
        .startAlarmNotificationOpenHandling((_) => fail('Unexpected push'));
    expect(await service.registerCurrentMobileDevice(AuthService()), isFalse);
    expect(await service.unregisterCurrentMobileDeviceForLogout(AuthService()),
        isTrue);
    expect(tokenReads, 0);
  }, skip: !AppConfig.qaDisablePush);
}
