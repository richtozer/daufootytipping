import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring_gamestats.dart';
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:daufootytipping/services/crashlytics_error_classifier.dart';
import 'package:daufootytipping/services/game_stats_read_retry.dart';
import 'package:daufootytipping/services/startup_app_check.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

enum GameStatsLoadState { notRequested, loading, resolved }

/// Caches per-game tip percentages/averages and deduplicates on-demand reads
/// with retryable App Check and transient-disconnect recovery.
class GameStatsStore {
  GameStatsStore({
    required DatabaseReference database,
    required String Function() compDbKey,
    required GameStatsReadRetry retry,
    this.resolveSubKey,
    this.onNotify,
  }) : _db = database,
       _compDbKey = compDbKey,
       _retry = retry;

  final DatabaseReference _db;
  final String Function() _compDbKey;
  final GameStatsReadRetry _retry;
  Future<String> Function()? resolveSubKey;
  VoidCallback? onNotify;
  bool _disposed = false;

  final Map<String, GameStatsEntry> entries = {};
  final Map<String, GameStatsLoadState> _loadStates = {};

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

  /// Marks this store disposed so in-flight loads do not notify afterward.
  void dispose() {
    _disposed = true;
  }

  /// Merges incoming game stats snapshot [event], preserving existing complete
  /// entries over incomplete updates.
  Future<void> handleEvent(DatabaseEvent event) async {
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
        onNotify?.call();
      }
    } catch (e) {
      log(
        'StatsViewModel._handleEventGameStats() Error listening to /${p.statsPathRoot}/game_stats: $e',
      );
      rethrow;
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

    _loadStates[game.dbkey] = GameStatsLoadState.loading;
    unawaited(_loadEntryAndNotify(game, forceUpdate));
  }

  Future<void> _loadEntryAndNotify(Game game, bool forceUpdate) async {
    try {
      await loadEntry(game, forceUpdate);
    } finally {
      _loadStates[game.dbkey] = GameStatsLoadState.resolved;
      if (!_disposed) {
        onNotify?.call();
      }
    }
  }

  /// Loads [game]'s stats from Firebase with retry handling, caching complete
  /// entries and preserving complete existing entries on missing/partial reads.
  Future<GameStatsEntry?> loadEntry(Game game, bool forceUpdate) async {
    // Fast path avoids rebuilding every card when it reappears during scroll.
    final cached = entryFor(game);
    if (cached?.hasCompleteStats == true && !forceUpdate) {
      return cached;
    }

    final result = await _readEntryWithRetry(game);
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
  ) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return (exhausted: false, entry: await _getGameStatsEntry(game));
      } catch (error, stackTrace) {
        final shouldRetry = await _waitForRetryIfEligible(
          game,
          error,
          stackTrace,
          attempt,
        );
        if (!shouldRetry) {
          return (exhausted: true, entry: entryFor(game));
        }
      }
    }
  }

  Future<bool> _waitForRetryIfEligible(
    Game game,
    Object error,
    StackTrace stackTrace,
    int attempt,
  ) async {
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
    return true;
  }

  Future<GameStatsEntry?> _getGameStatsEntry(Game game) async {
    final resolve =
        resolveSubKey ??
        (throw StateError('GameStatsStore.resolveSubKey must be configured.'));
    final subKey = await resolve();
    final gameStatsReference = _db
        .child(p.statsPathRoot)
        .child(_compDbKey())
        .child(p.gameStatsBackendRoot)
        .child(subKey)
        .child(game.dbkey);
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
