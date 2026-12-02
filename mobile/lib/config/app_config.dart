class AppConfig {
  AppConfig._();

  // Explicit local QA only; default builds retain their existing push behavior.
  static const bool qaDisablePush =
      bool.fromEnvironment('VEDASENTIO_QA_DISABLE_PUSH');

  // Real FCM lab is debug-only, isolated from normal and no-push sessions.
  static const bool labPush = bool.fromEnvironment('VEDASENTIO_LAB_PUSH');

  static const String tokenStorageKey = labPush
      ? 'vedasentio_lab_push_access_token'
      : qaDisablePush ? 'vedasentio_qa_access_token' : 'vedasentio_access_token';

  static const String apiBaseUrl = String.fromEnvironment(
    'VEDASENTIO_API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8080',
  );

  static void validateQaConfiguration({
    required bool isDebugBuild,
    bool disablePush = qaDisablePush,
    String baseUrl = apiBaseUrl,
    bool enableLabPush = labPush,
  }) {
    if (disablePush && enableLabPush) {
      throw StateError('Conflicting lab push settings.');
    }
    final uri = Uri.tryParse(baseUrl);
    const hosts = {'127.0.0.1', 'localhost', '::1', '10.0.2.2'};
    final local = uri != null && hosts.contains(uri.host);
    if (!disablePush && !enableLabPush) {
      // Debug keeps the existing developer endpoint. Non-debug builds must
      // explicitly select a real HTTPS endpoint, never the loopback default.
      if (!isDebugBuild && (uri == null || uri.scheme != 'https' ||
          uri.host.isEmpty || local || uri.userInfo.isNotEmpty ||
          uri.query.isNotEmpty || uri.fragment.isNotEmpty ||
          (uri.path.isNotEmpty && uri.path != '/'))) {
        throw StateError('Non-debug builds require an explicit HTTPS API.');
      }
      return;
    }
    if (!isDebugBuild ||
        uri == null ||
        uri.scheme != 'http' ||
        !hosts.contains(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.port < 1 ||
        uri.port > 65535) {
      throw StateError('Lab modes require debug and a local HTTP API.');
    }
  }
}
