import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Centralized configuration class managing confidential environment credentials.
class AppConfig {
  AppConfig._();

  /// Initialize environment variables from .env
  static Future<void> init() async {
    try {
      await dotenv.load(fileName: '.env');
    } catch (_) {
      // In offline mode or if .env is missing, app runs safely with fallback defaults
    }
  }

  /// Supabase project URL (Free Tier Cloud Relay)
  static String get supabaseUrl {
    try {
      return dotenv.env['SUPABASE_URL'] ?? 'https://placeholder.supabase.co';
    } catch (_) {
      return 'https://placeholder.supabase.co';
    }
  }

  /// Supabase public anonymous API key
  static String get supabaseAnonKey {
    try {
      return dotenv.env['SUPABASE_ANON_KEY'] ?? 'placeholder-anon-key';
    } catch (_) {
      return 'placeholder-anon-key';
    }
  }

  /// Google OAuth "Web application" client ID (from Google Cloud Console).
  /// Needed for Google sign-in on Android and iOS. Not a secret.
  static String get googleWebClientId {
    try {
      return dotenv.env['GOOGLE_WEB_CLIENT_ID']?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Google OAuth iOS client ID. Only needed for the iOS app.
  static String get googleIosClientId {
    try {
      return dotenv.env['GOOGLE_IOS_CLIENT_ID']?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Current environment name
  static String get environment {
    try {
      return dotenv.env['APP_ENV'] ?? 'development';
    } catch (_) {
      return 'development';
    }
  }

  /// Toggle for background cloud sync
  static bool get enableCloudSync {
    try {
      return (dotenv.env['ENABLE_CLOUD_SYNC'] ?? 'false').toLowerCase() == 'true';
    } catch (_) {
      return false;
    }
  }

  /// Debug logging enabled flag
  static bool get isDebugLogging {
    try {
      return (dotenv.env['DEBUG_LOGGING'] ?? 'true').toLowerCase() == 'true';
    } catch (_) {
      return true;
    }
  }

  /// Controls GitHub Releases self-update checks/UI.
  /// Pass `--dart-define=ENABLE_SELF_UPDATE=false` for Google Play Store builds.
  static const bool enableSelfUpdate = bool.fromEnvironment(
    'ENABLE_SELF_UPDATE',
    defaultValue: true,
  );
}
