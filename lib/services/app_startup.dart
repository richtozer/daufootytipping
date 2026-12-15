import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:daufootytipping/platform/firebase_app_check_debug_token.dart'
    as firebase_app_check_debug_token;
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/crashlytics_error_classifier.dart';
import 'package:daufootytipping/services/package_info_service.dart';
import 'package:daufootytipping/services/server_clock.dart';
import 'package:daufootytipping/services/startup_app_check.dart';
import 'package:daufootytipping/services/startup_profiling.dart';
import 'package:daufootytipping/services/tip_audit_log.dart';
import 'package:daufootytipping/services/tip_submitter.dart';
import 'package:daufootytipping/services/tipping_deadline.dart';
import 'package:daufootytipping/services/unconfirmed_tips_service.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/search_query_provider.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:watch_it/watch_it.dart';

// The steps main() takes before it runs the app, in the order it takes them,
// and the build settings they read from --dart-define.

/// Whether a debug build talks to the local Firebase emulators.
const bool useFirebaseEmulators = bool.fromEnvironment(
  'USE_FIREBASE_EMULATORS',
  defaultValue: true,
);
// Only the demo backend (`start_local_backend.sh --demo`) runs the Auth
// emulator; other local sessions keep signing in with real Firebase Auth.
const bool useAuthEmulator = bool.fromEnvironment(
  'USE_AUTH_EMULATOR',
  defaultValue: false,
);
// Opt-in: an emulator build that keeps the offline cache, as production does,
// so a write queued without a connection survives a restart. Off by default:
// a persistent cache outlives a demo restart that re-imports the data.
const bool emulatorPersistence = bool.fromEnvironment(
  'EMULATOR_PERSISTENCE',
  defaultValue: false,
);
const String webAppCheckDebugToken = String.fromEnvironment(
  'WEB_APP_CHECK_DEBUG_TOKEN',
);
const String configuredFirebaseEmulatorHost = String.fromEnvironment(
  'FIREBASE_EMULATOR_HOST',
  defaultValue: '',
);

/// The host the local emulators answer on: FIREBASE_EMULATOR_HOST when set,
/// otherwise the address an Android emulator reaches its host by, or
/// localhost.
String emulatorHost() {
  final String firebaseEmulatorHost = configuredFirebaseEmulatorHost.isNotEmpty
      ? configuredFirebaseEmulatorHost
      : (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      ? '10.0.2.2'
      : 'localhost';
  return firebaseEmulatorHost;
}

/// Sets the web App Check debug token, which must happen before Firebase is
/// initialized. Only in a debug web build.
void useWebAppCheckDebugToken() {
  // On web, the App Check debug token must be set before Firebase is initialized.
  if (kIsWeb && kDebugMode) {
    if (webAppCheckDebugToken.isNotEmpty) {
      firebase_app_check_debug_token.setFirebaseAppCheckDebugToken(
        webAppCheckDebugToken,
      );
      log(
        'FIREBASE_APPCHECK_DEBUG_TOKEN set to a fixed token from WEB_APP_CHECK_DEBUG_TOKEN',
      );
    } else {
      final Object? existingAppCheckDebugToken = firebase_app_check_debug_token
          .getFirebaseAppCheckDebugToken();

      if (existingAppCheckDebugToken is String &&
          existingAppCheckDebugToken.isNotEmpty) {
        log(
          'FIREBASE_APPCHECK_DEBUG_TOKEN set to a fixed token from web/firebase_app_check_debug_token.local.js',
        );
      } else {
        firebase_app_check_debug_token.setFirebaseAppCheckDebugToken(true);
        log('FIREBASE_APPCHECK_DEBUG_TOKEN set to auto debug mode');
      }
    }
  }
}

/// Points Auth at its emulator, in a debug build that asks for it.
Future<void> connectAuthEmulator(String firebaseEmulatorHost) async {
  // Configure Auth before any listener or repository can use the default app.
  if (kDebugMode && useFirebaseEmulators && useAuthEmulator) {
    await FirebaseAuth.instance.useAuthEmulator(firebaseEmulatorHost, 8099);
  }
}

/// Sets up the Realtime Database, before any listener or repository can use
/// it: the emulator in a debug build that uses the emulators, which also
/// points Functions at its emulator, otherwise the live database with its
/// offline cache.
void configureRealtimeDatabase(String firebaseEmulatorHost) {
  // Configure Realtime Database immediately after Firebase init so persistence
  // is set before any downstream code can create references/listeners.
  // The plugin applies only the first of "use the emulator" and "persist" that it
  // is given, so a persistent emulator build names the emulator in the database
  // address instead of calling useDatabaseEmulator.
  final bool persistInEmulator =
      kDebugMode && useFirebaseEmulators && emulatorPersistence && !kIsWeb;
  final FirebaseDatabase database = persistInEmulator
      ? FirebaseDatabase.instanceFor(
          app: Firebase.app(),
          databaseURL:
              'http://$firebaseEmulatorHost:8000'
              '?ns=${Firebase.app().options.projectId}-default-rtdb',
        )
      : FirebaseDatabase.instance;
  if (kDebugMode && useFirebaseEmulators) {
    _configureEmulatorDatabase(
      database,
      firebaseEmulatorHost,
      persistInEmulator: persistInEmulator,
    );
  } else {
    _configureLiveDatabase(database);
  }

  ConfiguredRealtimeDatabase.configure(database);
}

void _configureEmulatorDatabase(
  FirebaseDatabase database,
  String firebaseEmulatorHost, {
  required bool persistInEmulator,
}) {
  if (persistInEmulator) {
    configureRealtimeDatabasePersistence(
      database,
      platform: defaultTargetPlatform,
    );
  } else {
    database.useDatabaseEmulator(firebaseEmulatorHost, 8000);
  }
  FirebaseFunctions.instance.useFunctionsEmulator(firebaseEmulatorHost, 9229);
  StartupProfiling.instant(
    'startup.database_configured',
    arguments: <String, Object?>{
      'mode': 'emulator',
      'persistenceEnabled': persistInEmulator,
      'cacheMb': persistInEmulator ? 100 : 0,
    },
  );
}

void _configureLiveDatabase(FirebaseDatabase database) {
  if (!kIsWeb) {
    configureRealtimeDatabasePersistence(
      database,
      platform: defaultTargetPlatform,
    );
    log('Database persistence enabled (100 MB cache)');
  }

  if (kDebugMode) {
    log(
      'Database emulator disabled for debug build (USE_FIREBASE_EMULATORS=false).',
    );
  }

  StartupProfiling.instant(
    'startup.database_configured',
    arguments: <String, Object?>{
      'mode': kIsWeb ? 'web' : 'live',
      'persistenceEnabled': !kIsWeb,
      'cacheMb': kIsWeb ? 0 : 100,
    },
  );
}

/// Sends uncaught framework and platform errors to Crashlytics, in any build
/// but a debug one.
void reportErrorsToCrashlytics() {
  // In release builds, send uncaught framework and platform errors to Crashlytics.
  if (!kDebugMode) {
    FlutterError.onError = (errorDetails) {
      unawaited(FirebaseCrashlytics.instance.recordFlutterError(errorDetails));
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      final bool fatal =
          CrashlyticsErrorClassifier.shouldRecordPlatformErrorAsFatal(error);
      unawaited(
        FirebaseCrashlytics.instance.recordError(
          error,
          stack,
          fatal: fatal,
          reason: fatal
              ? null
              : 'Transient Realtime Database disconnect reported as non-fatal.',
        ),
      );
      return true;
    };
  }
}

/// Activates App Check: the debug providers in a debug build and an Android
/// profile build, the real ones otherwise.
Future<void> activateAppCheck() async {
  final bool useDebugAppCheck =
      kDebugMode ||
      (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          kProfileMode);

  if (!useDebugAppCheck) {
    await FirebaseAppCheck.instance.activate(
      providerAndroid: const AndroidPlayIntegrityProvider(),
      providerApple: const AppleAppAttestProvider(),
      providerWeb: ReCaptchaEnterpriseProvider(
        '6Lfv1ZYpAAAAAF7npOM-PQ_SfIJnLob02ES9On_E',
      ),
    );
    log('FirebaseAppCheck activated');
  } else {
    try {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: const AndroidDebugProvider(),
        providerApple: const AppleDebugProvider(),
        providerWeb: ReCaptchaEnterpriseProvider(
          //temporarily use prod key in debug
          '6Lfv1ZYpAAAAAF7npOM-PQ_SfIJnLob02ES9On_E',
        ),
      );
      log('FirebaseAppCheck activated in debug/profile mode');
    } catch (error, stackTrace) {
      if (kIsWeb) {
        log(
          'FirebaseAppCheck debug activation failed on web; continuing for local debug.',
          error: error,
          stackTrace: stackTrace,
        );
      } else {
        rethrow;
      }
    }
  }
}

/// Fetches the first App Check token early, on a device using the live
/// backend.
Future<void> warmUpAppCheckToken() async {
  if (!kIsWeb && !(kDebugMode && useFirebaseEmulators)) {
    final String? appCheckToken = await StartupAppCheckSupport.warmUpToken(
      getToken: FirebaseAppCheck.instance.getToken,
    );
    StartupProfiling.instant(
      'startup.app_check_token_warmup_complete',
      arguments: <String, Object?>{
        'tokenReady': appCheckToken?.isNotEmpty ?? false,
      },
    );
  }
}

/// Points Firestore at its emulator in a debug build that uses the emulators.
void configureFirestore(String firebaseEmulatorHost) {
  // use emulator for firestore document collection when in debug mode
  if (kDebugMode && useFirebaseEmulators) {
    FirebaseFirestore.instance.useFirestoreEmulator(firebaseEmulatorHost, 8081);
    log(
      'Firebase emulators configured: auth=${useAuthEmulator ? '$firebaseEmulatorHost:8099' : 'live'}, database=$firebaseEmulatorHost:8000, functions=$firebaseEmulatorHost:9229, firestore=$firebaseEmulatorHost:8081',
    );
  } else if (kDebugMode) {
    log(
      'Firestore emulator disabled for debug build (USE_FIREBASE_EMULATORS=false).',
    );
  }
}

/// Registers the services the app needs before its first page.
void registerStartupServices() {
  di.allowReassignment = true;
  di.registerLazySingleton<PackageInfoService>(() => PackageInfoService());
  di.registerSingleton<ServerClock>(ServerClock(serverTimeOffsets()));
  di.registerLazySingleton<UnconfirmedTipsService>(
    () => UnconfirmedTipsService(
      connectionStates: realtimeDatabaseConnectionStates(),
    ),
  );
  di.registerLazySingleton<TipSubmitter>(
    () => TipSubmitter(
      writeTip: configuredDatabaseRef().update,
      logAnalyticsEvent: logFirebaseAnalyticsEvent,
      writeAuditLog: FirestoreTipAuditLog(di<PackageInfoService>()).write,
      tippingIsOpen: tippingIsOpen,
      tippingDeadline: tippingDeadline,
      unconfirmedTips: di<UnconfirmedTipsService>(),
    ),
  );
}

/// Registers the app-wide view models that pages find with `di`.
///
/// [config] must be in `di` as well as on screen: the tipping deadline reads
/// the administrator's settings through it, and without it falls back to the
/// defaults, out of step with the database rules.
void registerAppViewModels(ConfigViewModel config) {
  di.registerSingleton<ConfigViewModel>(config);
  di.registerLazySingleton<SearchQueryProvider>(SearchQueryProvider.new);
}
