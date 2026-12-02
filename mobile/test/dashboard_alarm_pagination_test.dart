import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vedasentio_mobile/services/api_client.dart';
import 'package:vedasentio_mobile/services/api_exception.dart';
import 'package:vedasentio_mobile/services/auth_service.dart';
import 'package:vedasentio_mobile/services/token_storage.dart';

class MemoryTokens extends TokenStorage {
  String? token = 'fixture-token';

  @override
  Future<String?> read() async => token;

  @override
  Future<void> clear() async {
    token = null;
  }
}

Map<String, dynamic> item(int id, {String home = 'a'}) => {
      'id': id,
      'home_id': home,
      'device_id': 'door',
      'status': 'active',
      'severity': id == 1 ? 'critical' : 'warning',
      'alarm_type': 'device_offline',
      'started_at': '2026-11-30T12:00:00Z',
    };

http.Response jsonResponse(Object value, {int status = 200}) =>
    http.Response(jsonEncode(value), status,
        headers: {'content-type': 'application/json'});

void main() {
  test('reads all bounded pages including oldest alarm', () async {
    final requests = <String?>[];
    final auth = AuthService(
      tokenStorage: MemoryTokens(),
      apiClient: ApiClient(client: MockClient((request) async {
        if (request.url.path.endsWith('/devices')) return jsonResponse([]);
        expect(request.url.path, '/api/homes/a/alarms');
        expect(request.url.queryParameters['limit'], '500');
        expect(request.url.queryParameters['active'], 'true');
        expect(request.headers['Authorization'], 'Bearer fixture-token');
        final cursor = request.url.queryParameters['after_id'];
        requests.add(cursor);
        if (cursor == null) {
          return jsonResponse(List.generate(500, (i) => item(501 - i)));
        }
        if (cursor == '0') {
          return jsonResponse(List.generate(500, (i) => item(i + 1)));
        }
        expect(cursor, '500');
        return jsonResponse([item(501)]);
      })),
    );
    addTearDown(auth.dispose);
    final data = await auth.loadDashboardHome('a');
    expect(requests, [null, '0', '500']);
    expect(data.complete, isTrue);
    expect(data.alarms.length, 501);
    expect(data.alarms.any((a) => a.id == 1 && a.isCritical), isTrue);
  });

  test('legacy backend ignoring cursor never claims complete coverage',
      () async {
    final auth = AuthService(
      tokenStorage: MemoryTokens(),
      apiClient: ApiClient(client: MockClient((request) async {
        if (request.url.path.endsWith('/devices')) return jsonResponse([]);
        return jsonResponse(List.generate(500, (i) => item(500 - i)));
      })),
    );
    addTearDown(auth.dispose);
    final data = await auth.loadDashboardHome('a');
    expect(data.complete, isFalse);
    expect(data.alarms.length, 500);
  });

  test('small legacy response remains compatible', () async {
    final auth = AuthService(
      tokenStorage: MemoryTokens(),
      apiClient: ApiClient(client: MockClient((request) async {
        if (request.url.path.endsWith('/devices')) return jsonResponse([]);
        expect(request.url.queryParameters['after_id'], isNull);
        return jsonResponse([item(1)]);
      })),
    );
    addTearDown(auth.dispose);
    final data = await auth.loadDashboardHome('a');
    expect(data.complete, isTrue);
    expect(data.alarms.single.id, 1);
  });

  test('forbidden subsequent page must not return cached private data',
      () async {
    final auth = AuthService(
      tokenStorage: MemoryTokens(),
      apiClient: ApiClient(client: MockClient((request) async {
        if (request.url.queryParameters.containsKey('after_id')) {
          return jsonResponse({'error': 'forbidden'}, status: 403);
        }
        return jsonResponse(List.generate(500, (i) => item(i + 1)));
      })),
    );
    addTearDown(auth.dispose);
    await expectLater(auth.loadDashboardHome('a'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'code', 403)));
  });

  test('foreign home in first page is rejected', () async {
    final auth = AuthService(
      tokenStorage: MemoryTokens(),
      apiClient: ApiClient(client: MockClient((request) async {
        return jsonResponse([item(1, home: 'foreign')]);
      })),
    );
    addTearDown(auth.dispose);
    await expectLater(auth.loadDashboardHome('a'), throwsA(isA<ApiException>()));
  });
}
