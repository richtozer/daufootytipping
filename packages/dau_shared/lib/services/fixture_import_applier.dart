import '../models/daucomp.dart';
import '../models/dauround.dart';
import '../models/game.dart';
import '../models/league.dart';
import 'combined_rounds_service.dart';
import 'kickoff_time.dart';
import 'tipping_policy.dart';

class GameUpdate {
  final String dbkey;
  final String league; // 'nrl' or 'afl'
  final Map<String, dynamic> attributes;

  GameUpdate({
    required this.dbkey,
    required this.league,
    required this.attributes,
  });
}

/// One game in a round: its kickoff and whether it has official scores.
typedef _RoundGame = ({DateTime kickoff, bool scored});

class FixtureImportApplier {
  const FixtureImportApplier();

  static const Set<String> _persistedGameAttributeKeys = <String>{
    'League',
    'HomeTeam',
    'AwayTeam',
    'Location',
    'DateUtc',
    'RoundNumber',
    'MatchNumber',
    'HomeTeamScore',
    'AwayTeamScore',
  };

  List<GameUpdate> buildGameUpdates(
    List<Object?> nrlGames,
    List<Object?> aflGames, {
    Map<String, dynamic> existingGames = const <String, dynamic>{},
    DateTime? now,
    void Function(String message)? log,
  }) {
    final updates = <GameUpdate>[];

    void addUpdates(List<Object?> games, String league) {
      for (final gamejson in games.cast<Map<Object?, Object?>>()) {
        final dbkey =
            '$league-${gamejson['RoundNumber'].toString().padLeft(2, '0')}-${gamejson['MatchNumber'].toString().padLeft(3, '0')}';
        final attributes = Map<String, dynamic>.fromEntries(
          gamejson.entries
              .where(
                (entry) =>
                    _persistedGameAttributeKeys.contains(entry.key.toString()),
              )
              .map(
                (entry) => MapEntry<String, Object?>(
                  entry.key.toString(),
                  entry.value,
                ),
              ),
        );
        _freezeKickoffIfNeeded(
          dbkey: dbkey,
          attributes: attributes,
          existingGame: existingGames[dbkey],
          now: now,
          log: log,
        );
        _addKickoffEpoch(dbkey, attributes);
        updates.add(
          GameUpdate(dbkey: dbkey, league: league, attributes: attributes),
        );
      }
    }

    addUpdates(nrlGames, 'nrl');
    addUpdates(aflGames, 'afl');
    return updates;
  }

  void _freezeKickoffIfNeeded({
    required String dbkey,
    required Map<String, dynamic> attributes,
    required Object? existingGame,
    required DateTime? now,
    required void Function(String message)? log,
  }) {
    if (existingGame is! Map) {
      return;
    }
    final existingDateUtc = existingGame[dateUtcKey];
    if (existingDateUtc is! String || existingDateUtc.isEmpty) {
      return;
    }
    final existingKickoffMs = _tryParseKickoffEpochMs(existingDateUtc);
    final isScored = _isScored(existingGame);
    final nowMs = now?.toUtc().millisecondsSinceEpoch;
    if (!isScored &&
        !_kickoffWithin(existingKickoffMs, nowMs, maxTipGracePeriodSeconds)) {
      return;
    }

    final incomingDateUtc = attributes[dateUtcKey];
    if (_kickoffChanged(incomingDateUtc, existingDateUtc, existingKickoffMs)) {
      final reason = isScored
          ? 'game already has an official score'
          : _kickoffWithin(existingKickoffMs, nowMs, 0)
          ? 'stored kickoff ($existingDateUtc) has already passed'
          : 'stored kickoff ($existingDateUtc) is within the ${maxTipGracePeriodSeconds}s grace window';
      log?.call(
        'Ignoring kickoff change for $dbkey ($incomingDateUtc -> kept $existingDateUtc) because $reason.',
      );
    }
    attributes[dateUtcKey] = existingDateUtc;
  }

  /// Whether a stored game has both official scores.
  bool _isScored(Map<Object?, Object?> game) =>
      game['HomeTeamScore'] != null && game['AwayTeamScore'] != null;

  /// Whether [kickoffMs] is no later than [leewaySeconds] after [nowMs]. False
  /// when either is unknown.
  bool _kickoffWithin(int? kickoffMs, int? nowMs, int leewaySeconds) =>
      kickoffMs != null &&
      nowMs != null &&
      kickoffMs <= nowMs + leewaySeconds * 1000;

  /// Whether the feed's [incomingDateUtc] names a different kickoff from the
  /// stored [existingDateUtc], whose time is [existingKickoffMs].
  bool _kickoffChanged(
    Object? incomingDateUtc,
    String existingDateUtc,
    int? existingKickoffMs,
  ) {
    if (incomingDateUtc == existingDateUtc) {
      return false;
    }
    if (existingKickoffMs == null) {
      return true;
    }
    final incomingKickoffMs = incomingDateUtc is String
        ? _tryParseKickoffEpochMs(incomingDateUtc)
        : null;
    return incomingKickoffMs != existingKickoffMs;
  }

  int? _tryParseKickoffEpochMs(String dateUtc) {
    try {
      return kickoffEpochMsFromDateUtc(dateUtc);
    } on FormatException {
      return DateTime.tryParse(dateUtc)?.toUtc().millisecondsSinceEpoch;
    }
  }

  /// Recalculates each round's `roundEndDate` from the post-freeze games and
  /// returns a map of DB array index (`round.dAUroundNumber - 1`) -> formatted
  /// UTC timestamp string for every round whose end date changed (or all rounds
  /// when [forceWriteAll] is true). Fully scored rounds keep their stored end
  /// capped at one second before the next round's start. Also updates
  /// `round.lastGameKickOffUTC` in memory.
  Map<int, String> recalculateRoundEndDates({
    required DAUComp comp,
    required List<GameUpdate> gameUpdates,
    Map<String, dynamic> existingGames = const <String, dynamic>{},
    List<DAURound>? roundsOverride,
    bool forceWriteAll = false,
  }) {
    final rounds = roundsOverride ?? comp.daurounds;
    if (rounds.isEmpty) {
      return const <int, String>{};
    }
    final sortedRounds = [...rounds]
      ..sort((a, b) => a.dAUroundNumber.compareTo(b.dAUroundNumber));

    final gamesByRoundNumber = _gamesByRoundNumber(
      comp,
      sortedRounds,
      _mergeGames(existingGames, gameUpdates),
    );

    final changedEnds = <int, String>{};
    for (var i = 0; i < sortedRounds.length; i++) {
      final round = sortedRounds[i];
      final newEnd = _roundEnd(
        round,
        gamesByRoundNumber[round.dAUroundNumber] ?? const [],
        nextRound: i + 1 < sortedRounds.length ? sortedRounds[i + 1] : null,
        forceWriteAll: forceWriteAll,
      );
      final newEndStr = dateUtcFromDateTime(newEnd);
      final currentEndStr = dateUtcFromDateTime(round.lastGameKickOffUTC);
      if (forceWriteAll || newEndStr != currentEndStr) {
        round.lastGameKickOffUTC = newEnd;
        changedEnds[round.dAUroundNumber - 1] = newEndStr;
      }
    }

    return changedEnds;
  }

  /// The stored games with [gameUpdates] laid over them, by key.
  Map<String, Map<String, dynamic>> _mergeGames(
    Map<String, dynamic> existingGames,
    List<GameUpdate> gameUpdates,
  ) {
    final mergedByKey = <String, Map<String, dynamic>>{};
    existingGames.forEach((dbkey, raw) {
      if (raw is Map) {
        mergedByKey[dbkey] = Map<String, dynamic>.from(raw);
      }
    });
    for (final op in gameUpdates) {
      mergedByKey[op.dbkey] = <String, dynamic>{
        ...?mergedByKey[op.dbkey],
        ...op.attributes,
      };
    }
    return mergedByKey;
  }

  /// Each round's games, by round number, as kickoff and whether scored. A
  /// game with no league, no readable kickoff or no round is left out.
  Map<int, List<_RoundGame>> _gamesByRoundNumber(
    DAUComp comp,
    List<DAURound> sortedRounds,
    Map<String, Map<String, dynamic>> gamesByKey,
  ) {
    final gamesByRoundNumber = <int, List<_RoundGame>>{
      for (final round in sortedRounds) round.dAUroundNumber: [],
    };
    for (final entry in gamesByKey.entries) {
      final data = entry.value;
      final league = _leagueFromGameEntry(entry.key, data);
      if (league == null) continue;
      final dateUtc = data[dateUtcKey];
      if (dateUtc is! String || dateUtc.isEmpty) continue;
      final kickoff = DateTime.tryParse(dateUtc)?.toUtc();
      if (kickoff == null) continue;

      final assignedRound = Game.roundForKickoff(
        kickoffUTC: kickoff,
        league: league,
        rounds: sortedRounds,
        aflCutoffUTC: comp.aflRegularCompEndDateUTC,
        nrlCutoffUTC: comp.nrlRegularCompEndDateUTC,
        boundFinalRoundByEndDate: false,
      );
      if (assignedRound == null) continue;

      gamesByRoundNumber[assignedRound.dAUroundNumber]?.add((
        kickoff: kickoff,
        scored: _isScored(data),
      ));
    }
    return gamesByRoundNumber;
  }

  /// When [round] ends, given its [assigned] games: kept as stored once every
  /// game is scored, its start when it has none, otherwise three hours after
  /// its last kickoff. A round with games ends no later than one second
  /// before [nextRound] starts.
  DateTime _roundEnd(
    DAURound round,
    List<_RoundGame> assigned, {
    required DAURound? nextRound,
    required bool forceWriteAll,
  }) {
    if (assigned.isEmpty) {
      return round.getRoundStartDate().toUtc();
    }
    DateTime newEnd;
    if (!forceWriteAll && assigned.every((g) => g.scored)) {
      newEnd = round.lastGameKickOffUTC.toUtc();
    } else {
      final lastKickoff = assigned
          .map((g) => g.kickoff)
          .reduce((a, b) => b.isAfter(a) ? b : a);
      newEnd = lastKickoff.add(const Duration(hours: 3));
    }
    if (nextRound == null) {
      return newEnd;
    }
    final cap = nextRound.getRoundStartDate().toUtc().subtract(
      const Duration(seconds: 1),
    );
    return newEnd.isAfter(cap) ? cap : newEnd;
  }

  League? _leagueFromGameEntry(String dbkey, Map<String, dynamic> data) {
    final leagueRaw = data['League']?.toString().toLowerCase();
    if (leagueRaw == 'nrl' || dbkey.startsWith('nrl')) {
      return League.nrl;
    }
    if (leagueRaw == 'afl' || dbkey.startsWith('afl')) {
      return League.afl;
    }
    return null;
  }

  /// Writes the numeric kickoff beside `DateUtc`, in the same attribute set so
  /// that every writer puts them in the same database update. A `DateUtc` that
  /// cannot be read fails the whole import, naming the game, instead of writing
  /// a game whose kickoff the rules cannot use.
  void _addKickoffEpoch(String dbkey, Map<String, dynamic> attributes) {
    if (!attributes.containsKey(dateUtcKey)) {
      return;
    }
    final dateUtc = attributes[dateUtcKey];
    if (dateUtc is! String) {
      throw FormatException(
        'Game $dbkey has a DateUtc that is not text',
        dateUtc?.toString(),
      );
    }
    try {
      attributes[dateUtcEpochMsKey] = kickoffEpochMsFromDateUtc(dateUtc);
    } on FormatException catch (error) {
      throw FormatException(
        'Game $dbkey has an unusable DateUtc: ${error.message}',
        dateUtc,
      );
    }
  }

  void tagGamesWithLeagueInPlace(List<Object?> games, String league) {
    for (final game in games) {
      if (game is Map) {
        game['league'] = league;
      }
    }
  }

  /// Builds the comp's rounds on its first download, when it has none. A
  /// league with no cutoff yet gets one from its feed, set on [comp], and the
  /// rounds hold only the games inside the cutoffs. Later downloads leave the
  /// cutoffs to the administrator.
  List<DAURound>? computeCombinedRoundsIfMissing(
    DAUComp comp,
    List<Object?> allGames,
  ) {
    if (comp.daurounds.isNotEmpty) return null;
    List<Object?> gamesOf(String league) => [
      for (final game in allGames)
        if (game is Map && game['league'] == league) game,
    ];
    comp.nrlRegularCompEndDateUTC ??= regularSeasonCutoffUTC(gamesOf('nrl'));
    comp.aflRegularCompEndDateUTC ??= regularSeasonCutoffUTC(gamesOf('afl'));
    final regularSeason = allGames.where((game) {
      if (game is! Map) return true;
      final cutoff = switch (game['league']) {
        'nrl' => comp.nrlRegularCompEndDateUTC,
        'afl' => comp.aflRegularCompEndDateUTC,
        _ => null,
      };
      final kickoff = DateTime.tryParse('${game['DateUtc']}');
      return cutoff == null || kickoff == null || !kickoff.isAfter(cutoff);
    }).toList();
    return CombinedRoundsService().buildCombinedRounds(regularSeason);
  }

  /// When one league's regular season ends, read from its fixture feed.
  ///
  /// Early in the year a feed lists its finals with placeholder teams such as
  /// "1st" or "Winner of QF1", each of which plays in one round only. The
  /// season ends at 0:00 UTC on the day the first round made up entirely of
  /// placeholder games starts. Regular-season kickoffs are often parked on one
  /// day until they are set, so the finals' start is the safer boundary. A
  /// feed with no such round ends the day after its last game. Returns null
  /// when no team plays in more than one round, as nothing can be told apart.
  DateTime? regularSeasonCutoffUTC(List<Object?> leagueGames) {
    final games = [
      for (final game in leagueGames)
        if (game is Map &&
            game['RoundNumber'] is int &&
            DateTime.tryParse('${game['DateUtc']}') != null)
          game,
    ];
    final roundsByTeam = <Object?, Set<int>>{};
    for (final game in games) {
      for (final team in [game['HomeTeam'], game['AwayTeam']]) {
        (roundsByTeam[team] ??= {}).add(game['RoundNumber'] as int);
      }
    }
    if (roundsByTeam.values.every((rounds) => rounds.length < 2)) return null;
    bool isPlaceholderGame(Map game) =>
        game['HomeTeam'] == game['AwayTeam'] ||
        [
          game['HomeTeam'],
          game['AwayTeam'],
        ].every((team) => (roundsByTeam[team]?.length ?? 0) == 1);
    DateTime kickoff(Map game) => DateTime.parse('${game['DateUtc']}').toUtc();
    DateTime day(DateTime time) =>
        DateTime.utc(time.year, time.month, time.day);

    final roundNumbers = {
      for (final game in games) game['RoundNumber'] as int,
    }.toList()..sort();
    for (final roundNumber in roundNumbers) {
      final round = [
        for (final game in games)
          if (game['RoundNumber'] == roundNumber) game,
      ];
      if (round.every(isPlaceholderGame)) {
        return day(round.map(kickoff).reduce((a, b) => a.isBefore(b) ? a : b));
      }
    }
    final lastKickoff = games
        .map(kickoff)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    return day(lastKickoff).add(const Duration(days: 1));
  }
}
