import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

void main() {
  late _MockDatabaseReference database;
  late StreamController<DatabaseEvent> teamEvents;
  late TeamsViewModel teamsViewModel;

  DatabaseEvent teamsEvent(Map<Object?, Object?> teams) {
    final snapshot = _MockDataSnapshot();
    when(() => snapshot.exists).thenReturn(true);
    when(() => snapshot.value).thenReturn(teams);
    final event = _MockDatabaseEvent();
    when(() => event.snapshot).thenReturn(snapshot);
    return event;
  }

  setUp(() async {
    database = _MockDatabaseReference();
    final teamsReference = _MockDatabaseReference();
    teamEvents = StreamController<DatabaseEvent>();
    when(() => database.child(p.teamsPathRoot)).thenReturn(teamsReference);
    when(() => teamsReference.onValue).thenAnswer((_) => teamEvents.stream);
    when(() => database.update(any())).thenAnswer((_) async {});

    teamsViewModel = TeamsViewModel(
      database: database,
      signedIn: () => Stream.value(true),
    );
    teamEvents.add(
      teamsEvent({
        'nrl-Storm': {'name': 'Storm', 'league': 'nrl'},
        'afl-Swans': {'name': 'Swans', 'league': 'afl'},
        'nrl-Broncos': {'name': 'Broncos', 'league': 'nrl'},
      }),
    );
    await teamsViewModel.initialLoadComplete;
  });

  tearDown(() async {
    teamsViewModel.dispose();
    await teamEvents.close();
  });

  test('loads the teams sorted by name and grouped by league', () {
    expect(
      [for (final team in teamsViewModel.teams) team.dbkey],
      ['nrl-Broncos', 'nrl-Storm', 'afl-Swans'],
    );
    expect(
      [
        for (final team in teamsViewModel.groupedTeams['nrl'] ?? const <Team>[])
          team.name,
      ],
      ['Broncos', 'Storm'],
    );
    expect(teamsViewModel.findTeam('NRL-STORM')?.name, 'Storm');
  });

  test('an edit writes each changed field in one update', () async {
    await teamsViewModel.editTeam(
      Team(dbkey: 'nrl-Storm', name: 'Melbourne Storm', league: League.afl),
    );

    final updates =
        verify(() => database.update(captureAny())).captured.single as Map;
    expect(updates, {
      '${p.teamsPathRoot}/nrl-Storm/name': 'Melbourne Storm',
      '${p.teamsPathRoot}/nrl-Storm/league': 'afl',
    });
  });

  test('an edit leaves unchanged fields out', () async {
    await teamsViewModel.editTeam(
      Team(dbkey: 'nrl-Storm', name: 'Melbourne Storm', league: League.nrl),
    );

    final updates =
        verify(() => database.update(captureAny())).captured.single as Map;
    expect(updates, {'${p.teamsPathRoot}/nrl-Storm/name': 'Melbourne Storm'});
  });

  test('an edit to an unknown team writes nothing', () async {
    await teamsViewModel.editTeam(
      Team(dbkey: 'nrl-Dragons', name: 'Dragons', league: League.nrl),
    );

    verifyNever(() => database.update(any()));
  });
}
