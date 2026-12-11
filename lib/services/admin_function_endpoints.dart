import 'package:flutter/foundation.dart';

/// Where the admin Cloud Functions live.
///
/// An override, such as the local Functions emulator, wins over everything.
/// Otherwise each function's address comes from AppConfig: read through its
/// provider when cached, and fetched through its loader when not.
class AdminFunctionEndpoints {
  /// With no [baseURLOverride], the [defaultOverride] for this build.
  AdminFunctionEndpoints({
    String? baseURLOverride,
    this.baseURLProvider,
    this.rescoreURLProvider,
    this.rescoreURLLoader,
    this.checkFixtureUrlURLProvider,
    this.checkFixtureUrlURLLoader,
  }) : baseURLOverride = baseURLOverride ?? defaultOverride();

  /// Wins over every configured address when it is a usable URL.
  final String? baseURLOverride;

  /// The cached address of the fixture download function.
  final String? Function()? baseURLProvider;

  /// The cached address of the scoring rescore function.
  final String? Function()? rescoreURLProvider;

  /// Fetches the scoring rescore address when it is not cached yet.
  final Future<String?> Function()? rescoreURLLoader;

  /// The cached address of the fixture URL health check function.
  final String? Function()? checkFixtureUrlURLProvider;

  /// Fetches the fixture URL health check address when it is not cached yet.
  final Future<String?> Function()? checkFixtureUrlURLLoader;

  /// The region the admin functions are deployed to.
  static const String region = 'asia-southeast1';
  static const String _firebaseProjectId = 'dau-footy-tipping-f8a42';

  /// The fixture download address, or null when none is usable.
  String? get baseURL => resolveURL(
    configValue: baseURLProvider?.call(),
    overrideValue: baseURLOverride,
  );

  /// The scoring rescore address, or null when none is usable.
  String? get rescoreURL => resolveURL(
    configValue: rescoreURLProvider?.call(),
    overrideValue: baseURLOverride,
  );

  /// The fixture URL health check address, or null when none is usable.
  String? get checkFixtureUrlURL => resolveURL(
    configValue: checkFixtureUrlURLProvider?.call(),
    overrideValue: baseURLOverride,
  );

  /// Fetches the scoring rescore address from AppConfig.
  Future<String?> loadRescoreURL() async =>
      parseURL(await rescoreURLLoader?.call());

  /// Fetches the fixture URL health check address from AppConfig.
  Future<String?> loadCheckFixtureUrlURL() async =>
      parseURL(await checkFixtureUrlURLLoader?.call());

  /// [value] as an http or https URL, or null when it is not one. Accepts the
  /// shapes AppConfig values arrive in: a string, or a map holding one.
  static String? parseURL(Object? value) {
    final parsed = _parseOptionalStringLike(value);
    if (parsed == null) {
      return null;
    }

    final uri = Uri.tryParse(parsed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return null;
    }

    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return null;
    }

    return parsed;
  }

  /// [overrideValue] when it is a usable URL, otherwise [configValue].
  static String? resolveURL({
    required Object? configValue,
    Object? overrideValue,
  }) {
    final override = parseURL(overrideValue);
    if (override != null) {
      return override;
    }
    return parseURL(configValue);
  }

  /// The override for this build: CLOUD_FUNCTIONS_BASE_URL_OVERRIDE when set,
  /// otherwise the local Functions emulator in a debug build that uses the
  /// emulators, otherwise none.
  static String? defaultOverride({
    bool? useFirebaseEmulators,
    String? configuredFirebaseEmulatorHost,
    bool? isDebugMode,
    bool? isWeb,
    TargetPlatform? targetPlatform,
  }) {
    final parsedOverride = parseURL(
      const String.fromEnvironment(
        'CLOUD_FUNCTIONS_BASE_URL_OVERRIDE',
        defaultValue: '',
      ),
    );
    if (parsedOverride != null) {
      return parsedOverride;
    }

    final emulatorsEnabled =
        useFirebaseEmulators ??
        const bool.fromEnvironment(
          'USE_FIREBASE_EMULATORS',
          defaultValue: true,
        );
    if (!(isDebugMode ?? kDebugMode) || !emulatorsEnabled) {
      return null;
    }

    final configuredHost =
        configuredFirebaseEmulatorHost ??
        const String.fromEnvironment(
          'FIREBASE_EMULATOR_HOST',
          defaultValue: '',
        );
    final host = configuredHost.isNotEmpty
        ? configuredHost
        : (!(isWeb ?? kIsWeb) &&
              (targetPlatform ?? defaultTargetPlatform) ==
                  TargetPlatform.android)
        ? '10.0.2.2'
        : 'localhost';

    return 'http://$host:9229/$_firebaseProjectId/$region';
  }
}

String? _parseOptionalStringLike(Object? value) {
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'null') {
      return null;
    }
    return trimmed;
  }

  if (value is Map) {
    final candidates = <Object?>[
      value['value'],
      value['.value'],
      if (value.length == 1) value.values.first,
    ];
    for (final candidate in candidates) {
      final parsed = _parseOptionalStringLike(candidate);
      if (parsed != null) {
        return parsed;
      }
    }

    for (final candidate in value.values) {
      final parsed = _parseOptionalStringLike(candidate);
      if (parsed != null) {
        return parsed;
      }
    }
  }

  return null;
}
