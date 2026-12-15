import 'dart:async';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/services/tip_submitter.dart';
import 'package:daufootytipping/services/unconfirmed_tips_service.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockTipsViewModel extends Mock implements TipsViewModel {}

class MockStatsViewModel extends Mock implements StatsViewModel {}

class FakeTip extends Fake implements Tip {}

class FakeGame extends Fake implements Game {}

const Duration _grace = Duration(seconds: 120);

Tipper _tipper(String key, {bool anonymous = false}) => Tipper(
  dbkey: key,
  compsPaidFor: const [],
  authuid: 'auth-$key',
  email: null,
  name: 'Tipper $key',
  tipperRole: TipperRole.tipper,
  isAnonymous: anonymous,
);

Game _game({required DateTime kickoff}) => Game(
  dbkey: 'nrl-01-001',
  league: League.nrl,
  homeTeam: Team(dbkey: 'nrl-home', name: 'Home', league: League.nrl),
  awayTeam: Team(dbkey: 'nrl-away', name: 'Away', league: League.nrl),
  location: 'Stadium',
  startTimeUTC: kickoff,
  fixtureRoundNumber: 1,
  fixtureMatchNumber: 1,
);

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(.zero);
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeTip());
    registerFallbackValue(FakeGame());
  });

  final DAUComp comp = DAUComp(
    dbkey: 'comp-2030',
    name: 'Comp',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: <DAURound>[],
  );
  final Tipper tipper = _tipper('tipper-1');
  final Tipper admin = _tipper('admin-1');

  late List<Map<String, Object?>> writes;
  late Future<void> Function() serverAnswer;
  late List<(String, Map<String, Object>)> analytics;
  late List<({Tip tip, Tipper? submittedBy})> auditLogs;
  late UnconfirmedTipsService unconfirmed;
  late TipSubmitter submitter;

  TipSubmitter build({
    Future<void> Function(String, Map<String, Object>)? logAnalytics,
  }) => TipSubmitter(
    writeTip: (Map<String, Object?> updates) {
      writes.add(updates);
      return serverAnswer();
    },
    logAnalyticsEvent:
        logAnalytics ??
        (String name, Map<String, Object> parameters) async {
          analytics.add((name, parameters));
        },
    writeAuditLog:
        ({
          required Tip tip,
          required DAUComp comp,
          required Tipper? submittedBy,
        }) async {
          auditLogs.add((tip: tip, submittedBy: submittedBy));
        },
    tippingIsOpen: (DateTime kickoff) =>
        DateTime.now().toUtc().isBefore(kickoff.add(_grace)),
    tippingDeadline: (DateTime kickoff) => kickoff.add(_grace),
    unconfirmedTips: unconfirmed,
    writeAcknowledgementLimit: const Duration(milliseconds: 50),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    writes = [];
    serverAnswer = () async {};
    analytics = [];
    auditLogs = [];
    unconfirmed = UnconfirmedTipsService();
    submitter = build();
  });

  /// A tap by [tipper], or in God Mode by [admin] for [tipper].
  TipSubmission submission({
    Game? game,
    GameResult choice = GameResult.b,
    Tip? currentTip,
    bool godMode = false,
    TipsViewModel? cache,
    StatsViewModel? stats,
  }) => TipSubmission(
    comp: comp,
    game:
        game ??
        _game(kickoff: DateTime.now().toUtc().add(const Duration(hours: 4))),
    tipper: tipper,
    submittedBy: godMode ? admin : tipper,
    choice: choice,
    currentTip: currentTip,
    godMode: godMode,
    tipCaches: [?cache],
    stats: stats,
  );

  Future<TipSubmissionResult> submit(
    TipSubmission submission, {
    bool confirm = true,
  }) => submitter.submit(submission, confirmGodMode: () async => confirm);

  Game startedSecondsAgo(int seconds) => _game(
    kickoff: DateTime.now().toUtc().subtract(Duration(seconds: seconds)),
  );

  group('the rules', () {
    test('an anonymous user may only look', () async {
      final Tipper guest = _tipper('guest', anonymous: true);
      final result = await submit(
        TipSubmission(
          comp: comp,
          game: startedSecondsAgo(-3600),
          tipper: guest,
          submittedBy: guest,
          choice: GameResult.b,
          currentTip: null,
          godMode: false,
        ),
      );

      expect(result, isA<TipReadOnly>());
      expect(writes, isEmpty);
    });

    test(
      'a new choice is accepted during grace but not after the deadline',
      () async {
        expect(
          await submit(submission(game: startedSecondsAgo(60))),
          isA<TipSubmitted>(),
        );
        expect(
          await submit(submission(game: startedSecondsAgo(121))),
          isA<TipTippingClosed>(),
        );
        expect(writes, hasLength(1));
      },
    );

    test('the choice already submitted is not sent again', () async {
      final Game game = startedSecondsAgo(0);
      final Tip existing = Tip(
        tipper: tipper,
        game: game,
        tip: GameResult.b,
        submittedTimeUTC: DateTime.now().toUtc(),
      );

      final result = await submit(submission(game: game, currentTip: existing));

      expect(result, isA<TipAlreadySubmitted>());
      expect((result as TipAlreadySubmitted).existing, same(existing));
      expect(writes, isEmpty);
    });

    test('a default tip can be submitted explicitly during grace', () async {
      final Game game = startedSecondsAgo(60);

      final result = await submit(
        submission(
          game: game,
          choice: GameResult.d,
          currentTip: Tip(
            tipper: tipper,
            game: game,
            tip: GameResult.d,
            submittedTimeUTC: DateTime.fromMillisecondsSinceEpoch(
              0,
              isUtc: true,
            ),
          ),
        ),
      );

      expect(result, isA<TipSubmitted>());
    });
  });

  group('in God Mode', () {
    test('declining the confirmation tips nothing', () async {
      final result = await submit(submission(godMode: true), confirm: false);

      expect(result, isA<TipCancelled>());
      expect(writes, isEmpty);
    });

    test('a confirmed tip skips the deadline and duplicate checks, and is '
        'credited to the administrator', () async {
      final Game game = startedSecondsAgo(3600);
      final MockTipsViewModel cache = MockTipsViewModel();
      final MockStatsViewModel stats = MockStatsViewModel();
      when(() => cache.waitForTipUpdate(any())).thenAnswer((_) async => true);

      final result = await submit(
        submission(
          game: game,
          godMode: true,
          currentTip: Tip(
            tipper: tipper,
            game: game,
            tip: GameResult.b,
            submittedTimeUTC: DateTime.now().toUtc(),
          ),
          cache: cache,
          stats: stats,
        ),
      );

      expect(result, isA<TipSubmitted>());
      expect(writes, hasLength(1));
      expect(analytics.single.$2['submittedBy'], admin.name);
      await _settle();
      expect(auditLogs.single.submittedBy, same(admin));
      expect(auditLogs.single.tip.tipper, same(tipper));
      verify(() => stats.getGamesStatsEntry(game, true)).called(1);
    });

    test(
      'the stats are not refreshed if the tip never reached the cache',
      () async {
        final MockTipsViewModel cache = MockTipsViewModel();
        final MockStatsViewModel stats = MockStatsViewModel();
        when(() => cache.waitForTipUpdate(any()))
            .thenAnswer((_) async => false);

        await submit(submission(godMode: true, cache: cache, stats: stats));

        verifyNever(() => stats.getGamesStatsEntry(any(), any()));
      },
    );
  });

  group('saving', () {
    test('writes the tip to its path, then waits for each cache', () async {
      final MockTipsViewModel cache = MockTipsViewModel();
      when(() => cache.waitForTipUpdate(any())).thenAnswer((_) async => true);

      final result = await submit(submission(cache: cache));

      expect(result, isA<TipSubmitted>());
      expect(
        writes.single.keys.single,
        '/AllTips/${comp.dbkey}/${tipper.dbkey}/nrl-01-001',
      );
      expect(writes.single.values.single, containsPair('r', GameResult.b.name));
      final Tip waitedFor =
          verify(() => cache.waitForTipUpdate(captureAny())).captured.single
              as Tip;
      expect(waitedFor.tip, GameResult.b);
      expect(analytics.single.$1, 'tip_submitted');
      await _settle();
      expect(auditLogs, hasLength(1));
      expect(await unconfirmed.pending(), isEmpty);
    });

    test('an accepted tip still counts if analytics fails', () async {
      submitter = build(
        logAnalytics: (_, _) async => throw StateError('analytics down'),
      );

      expect(await submit(submission()), isA<TipSubmitted>());
      await _settle();
      expect(auditLogs, hasLength(1));
    });

    test(
      'a refusal while the screen waits is reported, with no notice',
      () async {
        serverAnswer = () async => throw StateError('permission-denied');

        final result = await submit(submission());

        expect(result, isA<TipFailed>());
        expect((result as TipFailed).error, isA<StateError>());
        expect(analytics, isEmpty);
        await _settle();
        expect(unconfirmed.notices, isEmpty);
        expect(await unconfirmed.pending(), isEmpty);
      },
    );

    test(
      'a write that throws at once is reported, and frees the game',
      () async {
        submitter = TipSubmitter(
          writeTip: (_) => throw StateError('offline'),
          logAnalyticsEvent: (_, _) async {},
          writeAuditLog: ({
            required Tip tip,
            required DAUComp comp,
            required Tipper? submittedBy,
          }) async {},
          tippingIsOpen: (_) => true,
          tippingDeadline: (DateTime kickoff) => kickoff,
        );

        expect(await submit(submission()), isA<TipFailed>());
        expect(await submit(submission()), isA<TipFailed>());
      },
    );

    test('is shown on the card from the write until the answer', () async {
      final Completer<void> answer = Completer();
      serverAnswer = () => answer.future;
      final Game game = startedSecondsAgo(0);

      final Future<TipSubmissionResult> saving = submit(submission(game: game));
      await _settle();
      expect(submitter.isSaving(comp, tipper, game), isTrue);

      answer.complete();
      await saving;
      expect(submitter.isSaving(comp, tipper, game), isFalse);
    });

    test('a second tap on the same game while it saves is ignored', () async {
      final Completer<void> answer = Completer();
      serverAnswer = () => answer.future;

      final Future<TipSubmissionResult> first = submit(submission());
      final TipSubmissionResult second = await submit(
        submission(choice: GameResult.d),
      );

      expect(second, isA<TipAlreadySaving>());
      answer.complete();
      expect(await first, isA<TipSubmitted>());
      expect(writes, hasLength(1));
    });
  });

  group('a tip the server has not confirmed', () {
    late Completer<void> answer;

    setUp(() {
      answer = Completer();
      serverAnswer = () => answer.future;
    });

    test('is queued and remembered on the device, with its deadline', () async {
      final Game game = _game(
        kickoff: DateTime.now().toUtc().add(const Duration(hours: 4)),
      );

      expect(await submit(submission(game: game)), isA<TipQueued>());

      final pending = await unconfirmed.pending();
      expect(pending.single.gameKey, game.dbkey);
      expect(pending.single.choice, GameResult.b.name);
      expect(
        pending.single.deadlineUtcMs,
        game.startTimeUTC.add(_grace).millisecondsSinceEpoch,
      );
      expect(submitter.isSaving(comp, tipper, game), isFalse);
    });

    test('is remembered before the write reaches the database', () async {
      bool? rememberedWhenSent;
      serverAnswer = () async {
        rememberedWhenSent = (await unconfirmed.pending()).isNotEmpty;
        return answer.future;
      };

      await submit(submission());

      expect(rememberedWhenSent, isTrue);
    });

    test('keeps the audit log until the server confirms, then forgets it '
        'without a notice', () async {
      await submit(submission());
      expect(auditLogs, isEmpty);

      answer.complete();
      await _settle();

      expect(auditLogs, hasLength(1));
      expect(unconfirmed.notices, isEmpty);
      expect(await unconfirmed.pending(), isEmpty);
    });

    test('that is rejected later is reported to the user', () async {
      await submit(submission());

      answer.completeError(StateError('permission-denied'));
      await _settle();

      expect(unconfirmed.notices.single, contains('not counted'));
      expect(await unconfirmed.pending(), isEmpty);
    });

    test('can be changed while queued, and its late rejection says nothing '
        'about the newer tip', () async {
      final Completer<void> firstAnswer = answer;
      await submit(submission());

      final Completer<void> secondAnswer = Completer();
      serverAnswer = () => secondAnswer.future;
      expect(await submit(submission(choice: GameResult.d)), isA<TipQueued>());

      firstAnswer.completeError(StateError('permission-denied'));
      await _settle();

      expect(unconfirmed.notices, isEmpty);
      final pending = await unconfirmed.pending();
      expect(pending.single.choice, GameResult.d.name);
    });
  });
}
