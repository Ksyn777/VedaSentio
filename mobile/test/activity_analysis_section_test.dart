import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vedasentio_mobile/models/activity_analysis.dart';
import 'package:vedasentio_mobile/services/api_client.dart';
import 'package:vedasentio_mobile/services/api_exception.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/services/token_storage.dart';
import 'package:vedasentio_mobile/theme/veda_theme.dart';
import 'package:vedasentio_mobile/widgets/activity_analysis_section.dart';

const start = 1796032800; // divisible by 3600, synthetic UTC fixture

Map<String, dynamic> window(String status, {String? reason, int? count}) {
  final evaluated = status == 'normal' || status == 'anomaly';
  return {
    'window_start_epoch': start,
    'window_end_epoch': start + 3600,
    'status': status,
    'reason': reason ?? {
      'normal': 'within_profile',
      'anomaly': 'low_activity',
      'learning': 'insufficient_history',
      'unknown': 'incomplete_observation',
    }[status],
    'model': 'hourly_quantiles_v1',
    'training_samples': evaluated ? 7 : status == 'learning' ? 3 : 0,
    'observed_count': status == 'unknown' ? null : count ?? 1,
    'longest_gap_seconds': status == 'unknown' ? null : 1800,
    'expected_count_low': evaluated ? 4 : null,
    'expected_count_high': evaluated ? 6 : null,
    'expected_gap_high_seconds': evaluated ? 1200 : null,
  };
}

Map<String, dynamic> payload(String home, String status,
    {String? reason, int? count, bool history = false}) {
  final latest = window(status, reason: reason, count: count);
  return {
    'home_id': home,
    'latest': latest,
    'history': history ? [latest] : [],
  };
}

ActivityAnalysisData data(String home, String status,
        {String? reason, int? count, bool history = false}) =>
    ActivityAnalysisData.fromJson(
        payload(home, status, reason: reason, count: count, history: history),
        home);

class FakeAuth extends AuthService {
  FakeAuth(this.read);
  final Future<ActivityAnalysisData> Function(String) read;

  @override
  Future<ActivityAnalysisData> loadActivityAnalysis(String homeId) => read(homeId);
}

class MemoryTokens extends TokenStorage {
  String? token = 'fixture-token';

  @override
  Future<String?> read() async => token;

  @override
  Future<void> clear() async => token = null;
}

Future<void> mount(WidgetTester tester, AuthService auth,
    {String home = 'home_a', int revision = 0, bool available = true,
    Future<void> Function()? expired}) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildVedaTheme(),
    home: Scaffold(
      body: SingleChildScrollView(
        child: ActivityAnalysisSection(
          homeId: home, authService: auth,
          refreshRevision: revision, available: available,
          onSessionExpired: expired ?? () async {},
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('parser rejects foreign home, invalid status and missing values', () {
    expect(() => ActivityAnalysisData.fromJson(payload('b', 'normal'), 'a'),
        throwsFormatException);
    final raw = payload('a', 'normal');
    (raw['latest'] as Map<String, dynamic>)['status'] = 'safe';
    expect(() => ActivityAnalysisData.fromJson(raw, 'a'), throwsFormatException);
    (raw['latest'] as Map<String, dynamic>)['status'] = 'normal';
    (raw['latest'] as Map<String, dynamic>)['observed_count'] = null;
    expect(() => ActivityAnalysisData.fromJson(raw, 'a'), throwsFormatException);
  });

  test('real service requests the scoped endpoint and validates response', () async {
    final tokens = MemoryTokens();
    final auth = AuthService(
      tokenStorage: tokens,
      apiClient: ApiClient(client: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/homes/home_a/activity-analysis');
        expect(request.headers['authorization'], 'Bearer fixture-token');
        return http.Response(jsonEncode(payload('home_a', 'anomaly')), 200);
      })),
    );
    addTearDown(auth.dispose);
    final result = await auth.loadActivityAnalysis('home_a');
    expect(result.latest.reason, 'low_activity');
    expect(result.latest.observedCount, 1);
  });

  test('old session 401 must not clear a replacement token', () async {
    final tokens = MemoryTokens();
    final response = Completer<http.Response>();
    final sent = Completer<void>();
    final auth = AuthService(
      tokenStorage: tokens,
      apiClient: ApiClient(client: MockClient((_) {
        sent.complete();
        return response.future;
      })),
    );
    addTearDown(auth.dispose);
    final request = auth.loadActivityAnalysis('home_a');
    final failure = expectLater(request, throwsA(isA<ApiException>().having(
        (e) => e.isUnauthorized, 'isUnauthorized', false)));
    await sent.future;
    tokens.token = 'new-token';
    response.complete(http.Response('{"error":"expired"}', 401));
    await failure;
    expect(tokens.token, 'new-token');
  });

  for (final entry in {
    'learning': 'Uczenie profilu',
    'normal': 'Zdarzenia zgodne z profilem',
    'unknown': 'Brak wystarczających danych',
  }.entries) {
    testWidgets('shows ${entry.key} without claiming safety', (tester) async {
      final auth = FakeAuth((home) async => data(home, entry.key, count: 5));
      addTearDown(auth.dispose);
      await mount(tester, auth);
      expect(find.text(entry.value), findsOneWidget);
      expect(find.text('Wszystko OK'), findsNothing);
      if (entry.key == 'unknown') {
        expect(find.textContaining('Przerwa w obserwacji'), findsOneWidget);
        expect(find.textContaining('Zaobserwowane otwarcia'), findsNothing);
      }
    });
  }

  testWidgets('anomaly has warning palette, explanation and history', (tester) async {
    final auth = FakeAuth((home) async => data(home, 'anomaly', history: true));
    addTearDown(auth.dispose);
    await mount(tester, auth);
    expect(find.text('Wykryto nietypową aktywność'), findsOneWidget);
    expect(find.text('Zaobserwowane otwarcia: 1'), findsOneWidget);
    expect(find.text('Typowy zakres: 4–6'), findsOneWidget);
    expect(tester.widget<Card>(find.byType(Card).first).color,
        VedaColors.warningSoft);
    await tester.tap(find.text('Historia analizy'));
    await tester.pumpAndSettle();
    expect(find.text('Wykryto nietypową aktywność'), findsNWidgets(2));
  });

  testWidgets('network or access failure hides previous analysis', (tester) async {
    var fail = false;
    final auth = FakeAuth((home) async {
      if (fail) throw const ApiException('Denied', statusCode: 403);
      return data(home, 'anomaly');
    });
    addTearDown(auth.dispose);
    await mount(tester, auth);
    expect(find.text('Wykryto nietypową aktywność'), findsOneWidget);
    fail = true;
    await mount(tester, auth, revision: 1);
    expect(find.text('Brak dostępu do analizy aktywności.'), findsOneWidget);
    expect(find.text('Wykryto nietypową aktywność'), findsNothing);
    fail = false;
    await tester.tap(find.text('Ponów analizę'));
    await tester.pumpAndSettle();
    expect(find.text('Wykryto nietypową aktywność'), findsOneWidget);
    await mount(tester, auth, available: false);
    expect(find.textContaining('Analiza niedostępna'), findsOneWidget);
    expect(find.text('Wykryto nietypową aktywność'), findsNothing);
  });

  testWidgets('home switch ignores late response from previous home', (tester) async {
    final late = Completer<ActivityAnalysisData>();
    final auth = FakeAuth((home) =>
        home == 'home_a' ? late.future : Future.value(data(home, 'learning')));
    addTearDown(auth.dispose);
    await mount(tester, auth);
    expect(find.text('Pobieranie analizy aktywności…'), findsOneWidget);
    await mount(tester, auth, home: 'home_b');
    expect(find.text('Uczenie profilu'), findsOneWidget);
    late.complete(data('home_a', 'anomaly'));
    await tester.pumpAndSettle();
    expect(find.text('Wykryto nietypową aktywność'), findsNothing);
    expect(find.text('Uczenie profilu'), findsOneWidget);
  });

  testWidgets('401 invokes session expiry without exposing results', (tester) async {
    var calls = 0;
    final auth = FakeAuth((_) async =>
        throw const ApiException('Expired', statusCode: 401));
    addTearDown(auth.dispose);
    await mount(tester, auth, expired: () async { calls++; });
    expect(calls, 1);
    expect(find.text('Nie udało się pobrać analizy aktywności.'), findsOneWidget);
  });

  testWidgets('narrow screen shows long gap without overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = FakeAuth((home) async =>
        data(home, 'anomaly', reason: 'long_gap', count: 5));
    addTearDown(auth.dispose);
    await mount(tester, auth);
    expect(find.text('Nietypowo długa przerwa między otwarciami.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
