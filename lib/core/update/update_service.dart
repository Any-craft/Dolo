import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:package_info_plus/package_info_plus.dart';

import '../config/app_config.dart';
import '../database/app_settings_store.dart';
import '../notifications/notification_service.dart';

/// Metadata for an available Dolo release on GitHub Releases.
class UpdateInfo {
  const UpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.releaseUrl,
  });

  /// Installed version, normalized without leading `v` or `+build`.
  final String currentVersion;

  /// Remote latest version, normalized without leading `v` or `+build`.
  final String latestVersion;

  /// Raw GitHub release tag (e.g. `v1.1.0`).
  final String tagName;

  /// Release notes markdown/plain body (may be empty on HEAD fallback).
  final String releaseNotes;

  /// Direct HTTPS `.apk` download URL on GitHub Releases.
  final String downloadUrl;

  /// GitHub web release page URL.
  final String releaseUrl;
}

enum UpdateCheckStatus {
  upToDate,
  updateAvailable,
  error,
}

/// Result of checking GitHub Releases for a newer version of Dolo.
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.update,
    this.errorMessage,
  });

  final UpdateCheckStatus status;
  final String currentVersion;
  final UpdateInfo? update;
  final String? errorMessage;

  bool get hasUpdate =>
      status == UpdateCheckStatus.updateAvailable && update != null;
}

/// Strips leading `v`/`V`, whitespace, and `+build` metadata from a version.
String normalizeVersion(String raw) {
  var v = raw.trim();
  if (v.startsWith('v') || v.startsWith('V')) {
    v = v.substring(1);
  }
  final plusIndex = v.indexOf('+');
  if (plusIndex != -1) {
    v = v.substring(0, plusIndex);
  }
  return v.trim();
}

/// Strict SemVer 2.0.0 comparison.
///
/// Returns `< 0` if [a] < [b], `0` if equal, `> 0` if [a] > [b].
/// Ignores leading `v`/`V` and `+build` metadata. Handles multi-digit
/// major/minor/patch segments and prerelease precedence (`1.0.0-beta.1 < 1.0.0`).
int compareSemVer(String a, String b) {
  final pa = _ParsedSemVer.parse(a);
  final pb = _ParsedSemVer.parse(b);

  if (pa.major != pb.major) return pa.major.compareTo(pb.major);
  if (pa.minor != pb.minor) return pa.minor.compareTo(pb.minor);
  if (pa.patch != pb.patch) return pa.patch.compareTo(pb.patch);

  final aHasPre = pa.preRelease.isNotEmpty;
  final bHasPre = pb.preRelease.isNotEmpty;
  if (!aHasPre && !bHasPre) return 0;
  if (aHasPre && !bHasPre) return -1; // prerelease < stable
  if (!aHasPre && bHasPre) return 1; // stable > prerelease

  final len = pa.preRelease.length < pb.preRelease.length
      ? pa.preRelease.length
      : pb.preRelease.length;
  for (var i = 0; i < len; i++) {
    final idA = pa.preRelease[i];
    final idB = pb.preRelease[i];
    if (idA == idB) continue;

    final numA = int.tryParse(idA);
    final numB = int.tryParse(idB);
    if (numA != null && numB != null) {
      return numA.compareTo(numB);
    }
    if (numA != null && numB == null) return -1; // numeric < alphanumeric
    if (numA == null && numB != null) return 1;
    return idA.compareTo(idB);
  }
  return pa.preRelease.length.compareTo(pb.preRelease.length);
}

class _ParsedSemVer {
  const _ParsedSemVer({
    required this.major,
    required this.minor,
    required this.patch,
    required this.preRelease,
  });

  final int major;
  final int minor;
  final int patch;
  final List<String> preRelease;

  factory _ParsedSemVer.parse(String raw) {
    final normalized = normalizeVersion(raw);
    if (normalized.isEmpty) {
      return const _ParsedSemVer(major: 0, minor: 0, patch: 0, preRelease: []);
    }
    final dashIndex = normalized.indexOf('-');
    final corePart =
        dashIndex == -1 ? normalized : normalized.substring(0, dashIndex);
    final prePart = dashIndex == -1 ? '' : normalized.substring(dashIndex + 1);

    final nums = corePart.split('.');
    int part(int index) =>
        index < nums.length ? (int.tryParse(nums[index]) ?? 0) : 0;

    return _ParsedSemVer(
      major: part(0),
      minor: part(1),
      patch: part(2),
      preRelease: prePart.isEmpty
          ? const []
          : prePart.split('.').where((s) => s.isNotEmpty).toList(),
    );
  }
}

/// Checks GitHub Releases for `Any-craft/Dolo` and coordinates one-time update
/// notifications and dismissed-version persistence.
class UpdateService {
  UpdateService({
    Future<String> Function()? versionProvider,
    HttpClient Function()? httpClientFactory,
    Future<String?> Function(String key)? readSetting,
    Future<void> Function(String key, String value)? writeSetting,
    Future<void> Function({required String title, required String body})?
        notifyCallback,
    Uri? apiUri,
    Uri? webUri,
  })  : _versionProvider = versionProvider ?? _defaultVersionProvider,
        _httpClientFactory = httpClientFactory ?? HttpClient.new,
        _readSetting = readSetting ?? AppSettingsStore.read,
        _writeSetting = writeSetting ?? AppSettingsStore.write,
        _notifyCallback = notifyCallback ?? _defaultNotify,
        _apiUri = apiUri ?? latestApiUri,
        _webUri = webUri ?? latestWebUri;

  static final UpdateService instance = UpdateService();

  static const String repoOwner = 'Any-craft';
  static const String repoName = 'Dolo';
  static const String userAgent = 'Dolo-App';
  static const String dismissedVersionKey = 'dismissed_update_version';
  static const String lastNotifiedVersionKey = 'last_notified_update_version';

  static final Uri latestApiUri = Uri.https(
    'api.github.com',
    '/repos/$repoOwner/$repoName/releases/latest',
  );
  static final Uri latestWebUri = Uri.https(
    'github.com',
    '/$repoOwner/$repoName/releases/latest',
  );

  static const Duration _timeout = Duration(seconds: 10);

  final Future<String> Function() _versionProvider;
  final HttpClient Function() _httpClientFactory;
  final Future<String?> Function(String key) _readSetting;
  final Future<void> Function(String key, String value) _writeSetting;
  final Future<void> Function({required String title, required String body})
      _notifyCallback;
  final Uri _apiUri;
  final Uri _webUri;

  // ── Notification tap hook (warm & cold start) ──────────────────────────

  static final StreamController<void> _tapController =
      StreamController<void>.broadcast();
  static bool _tapListenerAttached = false;

  static void _ensureTapListener() {
    if (_tapListenerAttached) return;
    _tapListenerAttached = true;
    NotificationService.instance.updateTapped.addListener(() {
      if (NotificationService.instance.updateTapped.value) {
        _tapController.add(null);
      }
    });
  }

  /// Broadcast stream that emits whenever the user taps an `app_update`
  /// notification while the app is running.
  static Stream<void> get updateTapStream {
    _ensureTapListener();
    return _tapController.stream;
  }

  /// Direct listenable for the `app_update` notification tap flag.
  static ValueListenable<bool> get updateTapListenable {
    _ensureTapListener();
    return NotificationService.instance.updateTapped;
  }

  /// True if the app was launched or resumed via an `app_update` notification
  /// and hasn't been handled yet.
  static bool get hasPendingUpdateTap =>
      NotificationService.instance.updateTapped.value;

  /// Consumes and clears any pending `app_update` tap flag. Returns true if a
  /// tap was pending.
  static bool consumePendingUpdateTap() {
    final pending = NotificationService.instance.updateTapped.value;
    if (pending) {
      NotificationService.instance.updateTapped.value = false;
    }
    return pending;
  }

  // ── Public API ─────────────────────────────────────────────────────────

  static Future<String> _defaultVersionProvider() async {
    final info = await PackageInfo.fromPlatform();
    return normalizeVersion(info.version);
  }

  static Future<void> _defaultNotify({
    required String title,
    required String body,
  }) {
    return NotificationService.instance.showUpdateAvailable(
      title: title,
      body: body,
    );
  }

  /// Returns the normalized installed app version (e.g. `1.0.0`).
  Future<String> getCurrentVersion() async {
    try {
      final raw = await _versionProvider();
      final norm = normalizeVersion(raw);
      return norm.isEmpty ? '0.0.0' : norm;
    } catch (_) {
      return '0.0.0';
    }
  }

  /// Persists [version] as dismissed so automatic silent checks won't prompt
  /// again until a newer version is published.
  Future<void> dismissVersion(String version) async {
    final norm = normalizeVersion(version);
    if (norm.isEmpty) return;
    try {
      await _writeSetting(dismissedVersionKey, norm);
    } catch (_) {}
  }

  /// Returns the last dismissed version, if any.
  Future<String?> dismissedVersion() => _readSetting(dismissedVersionKey);

  /// Checks GitHub Releases for a newer version of Dolo.
  ///
  /// - Pass `respectDismissed: true` on automatic launch checks so dismissed
  ///   releases stay quiet.
  /// - Pass `respectDismissed: false` on manual "Check for Updates" taps so
  ///   an available update is always shown.
  /// - Pass `notifyIfNew: true` to post at most one local notification per
  ///   newly discovered version (payload `'app_update'`).
  Future<UpdateCheckResult> checkForUpdate({
    bool respectDismissed = false,
    bool notifyIfNew = false,
  }) async {
    final currentVersion = await getCurrentVersion();

    if (kIsWeb || !AppConfig.enableSelfUpdate) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        currentVersion: currentVersion,
      );
    }

    UpdateInfo? remote;
    try {
      remote = await _fetchFromApi(currentVersion);
    } catch (_) {
      remote = null;
    }

    if (remote == null) {
      try {
        remote = await _fetchFromRedirect(currentVersion);
      } catch (_) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.error,
          currentVersion: currentVersion,
          errorMessage:
              "Couldn't check for updates. Check your internet connection and try again.",
        );
      }
    }

    if (remote == null) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.error,
        currentVersion: currentVersion,
        errorMessage: "Couldn't read the latest release details. Try again later.",
      );
    }

    if (compareSemVer(remote.latestVersion, currentVersion) <= 0) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        currentVersion: currentVersion,
      );
    }

    if (notifyIfNew) {
      await _notifyOnceForVersion(remote);
    }

    if (respectDismissed) {
      final dismissed = await _readSetting(dismissedVersionKey);
      if (dismissed != null &&
          normalizeVersion(dismissed) == remote.latestVersion) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.upToDate,
          currentVersion: currentVersion,
        );
      }
    }

    return UpdateCheckResult(
      status: UpdateCheckStatus.updateAvailable,
      currentVersion: currentVersion,
      update: remote,
    );
  }

  Future<void> _notifyOnceForVersion(UpdateInfo info) async {
    try {
      final lastNotified = await _readSetting(lastNotifiedVersionKey);
      if (lastNotified != null &&
          normalizeVersion(lastNotified) == info.latestVersion) {
        return;
      }
      await _writeSetting(lastNotifiedVersionKey, info.latestVersion);
      await _notifyCallback(
        title: 'Dolo v${info.latestVersion} is available',
        body: 'Tap to see what\'s new and download the latest update.',
      );
    } catch (_) {
      // Never fail an update check on notification errors.
    }
  }

  // ── Network fetchers ───────────────────────────────────────────────────

  Future<UpdateInfo?> _fetchFromApi(String currentVersion) async {
    final client = _httpClientFactory()..connectionTimeout = _timeout;
    try {
      final req = await client.getUrl(_apiUri).timeout(_timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final res = await req.close().timeout(_timeout);
      final body = await res.transform(utf8.decoder).join().timeout(_timeout);

      if (res.statusCode == HttpStatus.ok) {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          return parseGitHubReleaseJson(
            decoded,
            currentVersion: currentVersion,
          );
        }
      }
      // 403 / 429 / 5xx / unexpected JSON -> fall through to HEAD redirect
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<UpdateInfo?> _fetchFromRedirect(String currentVersion) async {
    final client = _httpClientFactory()..connectionTimeout = _timeout;
    try {
      final req = await client.headUrl(_webUri).timeout(_timeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final res = await req.close().timeout(_timeout);
      await res.drain<void>().timeout(_timeout);

      final location = res.headers.value(HttpHeaders.locationHeader);
      if (location == null || location.isEmpty) return null;
      return parseRedirectLocation(location, currentVersion: currentVersion);
    } finally {
      client.close(force: true);
    }
  }

  // ── Pure parsers (unit-tested) ─────────────────────────────────────────

  /// Default APK download URL for a GitHub release [tagName].
  static String defaultApkUrlForTag(String tagName) =>
      'https://github.com/$repoOwner/$repoName/releases/download/$tagName/Dolo-$tagName.apk';

  /// Default web release URL for a GitHub release [tagName].
  static String releaseUrlForTag(String tagName) =>
      'https://github.com/$repoOwner/$repoName/releases/tag/$tagName';

  /// Verifies that [url] is an HTTPS GitHub APK download URL.
  static bool isValidApkDownloadUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    final allowedHost = host == 'github.com' ||
        host.endsWith('.githubusercontent.com');
    if (!allowedHost) return false;
    return uri.path.toLowerCase().endsWith('.apk');
  }

  /// Parses GitHub's `GET /repos/Any-craft/Dolo/releases/latest` JSON response.
  static UpdateInfo? parseGitHubReleaseJson(
    Map<String, dynamic> json, {
    required String currentVersion,
  }) {
    final rawTag = (json['tag_name'] as String?)?.trim() ?? '';
    if (rawTag.isEmpty) return null;
    final latestVersion = normalizeVersion(rawTag);
    if (latestVersion.isEmpty) return null;

    String? apkUrl;
    final assets = json['assets'];
    if (assets is List) {
      for (final item in assets) {
        if (item is! Map) continue;
        final name = (item['name'] as String?)?.toLowerCase() ?? '';
        final browserUrl =
            (item['browser_download_url'] as String?)?.trim() ?? '';
        if ((name.endsWith('.apk') ||
                browserUrl.toLowerCase().endsWith('.apk')) &&
            isValidApkDownloadUrl(browserUrl)) {
          apkUrl = browserUrl;
          break;
        }
      }
    }

    final fallbackApk = defaultApkUrlForTag(rawTag);
    final rawHtmlUrl = (json['html_url'] as String?)?.trim() ?? '';
    final releaseUrl = rawHtmlUrl.startsWith('https://github.com/')
        ? rawHtmlUrl
        : releaseUrlForTag(rawTag);
    final body = (json['body'] as String?)?.trim() ?? '';

    return UpdateInfo(
      currentVersion: normalizeVersion(currentVersion),
      latestVersion: latestVersion,
      tagName: rawTag,
      releaseNotes: body,
      downloadUrl: apkUrl ?? fallbackApk,
      releaseUrl: releaseUrl,
    );
  }

  /// Extracts the release tag from a `HEAD /releases/latest` `Location` header
  /// (e.g. `https://github.com/Any-craft/Dolo/releases/tag/v1.1.0`) and builds
  /// the corresponding APK download and release URLs.
  static UpdateInfo? parseRedirectLocation(
    String location, {
    required String currentVersion,
  }) {
    final uri = Uri.tryParse(location.trim());
    if (uri == null) return null;

    final segments = uri.pathSegments;
    final tagMarker = segments.indexOf('tag');
    if (tagMarker == -1 || tagMarker + 1 >= segments.length) return null;
    if (tagMarker == 0 || segments[tagMarker - 1] != 'releases') return null;

    final rawTag = Uri.decodeComponent(segments[tagMarker + 1]).trim();
    if (rawTag.isEmpty) return null;
    final latestVersion = normalizeVersion(rawTag);
    if (latestVersion.isEmpty) return null;

    return UpdateInfo(
      currentVersion: normalizeVersion(currentVersion),
      latestVersion: latestVersion,
      tagName: rawTag,
      releaseNotes: '',
      downloadUrl: defaultApkUrlForTag(rawTag),
      releaseUrl: releaseUrlForTag(rawTag),
    );
  }
}
