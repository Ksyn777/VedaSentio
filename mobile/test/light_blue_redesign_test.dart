import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vedasentio_mobile/models/alarm.dart';
import 'package:vedasentio_mobile/models/activity_analysis.dart';
import 'package:vedasentio_mobile/models/device.dart';
import 'package:vedasentio_mobile/models/home.dart';
import 'package:vedasentio_mobile/models/home_details_data.dart';
import 'package:vedasentio_mobile/models/sensor_event.dart';
import 'package:vedasentio_mobile/models/session_data.dart';
import 'package:vedasentio_mobile/models/user_profile.dart';
import 'package:vedasentio_mobile/screens/account_screen.dart';
import 'package:vedasentio_mobile/screens/activity_screen.dart';
import 'package:vedasentio_mobile/screens/alarm_details_screen.dart';
import 'package:vedasentio_mobile/screens/alarm_history_screen.dart';
import 'package:vedasentio_mobile/screens/dashboard_screen.dart';
import 'package:vedasentio_mobile/screens/home_details_screen.dart';
import 'package:vedasentio_mobile/screens/login_screen.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/theme/veda_theme.dart';
import 'package:vedasentio_mobile/widgets/veda_alarm_card.dart';

const _home = Home(
    id: 'home_test',
    name: 'Dom Aleksandry i Stanisława — gospodarstwo rodzinne',
    role: 'owner',
    createdAt: '');
const _session = SessionData(
    user: UserProfile(
        id: 1,
        email: 'opiekun@example.invalid',
        firstName: 'Aleksandra',
        lastName: 'Kowalska-Wiśniewska',
        phone: '',
        isActive: true,
        createdAt: '',
        homes: []),
    homes: [_home]);
Alarm _alarm(String status, {String severity = 'critical'}) => Alarm(
    id: 1,
    homeId: _home.id,
    deviceId: 'sos_test',
    alarmType: severity == 'critical' ? 'sos' : 'device_offline',
    severity: severity,
    status: status,
    startedAt: '2026-11-30T10:42:00Z',
    acknowledgedAt: status == 'acknowledged' ? '2026-11-30T10:43:00Z' : null,
    resolvedAt: status == 'resolved' ? '2026-11-30T10:44:00Z' : null,
    resolutionSource: status == 'resolved' ? 'sensor' : null,
    createdAt: '',
    updatedAt: '');
final _event = SensorEvent(
    id: 1,
    homeId: _home.id,
    deviceId: 'door_test',
    eventType: 'door_closed',
    value: false,
    deviceTimestamp: '2026-11-30T10:35:00Z',
    receivedAt: '2026-11-30T10:35:00Z');

/// Fixtures exist only in tests. Application continues to use the real API.
class _Auth extends AuthService {
  bool emptyMonitoring = false;
  int logins = 0;
  int eventReads = 0;
  int alarmReads = 0;
  List<SensorEvent> events = [_event];
  List<Alarm> alarms = [
    _alarm('active'),
    _alarm('acknowledged', severity: 'warning'),
    _alarm('resolved'),
  ];
  @override
  Future<SessionData> login(String email, String password) async {
    logins++;
    return _session;
  }

  @override
  Future<List<SensorEvent>> loadHomeEvents(String homeId,
      {int limit = 50}) async {
    eventReads++;
    return events;
  }

  @override
  Future<List<Alarm>> loadHomeAlarms(String homeId,
      {String? status, int limit = 50}) async {
    alarmReads++;
    return alarms;
  }
  @override
  Future<({List<Alarm> alarms, Map<String, String> deviceNames, bool complete})>
      loadDashboardHome(String homeId) async => (
        alarms: alarms.where((alarm) => alarm.isActive).toList(),
        deviceNames: const {'sos_test': 'Przycisk SOS'},
        complete: true,
      );

  @override
  Future<ActivityAnalysisData> loadActivityAnalysis(String homeId) async =>
      ActivityAnalysisData(
        homeId: homeId,
        latest: const ActivityWindow(
          startEpoch: 0, endEpoch: 3600, status: 'unknown',
          reason: 'no_completed_observation', trainingSamples: 0,
        ),
        history: const [],
      );

  @override
  Future<HomeDetailsData> loadHomeDetails(String homeId,
          {int eventLimit = 20, int alarmHistoryLimit = 20}) async =>
      emptyMonitoring ? HomeDetailsData(devices: const [], recentEvents: const [],
        latestEventsByDevice: const {}, activeAlarms: const [], alarmHistory: const []) :
      HomeDetailsData(devices: const [
        Device(
            homeId: 'home_test',
            id: 'door_test',
            deviceType: 'door_contact',
            name: 'Czujnik drzwi wejściowych przy pokoju osoby pod opieką',
            isActive: true,
            isOnline: true,
            lastSeenAt: '2026-11-30T10:40:00Z',
            createdAt: '')
      ], recentEvents: [
        _event
      ], latestEventsByDevice: {
        'door_test': _event
      }, activeAlarms: [
        _alarm('active')
      ], alarmHistory: [
        _alarm('resolved')
      ]);
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (!const bool.fromEnvironment('VEDASENTIO_EXPORT_WIDGETS')) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/redesign-preview/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  for (final status in ['active', 'acknowledged', 'resolved']) {
    testWidgets('alarm $status keeps text and correct palette', (tester) async {
      final alarm = _alarm(status);
      expect(
          AlarmPalette.forAlarm(alarm).background,
          status == 'resolved'
              ? VedaColors.resolvedSoft
              : VedaColors.criticalSoft);
      await tester.pumpWidget(MaterialApp(
          theme: buildVedaTheme(),
          home: Scaffold(body: VedaAlarmCard(alarm: alarm))));
      await tester.pumpAndSettle();
      expect(find.text(alarm.statusLabel), findsOneWidget);
      expect(find.text('Krytyczny •'), findsOneWidget);
      expect(find.text('Alarm SOS'), findsOneWidget);
      final icon = tester.widget<Icon>(find.byIcon(
        status == 'resolved'
            ? Icons.check_circle_outline_rounded
            : Icons.warning_amber_rounded,
      ));
      expect(icon.color, AlarmPalette.forAlarm(alarm).text);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('disabled footer never opens alarm details', (tester) async {
    var opens = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildVedaTheme(),
      home: Scaffold(
        body: VedaAlarmCard(
          alarm: _alarm('active'),
          onTap: () => opens++,
          footer: const FilledButton(
            onPressed: null,
            child: Text('Potwierdzanie...'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    await tester.tap(find.text('Potwierdzanie...'));
    await tester.pump();
    expect(opens, 0);
    await tester.tap(find.text('Alarm SOS'));
    await tester.pump();
    expect(opens, 1);
  });

  test('acknowledged warning remains orange; only resolved turns green', () {
    expect(
        AlarmPalette.forAlarm(_alarm('acknowledged', severity: 'warning'))
            .background,
        VedaColors.warningSoft);
    expect(
        AlarmPalette.forAlarm(_alarm('resolved', severity: 'warning'))
            .background,
        VedaColors.resolvedSoft);
  });
  for (final width in [320.0, 390.0, 430.0, 1280.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets(
          'all screens fit $width dp, text scale $scale, long Polish names',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final auth = _Auth();
        addTearDown(auth.dispose);
        final screens = <String, Widget>{
          'login': LoginScreen(auth: auth, onLogin: (_) {}),
          'dashboard': DashboardScreen(
              session: _session,
              auth: auth,
              onLogout: () async {},
              onSessionExpired: () async {}),
          'monitoring': HomeDetailsScreen(
              home: _home, authService: auth, onSessionExpired: () async {}),
          'details': AlarmDetailsScreen(
              alarm: _alarm('active'), sourceLabel: 'Przycisk SOS'),
          'activity': Scaffold(
              body: ActivityScreen(
                  session: _session,
                  auth: auth,
                  onSessionExpired: () async {})),
          'history': Scaffold(
              body: AlarmHistoryScreen(
                  session: _session,
                  auth: auth,
                  onSessionExpired: () async {})),
          'account': Scaffold(
              body: AccountScreen(session: _session, onLogout: () async {})),
        };
        for (final entry in screens.entries) {
          final key = GlobalKey();
          await tester.pumpWidget(MaterialApp(
              theme: buildVedaTheme(),
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: RepaintBoundary(key: key, child: entry.value)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: entry.key);
          if (width == 390 && scale == 1) {
            await _capture(tester, key, entry.key);
          }
          final scroll = find.byType(Scrollable).hitTestable();
          if (scroll.evaluate().isNotEmpty) {
            for (var i = 0; i < 6; i++) {
              await tester.drag(scroll.first, const Offset(0, -500));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull,
                  reason: '${entry.key} scrolled');
            }
          }
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  }
  for (final width in [390.0, 1440.0]) {
    testWidgets('Monitoring 2.0 navigation and notification route at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final auth = _Auth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
        home: HomeDetailsScreen(home: _home, authService: auth,
          onSessionExpired: () async {})));
      await tester.pumpAndSettle();
      expect(find.text('Dodaj czujnik'), findsNothing);
      Future<void> select(int index) async {
        await tester.tap(find.byKey(ValueKey('monitoring-nav-$index')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await select(2);
      expect(find.text('Dodaj czujnik'), findsOneWidget);
      await select(3);
      expect(find.text('Zamknięto drzwi'), findsOneWidget);
      expect(find.text('Zakończony'), findsNothing);
      await tester.tap(find.text('Zakończone alarmy'));
      await tester.pumpAndSettle();
      expect(find.text('Zakończony'), findsOneWidget);
      expect(find.text('Zamknięto drzwi'), findsNothing);
      await select(4);
      expect(find.text('Brak wystarczających danych'), findsOneWidget);
      await select(3);
      expect(find.text('Zakończony'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
        home: HomeDetailsScreen(home: _home, authService: auth,
          openedAlarmId: 1, onSessionExpired: () async {})));
      await tester.pumpAndSettle();
      expect(find.text('Alarm z powiadomienia'), findsOneWidget);
      expect(find.text('Alarm SOS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [960.0, 1440.0]) {
    testWidgets('overview grid and quick actions at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final auth = _Auth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
        home: HomeDetailsScreen(home: _home, authService: auth,
          onSessionExpired: () async {})));
      await tester.pumpAndSettle();
      final keys = ['monitoring', 'alarms', 'devices', 'last-event'];
      final top = tester.getTopLeft(find.byKey(const ValueKey('overview-monitoring'))).dy;
      for (final key in keys) {
        final card = find.byKey(ValueKey('overview-$key'));
        expect(card, findsOneWidget);
        expect(tester.getTopLeft(card).dy, top);
      }
      expect(find.text('Wszystko OK'), findsNothing);
      expect(find.text('ALARM'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('overview-action-2')));
      await tester.pumpAndSettle();
      expect(find.text('Dodaj czujnik'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('monitoring-nav-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview-last-event')));
      await tester.pumpAndSettle();
      expect(find.text('Zamknięto drzwi'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('compact mobile overview removes duplicate actions but keeps all sections', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final auth = _Auth()..emptyMonitoring = true;
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
      home: HomeDetailsScreen(home: _home, authService: auth,
        onSessionExpired: () async {})));
    await tester.pumpAndSettle();
    for (final key in ['monitoring', 'alarms', 'devices', 'last-event']) {
      expect(find.byKey(ValueKey('overview-$key')), findsOneWidget);
    }
    expect(find.text('Szybkie działania'), findsNothing);
    expect(find.byKey(const ValueKey('overview-action-2')), findsNothing);
    expect(find.text('Monitoring nieaktywny').hitTestable(), findsOneWidget);
    expect(find.text('Brak aktywnych czujników'), findsOneWidget);
    expect(find.text('Brak zapisanych zdarzeń'), findsOneWidget);
    final analysis = find.text('Otwórz analizę ›');
    await tester.ensureVisible(analysis);
    await tester.pumpAndSettle();
    expect(analysis.hitTestable(), findsOneWidget);
    await tester.tap(analysis);
    await tester.pumpAndSettle();
    expect(find.text('Analiza'), findsWidgets);
    expect(find.byKey(const ValueKey('overview-monitoring')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('monitoring-nav-2')));
    await tester.pumpAndSettle();
    expect(find.text('Dodaj czujnik'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile overview keeps critical alarm above metrics', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final auth = _Auth();
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
      home: HomeDetailsScreen(home: _home, authService: auth,
        onSessionExpired: () async {})));
    await tester.pumpAndSettle();
    expect(find.text('ALARM').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.text('ALARM')).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey('overview-monitoring'))).dy));
    expect(find.text('Szybkie działania'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('monitoring-nav-1')));
    await tester.pumpAndSettle();
    expect(find.text('Potwierdź alarm'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact desktop overview fits empty monitoring at 960 x 700 dp', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final auth = _Auth()..emptyMonitoring = true;
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
      home: HomeDetailsScreen(home: _home, authService: auth,
        onSessionExpired: () async {})));
    await tester.pumpAndSettle();
    expect(find.text('Monitoring nieaktywny'), findsOneWidget);
    expect(find.text('Brak zapisanych zdarzeń'), findsOneWidget);
    final navTop = tester.getTopLeft(find.byType(NavigationBar)).dy;
    expect(tester.getBottomRight(find.text('Otwórz analizę ›')).dy, lessThan(navTop));
    expect(tester.getBottomRight(find.text('Analiza dotyczy zdarzeń czujników, a nie stanu zdrowia lub bezpieczeństwa domownika.')).dy, lessThanOrEqualTo(navTop));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact global dashboard opens monitoring at 960 x 700 dp', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final auth = _Auth()..alarms = [];
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildVedaTheme(),
      home: DashboardScreen(session: _session, auth: auth,
        onLogout: () async {}, onSessionExpired: () async {})));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('open-monitoring-home_test'));
    expect(open.hitTestable(), findsOneWidget);
    expect(tester.getBottomRight(open).dy,
      lessThan(tester.getTopLeft(find.byType(NavigationBar)).dy));
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byType(HomeDetailsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('login keeps validation and successful callback', (tester) async {
    final auth = _Auth();
    addTearDown(auth.dispose);
    SessionData? result;
    await tester.pumpWidget(MaterialApp(
        theme: buildVedaTheme(),
        home: LoginScreen(auth: auth, onLogin: (session) => result = session)));
    await tester.ensureVisible(find.text('Zaloguj'));
    await tester.tap(find.text('Zaloguj'));
    await tester.pumpAndSettle();
    expect(auth.logins, 0);
    expect(find.text('Podaj e-mail.'), findsOneWidget);
    expect(find.text('Podaj hasło.'), findsOneWidget);
    await tester.enterText(
        find.byType(TextFormField).first, 'ci@example.invalid');
    await tester.enterText(find.byType(TextFormField).last, 'fixture-only');
    await tester.ensureVisible(find.text('Zaloguj'));
    await tester.tap(find.text('Zaloguj'));
    await tester.pumpAndSettle();
    expect(auth.logins, 1);
    expect(result, same(_session));
  });
  testWidgets('history and activity reload on tab return and manual refresh',
      (tester) async {
    final auth = _Auth()
      ..events = []
      ..alarms = [];
    addTearDown(auth.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildVedaTheme(),
      home: DashboardScreen(
        session: _session,
        auth: auth,
        onLogout: () async {},
        onSessionExpired: () async {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(auth.eventReads, 0);
    expect(auth.alarmReads, 0);

    Future<void> select(int index) async {
      await tester.tap(find.byType(NavigationDestination).at(index));
      await tester.pumpAndSettle();
    }

    await select(2);
    expect(auth.alarmReads, 1);
    expect(find.text('Brak alarmów'), findsOneWidget);
    await tester.tap(find.text('Krytyczne'));
    await tester.pumpAndSettle();

    await select(1);
    expect(auth.eventReads, 1);
    expect(find.text('Brak aktywności'), findsOneWidget);
    await select(0);

    auth.alarms = [
      _alarm('resolved'),
      _alarm('active', severity: 'warning'),
    ];
    auth.events = [_event];

    await select(2);
    expect(auth.alarmReads, 2);
    expect(find.text('Zakończony'), findsOneWidget);
    expect(find.text('Urządzenie offline'), findsNothing);
    expect(tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Krytyczne'),
    ).selected, isTrue);

    await tester.tap(find.byTooltip('Odśwież teraz'));
    await tester.pumpAndSettle();
    expect(auth.alarmReads, 3);

    await select(1);
    expect(auth.eventReads, 2);
    expect(find.text('Ostatnie zdarzenia: 1'), findsOneWidget);
    expect(find.text('Brak aktywności'), findsNothing);
    await tester.tap(find.byTooltip('Odśwież teraz'));
    await tester.pumpAndSettle();
    expect(auth.eventReads, 3);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0, 960.0]) {
    testWidgets('account logout is visible without scrolling at $width dp', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var logouts = 0;
      await tester.pumpWidget(MaterialApp(
        theme: buildVedaTheme(),
        home: Scaffold(body: AccountScreen(session: _session,
          onLogout: () async { logouts++; })),
      ));
      await tester.pumpAndSettle();
      final logout = find.text('Wyloguj się');
      expect(logout.hitTestable(), findsOneWidget);
      await tester.tap(logout);
      await tester.pumpAndSettle();
      expect(logouts, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('navigation and account logout remain available', (tester) async {
    final auth = _Auth();
    addTearDown(auth.dispose);
    var logouts = 0;
    await tester.pumpWidget(MaterialApp(
        theme: buildVedaTheme(),
        home: DashboardScreen(
            session: _session,
            auth: auth,
            onLogout: () async {
              logouts++;
            },
            onSessionExpired: () async {})));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pumpAndSettle();
    expect(find.text('Aktywność'), findsWidgets);
    await tester.tap(find.byType(NavigationDestination).at(2));
    await tester.pumpAndSettle();
    expect(find.text('Historia alarmów'), findsOneWidget);
    await tester.tap(find.byType(NavigationDestination).last);
    await tester.pumpAndSettle();
    expect(find.text('Wyloguj się').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Wyloguj się'));
    await tester.pumpAndSettle();
    expect(logouts, 1);
  });
}
