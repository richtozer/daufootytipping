import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring_gamestats.dart';
import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/crashlytics_error_classifier.dart';
import 'package:daufootytipping/services/game_stats_read_retry.dart';
import 'package:daufootytipping/services/startup_app_check.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:synchronized/synchronized.dart';

enum GameStatsLoadState { notRequested, loading, resolved }

enum StatsCohort { paid, free }

/// Caches per-game tip percentages/averages, owns its cohort stream and path,
/// and deduplicates on-demand reads with retry recovery.
class GameStatsStore {
  GameStatsStore({
    required DatabaseReference database,
    required String compDbKey,
    required StatsCohort initialCohort,
    required Stream<bool> Function() signedIn,
    required GameStatsReadRetry retry,
    required VoidCallback onChanged,
  }) : _db = database,
       _compDbKey = compDbKey,
       _cohort = initialCohort,
       _signedIn = signedIn,
       _retry = retry,
       _onChanged = onChanged;

  final DatabaseReference _db;
  final String _compDbKey;
  final Stream<bool> Function() _signedIn;
  final GameStatsReadRetry _retry;
  final VoidCallback _onChanged;
  final Lock _cohortLock = Lock();
  StatsCohort _cohort;
  StreamSubscription<DatabaseEvent>? _subscription;
  bool _disposed = false;

  final Map<String, GameStatsEntry> entries = {};
  final Map<String, GameStatsLoadState> _loadStates = {};

  DatabaseReference _cohortRef(StatsCohort cohort) => _db
      .child(p.statsPathRoot)
      .child(_compDbKey)
      .child(p.gameStatsBackendRoot)
      .child(cohort.name);

  /// Returns the cached stats entry for [game], if any.
  GameStatsEntry? entryFor(Game game) => entries[game.dbkey];

  /// Returns the current load state for [game].
  GameStatsLoadState loadStateFor(Game game) =>
      _loadStates[game.dbkey] ?? GameStatsLoadState.notRequested;

  /// Clears cached entries and load states (for example when cohort changes).
  void clear() {
    entries.clear();
    _loadStates.clear();
  }

  /// Opens the game stats stream for [cohort], cancelling any previous stream
  /// and clearing stale cache when the cohort changes.
  Future<void> setCohort(StatsCohort cohort) {
    return _cohortLock.synchronized(() async {
      if (_disposed) {
        return;
      }
      if (_subscription != null && _cohort == cohort) {
        return;
      }

      final cohortChanged = _cohort != cohort;
      final previousSubscription = _subscription;
      if (previousSubscription != null) {
        await previousSubscription.cancel();
        _subscription = null;
      }
      if (_disposed) {
        return;
      }

      _cohort = cohort;
      if (cohortChanged) {
        clear();
        _onChanged();
      }

      _subscription = _subscribeToCohort(cohort);
    });
  }

  StreamSubscription<DatabaseEvent> _subscribeToCohort(StatsCohort cohort) {
    return authAwareStream<DatabaseEvent>(
      signedIn: _signedIn,
      open: () => _cohortRef(cohort).onValue,
    ).listen(
      (event) => _onCohortEvent(event, cohort),
      onError: (Object error, StackTrace stackTrace) {
        log(
          'GameStatsStore Error listening to game stats: $error',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
  }

  void _onCohortEvent(DatabaseEvent event, StatsCohort cohort) {
    if (_disposed || _cohort != cohort) {
      return;
    }
    unawaited(_handleEvent(event));
  }

  /// Marks this store disposed, cancelling its stream subscription so late
  /// events or in-flight reads do not notify afterward.
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  /// Merges incoming game stats snapshot [event], preserving existing complete
  /// entries over incomplete updates.
  Future<void> _handleEvent(DatabaseEvent event) async {
    try {
      if (!event.snapshot.exists) {
        return;
      }

      final value = event.snapshot.value;
      if (value is! Map) {
        return;
      }

      var changed = false;
      for (final entry in value.entries) {
        final gameDbKey = entry.key as String;
        final gameStatsEntry = GameStatsEntry.fromJson(
          Map<String, Object?>.from(entry.value as Map),
        );
        final previousEntry = entries[gameDbKey];
        if (!gameStatsEntry.hasCompleteStats &&
            previousEntry?.hasCompleteStats == true) {
          continue;
        }
        entries[gameDbKey] = gameStatsEntry;
        if (previousEntry != gameStatsEntry) {
          changed = true;
        }
      }

      if (changed && !_disposed) {
        _onChanged();
      }
    } catch (e, stackTrace) {
      log(
        'GameStatsStore._handleEvent() Error listening to /${p.statsPathRoot}/${p.gameStatsBackendRoot}: $e',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  /// Requests an asynchronous load of [game]'s stats unless already complete
  /// (and not [forceUpdate]) or currently in flight.
  void requestEntry(Game game, bool forceUpdate) {
    final cached = entryFor(game);
    if (!forceUpdate && cached?.hasCompleteStats == true) {
      return;
    }
    if (loadStateFor(game) == GameStatsLoadState.loading) {
      return;
    }

    final cohort = _cohort;
    _loadStates[game.dbkey] = GameStatsLoadState.loading;
    unawaited(_loadEntryAndNotify(game, forceUpdate, cohort));
  }

  Future<void> _loadEntryAndNotify(
    Game game,
    bool forceUpdate,
    StatsCohort cohort,
  ) async {
    try {
      await _loadEntryForCohort(game, forceUpdate, cohort);
    } finally {
      if (!_disposed && _cohort == cohort) {
        _loadStates[game.dbkey] = GameStatsLoadState.resolved;
        _onChanged();
      }
    }
  }

  /// Loads [game]'s stats from Firebase with retry handling, caching complete
  /// entries and preserving complete existing entries on missing/partial reads.
  Future<GameStatsEntry?> loadEntry(Game game, bool forceUpdate) =>
      _loadEntryForCohort(game, forceUpdate, _cohort);

  Future<GameStatsEntry?> _loadEntryForCohort(
    Game game,
    bool forceUpdate,
    StatsCohort cohort,
  ) async {
    // Fast path avoids rebuilding every card when it reappears during scroll.
    final cached = entryFor(game);
    if (cached?.hasCompleteStats == true && !forceUpdate) {
      return cached;
    }

    final result = await _readEntryWithRetry(game, cohort);
    if (_disposed || _cohort != cohort) {
      return null;
    }
    if (result.exhausted) {
      return result.entry;
    }

    final dbEntry = result.entry;
    final previousEntry = entries[game.dbkey];
    if (dbEntry == null || !dbEntry.hasCompleteStats) {
      return previousEntry?.hasCompleteStats == true ? previousEntry : null;
    }

    entries[game.dbkey] = dbEntry;
    return dbEntry;
  }

  Future<({bool exhausted, GameStatsEntry? entry})> _readEntryWithRetry(
    Game game,
    StatsCohort cohort,
  ) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return (
          exhausted: false,
          entry: await _getGameStatsEntry(game, cohort),
        );
      } catch (error, stackTrace) {
        final shouldRetry = await _waitForRetryIfEligible(
          game,
          error,
          stackTrace,
          attempt,
          cohort,
        );
        if (!shouldRetry) {
          return (
            exhausted: true,
            entry: _cohort == cohort ? entryFor(game) : null,
          );
        }
      }
    }
  }

  Future<bool> _waitForRetryIfEligible(
    Game game,
    Object error,
    StackTrace stackTrace,
    int attempt,
    StatsCohort cohort,
  ) async {
    if (_disposed || _cohort != cohort) {
      return false;
    }
    final isProtectedResourceError =
        StartupAppCheckSupport.isRetryableProtectedResourceError(error);
    final isTransientDisconnect =
        CrashlyticsErrorClassifier.isTransientRealtimeDatabaseDisconnect(error);
    if (!isProtectedResourceError && !isTransientDisconnect) {
      Error.throwWithStackTrace(error, stackTrace);
    }

    if (isProtectedResourceError) {
      try {
        await _retry.refreshProtectedResourceAccess();
      } catch (refreshError, refreshStackTrace) {
        log(
          'Failed to refresh protected resource access while reading game stats for game: ${game.dbkey}',
          error: refreshError,
          stackTrace: refreshStackTrace,
        );
      }
    }

    if (_disposed || _cohort != cohort) {
      return false;
    }

    if (attempt >= _retry.delays.length) {
      log(
        'Retryable Realtime Database error while reading game stats for game: ${game.dbkey}; retries exhausted.',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }

    final retryDelay = _retry.delays[attempt];
    log(
      'Retryable Realtime Database error while reading game stats for game: ${game.dbkey}; retrying in ${retryDelay.inMilliseconds}ms.',
      error: error,
      stackTrace: stackTrace,
    );
    await Future<void>.delayed(retryDelay);
    return !_disposed && _cohort == cohort;
  }

  Future<GameStatsEntry?> _getGameStatsEntry(
    Game game,
    StatsCohort cohort,
  ) async {
    final gameStatsReference = _cohortRef(cohort).child(game.dbkey);
    // The cohort's stats are listened to, so read the game's with readOnce.
    final snapshot = await readOnce(gameStatsReference);
    return _gameStatsEntryFromSnapshot(snapshot);
  }

  GameStatsEntry? _gameStatsEntryFromSnapshot(DataSnapshot snapshot) {
    if (!snapshot.exists || snapshot.value is! Map) {
      return null;
    }

    return GameStatsEntry.fromJson(
      Map<String, Object?>.from(snapshot.value as Map),
    );
  }
}
