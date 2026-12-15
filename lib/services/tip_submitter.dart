import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/services/unconfirmed_tips_service.dart';
import 'package:daufootytipping/services/write_acknowledgement.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/foundation.dart';

/// Writes database [updates] (path to value) as one update.
typedef TipWrite = Future<void> Function(Map<String, Object?> updates);

/// Logs an analytics event.
typedef TipAnalyticsLogger = Future<void> Function(
  String name,
  Map<String, Object> parameters,
);

/// Keeps the audit record of a [tip] that the server accepted, made by
/// [submittedBy] (the signed-in tipper, who differs from the tip's tipper in
/// God Mode).
typedef TipAuditLogWriter = Future<void> Function({
  required Tip tip,
  required DAUComp comp,
  required Tipper? submittedBy,
});

/// One tap on a tip button: who chose what, for which game, and what the card
/// showed at the time.
class TipSubmission {
  const TipSubmission({
    required this.comp,
    required this.game,
    required this.tipper,
    required this.submittedBy,
    required this.choice,
    required this.currentTip,
    required this.godMode,
    this.tipCaches = const [],
    this.stats,
  });

  /// The comp the tip is saved in.
  final DAUComp comp;

  /// The game tipped, as the card showed it.
  final Game game;

  /// The tipper the tip is for.
  final Tipper tipper;

  /// The tipper signed in, captured when the button was tapped.
  final Tipper? submittedBy;

  /// The result chosen.
  final GameResult choice;

  /// The tip the card showed, if any.
  final Tip? currentTip;

  /// Whether an administrator is tipping for someone else, which skips the
  /// deadline and duplicate checks once they confirm.
  final bool godMode;

  /// The tip caches to wait for, so stats work from the new tip.
  final List<TipsViewModel> tipCaches;

  /// The stats to refresh for the game after a God Mode tip.
  final StatsViewModel? stats;
}

/// How a submission ended.
sealed class TipSubmissionResult {
  const TipSubmissionResult();
}

/// The server accepted the tip.
final class TipSubmitted extends TipSubmissionResult {
  const TipSubmitted();
}

/// The server did not answer in time. The tip stays queued on the device, and
/// the user is told later if it is refused.
final class TipQueued extends TipSubmissionResult {
  const TipQueued();
}

/// The server refused the tip while the screen was still waiting.
final class TipFailed extends TipSubmissionResult {
  const TipFailed(this.error);

  /// What the server answered.
  final Object error;
}

/// An anonymous user may only look.
final class TipReadOnly extends TipSubmissionResult {
  const TipReadOnly();
}

/// The administrator declined the God Mode confirmation.
final class TipCancelled extends TipSubmissionResult {
  const TipCancelled();
}

/// The tipping deadline has passed.
final class TipTippingClosed extends TipSubmissionResult {
  const TipTippingClosed();
}

/// The tipper already submitted this choice ([existing]).
final class TipAlreadySubmitted extends TipSubmissionResult {
  const TipAlreadySubmitted(this.existing);
  final Tip existing;
}

/// A tip for the same game and tipper is still being saved.
final class TipAlreadySaving extends TipSubmissionResult {
  const TipAlreadySaving();
}

/// Applies the tipping rules to a tap on a tip button and saves the tip: the
/// database write, the record kept on the device until the server answers,
/// analytics, the audit log, and the caches and stats that follow it.
///
/// One instance lives as long as the app, so a save outlasts a change of comp
/// or tipper. Cards listen to it for [isSaving].
class TipSubmitter extends ChangeNotifier {
  TipSubmitter({
    required TipWrite writeTip,
    required TipAnalyticsLogger logAnalyticsEvent,
    required TipAuditLogWriter writeAuditLog,
    required bool Function(DateTime kickoff) tippingIsOpen,
    required DateTime Function(DateTime kickoff) tippingDeadline,
    UnconfirmedTipsService? unconfirmedTips,
    Duration writeAcknowledgementLimit = defaultWriteAcknowledgementLimit,
  }) : _writeTip = writeTip,
       _logAnalyticsEvent = logAnalyticsEvent,
       _writeAuditLog = writeAuditLog,
       _tippingIsOpen = tippingIsOpen,
       _tippingDeadline = tippingDeadline,
       _unconfirmedTips = unconfirmedTips,
       _writeAcknowledgementLimit = writeAcknowledgementLimit;

  final TipWrite _writeTip;
  final TipAnalyticsLogger _logAnalyticsEvent;
  final TipAuditLogWriter _writeAuditLog;
  final bool Function(DateTime kickoff) _tippingIsOpen;
  final DateTime Function(DateTime kickoff) _tippingDeadline;
  final UnconfirmedTipsService? _unconfirmedTips;
  final Duration _writeAcknowledgementLimit;

  /// Submissions under way, from the tap until they end, by [_key].
  final Set<String> _inFlight = {};

  /// Submissions whose write has started, by [_key].
  final Set<String> _writing = {};

  /// Whether [tipper]'s tip for [game] in [comp] is being written.
  bool isSaving(DAUComp comp, Tipper tipper, Game game) =>
      _writing.contains(_key(comp, tipper, game));

  static String _key(DAUComp comp, Tipper tipper, Game game) =>
      '${comp.dbkey}/${tipper.dbkey}/${game.dbkey}';

  /// Applies the rules to [submission] and, if they allow it, saves the tip.
  /// [confirmGodMode] asks the administrator before a God Mode tip.
  Future<TipSubmissionResult> submit(
    TipSubmission submission, {
    required Future<bool> Function() confirmGodMode,
  }) async {
    if (submission.tipper.isAnonymous) {
      return const TipReadOnly();
    }
    final String key = _key(
      submission.comp,
      submission.tipper,
      submission.game,
    );
    if (!_inFlight.add(key)) {
      return const TipAlreadySaving();
    }
    try {
      if (submission.godMode) {
        if (!await confirmGodMode()) {
          return const TipCancelled();
        }
      } else {
        if (!_tippingIsOpen(submission.game.startTimeUTC)) {
          return const TipTippingClosed();
        }
        final Tip? existing = submission.currentTip;
        if (existing != null &&
            !existing.isDefaultTip() &&
            existing.tip == submission.choice) {
          return TipAlreadySubmitted(existing);
        }
      }
      _writing.add(key);
      notifyListeners();
      return await _save(submission);
    } finally {
      _inFlight.remove(key);
      if (_writing.remove(key)) {
        notifyListeners();
      }
    }
  }

  Future<TipSubmissionResult> _save(TipSubmission submission) async {
    final Tip tip = Tip(
      tipper: submission.tipper,
      game: submission.game,
      tip: submission.choice,
      submittedTimeUTC: DateTime.now().toUtc(),
    );
    final UnconfirmedTip unconfirmed = _unconfirmedRecord(submission.comp, tip);
    // Kept on the device before the write is handed to the database: the
    // database holds a write it cannot send across a restart, and if the app
    // closes before the screen stops waiting, this is the only record that a
    // tip is outstanding.
    await _unconfirmedTips?.queued(unconfirmed);
    final WriteAcknowledgement acknowledgement;
    final Future<void> write;
    try {
      write = _writeTip({
        '${p.tipsPathRoot}/${submission.comp.dbkey}/${tip.tipper.dbkey}/${tip.game.dbkey}':
            tip.toJson(),
      });
      acknowledgement = await awaitAcknowledgement(
        write,
        limit: _writeAcknowledgementLimit,
        onLateError: (Object error, StackTrace stackTrace) {
          log(
            'TipSubmitter: queued tip was rejected: $error',
            error: error,
            stackTrace: stackTrace,
          );
          // The screen has stopped waiting, so this is the only way the user
          // hears that the tip did not count.
          unawaited(_unconfirmedTips?.rejected(unconfirmed));
        },
      );
    } on Object catch (error) {
      // Refused while the screen was still waiting: the screen reports it.
      log('TipSubmitter: tip was rejected: $error');
      await _unconfirmedTips?.answered(unconfirmed);
      return TipFailed(error);
    }
    if (acknowledgement == WriteAcknowledgement.stillPending) {
      // The database sends the write when the connection recovers. The record
      // stays on the device, so a rejection or a closed app is still reported;
      // the audit record waits for the write to be sent. Only what the record
      // needs is kept meanwhile, not the comp's view models.
      final DAUComp comp = submission.comp;
      final Tipper? submittedBy = submission.submittedBy;
      unawaited(
        write.then<void>((_) async {
          await _unconfirmedTips?.answered(unconfirmed);
          await _audit(tip, comp, submittedBy);
        }, onError: (Object _) {}),
      );
      log('TipSubmitter: tip not confirmed within the limit');
      return const TipQueued();
    }
    await _unconfirmedTips?.answered(unconfirmed);
    await _afterAccepted(submission, tip);
    return const TipSubmitted();
  }

  /// The tip counts from here, so nothing that fails now is reported to the
  /// user as a failed tip.
  Future<void> _afterAccepted(TipSubmission submission, Tip tip) async {
    try {
      await _logAnalyticsEvent('tip_submitted', {
        'game': tip.game.dbkey,
        'tipper': tip.tipper.name,
        'tip': tip.toJson().toString(),
        'submittedBy': submission.submittedBy?.name ?? '',
      });
    } on Object catch (error) {
      log('TipSubmitter: could not log the analytics event: $error');
    }
    unawaited(_audit(tip, submission.comp, submission.submittedBy));
    // Stats are worked out from the caches, so wait for the tip to reach them.
    final List<bool> arrived = await Future.wait(
      submission.tipCaches.map((cache) => cache.waitForTipUpdate(tip)),
    );
    if (submission.godMode && arrived.every((bool found) => found)) {
      submission.stats?.getGamesStatsEntry(submission.game, true);
    }
  }

  Future<void> _audit(Tip tip, DAUComp comp, Tipper? submittedBy) async {
    try {
      await _writeAuditLog(tip: tip, comp: comp, submittedBy: submittedBy);
    } on Object catch (error) {
      log('TipSubmitter: could not write the audit log: $error');
    }
  }

  UnconfirmedTip _unconfirmedRecord(DAUComp comp, Tip tip) => UnconfirmedTip(
    compKey: comp.dbkey ?? '',
    tipperKey: tip.tipper.dbkey ?? '',
    gameKey: tip.game.dbkey,
    choice: tip.tip.name,
    submittedUtcSeconds: tip.submittedTimeUTC.millisecondsSinceEpoch ~/ 1000,
    gameLabel: '${tip.game.homeTeam.name} v ${tip.game.awayTeam.name}',
    deadlineUtcMs: _tippingDeadline(tip.game.startTimeUTC)
        .toUtc()
        .millisecondsSinceEpoch,
    queuedAtUtcMs: DateTime.now().toUtc().millisecondsSinceEpoch,
  );
}
