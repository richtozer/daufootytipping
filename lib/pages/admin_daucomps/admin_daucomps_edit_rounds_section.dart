import 'dart:async';

import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_rounds_table.dart';
import 'package:daufootytipping/pages/admin_daucomps/admin_daucomps_edit_warning.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/material.dart';

/// An existing comp's rounds on its edit page: warnings about games no round
/// holds or a round splits, then each round's start date and game counts.
class AdminDaucompsEditRoundsSection extends StatelessWidget {
  const AdminDaucompsEditRoundsSection({
    super.key,
    required this.dauCompsViewModel,
    required this.onRoundDateChanged,
  });

  /// The edit page's own view model, holding the comp's rounds and games.
  final DAUCompsViewModel dauCompsViewModel;

  /// Called when the admin picks a new start date for a round.
  final void Function(DAURound round, DateTime newDate) onRoundDateChanged;

  @override
  Widget build(BuildContext context) {
    final unassignedGames = dauCompsViewModel.unassignedGames;
    final splitRoundGames = dauCompsViewModel.splitRoundGames;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (unassignedGames.isNotEmpty)
          AdminDaucompsEditWarning.unassigned(games: unassignedGames),
        if (splitRoundGames.isNotEmpty)
          AdminDaucompsEditWarning.splitRound(splitGames: splitRoundGames),
        const _RoundsHeading(),
        AdminDaucompsEditRoundsTable(
          rounds: dauCompsViewModel.selectedDAUComp?.daurounds.toList() ?? [],
          onRoundDateChanged: onRoundDateChanged,
        ),
      ],
    );
  }
}

/// The rounds table's heading, with a button that explains the dates.
class _RoundsHeading extends StatelessWidget {
  const _RoundsHeading();

  static const String _information =
      'This is a list of round start dates (0:00 UTC). Any game kickoff times from a round\'s start date (0:00 UTC) up to the next round\'s start date are included in the round and counted by league.\n\nWhen the comp is first created and added in the app, these dates are automatically calculated based on round information provided in the fixture.\n\nIf needed, an Admin can override these dates as needed. If the date is bold then it has been subsequently changed and overridden by an admin.';

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Flexible(
          child: Text(
            'Counts of games grouped by DAU round:',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.info_outline),
          onPressed: () => unawaited(
            showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Information'),
                content: const Text(_information),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('OK'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
