import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vedasentio_mobile/models/home.dart';
import 'package:vedasentio_mobile/models/session_data.dart';
import 'package:vedasentio_mobile/models/user_profile.dart';
import 'package:vedasentio_mobile/screens/dashboard_screen.dart';
import 'package:vedasentio_mobile/services/api_client.dart';
import 'package:vedasentio_mobile/services/api_exception.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/services/token_storage.dart';
import 'package:vedasentio_mobile/theme/veda_theme.dart';
import 'package:vedasentio_mobile/widgets/home_editor_dialog.dart';

const ownerHome = Home(id: 'home_ci', name: 'Dom A', role: 'owner',
    createdAt: '', revision: 1);
const user = UserProfile(id: 1, email: 'ci@example.invalid',
    firstName: 'CI', lastName: '', phone: '', isActive: true,
    createdAt: '', homes: []);

class MemoryTokens extends TokenStorage {
  String? token = 'qa-token';
  @override
  Future<String?> read() async => token;
  @override
  Future<void> clear() async { token = null; }
}

Map<String, dynamic> responseHome(String name, int rev) => {
  'id': 'home_ci', 'name': name, 'role': 'owner',
  'created_at': '', 'revision': rev,
};

class FakeAuth extends AuthService {
  final names = <String>[];
  final keys = <String>[];
  List<Home> homes = [];
  bool failFirst = false;
  bool conflict = false;
  int reads = 0;

  @override
  Future<Home> createHome(String name, String idempotencyKey) async {
    names.add(name);
    keys.add(idempotencyKey);
    if (failFirst && keys.length == 1) {
      throw const ApiException('timeout');
    }
    final home = Home(id: 'home_ci', name: name, role: 'owner',
        createdAt: '', revision: 1);
    homes = [home];
    return home;
  }

  @override
  Future<Home> editHome(Home home, String name) async {
    names.add(name);
    if (conflict) throw const ApiException('Conflict', statusCode: 409);
    final edited = Home(id: home.id, name: name, role: home.role,
        createdAt: '', revision: home.revision! + 1);
    homes = [edited];
    return edited;
  }

  @override
  Future<SessionData> refreshHomeSession() async {
    reads++;
    return SessionData(user: user, homes: List.of(homes));
  }

  @override
  Future<({List<Never> alarms, Map<String, String> deviceNames, bool complete})>
      loadDashboardHome(String homeId) async =>
        (alarms: const <Never>[], deviceNames: const <String, String>{}, complete: true);
}

Future<void> mountDialog(WidgetTester tester, FakeAuth auth, {Home? home}) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildVedaTheme(),
    home: Scaffold(body: Builder(builder: (context) => TextButton(
      onPressed: () => showDialog<HomeEditorResult>(
        context: context, barrierDismissible: false,
        builder: (_) => HomeEditorDialog(auth: auth, home: home),
      ),
      child: const Text('Otwórz'),
    ))),
  ));
  await tester.tap(find.text('Otwórz'));
  await tester.pumpAndSettle();
}

void main() {
  test('registry API sends idempotency key and quoted revision', () async {
    final auth = AuthService(tokenStorage: MemoryTokens(), apiClient: ApiClient(
      client: MockClient((req) async {
        expect(req.headers['authorization'], 'Bearer qa-token');
        final name = (jsonDecode(req.body) as Map<String, dynamic>)['name'];
        if (req.method == 'POST') {
          expect(req.url.path, '/api/homes');
          expect(req.headers['idempotency-key'], 'fixture-key');
          return http.Response(jsonEncode(responseHome(name as String, 1)), 201);
        }
        expect(req.method, 'PATCH');
        expect(req.url.path, '/api/homes/home_ci');
        expect(req.headers['if-match'], '"1"');
        return http.Response(jsonEncode(responseHome(name as String, 2)), 200);
      }),
    ));
    addTearDown(auth.dispose);
    final created = await auth.createHome('Dom A', 'fixture-key');
    expect(created.revision, 1);
    expect((await auth.editHome(created, 'Dom B')).revision, 2);
    await expectLater(auth.editHome(const Home(id: 'x', name: 'X',
        role: 'viewer', createdAt: '', revision: 1), 'B'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'code', 403)));
  });

  test('registry 401 clears current token', () async {
    final tokens = MemoryTokens();
    final auth = AuthService(tokenStorage: tokens, apiClient: ApiClient(
      client: MockClient((_) async => http.Response('{"error":"expired"}', 401)),
    ));
    addTearDown(auth.dispose);
    await expectLater(auth.createHome('Dom', 'key'),
        throwsA(isA<ApiException>().having((e) => e.isUnauthorized, '401', true)));
    expect(tokens.token, isNull);
  });

  testWidgets('empty name rejected; uncertain create retries the same UUID',
      (tester) async {
    final auth = FakeAuth()..failFirst = true;
    addTearDown(auth.dispose);
    await mountDialog(tester, auth);
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(auth.keys, isEmpty);
    expect(find.text('Podaj nazwę (1–100 znaków).'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Dom B');
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nie potwierdzono zapisu'), findsOneWidget);
    expect(tester.widget<TextFormField>(find.byType(TextFormField)).enabled, false);
    await tester.tap(find.text('Ponów zapis'));
    await tester.pumpAndSettle();
    expect(auth.keys.length, 2);
    expect(auth.keys[0], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(auth.keys[1], auth.keys[0]);
    expect(auth.names, ['Dom B', 'Dom B']);
    expect(find.byType(HomeEditorDialog), findsNothing);
  });

  testWidgets('conflict requires refresh before another edit', (tester) async {
    final auth = FakeAuth()..conflict = true;
    addTearDown(auth.dispose);
    await mountDialog(tester, auth, home: ownerHome);
    await tester.enterText(find.byType(TextFormField), 'Nowa nazwa');
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dane lub uprawnienia uległy zmianie'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Zapisz')).onPressed, isNull);
    await tester.tap(find.text('Zamknij i odśwież'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeEditorDialog), findsNothing);
  });

  testWidgets('empty dashboard creates home and refreshes session; owner edits',
      (tester) async {
    final auth = FakeAuth();
    addTearDown(auth.dispose);
    SessionData session = const SessionData(user: user, homes: []);
    await tester.pumpWidget(MaterialApp(
      theme: buildVedaTheme(),
      home: StatefulBuilder(builder: (context, setState) => DashboardScreen(
        session: session, auth: auth, onLogout: () async {},
        onSessionExpired: () async {},
        onSessionChanged: (next) => setState(() => session = next),
      )),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Dodaj gospodarstwo'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Dodaj gospodarstwo'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Dom B');
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(session.homes.single.name, 'Dom B');
    expect(auth.reads, 1);
    final editButton = find.widgetWithText(TextButton, 'Edytuj nazwę');
    await tester.scrollUntilVisible(editButton, 180,
        scrollable: find.byType(Scrollable).first);
    // A lazily built button may still be clipped by the bottom navigation.
    await Scrollable.ensureVisible(tester.element(editButton), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(editButton.hitTestable(), findsOneWidget);
    expect(tester.widget<TextButton>(editButton).onPressed, isNotNull);
    await tester.tap(editButton.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(HomeEditorDialog), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Dom C');
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(session.homes.single.name, 'Dom C');
    expect(session.homes.single.revision, 2);
    expect(auth.reads, 2);
  });
}
