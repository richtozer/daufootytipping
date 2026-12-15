import 'dart:async';
import 'dart:developer';

import 'package:collection/collection.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/services/auth_aware_stream.dart';
import 'package:daufootytipping/services/configured_realtime_database.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:json_diff/json_diff.dart';
import 'package:daufootytipping/constants/paths.dart' as p;

class TeamsViewModel extends ChangeNotifier {
  List<Team> _teams = [];
  final DatabaseReference? _database;
  final Stream<bool> Function() _signedIn;
  DatabaseReference get _db => _database ?? configuredDatabaseRef();
  StreamSubscription<DatabaseEvent>? _teamsStream;
  final Completer<void> _initialLoadCompleter = Completer();
  Map<String, List<Team>> _groupedTeams = {};

  List<Team> get teams => UnmodifiableListView(_teams);
  Map<String, List<Team>> get groupedTeams =>
      UnmodifiableMapView(_groupedTeams);
  Future<void> get initialLoadComplete => _initialLoadCompleter.future;

  /// Listens to the teams. Tests pass [database] and [signedIn]; the app uses
  /// the configured database and the Firebase sign-in state.
  TeamsViewModel({
    DatabaseReference? database,
    Stream<bool> Function()? signedIn,
  }) : _database = database,
       _signedIn = signedIn ?? firebaseSignedInStream {
    _listenToTeams();
  }

  // Teams need a session under the R2 rules, so the listener opens once a user is
  // signed in (see authAwareStream), not when this view model is created.
  void _listenToTeams() {
    _teamsStream =
        authAwareStream<DatabaseEvent>(
          signedIn: _signedIn,
          open: () => _db.child(p.teamsPathRoot).onValue,
        ).listen((event) {
          if (event.snapshot.exists) {
            _processTeams(event);
          } else {
            log('No teams found in database');
          }

          if (!_initialLoadCompleter.isCompleted) {
            _initialLoadCompleter.complete();
          }
          notifyListeners();
        });
  }

  void _processTeams(DatabaseEvent event) {
    final allTeams = event.snapshot.value as Map<Object?, Object?>;

    _teams = [
      for (final MapEntry(key: teamDbKey, value: teamAsJSON)
          in allTeams.entries)
        Team.fromJson(
          Map<String, Object?>.from(teamAsJSON as Map),
          teamDbKey as String,
        ),
    ];

    _teams.sort();
    _groupedTeams = groupBy(_teams, (team) => team.league.name);
  }

  Future<void> editTeam(Team updatedTeam) async {
    await _initialLoadCompleter.future;

    Team? originalTeam = _teams.firstWhereOrNull(
      (existingTeam) => existingTeam.dbkey == updatedTeam.dbkey,
    );

    if (originalTeam != null) {
      await _editExistingTeam(originalTeam, updatedTeam);
    } else {
      log(
        'Team: ${updatedTeam.dbkey} does not exist in the database, ignoring edit request',
      );
    }
    // The UI updates when the database listener in _listenToTeams() receives
    // the change.
  }

  Future<void> _editExistingTeam(Team originalTeam, Team updatedTeam) async {
    Map<String, dynamic> originalJson = originalTeam.toJson();
    Map<String, dynamic> updatedJson = updatedTeam.toJson();

    JsonDiffer differ = JsonDiffer.fromJson(originalJson, updatedJson);
    DiffNode diff = differ.diff();

    // Each changed value is a [before, after] pair.
    final updates = <String, Object?>{
      for (final MapEntry(key: key, value: beforeAndAfter)
          in diff.changed.entries)
        if (beforeAndAfter.isNotEmpty)
          '${p.teamsPathRoot}/${updatedTeam.dbkey}/$key': beforeAndAfter[1],
    };

    await _db.update(updates);
  }

  Team? findTeam(String teamDbKey) {
    // if the initial load is not complete, throw an exception
    if (!_initialLoadCompleter.isCompleted) {
      throw Exception(
        'TeamsViewModel.findTeam() Initial Teams load not complete',
      );
    }
    return _teams.firstWhereOrNull(
      (team) => team.dbkey.toLowerCase() == teamDbKey.toLowerCase(),
    );
  }

  @override
  void dispose() {
    unawaited(_teamsStream?.cancel());
    super.dispose();
  }
}
