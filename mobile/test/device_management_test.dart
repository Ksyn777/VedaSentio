import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vedasentio_mobile/models/activity_analysis.dart';
import 'package:vedasentio_mobile/models/device.dart';
import 'package:vedasentio_mobile/models/home.dart';
import 'package:vedasentio_mobile/models/home_details_data.dart';
import 'package:vedasentio_mobile/screens/home_details_screen.dart';
import 'package:vedasentio_mobile/services/api_client.dart';
import 'package:vedasentio_mobile/services/api_exception.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/services/token_storage.dart';
import 'package:vedasentio_mobile/theme/veda_theme.dart';
import 'package:vedasentio_mobile/widgets/device_editor_dialog.dart';
import 'package:vedasentio_mobile/widgets/device_pairing_dialog.dart';

const owner = Home(id: 'home_ci', name: 'Dom QA', role: 'owner', createdAt: '');
const viewer = Home(id: 'home_ci', name: 'Dom QA', role: 'viewer', createdAt: '');
final testSecret = List.filled(64, 'a').join();

Map<String, dynamic> rawDevice({
  String homeId = 'home_ci', String name = 'Drzwi QA', String room = 'Hol',
  String lifecycle = 'pending', int revision = 1,
}) => {
  'home_id': homeId, 'id': 'door_ci', 'device_type': 'door_contact',
  'name': name, 'room': room, 'lifecycle': lifecycle, 'revision': revision,
  'is_active': lifecycle == 'active', 'is_online': lifecycle == 'active',
  'last_seen_at': lifecycle == 'active' ? '2026-12-01T10:00:00Z' : null,
  'created_at': '', 'revocation_pending': lifecycle == 'retired',
};

class MemoryTokens extends TokenStorage {
  @override
  Future<String?> read() async => 'fixture-token';
}

class FakeAuth extends AuthService {
  Device device = Device.fromJson(rawDevice());
  List<Device> extraDevices = [];
  final keys = <String>[];
  int pairCalls = 0;
  bool failFirst = false;

  @override
  Future<Device> createDevice(Home home, String type, String name,
      String room, String key) async {
    keys.add(key);
    if (failFirst && keys.length == 1) throw const ApiException('timeout');
    expect(type, 'door_contact');
    device = Device.fromJson(rawDevice(name: name, room: room));
    return device;
  }

  @override
  Future<({String secret, int expiresInSeconds})> beginDevicePairing(
      Home home, Device device) async {
    pairCalls++;
    return (secret: testSecret, expiresInSeconds: 600);
  }

  @override
  Future<HomeDetailsData> loadHomeDetails(String homeId,
      {int eventLimit = 20, int alarmHistoryLimit = 20}) async =>
      HomeDetailsData(devices: [device, ...extraDevices], recentEvents: const [],
        latestEventsByDevice: const {}, activeAlarms: const [], alarmHistory: const []);

  @override
  Future<ActivityAnalysisData> loadActivityAnalysis(String homeId) async =>
      ActivityAnalysisData(homeId: homeId,
        latest: const ActivityWindow(startEpoch: 0, endEpoch: 3600,
          status: 'unknown', reason: 'no_completed_observation', trainingSamples: 0),
        history: const []);
}

Future<void> openDialog(WidgetTester tester, Widget dialog) async {
  await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
    home: Scaffold(body: Builder(builder: (context) => TextButton(
      onPressed: () => showDialog<DeviceEditorResult>(context: context,
        barrierDismissible: false, builder: (_) => dialog),
      child: const Text('Otwórz'),
    )))));
  await tester.tap(find.text('Otwórz'));
  await tester.pumpAndSettle();
}

void main() {
  test('registry calls real scoped routes, revision and idempotency headers', () async {
    var calls = 0;
    final auth = AuthService(tokenStorage: MemoryTokens(), apiClient: ApiClient(
      client: MockClient((req) async {
        calls++;
        expect(req.headers['authorization'], 'Bearer fixture-token');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        switch (calls) {
          case 1:
            expect(req.method, 'POST');
            expect(req.url.path, '/api/homes/home_ci/devices');
            expect(req.headers['idempotency-key'], 'create-key');
            expect(body, {'device_type': 'door_contact', 'name': 'Drzwi QA', 'room': 'Hol'});
            return http.Response(jsonEncode(rawDevice()), 201);
          case 2:
            expect(req.url.path, '/api/homes/home_ci/devices/door_ci/pairing');
            expect(req.method, 'POST');
            expect(body, isEmpty);
            return http.Response(jsonEncode({'pairing_secret': testSecret, 'expires_in_seconds': 600}), 201);
          case 3:
            expect(req.method, 'PATCH');
            expect(req.url.path, '/api/homes/home_ci/devices/door_ci');
            expect(req.headers['if-match'], '"1"');
            expect(body, {'name': 'Drzwi B', 'room': 'Kuchnia'});
            return http.Response(jsonEncode(rawDevice(name: 'Drzwi B', room: 'Kuchnia', revision: 2)), 200);
          case 4:
            expect(req.method, 'POST');
            expect(req.url.path, '/api/homes/home_ci/devices/door_ci/retire');
            expect(req.headers['if-match'], '"2"');
            expect(req.headers['idempotency-key'], 'retire-key');
            return http.Response(jsonEncode(rawDevice(name: 'Drzwi B',
              room: 'Kuchnia', revision: 3, lifecycle: 'retired')), 202);
          default:
            throw StateError('Unexpected HTTP call');
        }
      }),
    ));
    addTearDown(auth.dispose);
    final created = await auth.createDevice(owner, 'door_contact', 'Drzwi QA', 'Hol', 'create-key');
    expect(created.lifecycle, 'pending');
    expect(created.isOnline, false);
    final pairing = await auth.beginDevicePairing(owner, created);
    expect(pairing.secret, testSecret);
    expect(created.isOnline, false);
    final edited = await auth.editDevice(owner, created, 'Drzwi B', 'Kuchnia');
    final retired = await auth.retireDevice(owner, edited, 'retire-key');
    expect(retired.lifecycle, 'retired');
    expect(retired.revocationPending, true);
    expect(retired.isOnline, false);
    await expectLater(auth.createDevice(viewer, 'door_contact', 'X', '', 'key'),
        throwsA(isA<ApiException>().having((e) => e.isForbidden, '403', true)));
    expect(calls, 4);
  });

  test('foreign home and false online response cannot confirm creation', () async {
    var calls = 0;
    final auth = AuthService(tokenStorage: MemoryTokens(), apiClient: ApiClient(
      client: MockClient((_) async => http.Response(jsonEncode(
        ++calls == 1 ? rawDevice(homeId: 'other') : rawDevice(lifecycle: 'active')), 201)),
    ));
    addTearDown(auth.dispose);
    for (var i = 0; i < 2; i++) {
      await expectLater(auth.createDevice(owner, 'door_contact', 'Drzwi QA', 'Hol', 'key'),
          throwsA(isA<ApiException>()));
    }
  });

  test('malformed pairing response rejected', () async {
    final auth = AuthService(tokenStorage: MemoryTokens(), apiClient: ApiClient(
      client: MockClient((_) async => http.Response(
        '{"pairing_secret":"bad","expires_in_seconds":600}', 201)),
    ));
    addTearDown(auth.dispose);
    await expectLater(auth.beginDevicePairing(owner, Device.fromJson(rawDevice())),
        throwsA(isA<ApiException>()));
  });

  testWidgets('registration validates input and reuses request key after timeout',
      (tester) async {
    final auth = FakeAuth()..failFirst = true;
    addTearDown(auth.dispose);
    await openDialog(tester, DeviceEditorDialog(auth: auth, home: owner));
    await tester.tap(find.text('Zapisz czujnik'));
    await tester.pumpAndSettle();
    expect(auth.keys, isEmpty);
    await tester.enterText(find.byType(TextFormField).first, 'Drzwi QA');
    await tester.enterText(find.byType(TextFormField).last, 'Hol');
    await tester.tap(find.text('Zapisz czujnik'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nie potwierdzono zapisu'), findsOneWidget);
    await tester.tap(find.text('Ponów zapis'));
    await tester.pumpAndSettle();
    expect(auth.keys.length, 2);
    expect(auth.keys.first, auth.keys.last);
    expect(auth.device.lifecycle, 'pending');
    expect(auth.device.isOnline, false);
    expect(find.byType(DeviceEditorDialog), findsNothing);
  });

  testWidgets('pairing displays only one-time code and does not claim online',
      (tester) async {
    final auth = FakeAuth();
    addTearDown(auth.dispose);
    await openDialog(tester, DevicePairingDialog(auth: auth, home: owner, device: auth.device));
    await tester.tap(find.text('Wygeneruj kod'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is SelectableText && w.data == testSecret),
        findsOneWidget);
    expect(find.text('Wygeneruj kod'), findsNothing);
    expect(auth.pairCalls, 1);
    expect(auth.device.isOnline, false);
    await tester.tap(find.text('Zamknij'));
    await tester.pumpAndSettle();
    expect(find.byType(DevicePairingDialog), findsNothing);
  });

  testWidgets('retired hidden by default; filter and section survive refresh', (tester) async {
    final auth = FakeAuth()..extraDevices = [
      Device.fromJson({...rawDevice(name: 'Stary czujnik', lifecycle: 'retired'), 'id': 'retired_ci'}),
    ];
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
      home: HomeDetailsScreen(home: owner, authService: auth,
        onSessionExpired: () async {})));
    await tester.pumpAndSettle();
    expect(find.text('Dodaj czujnik'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('monitoring-nav-2')));
    await tester.pumpAndSettle();
    expect(find.text('Stary czujnik'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('device-filter-3')));
    await tester.pumpAndSettle();
    expect(find.text('Stary czujnik'), findsOneWidget);
    expect(find.text('Drzwi QA'), findsNothing);
    await tester.tap(find.byTooltip('Odśwież teraz'));
    await tester.pumpAndSettle();
    expect(find.text('Stary czujnik'), findsOneWidget);
    expect(find.text('Drzwi QA'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('monitoring-nav-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('monitoring-nav-2')));
    await tester.pumpAndSettle();
    expect(find.text('Stary czujnik'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final home in [owner, viewer]) {
    testWidgets('${home.role} sees pending state; actions only for owner',
        (tester) async {
      final auth = FakeAuth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
        home: HomeDetailsScreen(home: home, authService: auth,
            onSessionExpired: () async {})));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('monitoring-nav-2')));
      await tester.pumpAndSettle();
      final pending = find.text('Oczekuje na parowanie');
      await tester.scrollUntilVisible(pending, 200, scrollable: find.byType(Scrollable).first);
      await Scrollable.ensureVisible(tester.element(pending), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(pending, findsOneWidget);
      expect(find.text('Paruj'), findsNothing);
      await tester.tap(pending);
      await tester.pumpAndSettle();
      expect(find.text('Paruj'), home.role == 'owner' ? findsOneWidget : findsNothing);
      expect(find.text('Edytuj czujnik'), home.role == 'owner' ? findsOneWidget : findsNothing);
      expect(find.text('Wycofaj czujnik'), home.role == 'owner' ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
