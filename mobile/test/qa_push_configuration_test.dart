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
        AppConfig.labPush
            ? 'vedasentio_lab_push_access_token'
            : AppConfig.qaDisablePush
                ? 'vedasentio_qa_access_token'
                : 'vedasentio_access_token');
  });

  test('QA session writes and clears only its configured storage key',
      () async {
    const storage = FlutterSecureStorage();
    final otherKeys = [
      'vedasentio_access_token',
      'vedasentio_qa_access_token',
      'vedasentio_lab_push_access_token',
    ].where((key) => key != AppConfig.tokenStorageKey);
    FlutterSecureStorage.setMockInitialValues({
      for (final key in otherKeys) key: 'unrelated-session',
    });
    final tokens = TokenStorage();
    await tokens.save('synthetic-session');
    expect(await tokens.read(), 'synthetic-session');
    for (final key in otherKeys) {
      expect(await storage.read(key: key), 'unrelated-session');
    }
    await tokens.clear();
    expect(await tokens.read(), isNull);
    for (final key in otherKeys) {
      expect(await storage.read(key: key), 'unrelated-session');
    }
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
              isDebugBuild: true, disablePush: true, enableLabPush: false, baseUrl: url),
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
              isDebugBuild: true, disablePush: true, enableLabPush: false, baseUrl: url),
          throwsStateError);
    }
    expect(
        () => AppConfig.validateQaConfiguration(
            isDebugBuild: false,
            disablePush: true,
            enableLabPush: false,
            baseUrl: 'http://127.0.0.1:18080'),
        throwsStateError);
    expect(
        () => AppConfig.validateQaConfiguration(
            isDebugBuild: false,
            disablePush: false,
            enableLabPush: false,
            baseUrl: 'https://production.example.com'),
        returnsNormally);
  });
  test('real push lab is local debug only; release cannot use local API', () {
    for (final url in ['http://127.0.0.1:18080', 'http://10.0.2.2:18080']) {
      expect(() => AppConfig.validateQaConfiguration(isDebugBuild: true,
          disablePush: false, enableLabPush: true, baseUrl: url), returnsNormally);
    }
    for (final url in ['http://192.168.1.10:18080', 'https://example.com',
        'http://127.0.0.1.evil.test', 'http://user@127.0.0.1:18080']) {
      expect(() => AppConfig.validateQaConfiguration(isDebugBuild: true,
          disablePush: false, enableLabPush: true, baseUrl: url), throwsStateError);
    }
    expect(() => AppConfig.validateQaConfiguration(isDebugBuild: false,
        disablePush: false, enableLabPush: true, baseUrl: 'http://127.0.0.1:8080'),
        throwsStateError);
    expect(() => AppConfig.validateQaConfiguration(isDebugBuild: true,
        disablePush: true, enableLabPush: true, baseUrl: 'http://127.0.0.1:8080'),
        throwsStateError);
    for (final url in ['http://127.0.0.1:8080', 'https://127.0.0.1',
        'http://example.com']) {
      expect(() => AppConfig.validateQaConfiguration(isDebugBuild: false,
          disablePush: false, enableLabPush: false, baseUrl: url), throwsStateError);
    }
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
