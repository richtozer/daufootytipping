import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/services/tip_submitter.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/view_models/tips_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

/// What a tap on [choice] for [tipper]'s tip on [game] asks for, with who is
/// signed in now, and the caches ([tips] and the selected tipper's) and stats
/// that follow the tip.
TipSubmission tipSubmissionFor({
  required DAUComp comp,
  required Game game,
  required Tipper tipper,
  required Tip? currentTip,
  required TipsViewModel tips,
  required GameResult choice,
}) {
  final TippersViewModel tippers = di<TippersViewModel>();
  final DAUCompsViewModel dauComps = di<DAUCompsViewModel>();
  final TipsViewModel? selectedTipperTips =
      dauComps.selectedTipperTipsViewModel;
  return TipSubmission(
    comp: comp,
    game: game,
    tipper: tipper,
    submittedBy: tippers.authenticatedTipper,
    choice: choice,
    currentTip: currentTip,
    godMode: tippers.inGodMode,
    tipCaches: [
      tips,
      if (selectedTipperTips != null && !identical(selectedTipperTips, tips))
        selectedTipperTips,
    ],
    stats: dauComps.statsViewModel,
  );
}

/// Submits [submission] through the app's [TipSubmitter] and tells the user
/// how it went. The rules live in [TipSubmitter]; this shows the God Mode
/// confirmation and the messages. The messages go to the page's messenger,
/// so a tip refused after its card has scrolled away is still reported.
Future<void> submitTip(BuildContext context, TipSubmission submission) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final TipSubmissionResult result = await di<TipSubmitter>().submit(
    submission,
    confirmGodMode: () => _confirmGodMode(context),
  );
  if (!messenger.mounted) {
    return;
  }
  void notify(Color background, String message) => messenger.showSnackBar(
    SnackBar(backgroundColor: background, content: Text(message)),
  );
  switch (result) {
    case TipReadOnly():
      notify(
        Colors.orange,
        'Read-only mode: Tipping is disabled for anonymous users.',
      );
    case TipTippingClosed():
      notify(Colors.red, 'Tipping for this game has closed.');
    case TipAlreadySubmitted(:final Tip existing):
      final String label = existing.game.league == League.afl
          ? existing.tip.aflTooltip
          : existing.tip.nrlTooltip;
      notify(Colors.orange, 'Your tip [$label] has already been submitted.');
    case TipQueued():
      notify(
        Colors.orange,
        'Your tip has not reached the server yet. It is saved on this phone and '
        'will be sent when the connection recovers, but it only counts if it '
        'arrives in time. We will tell you if we cannot confirm it.',
      );
    case TipFailed(:final Object error):
      notify(Colors.red, 'Error submitting tip: $error');
    case TipSubmitted() || TipCancelled() || TipAlreadySaving():
      break;
  }
}

Future<bool> _confirmGodMode(BuildContext context) async {
  if (!context.mounted) {
    return false;
  }
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      icon: const Icon(Icons.warning),
      iconColor: Colors.red,
      title: const Text('Warning: God Mode'),
      content: const Text(
        'You are tipping in God Mode. Are you sure you want to submit this '
        'tip? You cannot revert back to no tip, but you can change this tip '
        'later if needed.',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Submit'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
