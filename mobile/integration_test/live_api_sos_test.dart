import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vedasentio_mobile/config/app_config.dart';
import 'package:vedasentio_mobile/models/alarm.dart';
import 'package:vedasentio_mobile/models/home_details_data.dart';
import 'package:vedasentio_mobile/models/sensor_event.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/services/token_storage.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // No desktop input automation: exercise production AuthService and the native
  // QA token store on Windows. Every API request goes to the real C++ backend.
  testWidgets('real QA: login, MQTT SOS, acknowledge, resolve, logout',
      (_) async {
    expect(Platform.isWindows && kDebugMode && AppConfig.qaDisablePush, isTrue);
    AppConfig.validateQaConfiguration(isDebugBuild: kDebugMode);
    const fixturePath = String.fromEnvironment('VEDASENTIO_QA_FIXTURE_FILE');
    expect(fixturePath, isNotEmpty);
    final file = File(fixturePath);
    final fixture =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    await file
        .delete(); // Credentials never become a test report or Git artifact.
    final qaId = fixture['qa_id'] as String;
    final container = fixture['mqtt_container'] as String;
    expect(RegExp(r'^[a-f0-9]{12}$').hasMatch(qaId), isTrue);
    expect(container, 'vsqa-$qaId-mqtt');
    expect(AppConfig.apiBaseUrl, fixture['api_base_url']);
    expect(AppConfig.tokenStorageKey, 'vedasentio_qa_access_token');

    final auth = AuthService();
    final tokens = TokenStorage();
    await tokens.clear(); // Only the explicit QA key, never the normal session.
    addTearDown(() async {
      await auth.logout();
      auth.dispose();
    });
    final session = await auth.login(
        fixture['email'] as String, fixture['password'] as String);
    fixture.remove('password');
    expect(session.user.isActive, isTrue);
    expect(session.homes.where((h) => h.id == 'home_001' && h.role == 'owner'),
        hasLength(1));
    expect(await tokens.read(), isNotEmpty);
    expect((await auth.restore())?.user.id, session.user.id);
    var data = await auth.loadHomeDetails('home_001',
        eventLimit: 100, alarmHistoryLimit: 100);
    expect(data.devices.where((d) => d.id == 'door_001' && d.isActive),
        hasLength(1));
    expect(data.devices.where((d) => d.id == 'sos_001' && d.isActive),
        hasLength(1));
    expect(
        data.activeAlarms
            .where((a) => a.deviceId == 'sos_001' && a.alarmType == 'sos'),
        isEmpty);
    final lastEventId =
        data.recentEvents.fold<int>(0, (n, e) => e.id > n ? e.id : n);
    final lastAlarmId =
        data.alarmHistory.fold<int>(0, (n, a) => a.id > n ? a.id : n);
    var previousTimestamp = 0;

    Future<int> publish(String type, bool value) async {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      final timestamp = now > previousTimestamp ? now : previousTimestamp + 1;
      previousTimestamp = timestamp;
      final stamp = DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true)
          .toIso8601String();
      final result = await Process.run('pwsh', [
        '-NoProfile',
        '-File',
        '${fixture['repository_root']}/scripts/mqtt_test_event.ps1',
        '-HomeId',
        'home_001',
        '-DeviceId',
        'sos_001',
        '-EventType',
        type,
        '-ValueJson',
        value.toString(),
        '-TimestampUtc',
        stamp,
        '-MqttContainer',
        container,
        '-Qos',
        '1',
      ]).timeout(const Duration(seconds: 25));
      expect(result.exitCode, 0,
          reason: 'MQTT publisher failed; credentials/output suppressed.');
      return timestamp;
    }

    List<SensorEvent> matching(
            HomeDetailsData current, String type, bool value, int timestamp) =>
        current.recentEvents.where((e) {
          if (e.id <= lastEventId ||
              e.homeId != 'home_001' ||
              e.deviceId != 'sos_001' ||
              e.eventType != type ||
              e.value is! bool ||
              e.value != value) {
            return false;
          }
          try {
            return DateTime.parse(e.deviceTimestamp)
                    .toUtc()
                    .millisecondsSinceEpoch ==
                timestamp;
          } on FormatException {
            return false;
          }
        }).toList();

    Future<HomeDetailsData> waitFor(
        bool Function(HomeDetailsData) predicate, String phase) async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      do {
        final current = await auth.loadHomeDetails('home_001',
            eventLimit: 100, alarmHistoryLimit: 100);
        if (predicate(current)) return current;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      } while (DateTime.now().isBefore(deadline));
      throw TestFailure(
          'Real QA timeout in $phase; no UI/E2E success inferred from publication.');
    }

    List<Alarm> sosHistory(HomeDetailsData current) => current.alarmHistory
        .where((a) =>
            a.homeId == 'home_001' &&
            a.deviceId == 'sos_001' &&
            a.alarmType == 'sos' &&
            a.id > lastAlarmId)
        .toList();
    final pressedAt = await publish('sos_pressed', true);
    data = await waitFor((current) {
      final events = matching(current, 'sos_pressed', true, pressedAt);
      final alarms = sosHistory(current);
      expect(alarms.length, lessThanOrEqualTo(1));
      return events.isNotEmpty &&
          alarms.length == 1 &&
          alarms.single.status == 'active' &&
          events.any((e) =>
              e.id == alarms.single.sourceEventId &&
              e.id == alarms.single.lastEventId);
    }, 'SOS active');
    final active = sosHistory(data).single;
    expect(active.severity, 'critical');
    expect(data.activeAlarms.where((a) => a.id == active.id), hasLength(1));
    final acknowledged =
        await auth.acknowledgeAlarm(homeId: 'home_001', alarmId: active.id);
    expect(acknowledged.id, active.id);
    expect(acknowledged.status, 'acknowledged');
    expect(acknowledged.acknowledgedBy, session.user.id);
    data = await auth.loadHomeDetails('home_001',
        eventLimit: 100, alarmHistoryLimit: 100);
    expect(sosHistory(data), hasLength(1));
    expect(sosHistory(data).single.status, 'acknowledged');
    expect(
        data.activeAlarms
            .where((a) => a.id == active.id && a.status == 'acknowledged'),
        hasLength(1));
    // Repeating acknowledgement is idempotent in the existing backend.
    expect(
        (await auth.acknowledgeAlarm(homeId: 'home_001', alarmId: active.id))
            .id,
        active.id);
    final clearedAt = await publish('sos_resolved', false);
    data = await waitFor((current) {
      final events = matching(current, 'sos_resolved', false, clearedAt);
      final alarms = sosHistory(current);
      expect(alarms.length, lessThanOrEqualTo(1));
      return alarms.length == 1 &&
          alarms.single.id == active.id &&
          alarms.single.status == 'resolved' &&
          alarms.single.sourceEventId == active.sourceEventId &&
          events.any((e) => e.id == alarms.single.lastEventId) &&
          !current.activeAlarms
              .any((a) => a.deviceId == 'sos_001' && a.alarmType == 'sos');
    }, 'SOS resolved history');
    final resolved = sosHistory(data).single;
    expect(resolved.resolutionSource, 'sensor');
    expect(resolved.resolvedAt, isNotEmpty);
    await auth.logout();
    expect(await tokens.read(), isNull);
    expect(await auth.restore(), isNull);
    // Only public identifiers, never passwords or JWT.
    debugPrint('[LIVE API] PASS owner=${session.user.id} alarm=${active.id} '
        'source_event=${active.sourceEventId} resolved_event=${resolved.lastEventId} '
        'active -> acknowledged -> resolved/sensor; QA session cleared.');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
