import '../models/alarm.dart';
import '../config/app_config.dart';
import '../models/activity_analysis.dart';
import '../models/device.dart';
import '../models/home.dart';
import '../models/home_details_data.dart';
import '../models/sensor_event.dart';
import '../models/session_data.dart';
import '../models/user_profile.dart';
import 'api_client.dart';
import 'api_exception.dart';
import 'token_storage.dart';

class AuthService {
  AuthService({
    ApiClient? apiClient,
    TokenStorage? tokenStorage,
  })  : _api = apiClient ?? ApiClient(),
        _tokens = tokenStorage ?? TokenStorage();

  final ApiClient _api;
  final TokenStorage _tokens;

  Future<SessionData> login(
    String email,
    String password,
  ) async {
    final login = await _api.post(
      '/api/auth/login',
      {
        'email': email.trim(),
        'password': password,
      },
    );

    final token = login['access_token'];

    if (token is! String ||
        token.isEmpty) {
      throw const ApiException(
        'Brak tokena dostępu.',
      );
    }

    await _tokens.save(token);

    try {
      return await _load(token);
    } catch (_) {
      await _tokens.clear();
      rethrow;
    }
  }

  Future<SessionData?> restore() async {
    final token =
        await _tokens.read();

    if (token == null ||
        token.isEmpty) {
      return null;
    }

    try {
      return await _load(token);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
        return null;
      }

      rethrow;
    }
  }

  Future<HomeDetailsData> loadHomeDetails(
    String homeId, {
    int eventLimit = 20,
    int alarmHistoryLimit = 20,
  }) async {
    final token = await _requireToken();

    try {
      final devicesRaw =
          await _api.getList(
        '/api/homes/$homeId/devices',
        token,
      );

      final eventsRaw =
          await _api.getList(
        '/api/homes/$homeId/events?limit=$eventLimit',
        token,
      );

      final activeAlarmsRaw =
          await _api.getList(
        '/api/homes/$homeId/alarms?active=true',
        token,
      );

      final alarmHistoryRaw =
          await _api.getList(
        '/api/homes/$homeId/alarms?limit=$alarmHistoryLimit',
        token,
      );

      final devices = devicesRaw
          .whereType<
              Map<String, dynamic>>()
          .map(Device.fromJson)
          .toList(growable: false);

      final events = eventsRaw
          .whereType<
              Map<String, dynamic>>()
          .map(SensorEvent.fromJson)
          .toList(growable: false);

      final activeAlarms =
          activeAlarmsRaw
              .whereType<
                  Map<String, dynamic>>()
              .map(Alarm.fromJson)
              .toList(growable: false);

      final alarmHistory =
          alarmHistoryRaw
              .whereType<
                  Map<String, dynamic>>()
              .map(Alarm.fromJson)
              .toList(growable: false);

      final List<
          MapEntry<
              String,
              SensorEvent?>> latestEntries =
          await Future.wait<
              MapEntry<
                  String,
                  SensorEvent?>>(
        devices.map<
            Future<
                MapEntry<
                    String,
                    SensorEvent?>>>(
          (device) async {
            try {
              final latestJson =
                  await _api.getObject(
                '/api/homes/$homeId/devices/${device.id}/latest',
                token,
              );

              return MapEntry<
                  String,
                  SensorEvent?>(
                device.id,
                SensorEvent.fromJson(
                  latestJson,
                ),
              );
            } on ApiException catch (error) {
              if (error.statusCode ==
                  404) {
                return MapEntry<
                    String,
                    SensorEvent?>(
                  device.id,
                  null,
                );
              }

              rethrow;
            }
          },
        ),
      );

      return HomeDetailsData(
        devices: devices,
        recentEvents: events,
        latestEventsByDevice:
            Map<
                String,
                SensorEvent?>.fromEntries(
          latestEntries,
        ),
        activeAlarms: activeAlarms,
        alarmHistory: alarmHistory,
      );
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }

      rethrow;
    }
  }

  // A response from a replaced session must not mutate the new session.
  Future<T> _registrySession<T>(Future<T> Function(String) action) async {
    final token = await _requireToken();
    try {
      final result = await action(token);
      if (await _tokens.read() != token) {
        throw const ApiException('Sesja uległa zmianie.');
      }
      return result;
    } on ApiException catch (error) {
      if (await _tokens.read() != token) {
        throw const ApiException('Sesja uległa zmianie.');
      }
      if (error.isUnauthorized) await _tokens.clear();
      rethrow;
    }
  }

  Future<SessionData> refreshHomeSession() => _registrySession(_load);

  Home _confirmedHome(Map<String, dynamic> raw, String name, {String? id}) {
    if (raw['id'] is! String || (raw['id'] as String).isEmpty ||
        (id != null && raw['id'] != id) ||
        raw['name'] != name || raw['role'] != 'owner' ||
        raw['revision'] is! int || (raw['revision'] as int) < 1 ||
        raw['created_at'] is! String) {
      throw const ApiException('Serwer nie potwierdził zapisu gospodarstwa.');
    }
    return Home.fromJson(raw);
  }

  Future<Home> createHome(String name, String idempotencyKey) =>
      _registrySession((token) async {
        final raw = await _api.registryWrite(
          'POST', '/api/homes', token, {'name': name},
          idempotencyKey: idempotencyKey,
        );
        return _confirmedHome(raw, name);
      });

  Future<Home> editHome(Home home, String name) async {
    final revision = home.revision;
    if (home.role != 'owner' || revision == null || revision < 1) {
      throw const ApiException('Brak aktualnych uprawnień lub wersji domu.', statusCode: 403);
    }
    return _registrySession((token) async {
      final raw = await _api.registryWrite(
        'PATCH', '/api/homes/${Uri.encodeComponent(home.id)}', token,
        {'name': name}, revision: revision,
      );
      final updated = _confirmedHome(raw, name, id: home.id);
      if (updated.revision != revision + 1) {
        throw const ApiException('Serwer nie potwierdził nowej wersji domu.');
      }
      return updated;
    });
  }

  String _devicePath(String homeId, [String? deviceId]) =>
      '/api/homes/${Uri.encodeComponent(homeId)}/devices'
      '${deviceId == null ? '' : '/${Uri.encodeComponent(deviceId)}'}';

  void _requireDeviceOwner(Home home, [Device? device]) {
    if (home.role != 'owner' || (device != null &&
        (device.homeId != home.id || device.lifecycle == 'retired' ||
         device.revision == null || device.revision! < 1))) {
      throw const ApiException('Brak aktualnych uprawnień lub wersji urządzenia.', statusCode: 403);
    }
  }

  Device _confirmedDevice(Map<String, dynamic> raw, String homeId, {String? id}) {
    if (raw['home_id'] != homeId || raw['id'] is! String ||
        (raw['id'] as String).isEmpty || (id != null && raw['id'] != id) ||
        raw['revision'] is! int || (raw['revision'] as int) < 1 ||
        raw['name'] is! String || raw['room'] is! String ||
        raw['device_type'] is! String ||
        !const ['pending', 'paired', 'active', 'retired'].contains(raw['lifecycle']) ||
        raw['is_active'] is! bool || raw['is_online'] is! bool) {
      throw const ApiException('Serwer nie potwierdził stanu urządzenia.');
    }
    return Device.fromJson(raw);
  }

  Future<Device> createDevice(Home home, String type, String name,
      String room, String key) async {
    _requireDeviceOwner(home);
    return _registrySession((token) async {
      final result = _confirmedDevice(await _api.registryWrite(
        'POST', _devicePath(home.id), token,
        {'device_type': type, 'name': name, 'room': room},
        idempotencyKey: key,
      ), home.id);
      if (result.lifecycle != 'pending' || result.isActive || result.isOnline ||
          result.name != name || result.room != room || result.deviceType != type) {
        throw const ApiException('Nie potwierdzono rejestracji urządzenia.');
      }
      return result;
    });
  }

  Future<Device> editDevice(Home home, Device device, String name, String room) async {
    _requireDeviceOwner(home, device);
    return _registrySession((token) async {
      final result = _confirmedDevice(await _api.registryWrite(
        'PATCH', _devicePath(home.id, device.id), token,
        {'name': name, 'room': room}, revision: device.revision,
      ), home.id, id: device.id);
      if (result.revision != device.revision! + 1 ||
          result.name != name || result.room != room) {
        throw const ApiException('Nie potwierdzono edycji urządzenia.');
      }
      return result;
    });
  }

  Future<Device> retireDevice(Home home, Device device, String key) async {
    _requireDeviceOwner(home, device);
    return _registrySession((token) async {
      final result = _confirmedDevice(await _api.registryWrite(
        'POST', '${_devicePath(home.id, device.id)}/retire', token,
        {'reason': 'Wycofanie przez właściciela'}, idempotencyKey: key,
        revision: device.revision,
      ), home.id, id: device.id);
      if (result.lifecycle != 'retired' || result.isActive || result.isOnline) {
        throw const ApiException('Nie potwierdzono wycofania urządzenia.');
      }
      return result;
    });
  }

  // This screen only issues the owner's one-time secret. Claim stays on the
  // local simulator/USB adapter; MQTT credentials never enter Flutter.
  Future<({String secret, int expiresInSeconds})> beginDevicePairing(
      Home home, Device device) async {
    _requireDeviceOwner(home, device);
    if (device.lifecycle != 'pending') {
      throw const ApiException('Urządzenie nie oczekuje na parowanie.', statusCode: 409);
    }
    final uri = Uri.parse(AppConfig.apiBaseUrl);
    if (uri.scheme != 'https' && !(uri.scheme == 'http' &&
        const ['127.0.0.1', 'localhost', '::1', '10.0.2.2'].contains(uri.host))) {
      throw const ApiException('Parowanie wymaga lokalnego połączenia lub HTTPS.');
    }
    return _registrySession((token) async {
      final raw = await _api.postAuthorized(
        '${_devicePath(home.id, device.id)}/pairing', token,
      );
      final secret = raw['pairing_secret'];
      final expiry = raw['expires_in_seconds'];
      if (secret is! String || !RegExp(r'^[0-9a-fA-F]{64}String homeId) async {
    final token = await _requireToken();
    try {
      final raw = await _api.getObject(
        '/api/homes/${Uri.encodeComponent(homeId)}/activity-analysis',
        token,
      );
      if (await _tokens.read() != token) {
        throw const ApiException('Sesja uległa zmianie.');
      }
      return ActivityAnalysisData.fromJson(raw, homeId);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        if (await _tokens.read() != token) {
          throw const ApiException('Sesja uległa zmianie.');
        }
        await _tokens.clear();
      }
      rethrow;
    } on FormatException {
      throw const ApiException('Nieprawidłowe dane analizy aktywności.');
    }
  }

  Future<List<SensorEvent>> loadHomeEvents(
    String homeId, {
    int limit = 50,
  }) async {
    final token = await _requireToken();

    try {
      final eventsRaw = await _api.getList(
        '/api/homes/$homeId/events?limit=$limit',
        token,
      );

      return eventsRaw
          .whereType<Map<String, dynamic>>()
          .map(SensorEvent.fromJson)
          .toList(growable: false);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }

      rethrow;
    }
  }

  Future<List<Alarm>> loadHomeAlarms(
    String homeId, {
    int limit = 50,
  }) async {
    final token = await _requireToken();

    try {
      final alarmsRaw = await _api.getList(
        '/api/homes/$homeId/alarms?limit=$limit',
        token,
      );

      return alarmsRaw
          .whereType<Map<String, dynamic>>()
          .map(Alarm.fromJson)
          .toList(growable: false);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }

      rethrow;
    }
  }

  /// Read bounded pages. Older servers still work for fewer than 500 alarms;
  /// a saturated or interrupted response must never imply complete coverage.
  Future<({
    List<Alarm> alarms,
    Map<String, String> deviceNames,
    bool complete,
  })> loadDashboardHome(String homeId) async {
    final token = await _requireToken();
    final homePath = '/api/homes/${Uri.encodeComponent(homeId)}';
    const pageSize = 500;
    const maxPages = 20;
    List<Alarm> parse(List<dynamic> raw) {
      final result = <Alarm>[];
      for (final item in raw) {
        if (item is! Map<String, dynamic>) {
          throw const ApiException('Nieprawidłowe dane alarmów.');
        }
        final alarm = Alarm.fromJson(item);
        if (alarm.homeId != homeId || alarm.id <= 0 ||
            (!alarm.isActive && !alarm.isResolved)) {
          throw const ApiException('Nieprawidłowe dane alarmów.');
        }
        result.add(alarm);
      }
      return result;
    }

    try {
      final path = '$homePath/alarms?active=true&limit=$pageSize';
      final first = parse(await _api.getList(path, token));
      final known = <int, Alarm>{for (final a in first) a.id: a};
      var complete = first.length < pageSize;
      if (!complete) {
        final paged = <int, Alarm>{};
        var cursor = 0;
        try {
          for (var page = 0; page < maxPages; page++) {
            final batch = parse(
              await _api.getList('$path&after_id=$cursor', token),
            );
            if (batch.length > pageSize) {
              throw const ApiException('Nieprawidłowa strona alarmów.');
            }
            for (final alarm in batch) {
              if (alarm.id <= cursor) {
                throw const ApiException('Kursor alarmów nie przesuwa się.');
              }
              cursor = alarm.id;
              paged[alarm.id] = alarm;
            }
            if (batch.length < pageSize) {
              complete = true;
              break;
            }
          }
        } on ApiException catch (error) {
          if (error.isUnauthorized || error.isForbidden ||
              error.statusCode == 404) {
            rethrow;
          }
        } catch (_) {
          // Keep the known hazards and report incomplete coverage.
        }
        if (complete) known.clear();
        known.addAll(paged);
      }
      final alarms = known.values.where((alarm) => alarm.isActive).toList();
      final names = <String, String>{};
      if (alarms.isNotEmpty) {
        try {
          final devices = await _api.getList('$homePath/devices', token);
          for (final item in devices.whereType<Map<String, dynamic>>()) {
            final device = Device.fromJson(item);
            if (device.homeId == homeId && device.name.isNotEmpty) {
              names[device.id] = device.name;
            }
          }
        } on ApiException catch (error) {
          if (error.isUnauthorized || error.isForbidden ||
              error.statusCode == 404) {
            rethrow;
          }
          // The device ID is still useful when its friendly name is unavailable.
        }
      }
      return (alarms: alarms, deviceNames: names, complete: complete);
    } on ApiException catch (error) {
      if (error.isUnauthorized && await _tokens.read() == token) {
        await _tokens.clear();
      }
      rethrow;
    }
  }

  Future<Alarm> acknowledgeAlarm({
    required String homeId,
    required int alarmId,
  }) async {
    final token = await _requireToken();

    try {
      final response =
          await _api.postAuthorized(
        '/api/homes/$homeId/alarms/$alarmId/acknowledge',
        token,
      );

      return Alarm.fromJson(response);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }

      rethrow;
    }
  }


  Future<void> registerMobilePushNotificationToken(
    String firebaseCloudMessagingToken,
    String mobilePlatformName,
  ) async {
    final accessToken = await _requireToken();

    try {
      await _api.postAuthorized(
        '/api/mobile-devices/push-token',
        accessToken,
        body: {
          'fcm_token': firebaseCloudMessagingToken,
          'platform': mobilePlatformName,
        },
      );
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }
      rethrow;
    }
  }

  Future<void> unregisterMobilePushNotificationToken(
    String firebaseCloudMessagingToken,
  ) async {
    final accessToken = await _requireToken();

    try {
      final response = await _api.deleteAuthorized(
        '/api/mobile-devices/push-token',
        accessToken,
        body: {'fcm_token': firebaseCloudMessagingToken},
      );
      if (response['status'] != 'unregistered') {
        throw const ApiException(
          'Serwer nie potwierdził wyrejestrowania urządzenia.',
        );
      }
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }
      rethrow;
    }
  }

  Future<void> logout() =>
      _tokens.clear();

  Future<String> _requireToken() async {
    final token =
        await _tokens.read();

    if (token == null ||
        token.isEmpty) {
      throw const ApiException(
        'Sesja wygasła. Zaloguj się ponownie.',
        statusCode: 401,
      );
    }

    return token;
  }

  Future<SessionData> _load(
    String token,
  ) async {
    final me = UserProfile.fromJson(
      await _api.getObject(
        '/api/me',
        token,
      ),
    );

    final homesRaw =
        await _api.getList(
      '/api/homes',
      token,
    );

    final homes = homesRaw
        .whereType<
            Map<String, dynamic>>()
        .map(Home.fromJson)
        .toList(growable: false);

    return SessionData(
      user: me,
      homes: homes,
    );
  }

  void dispose() => _api.close();
}
).hasMatch(secret) ||
          expiry is! int || expiry <= 0 || expiry > 600) {
        throw const ApiException('Nieprawidłowa odpowiedź parowania.');
      }
      return (secret: secret, expiresInSeconds: expiry);
    });
  }

  Future<ActivityAnalysisData> loadActivityAnalysis(String homeId) async {
    final token = await _requireToken();
    try {
      final raw = await _api.getObject(
        '/api/homes/${Uri.encodeComponent(homeId)}/activity-analysis',
        token,
      );
      if (await _tokens.read() != token) {
        throw const ApiException('Sesja uległa zmianie.');
      }
      return ActivityAnalysisData.fromJson(raw, homeId);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        if (await _tokens.read() != token) {
          throw const ApiException('Sesja uległa zmianie.');
        }
        await _tokens.clear();
      }
      rethrow;
    } on FormatException {
      throw const ApiException('Nieprawidłowe dane analizy aktywności.');
    }
  }

  Future<List<SensorEvent>> loadHomeEvents(
    String homeId, {
    int limit = 50,
  }) async {
    final token = await _requireToken();

    try {
      final eventsRaw = await _api.getList(
        '/api/homes/$homeId/events?limit=$limit',
        token,
      );

      return eventsRaw
          .whereType<Map<String, dynamic>>()
          .map(SensorEvent.fromJson)
          .toList(growable: false);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }

      rethrow;
    }
  }

  Future<List<Alarm>> loadHomeAlarms(
    String homeId, {
    int limit = 50,
  }) async {
    final token = await _requireToken();

    try {
      final alarmsRaw = await _api.getList(
        '/api/homes/$homeId/alarms?limit=$limit',
        token,
      );

      return alarmsRaw
          .whereType<Map<String, dynamic>>()
          .map(Alarm.fromJson)
          .toList(growable: false);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }

      rethrow;
    }
  }

  /// Read bounded pages. Older servers still work for fewer than 500 alarms;
  /// a saturated or interrupted response must never imply complete coverage.
  Future<({
    List<Alarm> alarms,
    Map<String, String> deviceNames,
    bool complete,
  })> loadDashboardHome(String homeId) async {
    final token = await _requireToken();
    final homePath = '/api/homes/${Uri.encodeComponent(homeId)}';
    const pageSize = 500;
    const maxPages = 20;
    List<Alarm> parse(List<dynamic> raw) {
      final result = <Alarm>[];
      for (final item in raw) {
        if (item is! Map<String, dynamic>) {
          throw const ApiException('Nieprawidłowe dane alarmów.');
        }
        final alarm = Alarm.fromJson(item);
        if (alarm.homeId != homeId || alarm.id <= 0 ||
            (!alarm.isActive && !alarm.isResolved)) {
          throw const ApiException('Nieprawidłowe dane alarmów.');
        }
        result.add(alarm);
      }
      return result;
    }

    try {
      final path = '$homePath/alarms?active=true&limit=$pageSize';
      final first = parse(await _api.getList(path, token));
      final known = <int, Alarm>{for (final a in first) a.id: a};
      var complete = first.length < pageSize;
      if (!complete) {
        final paged = <int, Alarm>{};
        var cursor = 0;
        try {
          for (var page = 0; page < maxPages; page++) {
            final batch = parse(
              await _api.getList('$path&after_id=$cursor', token),
            );
            if (batch.length > pageSize) {
              throw const ApiException('Nieprawidłowa strona alarmów.');
            }
            for (final alarm in batch) {
              if (alarm.id <= cursor) {
                throw const ApiException('Kursor alarmów nie przesuwa się.');
              }
              cursor = alarm.id;
              paged[alarm.id] = alarm;
            }
            if (batch.length < pageSize) {
              complete = true;
              break;
            }
          }
        } on ApiException catch (error) {
          if (error.isUnauthorized || error.isForbidden ||
              error.statusCode == 404) {
            rethrow;
          }
        } catch (_) {
          // Keep the known hazards and report incomplete coverage.
        }
        if (complete) known.clear();
        known.addAll(paged);
      }
      final alarms = known.values.where((alarm) => alarm.isActive).toList();
      final names = <String, String>{};
      if (alarms.isNotEmpty) {
        try {
          final devices = await _api.getList('$homePath/devices', token);
          for (final item in devices.whereType<Map<String, dynamic>>()) {
            final device = Device.fromJson(item);
            if (device.homeId == homeId && device.name.isNotEmpty) {
              names[device.id] = device.name;
            }
          }
        } on ApiException catch (error) {
          if (error.isUnauthorized || error.isForbidden ||
              error.statusCode == 404) {
            rethrow;
          }
          // The device ID is still useful when its friendly name is unavailable.
        }
      }
      return (alarms: alarms, deviceNames: names, complete: complete);
    } on ApiException catch (error) {
      if (error.isUnauthorized && await _tokens.read() == token) {
        await _tokens.clear();
      }
      rethrow;
    }
  }

  Future<Alarm> acknowledgeAlarm({
    required String homeId,
    required int alarmId,
  }) async {
    final token = await _requireToken();

    try {
      final response =
          await _api.postAuthorized(
        '/api/homes/$homeId/alarms/$alarmId/acknowledge',
        token,
      );

      return Alarm.fromJson(response);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }

      rethrow;
    }
  }


  Future<void> registerMobilePushNotificationToken(
    String firebaseCloudMessagingToken,
    String mobilePlatformName,
  ) async {
    final accessToken = await _requireToken();

    try {
      await _api.postAuthorized(
        '/api/mobile-devices/push-token',
        accessToken,
        body: {
          'fcm_token': firebaseCloudMessagingToken,
          'platform': mobilePlatformName,
        },
      );
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }
      rethrow;
    }
  }

  Future<void> unregisterMobilePushNotificationToken(
    String firebaseCloudMessagingToken,
  ) async {
    final accessToken = await _requireToken();

    try {
      final response = await _api.deleteAuthorized(
        '/api/mobile-devices/push-token',
        accessToken,
        body: {'fcm_token': firebaseCloudMessagingToken},
      );
      if (response['status'] != 'unregistered') {
        throw const ApiException(
          'Serwer nie potwierdził wyrejestrowania urządzenia.',
        );
      }
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await _tokens.clear();
      }
      rethrow;
    }
  }

  Future<void> logout() =>
      _tokens.clear();

  Future<String> _requireToken() async {
    final token =
        await _tokens.read();

    if (token == null ||
        token.isEmpty) {
      throw const ApiException(
        'Sesja wygasła. Zaloguj się ponownie.',
        statusCode: 401,
      );
    }

    return token;
  }

  Future<SessionData> _load(
    String token,
  ) async {
    final me = UserProfile.fromJson(
      await _api.getObject(
        '/api/me',
        token,
      ),
    );

    final homesRaw =
        await _api.getList(
      '/api/homes',
      token,
    );

    final homes = homesRaw
        .whereType<
            Map<String, dynamic>>()
        .map(Home.fromJson)
        .toList(growable: false);

    return SessionData(
      user: me,
      homes: homes,
    );
  }

  void dispose() => _api.close();
}
