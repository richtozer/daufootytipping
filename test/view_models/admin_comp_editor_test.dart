import 'dart:async';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/services/admin_comp_functions.dart';
import 'package:daufootytipping/services/comp_admin_actions.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/repositories/daucomps_repository.dart';
import 'package:daufootytipping/services/daucomp_saver.dart';
import 'package:daufootytipping/services/selection_init_coordinator.dart';
import 'package:daufootytipping/services/url_health_checker.dart';
import 'package:daufootytipping/view_models/admin_comp_editor.dart';
import 'package:daufootytipping/view_models/config_viewmodel.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/games_viewmodel.dart';
import 'package:daufootytipping/view_models/teams_viewmodel.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCompAdminActions extends Mock implements CompAdminActions {}

class _MockAdminCompFunctions extends Mock implements AdminCompFunctions {}

/// Real comp saving on [repo], with the backend jobs answered by
/// [download] and [urlChecker].
CompAdminActions _realActions(
  DauCompsRepository repo, {
  Future<bool> Function(Uri url)? urlChecker,
  Future<String> Function(String? compDbKey)? download,
}) {
  final functions = _MockAdminCompFunctions();
  when(
    () => functions.downloadFixtures(any(), onStarted: any(named: 'onStarted')),
  ).thenAnswer((invocation) {
    (invocation.namedArguments[#onStarted] as void Function())();
    final compDbKey = invocation.positionalArguments.first as String?;
    return (download ?? (_) async => 'Download complete')(compDbKey);
  });
  final actions = CompAdminActions(
    functions: functions,
    repo: repo,
    urlHealthChecker: UrlHealthChecker(
      remoteChecker: urlChecker ?? (_) async => true,
    ),
  );
  addTearDown(actions.dispose);
  return actions;
}

class _MockConfigViewModel extends Mock implements ConfigViewModel {}

class _MockDauCompsViewModel extends Mock implements DAUCompsViewModel {}

class _MockGamesViewModel extends Mock implements GamesViewModel {}

class _MockTeamsViewModel extends Mock implements TeamsViewModel {}

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDatabaseEvent extends Mock implements DatabaseEvent {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

class _FakeDauCompsRepository implements DauCompsRepository {
  _FakeDauCompsRepository({this.onUpdate});

  final StreamController<DatabaseEvent> events = StreamController.broadcast();
  final void Function(Map<String, dynamic>)? onUpdate;
  Map<String, dynamic>? capturedUpdates;
  int newCompKeyCalls = 0;

  @override
  Stream<DatabaseEvent> streamDauComps(String daucompsPath) => events.stream;

  @override
  Future<void> update(Map<String, dynamic> updates) async {
    capturedUpdates = Map.of(updates);
    onUpdate?.call(updates);
  }

  @override
  Future<String> newCompKey(String daucompsPath) async {
    newCompKeyCalls++;
    return 'new-comp';
  }
}

class _FakeAdminSelectionInitCoordinator extends SelectionInitCoordinator {
  const _FakeAdminSelectionInitCoordinator(this.gamesViewModel);

  final GamesViewModel gamesViewModel;

  @override
  Future<SelectionInitResult> initializeAdmin({
    required GamesViewModel Function() createGamesViewModel,
  }) async => SelectionInitResult(
    gamesViewModel: gamesViewModel,
    statsViewModel: null,
    tipsViewModel: null,
  );
}

DAUComp _comp({required List<DAURound> rounds, required DateTime nrlEnd}) =>
    DAUComp(
      dbkey: 'comp-1',
      name: 'Comp 1',
      aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
      nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
      daurounds: rounds,
      nrlRegularCompEndDateUTC: nrlEnd,
    );

DAURound _round(int number, DateTime start, {List<Game> games = const []}) =>
    DAURound(
      dAUroundNumber: number,
      firstGameKickOffUTC: start,
      lastGameKickOffUTC: start.add(const Duration(days: 2)),
      games: games,
    );

Game _nrlGame(
  String dbkey,
  DateTime kickoffUTC, {
  int roundNumber = 1,
  bool scored = false,
}) => Game(
  dbkey: dbkey,
  league: League.nrl,
  homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
  awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
  location: 'Stadium',
  startTimeUTC: kickoffUTC,
  fixtureRoundNumber: roundNumber,
  fixtureMatchNumber: 1,
  scoring: scored ? Scoring(homeTeamScore: 12, awayTeamScore: 6) : null,
);

void main() {
  late _MockConfigViewModel configViewModel;
  late _MockDauCompsViewModel adminViewModel;
  late _MockCompAdminActions compAdminActions;
  late _MockGamesViewModel gamesViewModel;
  late DAUComp? currentComp;
  late List<Game> loadedGames;

  setUpAll(() {
    registerFallbackValue(_round(1, DateTime.utc(2026, 3, 1)));
    registerFallbackValue(CompDraft());
    registerFallbackValue(
      _comp(rounds: const [], nrlEnd: DateTime.utc(2026, 8, 31)),
    );
  });

  setUp(() {
    configViewModel = _MockConfigViewModel();
    adminViewModel = _MockDauCompsViewModel();
    compAdminActions = _MockCompAdminActions();
    gamesViewModel = _MockGamesViewModel();
    currentComp = null;
    loadedGames = const [];

    when(() => adminViewModel.addListener(any())).thenReturn(null);
    when(() => adminViewModel.removeListener(any())).thenReturn(null);
    when(() => adminViewModel.dispose()).thenReturn(null);
    when(() => adminViewModel.selectedDAUComp).thenAnswer((_) => currentComp);
    when(() => adminViewModel.unassignedGames).thenReturn(const []);
    when(() => adminViewModel.splitRoundGames).thenReturn(const []);
    when(() => compAdminActions.isDownloading).thenReturn(false);
    when(() => adminViewModel.otherViewModelsLoadComplete)
        .thenAnswer((_) async {});
    when(() => adminViewModel.gamesViewModel).thenReturn(gamesViewModel);
    when(() => gamesViewModel.getGames()).thenAnswer((_) async => loadedGames);
    when(() => configViewModel.setConfigCurrentDAUComp(any()))
        .thenAnswer((_) async {});
  });

  test('new comp tracks unsaved, canSave, and canPop across field edits', () {
    final editor = AdminCompEditor(
      comp: null,
      configViewModel: configViewModel,
      isSavedActive: () => false,
      adminViewModel: adminViewModel,
      actions: compAdminActions,
    );
    addTearDown(editor.dispose);

    expect(editor.isNewComp, isTrue);
    expect(editor.unsaved, isFalse);
    expect(editor.canSave, isFalse);
    expect(editor.canPop, isTrue);

    editor.updateField(CompField.name, '2027 Comp');
    expect(editor.unsaved, isTrue);
    expect(editor.canSave, isFalse);
    expect(editor.canPop, isFalse);

    editor.updateField(CompField.aflFixtureJsonURL, 'https://example.com/afl');
    expect(editor.canSave, isFalse);

    editor.updateField(CompField.nrlFixtureJsonURL, 'https://example.com/nrl');
    expect(editor.canSave, isTrue);
    expect(editor.canPop, isFalse);

    editor.updateField(CompField.name, '');
    expect(editor.unsaved, isTrue);
    expect(editor.canSave, isFalse);

    editor.updateField(CompField.aflFixtureJsonURL, '');
    editor.updateField(CompField.nrlFixtureJsonURL, '');
    expect(editor.unsaved, isFalse);
    expect(editor.canPop, isTrue);
  });

  test('existing comp tracks edits, reverts back to clean state, and respects busy', () {
    final comp = _comp(
      rounds: [_round(1, DateTime.utc(2026, 3, 5))],
      nrlEnd: DateTime.utc(2026, 8, 31),
    );
    currentComp = comp;

    final editor = AdminCompEditor(
      comp: comp,
      configViewModel: configViewModel,
      isSavedActive: () => true,
      adminViewModel: adminViewModel,
      actions: compAdminActions,
    );
    addTearDown(editor.dispose);

    expect(editor.isNewComp, isFalse);
    expect(editor.unsaved, isFalse);
    expect(editor.canSave, isFalse);
    expect(editor.canPop, isTrue);

    expect(
      editor.setActive(false),
      'You cannot turn off the active comp. Instead, edit another comp to be active.',
    );
    expect(editor.draft.isMarkedActive, isTrue);
    expect(editor.unsaved, isFalse);

    editor.updateField(CompField.name, 'Renamed Comp');
    expect(editor.unsaved, isTrue);
    expect(editor.canSave, isTrue);
    expect(editor.canPop, isFalse);

    when(() => compAdminActions.isDownloading).thenReturn(true);
    expect(editor.busy, isTrue);
    expect(editor.canSave, isFalse);
    expect(editor.canPop, isFalse);
    when(() => compAdminActions.isDownloading).thenReturn(false);

    editor.updateField(CompField.name, 'Comp 1');
    expect(editor.unsaved, isFalse);
    expect(editor.canSave, isFalse);
    expect(editor.canPop, isTrue);
  });

  test(
    'a cutoff that differs only by surrounding spaces is not an unsaved change',
    () {
      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 5))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;
      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);

      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, ' 2026-08-31 '),
        isNull,
      );

      expect(editor.unsaved, isFalse);
      expect(editor.canSave, isFalse);
      expect(editor.canPop, isTrue);
    },
  );

  test('refuses invalid cutoff or round start with reason and preserves last valid draft', () async {
    final scoredGame = _nrlGame(
      'nrl-01-001',
      DateTime.utc(2026, 3, 10, 9),
      roundNumber: 1,
      scored: true,
    );
    final round1 = _round(1, DateTime.utc(2026, 3, 5, 9), games: [scoredGame]);
    final round2 = _round(2, DateTime.utc(2026, 3, 15, 9));
    final comp = _comp(
      rounds: [round1, round2],
      nrlEnd: DateTime.utc(2026, 8, 31),
    );
    currentComp = comp;
    loadedGames = [scoredGame];

    final editor = AdminCompEditor(
      comp: comp,
      configViewModel: configViewModel,
      isSavedActive: () => false,
      adminViewModel: adminViewModel,
      actions: compAdminActions,
    );
    addTearDown(editor.dispose);
    await Future<void>.delayed(.zero);

    final cutoffError = editor.updateField(
      CompField.nrlRegularCompEndDate,
      '2026-03-01',
    );
    expect(
      cutoffError,
      'NRL cutoff cannot be earlier than scored game nrl-01-001.',
    );
    expect(editor.draft.nrlRegularCompEndDate, '2026-08-31');

    final roundStartError = editor.setRoundStart(2, DateTime.utc(2026, 3, 10));
    expect(
      roundStartError,
      'Cannot move scored game nrl-01-001 from Round 1 to Round 2.',
    );
    expect(editor.draft.roundStartOverrides[2], isNull);

    final orderError = editor.setRoundStart(2, DateTime.utc(2026, 3, 4));
    expect(orderError, 'Round 2 start must be after Round 1 start.');
    expect(editor.draft.roundStartOverrides[2], isNull);
  });

  test('preview links against draft round starts and draft end dates without mutating comp', () async {
    final round1Game = _nrlGame(
      'nrl-01-001',
      DateTime.utc(2026, 3, 6, 9),
      roundNumber: 1,
    );
    final boundaryGame = _nrlGame(
      'nrl-02-001',
      DateTime.utc(2026, 3, 10, 9),
      roundNumber: 2,
    );
    final lateGame = _nrlGame(
      'nrl-10-001',
      DateTime.utc(2026, 9, 5, 9),
      roundNumber: 10,
    );
    final round1 = _round(1, DateTime.utc(2026, 3, 5, 9));
    final round2 = _round(2, DateTime.utc(2026, 3, 12, 9));
    final comp = _comp(
      rounds: [round1, round2],
      nrlEnd: DateTime.utc(2026, 9, 10),
    );
    currentComp = comp;
    loadedGames = [round1Game, boundaryGame, lateGame];

    final editor = AdminCompEditor(
      comp: comp,
      configViewModel: configViewModel,
      isSavedActive: () => false,
      adminViewModel: adminViewModel,
      actions: compAdminActions,
    );
    addTearDown(editor.dispose);
    await Future<void>.delayed(.zero);

    expect(editor.draftRounds[0].nrlGameCount, 2);
    expect(editor.draftRounds[1].nrlGameCount, 1);

    // Move Round 2 earlier so boundaryGame moves from Round 1 to Round 2.
    expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 10)), isNull);
    expect(editor.draftRounds[0].nrlGameCount, 1);
    expect(editor.draftRounds[1].nrlGameCount, 2);
    expect(round2.adminOverrideRoundStartDate, isNull);

    // Shorten NRL cutoff before lateGame so it moves out of Round 2, without becoming unassigned.
    expect(
      editor.updateField(CompField.nrlRegularCompEndDate, '2026-09-01'),
      isNull,
    );
    expect(editor.draftRounds[1].nrlGameCount, 1);
    expect(editor.unassignedGames, isEmpty);

    // Extend NRL cutoff past lateGame again so it returns to Round 2.
    expect(
      editor.updateField(CompField.nrlRegularCompEndDate, '2026-09-10'),
      isNull,
    );
    expect(editor.draftRounds[1].nrlGameCount, 2);
  });

  test('incoming comps snapshot does not overwrite draft round start overrides and persists only changed round', () async {
    final repo = _FakeDauCompsRepository();
    addTearDown(repo.events.close);
    when(() => gamesViewModel.getGamesForRound(any()))
        .thenAnswer((_) async => []);

    DatabaseEvent snapshotEvent({
      String? lastFixtureUpdate,
      String round2Override = '2026-03-09T00:00:00Z',
    }) {
      final snapshot = _MockDataSnapshot();
      when(() => snapshot.exists).thenReturn(true);
      when(() => snapshot.value).thenReturn(<String, Object?>{
        'comp-1': <String, Object?>{
          p.compNameKey: 'Comp 1',
          p.aflFixtureJsonURLKey: 'https://example.com/afl',
          p.nrlFixtureJsonURLKey: 'https://example.com/nrl',
          p.lastFixtureUTCKey: ?lastFixtureUpdate,
          p.combinedRoundsPath: [
            <String, Object?>{
              p.roundStartDateKey: '2026-03-05T08:00:00Z',
              p.roundEndDateKey: '2026-03-08T08:00:00Z',
            },
            <String, Object?>{
              p.roundStartDateKey: '2026-03-12T08:00:00Z',
              p.roundEndDateKey: '2026-03-15T08:00:00Z',
              p.adminOverrideRoundStartDateKey: round2Override,
            },
          ],
        },
      });
      final event = _MockDatabaseEvent();
      when(() => snapshot.key).thenReturn(p.daucompsPath);
      when(() => event.snapshot).thenReturn(snapshot);
      return event;
    }

    final realAdminVm = DAUCompsViewModel(
      'comp-1',
      true,
      repo: repo,
      selectionInit: _FakeAdminSelectionInitCoordinator(gamesViewModel),
    );
    final actions = _realActions(
      repo,
      download: (_) async => 'Fixtures downloaded',
    );
    addTearDown(realAdminVm.dispose);

    repo.events.add(snapshotEvent());
    await realAdminVm.initialDAUCompLoadComplete;
    await realAdminVm.otherViewModelsLoadComplete;

    final liveComp = realAdminVm.selectedDAUComp;
    if (liveComp == null) {
      fail('Expected comp to load');
    }

    final editor = AdminCompEditor(
      comp: liveComp,
      configViewModel: configViewModel,
      isSavedActive: () => false,
      adminViewModel: realAdminVm,
      actions: actions,
    );
    addTearDown(editor.dispose);

    expect(editor.setRoundStart(1, DateTime.utc(2026, 3, 4)), isNull);
    expect(
      editor.draftRounds.first.getRoundStartDate(),
      DateTime.utc(2026, 3, 4),
    );
    expect(editor.unsaved, isTrue);

    repo.events.add(
      snapshotEvent(
        lastFixtureUpdate: '2026-03-06T00:00:00Z',
        round2Override: '2026-03-10T00:00:00Z',
      ),
    );
    await Future<void>.delayed(.zero);
    await Future<void>.delayed(.zero);

    expect(
      editor.draftRounds.first.getRoundStartDate(),
      DateTime.utc(2026, 3, 4),
    );
    expect(
      editor.draftRounds[1].getRoundStartDate(),
      DateTime.utc(2026, 3, 10),
    );
    expect(editor.unsaved, isTrue);
    expect(liveComp.daurounds.first.adminOverrideRoundStartDate, isNull);

    final outcome = await editor.save();
    expect(outcome.status, CompSaveStatus.saved);
    expect(repo.capturedUpdates, {
      '${p.daucompsPath}/comp-1/${p.combinedRoundsPath}/0/${p.adminOverrideRoundStartDateKey}':
          DateTime.utc(2026, 3, 4).toIso8601String(),
    });
  });

  group('save and pre-save validation', () {
    late CompAdminActions realActions;

    DAUCompsViewModel realSaverVm({
      required _FakeDauCompsRepository repo,
      Future<bool> Function(Uri url)? remoteUrlChecker,
      Future<String> Function(String? compDbKey)? networkDownloader,
    }) {
      realActions = _realActions(
        repo,
        urlChecker: remoteUrlChecker,
        download: networkDownloader,
      );
      final vm = DAUCompsViewModel(null, true, skipInit: true, repo: repo);
      vm.gamesViewModel = gamesViewModel;
      vm.completeInitialDAUCompLoadForTest();
      return vm;
    }

    test('re-validates round start and cutoff edits against fresh games before saving', () async {
      final repo = _FakeDauCompsRepository();
      var downloadCalled = false;
      final vm = realSaverVm(
        repo: repo,
        networkDownloader: (_) async {
          downloadCalled = true;
          return 'should not run';
        },
      );
      addTearDown(vm.dispose);

      final round1 = _round(1, DateTime.utc(2026, 3, 1, 17));
      final round2 = _round(2, DateTime.utc(2026, 3, 8, 17));
      final comp = _comp(
        rounds: [round1, round2],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      final unscored = _nrlGame('nrl-01-002', DateTime.utc(2026, 3, 2, 20));
      loadedGames = [unscored];

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);
      await Future<void>.delayed(.zero);

      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 2)), isNull);

      // Before clicking Save, live fixture scoring arrives in GamesViewModel.
      loadedGames = [
        _nrlGame('nrl-01-002', DateTime.utc(2026, 3, 2, 20), scored: true),
      ];

      final startOutcome = await editor.save();
      expect(startOutcome.status, CompSaveStatus.failed);
      expect(startOutcome.message, contains('scored game nrl-01-002'));
      expect(repo.capturedUpdates, isNull);
      expect(downloadCalled, isFalse);

      // Use a fresh editor where the game is unscored during editing, then scored before save().
      loadedGames = [unscored];
      final editor2 = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor2.dispose);
      await Future<void>.delayed(.zero);

      expect(
        editor2.updateField(CompField.nrlRegularCompEndDate, '2026-02-28'),
        isNull,
      );
      loadedGames = [
        _nrlGame('nrl-01-002', DateTime.utc(2026, 3, 2, 20), scored: true),
      ];
      final cutoffOutcome = await editor2.save();
      expect(cutoffOutcome.status, CompSaveStatus.failed);
      expect(cutoffOutcome.message, contains('scored game nrl-01-002'));
      expect(repo.capturedUpdates, isNull);
      expect(downloadCalled, isFalse);
    });

    test('rejects cutoff before a scored unassigned game or round-held game before saving', () async {
      final repo = _FakeDauCompsRepository();
      final vm = realSaverVm(repo: repo);
      addTearDown(vm.dispose);

      final round1 = _round(1, DateTime.utc(2026, 3, 1, 9));
      final comp = _comp(rounds: [round1], nrlEnd: DateTime.utc(2026, 8, 31));
      currentComp = comp;

      // 1) Scored game only present in unassignedGames.
      final scoredUnassigned = _nrlGame(
        'nrl-01-009',
        DateTime.utc(2026, 3, 5, 9),
        scored: true,
      );
      vm.unassignedGames = [scoredUnassigned];
      loadedGames = const [];

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);
      await Future<void>.delayed(.zero);

      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, '2026-03-01'),
        'NRL cutoff cannot be earlier than scored game nrl-01-009.',
      );

      // 2) Same game unscored in unassignedGames, scored on round: round wins.
      vm.unassignedGames = [
        _nrlGame('nrl-01-009', DateTime.utc(2026, 3, 5, 9)),
      ];
      round1.games = [scoredUnassigned];
      final editor2 = AdminCompEditor(
        comp: _comp(rounds: [round1], nrlEnd: DateTime.utc(2026, 8, 31)),
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor2.dispose);
      await Future<void>.delayed(.zero);

      expect(
        editor2.updateField(CompField.nrlRegularCompEndDate, '2026-03-01'),
        'NRL cutoff cannot be earlier than scored game nrl-01-009.',
      );
      expect(repo.capturedUpdates, isNull);
    });

    test('scored finals game after cutoff succeeds on rename without download and on moving cutoff later', () async {
      final repo = _FakeDauCompsRepository();
      var downloadCalls = 0;
      final vm = realSaverVm(
        repo: repo,
        networkDownloader: (_) async {
          downloadCalls++;
          return 'Download complete';
        },
      );
      addTearDown(vm.dispose);

      final finalsGame = _nrlGame(
        'nrl-27-001',
        DateTime.utc(2026, 9, 5, 10),
        roundNumber: 27,
        scored: true,
      );
      loadedGames = [finalsGame];
      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1, 17))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);
      await Future<void>.delayed(.zero);

      editor.updateField(CompField.name, 'Renamed 2026 Comp');
      final renameOutcome = await editor.save();
      expect(renameOutcome.status, CompSaveStatus.saved);
      expect(downloadCalls, 0);
      expect(editor.unsaved, isFalse);

      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, '2026-09-15'),
        isNull,
      );
      final moveOutcome = await editor.save();
      expect(moveOutcome.status, CompSaveStatus.saved);
      expect(downloadCalls, 1);
    });

    test('validates two edited round starts against each other in round order and rejects unparseable cutoff before URL check', () async {
      final repo = _FakeDauCompsRepository();
      var urlChecks = 0;
      final vm = realSaverVm(
        repo: repo,
        remoteUrlChecker: (_) async {
          urlChecks++;
          return true;
        },
      );
      addTearDown(vm.dispose);

      final comp = _comp(
        rounds: [
          _round(1, DateTime.utc(2026, 3, 1)),
          _round(2, DateTime.utc(2026, 3, 8)),
          _round(3, DateTime.utc(2026, 3, 15)),
        ],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      // Out-of-order round-3 candidate validated directly regardless of insertion order.
      final outOfOrder = editor.draft.copyWith(
        roundStartOverrides: {
          3: DateTime.utc(2026, 3, 10),
          2: DateTime.utc(2026, 3, 12),
          1: null,
        },
      );
      expect(
        editor.validate(outOfOrder, const []),
        'Round 3 start must be after Round 2 start.',
      );

      // Unparseable cutoff stored while editing is rejected before URL check at save().
      editor.updateField(
        CompField.aflFixtureJsonURL,
        'https://example.com/updated-afl',
      );
      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, 'next week'),
        isNull,
      );
      final badDateOutcome = await editor.save();
      expect(badDateOutcome.status, CompSaveStatus.failed);
      expect(badDateOutcome.message, 'Invalid date format');
      expect(urlChecks, 0);
      expect(repo.capturedUpdates, isNull);
    });

    test('executes save steps in order: validate, URL check, save, make active, download', () async {
      final events = <String>[];
      final repo = _FakeDauCompsRepository(onUpdate: (_) => events.add('save'));
      final vm = realSaverVm(
        repo: repo,
        remoteUrlChecker: (url) async {
          events.add('urlCheck:${url.path}');
          return true;
        },
        networkDownloader: (_) async {
          events.add('download');
          return 'Fixtures loaded';
        },
      );
      addTearDown(vm.dispose);

      when(() => configViewModel.setConfigCurrentDAUComp('new-comp'))
          .thenAnswer((_) async => events.add('makeActive'));

      final editor = AdminCompEditor(
        comp: null,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      editor
        ..updateField(CompField.name, '2027 Comp')
        ..updateField(CompField.aflFixtureJsonURL, 'https://example.com/afl')
        ..updateField(CompField.nrlFixtureJsonURL, 'https://example.com/nrl')
        ..setActive(true);

      final outcome = await editor.save();

      expect(outcome.status, CompSaveStatus.saved);
      expect(outcome.newComp?.dbkey, 'new-comp');
      expect(events, [
        'urlCheck:/afl',
        'urlCheck:/nrl',
        'save',
        'makeActive',
        'download',
      ]);
      expect(editor.unsaved, isFalse);
      expect(editor.canSave, isFalse);
      expect(editor.canPop, isTrue);
    });

    test('existing active comp does not re-set config and legacy timed override skips download', () async {
      var downloadCalls = 0;
      final repo = _FakeDauCompsRepository();
      final vm = realSaverVm(
        repo: repo,
        networkDownloader: (_) async {
          downloadCalls++;
          return 'unexpected';
        },
      );
      addTearDown(vm.dispose);

      final timedOverrideRound = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.utc(2026, 3, 1, 17),
        lastGameKickOffUTC: DateTime.utc(2026, 3, 1, 23),
        adminOverrideRoundStartDate: DateTime.utc(2026, 3, 1, 5),
      );
      final comp = _comp(
        rounds: [timedOverrideRound],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => true,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      editor.setRoundStart(1, DateTime.utc(2026, 3, 1));
      expect(editor.unsaved, isFalse);

      editor.updateField(CompField.name, 'Renamed Active');
      final outcome = await editor.save();

      expect(outcome.status, CompSaveStatus.saved);
      expect(downloadCalls, 0);
      verifyNever(() => configViewModel.setConfigCurrentDAUComp(any()));
    });

    test('handles inactive URL, post-save download failure, and unexpected exception cleanly', () async {
      final repo = _FakeDauCompsRepository();
      var allowUrls = false;
      var failDownload = false;
      final vm = realSaverVm(
        repo: repo,
        remoteUrlChecker: (_) async => allowUrls,
        networkDownloader: (_) async {
          if (failDownload) {
            throw StateError('network timeout');
          }
          return 'Downloaded';
        },
      );
      addTearDown(vm.dispose);

      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1, 17))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      editor.updateField(
        CompField.aflFixtureJsonURL,
        'https://example.com/moved-afl',
      );
      final badUrlOutcome = await editor.save();
      expect(badUrlOutcome.status, CompSaveStatus.failed);
      expect(badUrlOutcome.message, "One or both of the URL's are not active");
      expect(editor.unsaved, isTrue);
      expect(editor.canSave, isTrue);

      allowUrls = true;
      failDownload = true;
      editor
        ..updateField(CompField.nrlRegularCompEndDate, '2026-09-05')
        ..setActive(true);
      final dlFailOutcome = await editor.save();
      expect(dlFailOutcome.status, CompSaveStatus.failed);
      expect(
        dlFailOutcome.message,
        startsWith('DAUComp record saved, but fixture download failed:'),
      );
      // Persisted active switch cannot now be switched off, nor re-sent on retry.
      verify(() => configViewModel.setConfigCurrentDAUComp('comp-1')).called(1);
      expect(
        editor.setActive(false),
        'You cannot turn off the active comp. Instead, edit another comp to be active.',
      );
      expect(editor.unsaved, isTrue);

      // Unexpected exception on mocked adminViewModel maps to unexpectedError & clears busy.
      when(
        () => compAdminActions.save(
          baseline: any(named: 'baseline'),
          draft: any(named: 'draft'),
          existingComp: any(named: 'existingComp'),
          baseRounds: any(named: 'baseRounds'),
          onCompSaved: any(named: 'onCompSaved'),
          forceDownload: any(named: 'forceDownload'),
        ),
      ).thenThrow(Exception('boom'));
      final throwingEditor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(throwingEditor.dispose);
      throwingEditor.updateField(CompField.name, 'Trigger Throw');

      final errorOutcome = await throwingEditor.save();
      expect(errorOutcome.status, CompSaveStatus.unexpectedError);
      expect(throwingEditor.busy, isFalse);
      expect(throwingEditor.unsaved, isTrue);
    });

    test(
      'concurrent edit to another round is not overwritten by renaming comp',
      () async {
        final repo = _FakeDauCompsRepository();
        var downloadCalls = 0;
        final vm = realSaverVm(
          repo: repo,
          networkDownloader: (_) async {
            downloadCalls++;
            return 'Download complete';
          },
        );
        addTearDown(vm.dispose);

        final comp = _comp(
          rounds: [
            _round(1, DateTime.utc(2026, 3, 1)),
            DAURound(
              dAUroundNumber: 2,
              firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
              lastGameKickOffUTC: DateTime.utc(2026, 3, 9),
              adminOverrideRoundStartDate: DateTime.utc(2026, 3, 6),
            ),
          ],
          nrlEnd: DateTime.utc(2026, 8, 31),
        );
        currentComp = comp;

        final editor = AdminCompEditor(
          comp: comp,
          configViewModel: configViewModel,
          isSavedActive: () => false,
          adminViewModel: vm,
          actions: realActions,
        );
        addTearDown(editor.dispose);

        // Admin B moves Round 2 in DB while Admin A only renames the comp.
        comp.daurounds[1].adminOverrideRoundStartDate = DateTime.utc(
          2026,
          3,
          7,
        );
        editor.updateField(CompField.name, 'Admin A Rename');

        final outcome = await editor.save();
        expect(outcome.status, CompSaveStatus.saved);
        expect(downloadCalls, 0);
        expect(repo.capturedUpdates, {
          '${p.daucompsPath}/comp-1/${p.compNameKey}': 'Admin A Rename',
        });
      },
    );

    test('retrying save after failed new-comp download finishes without creating a duplicate comp', () async {
      final repo = _FakeDauCompsRepository();
      var failDownload = true;
      final vm = realSaverVm(
        repo: repo,
        networkDownloader: (_) async {
          if (failDownload) {
            throw StateError('network timeout');
          }
          return 'Fixtures loaded';
        },
      );
      addTearDown(vm.dispose);

      final editor = AdminCompEditor(
        comp: null,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      editor
        ..updateField(CompField.name, '2027 Comp')
        ..updateField(CompField.aflFixtureJsonURL, 'https://example.com/afl')
        ..updateField(CompField.nrlFixtureJsonURL, 'https://example.com/nrl');

      final firstOutcome = await editor.save();
      expect(firstOutcome.status, CompSaveStatus.failed);
      expect(firstOutcome.recordSaved, isTrue);
      expect(firstOutcome.newComp?.dbkey, 'new-comp');
      expect(repo.newCompKeyCalls, 1);
      expect(editor.unsaved, isTrue);
      expect(editor.canSave, isTrue);

      repo.capturedUpdates = null;
      failDownload = false;
      final retryOutcome = await editor.save();
      expect(retryOutcome.status, CompSaveStatus.saved);
      expect(repo.newCompKeyCalls, 1);
      expect(repo.capturedUpdates, isNull);
      expect(editor.unsaved, isFalse);
      expect(editor.canPop, isTrue);
    });

    test('fixture-date save fails when games are unavailable or fail to load, while rename still succeeds', () async {
      final repo = _FakeDauCompsRepository();
      final vm = realSaverVm(repo: repo);
      addTearDown(vm.dispose);

      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      vm.gamesViewModel = null;
      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, '2026-09-05'),
        isNull,
      );
      final missingVmOutcome = await editor.save();
      expect(missingVmOutcome.status, CompSaveStatus.failed);
      expect(
        missingVmOutcome.message,
        'Games are still loading. Please try saving again.',
      );
      expect(repo.capturedUpdates, isNull);

      vm.gamesViewModel = gamesViewModel;
      when(() => gamesViewModel.getGames())
          .thenAnswer((_) async => throw StateError('rtdb read failed'));
      final throwGamesOutcome = await editor.save();
      expect(throwGamesOutcome.status, CompSaveStatus.failed);
      expect(
        throwGamesOutcome.message,
        'Could not load games to validate date changes. Please try again.',
      );
      expect(repo.capturedUpdates, isNull);

      // Pure rename does not require a games read even if gamesViewModel is null.
      vm.gamesViewModel = null;
      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, '2026-08-31'),
        isNull,
      );
      editor.updateField(CompField.name, 'Renamed Without Games');
      final renameOutcome = await editor.save();
      expect(renameOutcome.status, CompSaveStatus.saved);
    });

    test('valid forward multi-round move succeeds while moved scored game is rejected', () async {
      final repo = _FakeDauCompsRepository();
      final vm = realSaverVm(repo: repo);
      addTearDown(vm.dispose);

      final comp = _comp(
        rounds: [
          _round(1, DateTime.utc(2026, 3, 1)),
          _round(2, DateTime.utc(2026, 3, 8)),
          _round(3, DateTime.utc(2026, 3, 15)),
        ],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      expect(editor.setRoundStart(3, DateTime.utc(2026, 3, 22)), isNull);
      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 16)), isNull);

      final scoredRound2Game = _nrlGame(
        'nrl-02-001',
        DateTime.utc(2026, 3, 10),
        roundNumber: 2,
        scored: true,
      );
      expect(
        editor.validate(editor.draft, [scoredRound2Game]),
        'Cannot move scored game nrl-02-001 from Round 2 to Round 1.',
      );

      final outcome = await editor.save();
      expect(outcome.status, CompSaveStatus.saved);
    });

    test('structural snapshot removing an edited round preserves unsaved and blocks save', () async {
      final repo = _FakeDauCompsRepository();
      final vm = realSaverVm(repo: repo);
      addTearDown(vm.dispose);

      final comp = _comp(
        rounds: [
          _round(1, DateTime.utc(2026, 3, 1)),
          _round(2, DateTime.utc(2026, 3, 8)),
        ],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 7)), isNull);
      // Simulate snapshot removing Round 2.
      comp.daurounds = [comp.daurounds.first];
      expect(editor.unsaved, isTrue);
      expect(editor.canPop, isFalse);

      final outcome = await editor.save();
      expect(outcome.status, CompSaveStatus.failed);
      expect(outcome.message, 'Round 2 was not found.');
      expect(repo.capturedUpdates, isNull);
    });

    test('enforces single-flight save, snapshots draft across save await, and isolates incomplete cutoff text', () async {
      final comp = _comp(
        rounds: [
          _round(1, DateTime.utc(2026, 3, 1)),
          _round(2, DateTime.utc(2026, 3, 10)),
        ],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;
      final saveCompleter = Completer<CompSaveOutcome>();
      when(
        () => compAdminActions.save(
          baseline: any(named: 'baseline'),
          draft: any(named: 'draft'),
          existingComp: any(named: 'existingComp'),
          baseRounds: any(named: 'baseRounds'),
          onCompSaved: any(named: 'onCompSaved'),
          forceDownload: any(named: 'forceDownload'),
        ),
      ).thenAnswer((_) => saveCompleter.future);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);

      // Incomplete text in NRL cutoff does not block valid AFL cutoff or round start edits.
      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, '2026-08-'),
        isNull,
      );
      expect(
        editor.updateField(CompField.aflRegularCompEndDate, '2026-09-05'),
        isNull,
      );
      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 9)), isNull);
      // Saving with incomplete cutoff still fails with Invalid date format.
      final invalidSave = await editor.save();
      expect(invalidSave.status, CompSaveStatus.failed);
      expect(invalidSave.message, 'Invalid date format');

      // Restore valid NRL cutoff and edit during an in-flight save.
      expect(
        editor.updateField(CompField.nrlRegularCompEndDate, '2026-08-31'),
        isNull,
      );
      editor.updateField(CompField.name, 'Saved Snapshot');

      final inFlightSave = editor.save();
      expect(editor.busy, isTrue);

      final overlapping = await editor.save();
      expect(overlapping.status, CompSaveStatus.failed);
      expect(overlapping.message, 'Another operation is already in progress.');

      // Intervening edit during save must not be marked saved when save finishes.
      editor.updateField(CompField.name, 'Edited While Saving');
      saveCompleter.complete(const CompSaveOutcome.saved('Saved'));
      await inFlightSave;

      expect(editor.baseline.name, 'Saved Snapshot');
      expect(editor.draft.name, 'Edited While Saving');
      expect(editor.unsaved, isTrue);
    });

    test('a comps snapshot arriving mid-save syncs into baseline and draft after the save', () async {
      VoidCallback? notifyEditor;
      when(() => adminViewModel.addListener(any())).thenAnswer((invocation) {
        notifyEditor = invocation.positionalArguments.first as VoidCallback;
      });
      currentComp = _comp(
        rounds: [
          _round(1, DateTime.utc(2026, 3, 1)),
          _round(2, DateTime.utc(2026, 3, 10)),
        ],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      final saveCompleter = Completer<CompSaveOutcome>();
      when(
        () => compAdminActions.save(
          baseline: any(named: 'baseline'),
          draft: any(named: 'draft'),
          existingComp: any(named: 'existingComp'),
          baseRounds: any(named: 'baseRounds'),
          onCompSaved: any(named: 'onCompSaved'),
          forceDownload: any(named: 'forceDownload'),
        ),
      ).thenAnswer((_) => saveCompleter.future);

      final editor = AdminCompEditor(
        comp: currentComp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);
      editor.updateField(CompField.name, 'Renamed');
      final inFlightSave = editor.save();

      // Another admin overrides round 2's start while the save is in flight.
      final remoteRound2 = _round(2, DateTime.utc(2026, 3, 10))
        ..adminOverrideRoundStartDate = DateTime.utc(2026, 3, 8);
      currentComp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1)), remoteRound2],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      notifyEditor?.call();
      expect(editor.baseline.roundStartOverrides[2], isNull);

      saveCompleter.complete(const CompSaveOutcome.saved('Saved'));
      await inFlightSave;

      expect(editor.baseline.name, 'Renamed');
      expect(editor.baseline.roundStartOverrides[2], DateTime.utc(2026, 3, 8));
      expect(editor.draft.roundStartOverrides[2], DateTime.utc(2026, 3, 8));
      expect(editor.unsaved, isFalse);
    });

    test('observes external active-comp changes dynamically via isSavedActive provider', () {
      var activeInConfig = false;
      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);

      // Initially inactive: turning off succeeds.
      expect(editor.setActive(false), isNull);

      // Externally activated in DB: switching off is now refused.
      activeInConfig = true;
      expect(
        editor.setActive(false),
        'You cannot turn off the active comp. Instead, edit another comp to be active.',
      );

      // Externally deactivated: switching off is allowed again.
      activeInConfig = false;
      expect(editor.setActive(false), isNull);
    });

    test('blocks fixture-date save when real GamesViewModel snapshot load fails with empty cache', () async {
      final repo = _FakeDauCompsRepository();
      final vm = realSaverVm(repo: repo);
      addTearDown(vm.dispose);

      final comp = _comp(
        rounds: [
          _round(1, DateTime.utc(2026, 3, 1)),
          _round(2, DateTime.utc(2026, 3, 8)),
        ],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      final rootDb = _MockDatabaseReference();
      final gamesRef = _MockDatabaseReference();
      final gamesController = StreamController<DatabaseEvent>.broadcast();
      addTearDown(gamesController.close);
      final teamsVm = _MockTeamsViewModel();
      when(() => teamsVm.initialLoadComplete).thenAnswer((_) async {});
      when(() => teamsVm.findTeam('nrl-Home')).thenReturn(null);
      when(
        () => teamsVm.findTeam('nrl-Away'),
      ).thenReturn(Team(dbkey: 'nrl-Away', name: 'Away', league: League.nrl));
      when(() => rootDb.child('${p.gamesPathRoot}/comp-1'))
          .thenReturn(gamesRef);
      when(() => gamesRef.onValue).thenAnswer((_) => gamesController.stream);

      final realGamesVm = GamesViewModel(
        comp,
        vm,
        teamsViewModel: teamsVm,
        database: rootDb,
        signedIn: () => Stream.value(true),
      );
      vm.gamesViewModel = realGamesVm;

      await Future<void>.delayed(.zero);
      await Future<void>.delayed(.zero);
      await Future<void>.delayed(.zero);

      DatabaseEvent gamesSnapshotEvent() {
        final snapshot = _MockDataSnapshot();
        when(() => snapshot.exists).thenReturn(true);
        when(() => snapshot.value).thenReturn(<String, Object?>{
          'nrl-01-001': <String, Object?>{
            'AwayTeam': 'Away',
            'AwayTeamScore': 8,
            'DateUtc': '2026-03-02 10:00:00Z',
            'HomeTeam': 'Home',
            'HomeTeamScore': 14,
            'Location': 'Stadium',
            'MatchNumber': 1,
            'RoundNumber': 1,
          },
        });
        final event = _MockDatabaseEvent();
        when(() => event.snapshot).thenReturn(snapshot);
        return event;
      }

      gamesController.add(gamesSnapshotEvent());
      await realGamesVm.initialLoadComplete;
      await Future<void>.delayed(.zero);

      expect(realGamesVm.lastLoadError, isNotNull);
      expect(await realGamesVm.getGames(), isEmpty);

      var activeInConfig = false;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async => activeInConfig = true);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(editor.dispose);

      // Moving Round 2 earlier than the unloaded scored game must fail safely.
      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 2)), isNull);
      final failedGamesOutcome = await editor.save();
      expect(failedGamesOutcome.status, CompSaveStatus.failed);
      expect(
        failedGamesOutcome.message,
        'Could not load games to validate date changes. Please try again.',
      );
      expect(repo.capturedUpdates, isNull);

      // Once a valid snapshot arrives, lastLoadError clears and scored-game validation catches it.
      when(
        () => teamsVm.findTeam('nrl-Home'),
      ).thenReturn(Team(dbkey: 'nrl-Home', name: 'Home', league: League.nrl));
      gamesController.add(gamesSnapshotEvent());
      await Future<void>.delayed(.zero);
      await Future<void>.delayed(.zero);
      expect(realGamesVm.lastLoadError, isNull);

      final scoredMoveOutcome = await editor.save();
      expect(scoredMoveOutcome.status, CompSaveStatus.failed);
      expect(
        scoredMoveOutcome.message,
        'Cannot move scored game nrl-01-001 from Round 1 to Round 2.',
      );
      expect(repo.capturedUpdates, isNull);

      // Valid round start edit now saves cleanly.
      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 7)), isNull);
      final savedOutcome = await editor.save();
      expect(savedOutcome.status, CompSaveStatus.saved);
    });

    test('tracks explicit activation intent across external changes and retry failures', () async {
      final repo = _FakeDauCompsRepository();
      var failDownload = false;
      final vm = realSaverVm(
        repo: repo,
        networkDownloader: (_) async {
          if (failDownload) {
            throw StateError('download failed');
          }
          return 'Download complete';
        },
      );
      addTearDown(vm.dispose);

      // 1) Active comp A externally deactivated while editing -> rename does not reactivate A.
      var activeInConfig = true;
      final compA = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = compA;
      final activeEditor = AdminCompEditor(
        comp: compA,
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(activeEditor.dispose);

      activeInConfig = false;
      activeEditor.updateField(CompField.name, 'Comp A Rename');
      final renameOutcome = await activeEditor.save();
      expect(renameOutcome.status, CompSaveStatus.saved);
      verifyNever(() => configViewModel.setConfigCurrentDAUComp(any()));

      // 2) Activation failure keeps recordSaved + unsaved until retried or toggled off.
      var failActivation = true;
      when(() => configViewModel.setConfigCurrentDAUComp('comp-1'))
          .thenAnswer((_) async {
            if (failActivation) {
              throw StateError('activation write failed');
            }
          });
      final inactiveComp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = inactiveComp;

      final cancelEditor = AdminCompEditor(
        comp: inactiveComp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(cancelEditor.dispose);
      expect(cancelEditor.setActive(true), isNull);
      final cancelFirstOutcome = await cancelEditor.save();
      expect(cancelFirstOutcome.status, CompSaveStatus.failed);
      expect(cancelFirstOutcome.recordSaved, isTrue);
      expect(cancelEditor.unsaved, isTrue);
      expect(cancelEditor.canSave, isTrue);
      expect(cancelEditor.setActive(false), isNull);
      expect(cancelEditor.unsaved, isFalse);
      expect(cancelEditor.canSave, isFalse);

      clearInteractions(configViewModel);
      repo.capturedUpdates = null;
      final retryEditor = AdminCompEditor(
        comp: inactiveComp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(retryEditor.dispose);
      expect(retryEditor.setActive(true), isNull);
      final failedActOutcome = await retryEditor.save();
      expect(failedActOutcome.status, CompSaveStatus.failed);
      expect(failedActOutcome.recordSaved, isTrue);
      expect(retryEditor.unsaved, isTrue);
      expect(retryEditor.canSave, isTrue);

      repo.capturedUpdates = null;
      failActivation = false;
      final retrySuccessOutcome = await retryEditor.save();
      expect(retrySuccessOutcome.status, CompSaveStatus.saved);
      expect(repo.capturedUpdates, isNull);
      expect(retryEditor.unsaved, isFalse);
      verify(() => configViewModel.setConfigCurrentDAUComp('comp-1')).called(2);

      // 3) Activation succeeds, download fails, external comp becomes active -> retry download only.
      clearInteractions(configViewModel);
      failDownload = true;
      activeInConfig = false;
      final downloadRetryEditor = AdminCompEditor(
        comp: _comp(
          rounds: [_round(1, DateTime.utc(2026, 3, 1))],
          nrlEnd: DateTime.utc(2026, 8, 31),
        ),
        configViewModel: configViewModel,
        isSavedActive: () => activeInConfig,
        adminViewModel: vm,
        actions: realActions,
      );
      addTearDown(downloadRetryEditor.dispose);

      expect(downloadRetryEditor.setActive(true), isNull);
      expect(
        downloadRetryEditor.updateField(
          CompField.nrlRegularCompEndDate,
          '2026-09-05',
        ),
        isNull,
      );
      final dlFailOutcome = await downloadRetryEditor.save();
      expect(dlFailOutcome.status, CompSaveStatus.failed);
      expect(dlFailOutcome.recordSaved, isTrue);
      verify(() => configViewModel.setConfigCurrentDAUComp('comp-1')).called(1);

      activeInConfig = false;
      failDownload = false;
      repo.capturedUpdates = null;
      final dlRetryOutcome = await downloadRetryEditor.save();
      expect(dlRetryOutcome.status, CompSaveStatus.saved);
      expect(downloadRetryEditor.unsaved, isFalse);
      expect(repo.capturedUpdates, isNull);
      verifyNoMoreInteractions(configViewModel);
    });

    test('restoring a round default kickoff after a concurrent remote override shows in preview and persists', () async {
      final repo = _FakeDauCompsRepository();
      addTearDown(repo.events.close);
      when(() => gamesViewModel.getGamesForRound(any()))
          .thenAnswer((_) async => []);
      var downloadCalls = 0;

      DatabaseEvent snapshotEvent({String? round2Override}) {
        final snapshot = _MockDataSnapshot();
        when(() => snapshot.exists).thenReturn(true);
        when(() => snapshot.value).thenReturn(<String, Object?>{
          'comp-1': <String, Object?>{
            p.compNameKey: 'Comp 1',
            p.aflFixtureJsonURLKey: 'https://example.com/afl',
            p.nrlFixtureJsonURLKey: 'https://example.com/nrl',
            p.nrlRegularCompEndDateUTCKey: '2026-08-31T00:00:00Z',
            p.combinedRoundsPath: [
              <String, Object?>{
                p.roundStartDateKey: '2026-03-01T00:00:00Z',
                p.roundEndDateKey: '2026-03-03T00:00:00Z',
              },
              <String, Object?>{
                p.roundStartDateKey: '2026-03-08T00:00:00Z',
                p.roundEndDateKey: '2026-03-10T00:00:00Z',
                p.adminOverrideRoundStartDateKey: ?round2Override,
              },
            ],
          },
        });
        final event = _MockDatabaseEvent();
        when(() => snapshot.key).thenReturn(p.daucompsPath);
        when(() => event.snapshot).thenReturn(snapshot);
        return event;
      }

      final realAdminVm = DAUCompsViewModel(
        'comp-1',
        true,
        repo: repo,
        selectionInit: _FakeAdminSelectionInitCoordinator(gamesViewModel),
      );
      final actions = _realActions(
        repo,
        download: (_) async {
          downloadCalls++;
          return 'Fixtures downloaded';
        },
      );
      addTearDown(realAdminVm.dispose);

      repo.events.add(snapshotEvent());
      await realAdminVm.initialDAUCompLoadComplete;
      await realAdminVm.otherViewModelsLoadComplete;

      final liveComp = realAdminVm.selectedDAUComp;
      if (liveComp == null) {
        fail('Expected comp to load');
      }

      final editor = AdminCompEditor(
        comp: liveComp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: realAdminVm,
        actions: actions,
      );
      addTearDown(editor.dispose);

      Future<void> drainAsync() async {
        for (var i = 0; i < 6; i++) {
          await Future<void>.delayed(.zero);
        }
      }

      // 1) Without a scored game on Mar 7, resetting default Mar 8 sticks and saves.
      loadedGames = const [];
      repo.events.add(snapshotEvent(round2Override: '2026-03-06T00:00:00Z'));
      await drainAsync();

      expect(
        editor.draftRounds[1].getRoundStartDate(),
        DateTime.utc(2026, 3, 6),
      );
      expect(editor.unsaved, isFalse);

      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 8)), isNull);
      expect(
        editor.draftRounds[1].getRoundStartDate(),
        DateTime.utc(2026, 3, 8),
      );
      expect(editor.unsaved, isTrue);
      expect(editor.canSave, isTrue);

      final outcome = await editor.save();
      expect(outcome.status, CompSaveStatus.saved);
      expect(downloadCalls, 1);
      expect(repo.capturedUpdates, {
        '${p.daucompsPath}/comp-1/${p.combinedRoundsPath}/1/${p.adminOverrideRoundStartDateKey}':
            DateTime.utc(2026, 3, 8).toIso8601String(),
      });

      // 2) With a scored game on Mar 7 under the remote Mar 6 override, moving back to Mar 8 is rejected.
      final scoredRepo = _FakeDauCompsRepository();
      addTearDown(scoredRepo.events.close);
      final scoredAdminVm = DAUCompsViewModel(
        'comp-1',
        true,
        repo: scoredRepo,
        selectionInit: _FakeAdminSelectionInitCoordinator(gamesViewModel),
      );
      addTearDown(scoredAdminVm.dispose);

      loadedGames = [
        _nrlGame(
          'nrl-02-001',
          DateTime.utc(2026, 3, 7, 10),
          roundNumber: 2,
          scored: true,
        ),
      ];
      scoredRepo.events.add(snapshotEvent());
      await scoredAdminVm.initialDAUCompLoadComplete;
      await scoredAdminVm.otherViewModelsLoadComplete;

      final scoredComp = scoredAdminVm.selectedDAUComp;
      if (scoredComp == null) {
        fail('Expected comp to load');
      }
      final scoredEditor = AdminCompEditor(
        comp: scoredComp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: scoredAdminVm,
        actions: _realActions(scoredRepo),
      );
      addTearDown(scoredEditor.dispose);

      scoredRepo.events.add(
        snapshotEvent(round2Override: '2026-03-06T00:00:00Z'),
      );
      await drainAsync();

      expect(
        scoredEditor.setRoundStart(2, DateTime.utc(2026, 3, 8)),
        'Cannot move scored game nrl-02-001 from Round 2 to Round 1.',
      );
      expect(
        scoredEditor.draftRounds[1].getRoundStartDate(),
        DateTime.utc(2026, 3, 6),
      );
    });

    test('validates padded midnight ends and sub-2h scored vs started unscored games', () async {
      // Round 1's only game kicks off at 22:30Z on 2 March, so its stored
      // end (kickoff + 3h) is 01:30Z on 3 March.
      final round1 = DAURound(
        dAUroundNumber: 1,
        firstGameKickOffUTC: DateTime.utc(2026, 3, 1),
        lastGameKickOffUTC: DateTime.utc(2026, 3, 3, 1, 30),
      );
      final round2 = DAURound(
        dAUroundNumber: 2,
        firstGameKickOffUTC: DateTime.utc(2026, 3, 8),
        lastGameKickOffUTC: DateTime.utc(2026, 3, 10),
      );
      final comp = _comp(
        rounds: [round1, round2],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;

      final scoredLate = _nrlGame(
        'nrl-01-001',
        DateTime.utc(2026, 3, 2, 22, 30),
        scored: true,
      );
      loadedGames = [scoredLate];
      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);
      await Future<void>.delayed(.zero);

      expect(
        editor.setRoundStart(2, DateTime.utc(2026, 3, 1)),
        'Round 2 start must be after Round 1 start.',
      );
      // Day after Round 1's last game, before its padded end -> allowed.
      expect(editor.setRoundStart(2, DateTime.utc(2026, 3, 3)), isNull);
      // Day of Round 1's scored game (even if scored <2h after kickoff) -> rejected.
      expect(
        editor.setRoundStart(2, DateTime.utc(2026, 3, 2)),
        'Cannot move scored game nrl-01-001 from Round 1 to Round 2.',
      );

      // Started unscored game at 10:00 allows moving Round 2 to 09:00.
      final startedUnscored = _nrlGame(
        'nrl-01-002',
        DateTime.utc(2026, 3, 2, 10),
      );
      final scoredEarlier = _nrlGame(
        'nrl-01-001',
        DateTime.utc(2026, 3, 1, 10),
        scored: true,
      );
      loadedGames = [scoredEarlier, startedUnscored];
      final unscoredEditor = AdminCompEditor(
        comp: _comp(
          rounds: [
            _round(1, DateTime.utc(2026, 3, 1)),
            _round(2, DateTime.utc(2026, 3, 8)),
          ],
          nrlEnd: DateTime.utc(2026, 8, 31),
        ),
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(unscoredEditor.dispose);
      await Future<void>.delayed(.zero);

      expect(
        unscoredEditor.setRoundStart(2, DateTime.utc(2026, 3, 2, 9)),
        isNull,
      );
    });
  });

  group('ready, busy, canPop, and runUpdates', () {
    test(
      'ready requires an existing comp and loaded games view model',
      () async {
        final newEditor = AdminCompEditor(
          comp: null,
          configViewModel: configViewModel,
          isSavedActive: () => false,
          adminViewModel: adminViewModel,
          actions: compAdminActions,
        );
        addTearDown(newEditor.dispose);
        expect(newEditor.ready, isFalse);

        final loaded = Completer<void>();
        GamesViewModel? vmGames;
        when(() => adminViewModel.gamesViewModel).thenAnswer((_) => vmGames);
        when(() => adminViewModel.otherViewModelsLoadComplete)
            .thenAnswer((_) => loaded.future);

        final comp = _comp(
          rounds: [_round(1, DateTime.utc(2026, 3, 1))],
          nrlEnd: DateTime.utc(2026, 8, 31),
        );
        currentComp = comp;
        final existingEditor = AdminCompEditor(
          comp: comp,
          configViewModel: configViewModel,
          isSavedActive: () => false,
          adminViewModel: adminViewModel,
          actions: compAdminActions,
        );
        addTearDown(existingEditor.dispose);
        expect(existingEditor.ready, isFalse);

        var notifications = 0;
        existingEditor.addListener(() => notifications++);
        vmGames = gamesViewModel;
        loaded.complete();
        await Future<void>.delayed(.zero);

        expect(existingEditor.ready, isTrue);
        expect(notifications, greaterThan(0));
      },
    );

    test('runUpdates throws StateError when editing a new comp', () async {
      final editor = AdminCompEditor(
        comp: null,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);

      await expectLater(
        () => editor.runUpdates(
          const AdminUpdateStepSelection(
            downloadFixtures: true,
            recalculateScoring: false,
          ),
        ),
        throwsStateError,
      );
    });

    test('runUpdates enforces ready and busy single-flight guards', () async {
      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;
      when(() => adminViewModel.gamesViewModel).thenReturn(null);
      final unloadedEditor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(unloadedEditor.dispose);

      await expectLater(
        () => unloadedEditor.runUpdates(
          const AdminUpdateStepSelection(
            downloadFixtures: false,
            recalculateScoring: true,
          ),
        ),
        throwsStateError,
      );

      when(() => adminViewModel.gamesViewModel).thenReturn(gamesViewModel);
      final inFlight = Completer<String>();
      when(() => compAdminActions.rescore(comp))
          .thenAnswer((_) => inFlight.future);
      final busyEditor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(busyEditor.dispose);

      final firstRun = busyEditor.runUpdates(
        const AdminUpdateStepSelection(
          downloadFixtures: false,
          recalculateScoring: true,
        ),
      );
      await expectLater(
        () => busyEditor.runUpdates(
          const AdminUpdateStepSelection(
            downloadFixtures: false,
            recalculateScoring: true,
          ),
        ),
        throwsStateError,
      );
      inFlight.complete('Rescored');
      await firstRun;
    });

    test('runUpdates runs fixtures only, toggles busy and canPop, and notifies status', () async {
      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;
      final downloadCompleter = Completer<String>();
      when(() => compAdminActions.downloadFixtures(comp))
          .thenAnswer((_) => downloadCompleter.future);

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);

      final statuses = <String>[];
      final future = editor.runUpdates(
        const AdminUpdateStepSelection(
          downloadFixtures: true,
          recalculateScoring: false,
        ),
        onStatus: statuses.add,
      );

      expect(editor.busy, isTrue);
      expect(editor.isRunningUpdates, isTrue);
      expect(editor.canPop, isFalse);
      expect(statuses, ['Downloading fixtures...']);

      downloadCompleter.complete('Fixtures downloaded');
      expect(await future, 'Fixtures downloaded');
      expect(editor.busy, isFalse);
      expect(editor.isRunningUpdates, isFalse);
      expect(editor.canPop, isTrue);
      verifyNever(() => compAdminActions.rescore(any()));
    });

    test('runUpdates skips rescore when download also selected, runs rescore when alone, and clears busy on error', () async {
      final comp = _comp(
        rounds: [_round(1, DateTime.utc(2026, 3, 1))],
        nrlEnd: DateTime.utc(2026, 8, 31),
      );
      currentComp = comp;
      when(() => compAdminActions.downloadFixtures(comp))
          .thenAnswer((_) async => 'Downloaded & scored');
      when(() => compAdminActions.rescore(comp))
          .thenAnswer((_) async => 'Rescored');

      final editor = AdminCompEditor(
        comp: comp,
        configViewModel: configViewModel,
        isSavedActive: () => false,
        adminViewModel: adminViewModel,
        actions: compAdminActions,
      );
      addTearDown(editor.dispose);

      final bothResult = await editor.runUpdates(
        const AdminUpdateStepSelection(
          downloadFixtures: true,
          recalculateScoring: true,
        ),
      );
      expect(bothResult, 'Downloaded & scored');
      verify(() => compAdminActions.downloadFixtures(comp)).called(1);
      verifyNever(() => compAdminActions.rescore(any()));

      final statuses = <String>[];
      final scoreResult = await editor.runUpdates(
        const AdminUpdateStepSelection(
          downloadFixtures: false,
          recalculateScoring: true,
        ),
        onStatus: statuses.add,
      );
      expect(scoreResult, 'Rescored');
      expect(statuses, ['Updating scores...']);
      verify(() => compAdminActions.rescore(comp)).called(1);

      when(() => compAdminActions.rescore(comp))
          .thenThrow(StateError('backend down'));
      await expectLater(
        () => editor.runUpdates(
          const AdminUpdateStepSelection(
            downloadFixtures: false,
            recalculateScoring: true,
          ),
        ),
        throwsStateError,
      );
      expect(editor.busy, isFalse);
      expect(editor.isRunningUpdates, isFalse);
    });
  });
}
