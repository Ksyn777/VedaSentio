import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vedasentio_mobile/models/alarm.dart';
import 'package:vedasentio_mobile/models/home.dart';
import 'package:vedasentio_mobile/models/session_data.dart';
import 'package:vedasentio_mobile/models/user_profile.dart';
import 'package:vedasentio_mobile/screens/dashboard_screen.dart';
import 'package:vedasentio_mobile/services/api_exception.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/theme/veda_theme.dart';
import 'package:vedasentio_mobile/widgets/veda_alarm_card.dart';

const homeA = Home(id: 'a', name: 'Dom A', role: 'owner', createdAt: '');
const homeB = Home(id: 'b', name: 'Dom B', role: 'viewer', createdAt: '');
SessionData session(int id, List<Home> homes) => SessionData(
      user: UserProfile(
        id: id,
        email: 'test@example.invalid',
        firstName: 'QA',
        lastName: 'Test',
        phone: '',
        isActive: true,
        createdAt: '',
        homes: [],
      ),
      homes: homes,
    );

Alarm alarm(int id, String home, String severity, String status) => Alarm(
      id: id,
      homeId: home,
      deviceId: 'device-$home',
      alarmType: severity == 'critical' ? 'sos' : 'device_offline',
      severity: severity,
      status: status,
      startedAt: '2026-11-30T12:00:00Z',
      createdAt: '',
      updatedAt: '',
    );

class FakeAuth extends AuthService {
  final responses = <String, List<Alarm>>{};
  final failures = <String, ApiException>{};
  final reads = <String>[];
  bool complete = true;
  final acknowledgements = <int>[];

  @override
  Future<Alarm> acknowledgeAlarm({required String homeId, required int alarmId}) async {
    acknowledgements.add(alarmId);
    final old = responses[homeId]!.singleWhere((a) => a.id == alarmId);
    final updated = alarm(alarmId, homeId, old.severity, 'acknowledged');
    responses[homeId] = [updated];
    return updated;
  }

  @override
  Future<({List<Alarm> alarms, Map<String, String> deviceNames, bool complete})>
      loadDashboardHome(String homeId) async {
    reads.add(homeId);
    if (failures.containsKey(homeId)) throw failures[homeId]!;
    return (
      alarms: responses[homeId] ?? [],
      deviceNames: {'device-$homeId': 'Czujnik $homeId'},
      complete: complete,
    );
  }
}

Widget app(FakeAuth auth, SessionData data, {Future<void> Function()? expired}) =>
    MaterialApp(
      theme: buildVedaTheme(),
      home: DashboardScreen(
        session: data,
        auth: auth,
        onLogout: () async {},
        onSessionExpired: expired ?? () async {},
      ),
    );

Future<void> refresh(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Odśwież alarmy'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('two homes: critical first, acknowledgement stays red, resolution',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = FakeAuth()
      ..responses['a'] = [alarm(1, 'a', 'warning', 'active')]
      ..responses['b'] = [
        alarm(2, 'b', 'critical', 'acknowledged'),
        alarm(2, 'b', 'critical', 'acknowledged'),
        alarm(3, 'b', 'critical', 'resolved'),
      ];
    addTearDown(auth.dispose);
    await tester.pumpWidget(app(auth, session(1, [homeA, homeB])));
    await tester.pumpAndSettle();
    final red = find.byKey(const ValueKey('dashboard-b-2'));
    final yellow = find.byKey(const ValueKey('dashboard-a-1'));
    expect(red, findsOneWidget);
    expect(yellow, findsOneWidget);
    expect(tester.getTopLeft(red).dy, lessThan(tester.getTopLeft(yellow).dy));
    expect(find.byKey(const ValueKey('dashboard-b-3')), findsNothing);
    expect(tester.widget<VedaAlarmCard>(red).sourceLabel, 'Dom B • Czujnik b');
    expect(
      AlarmPalette.forAlarm(tester.widget<VedaAlarmCard>(red).alarm).background,
      VedaColors.criticalSoft,
    );
    auth.responses['b'] = [alarm(2, 'b', 'critical', 'resolved')];
    await refresh(tester);
    expect(red, findsNothing);
    expect(yellow, findsOneWidget);
    auth.responses['a'] = [];
    await refresh(tester);
    expect(find.text('Brak aktywnych alarmów'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('network failure keeps known hazard explicitly stale; 403 clears',
      (tester) async {
    final auth = FakeAuth()
      ..responses['a'] = [alarm(1, 'a', 'warning', 'active')];
    addTearDown(auth.dispose);
    await tester.pumpWidget(app(auth, session(1, [homeA])));
    await tester.pumpAndSettle();
    auth.failures['a'] = const ApiException('timeout');
    await refresh(tester);
    expect(find.byKey(const ValueKey('dashboard-a-1')), findsOneWidget);
    expect(find.textContaining('Stan bezpieczeństwa jest nieznany'),
        findsOneWidget);
    expect(find.text('Brak aktywnych alarmów'), findsNothing);
    auth.failures['a'] = const ApiException('forbidden', statusCode: 403);
    await refresh(tester);
    expect(find.byKey(const ValueKey('dashboard-a-1')), findsNothing);
    expect(find.text('Brak aktywnych alarmów'), findsNothing);
    auth.failures.clear();
    auth.responses['a'] = [];
    await refresh(tester);
    expect(find.text('Brak aktywnych alarmów'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('foreign home response never shown and 401 expires the session',
      (tester) async {
    final auth = FakeAuth()
      ..responses['a'] = [alarm(1, 'b', 'critical', 'active')];
    addTearDown(auth.dispose);
    var expired = 0;
    await tester.pumpWidget(app(auth, session(1, [homeA]), expired: () async {
      expired++;
    }));
    await tester.pumpAndSettle();
    expect(auth.reads, ['a']);
    expect(find.byType(VedaAlarmCard), findsNothing);
    expect(find.text('Brak aktywnych alarmów'), findsNothing);
    auth.failures['a'] = const ApiException('unauthorized', statusCode: 401);
    await refresh(tester);
    expect(expired, 1);
    expect(find.byType(VedaAlarmCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('direct details acknowledge only for authorized role',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1100);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = FakeAuth()
      ..responses['a'] = [alarm(1, 'a', 'critical', 'active')]
      ..responses['b'] = [alarm(2, 'b', 'warning', 'active')];
    addTearDown(auth.dispose);
    await tester.pumpWidget(app(auth, session(1, [homeA, homeB])));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Urządzenie offline'));
    await tester.pumpAndSettle();
    expect(find.text('Szczegóły alarmu'), findsOneWidget);
    expect(find.text('Potwierdź alarm'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alarm SOS'));
    await tester.pumpAndSettle();
    expect(find.text('Szczegóły alarmu'), findsOneWidget);
    await tester.tap(find.text('Potwierdź alarm'));
    await tester.pumpAndSettle();
    expect(auth.acknowledgements, [1]);
    expect(tester.widget<VedaAlarmCard>(
      find.byKey(const ValueKey('dashboard-a-1')),
    ).alarm.isAcknowledged, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('incomplete page preserves known hazards until complete refresh',
      (tester) async {
    final auth = FakeAuth()
      ..responses['a'] = [alarm(1, 'a', 'critical', 'active')];
    addTearDown(auth.dispose);
    await tester.pumpWidget(app(auth, session(1, [homeA])));
    await tester.pumpAndSettle();
    auth.responses['a'] = [];
    auth.complete = false;
    await refresh(tester);
    expect(find.byKey(const ValueKey('dashboard-a-1')), findsOneWidget);
    expect(find.textContaining('Stan bezpieczeństwa jest nieznany'),
        findsOneWidget);
    auth.complete = true;
    await refresh(tester);
    expect(find.byKey(const ValueKey('dashboard-a-1')), findsNothing);
    expect(find.text('Brak aktywnych alarmów'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('periodic refresh and account replacement clear old hazards',
      (tester) async {
    final auth = FakeAuth()
      ..responses['a'] = [alarm(1, 'a', 'warning', 'active')];
    addTearDown(auth.dispose);
    await tester.pumpWidget(app(auth, session(1, [homeA])));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dashboard-a-1')), findsOneWidget);
    auth.responses['a'] = [alarm(1, 'a', 'warning', 'resolved')];
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dashboard-a-1')), findsNothing);
    auth.responses['a'] = [alarm(4, 'a', 'critical', 'active')];
    await refresh(tester);
    expect(find.byKey(const ValueKey('dashboard-a-4')), findsOneWidget);
    await tester.pumpWidget(app(auth, session(2, [homeB])));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dashboard-a-4')), findsNothing);
    expect(auth.reads.last, 'b');
    await tester.pumpWidget(const SizedBox());
  });
}
