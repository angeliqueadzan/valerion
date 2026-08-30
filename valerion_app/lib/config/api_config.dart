import 'dart:io' show Platform;

/// Central place for the backend base URL. Android API 26+ is the only
/// supported target (AGENTS.md <architecture>).
class ApiConfig {
  ApiConfig._();

  /// Override at build time: `flutter run --dart-define=API_BASE_URL=https://...`
  static const String _override = String.fromEnvironment('API_BASE_URL');

  /// 10.0.2.2 is the host loopback as seen from the Android emulator.
  static const String _androidEmulatorDefault = 'http://10.0.2.2:8080/api/v1';
  static const String _localDefault = 'http://localhost:8080/api/v1';

  static String get baseUrl {
    if (_override.isNotEmpty) return _override;
    try {
      if (Platform.isAndroid) return _androidEmulatorDefault;
    } catch (_) {
      // Platform unavailable (e.g. tests) — fall through.
    }
    return _localDefault;
  }

  /// The origin only (no `/api/v1`), used when handing the base URL to the
  /// native FallGuard foreground service.
  static String get origin {
    final u = Uri.parse(baseUrl);
    return '${u.scheme}://${u.authority}';
  }
}
