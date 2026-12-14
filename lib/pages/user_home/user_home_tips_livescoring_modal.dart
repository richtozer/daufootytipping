import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

enum _ActiveScoreField { home, away }

/// What to tell a tipper whose live score was not saved. The rules refuse a score
/// that comes too early by the server's clock, or for a game that already has
/// its official score, and both are common at the edges of a game, so say so
/// rather than showing the raw error.
String liveScoreSaveFailureMessage(Object error) {
  if (error is FirebaseException && error.code == 'permission-denied') {
    return 'The score was not saved. The game may not have started yet, or it '
        'may already have its official score.';
  }
  return 'Unable to save live scores: $error';
}

class LiveScoringModal extends StatefulWidget {
  final Tip tip;

  /// Key of the competition [tip] belongs to; defaults to the currently
  /// selected competition when mounted.
  final String? compKey;

  const LiveScoringModal(this.tip, {this.compKey, super.key});

  @override
  State<LiveScoringModal> createState() => _LiveScoringModalState();
}

class _LiveScoringModalState extends State<LiveScoringModal> {
  late final String? _compKey;
  late String homeScore;
  late String awayScore;
  late String originalHomeScore;
  late String originalAwayScore;

  bool enableKeypad = false;
  _ActiveScoreField? activeScoreField;
  bool isSubmitting = false;

  int positionHomeScore = 0;
  int positionAwayScore = 0;

  @override
  void initState() {
    super.initState();
    _compKey =
        widget.compKey ??
        (di.isRegistered<DAUCompsViewModel>()
            ? di<DAUCompsViewModel>().selectedDAUComp?.dbkey
            : null);
    homeScore = (widget.tip.game.scoring?.currentScore(ScoringTeam.home) ?? 0)
        .toString();
    awayScore = (widget.tip.game.scoring?.currentScore(ScoringTeam.away) ?? 0)
        .toString();

    // keep track of the original scores. if scores change enable the submit button
    originalHomeScore = homeScore;
    originalAwayScore = awayScore;
  }

  @override
  Widget build(BuildContext context) {
    final bool unchanged =
        homeScore == originalHomeScore && awayScore == originalAwayScore;
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Table(
          defaultColumnWidth: const FlexColumnWidth(1.0),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: const [
            TableRow(
              children: [
                Text(
                  'Enter final or\ninterim score',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: .w900),
                ),
              ],
            ),
          ],
        ),
        _TeamScores(
          homeTeam: widget.tip.game.homeTeam.name,
          awayTeam: widget.tip.game.awayTeam.name,
          homeScore: homeScore,
          awayScore: awayScore,
          activeField: activeScoreField,
          onChoose: _choose,
        ),
        const Text('Enter score:', style: TextStyle(fontWeight: .w900)),
        _Keypad(
          onDigit: _onDigit,
          backspaceReady: activeScoreField != null,
          onBackspace: () {
            if (_canBackspace) {
              _backspace();
            }
          },
          submitting: isSubmitting,
          onSubmit: isSubmitting || unchanged ? null : _submit,
        ),
      ],
    );
  }

  /// Turns the keypad on for [field]'s score.
  void _choose(_ActiveScoreField field) {
    setState(() {
      enableKeypad = true;
      activeScoreField = field;
    });
  }

  /// Saves the scores and closes the modal, or says why they were not saved.
  Future<void> _submit() async {
    final comps = di<DAUCompsViewModel>();
    if (comps.selectedDAUComp?.dbkey != _compKey) {
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Competition changed — live score was not saved.'),
          ),
        );
      }
      return;
    }
    setState(() {
      isSubmitting = true;
    });
    try {
      final stats = comps.statsViewModel;
      if (stats == null) {
        throw StateError('No stats view model available.');
      }
      await stats.submitLiveScores(
        tip: widget.tip,
        homeScore: homeScore,
        awayScore: awayScore,
        originalHomeScore: originalHomeScore,
        originalAwayScore: originalAwayScore,
      );
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red,
            content: Text(liveScoreSaveFailureMessage(error)),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          isSubmitting = false;
        });
      }
    }
  }

  bool get _canBackspace {
    return switch (activeScoreField) {
      _ActiveScoreField.home => positionHomeScore > 0,
      _ActiveScoreField.away => positionAwayScore > 0,
      null => false,
    };
  }

  /// What a digit key does: nothing while the keypad is off.
  ValueChanged<String>? get _onDigit => enableKeypad
      ? (digit) {
          if (activeScoreField != null) {
            _input(digit);
          }
        }
      : null;

  void _input(String text) {
    switch (activeScoreField) {
      case _ActiveScoreField.home:
        homeScore = _updateScore(homeScore, text, positionHomeScore);
        positionHomeScore = homeScore == '0' ? 0 : positionHomeScore + 1;
        break;
      case _ActiveScoreField.away:
        awayScore = _updateScore(awayScore, text, positionAwayScore);
        positionAwayScore = awayScore == '0' ? 0 : positionAwayScore + 1;
        break;
      case null:
        return;
    }
    setState(() {});
  }

  String _updateScore(String score, String text, int position) {
    if (position == 0) {
      return text;
    } else if (score == '0' && text == '0') {
      return score;
    } else if (score == '0') {
      return text;
    } else {
      var prefix = score.substring(0, position);
      return prefix + text;
    }
  }

  void _backspace() {
    switch (activeScoreField) {
      case _ActiveScoreField.home:
        homeScore = _deleteDigit(homeScore, positionHomeScore);
        positionHomeScore = homeScore == '0' ? 0 : positionHomeScore - 1;
        break;
      case _ActiveScoreField.away:
        awayScore = _deleteDigit(awayScore, positionAwayScore);
        positionAwayScore = awayScore == '0' ? 0 : positionAwayScore - 1;
        break;
      case null:
        return;
    }
    setState(() {});
  }

  String _deleteDigit(String score, int position) {
    if (position == 1) {
      return '0';
    } else {
      var prefix = score.substring(0, position - 1);
      var suffix = score.substring(position, score.length);
      return prefix + suffix;
    }
  }
}

/// One digit key of the score keypad.
class _KeypadButton extends StatelessWidget {
  const _KeypadButton(this.digit, {required this.onDigit});

  final String digit;

  /// Given [digit] when the key is pressed. Null while the keypad is off,
  /// which disables the key.
  final ValueChanged<String>? onDigit;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: ElevatedButton(
        key: ValueKey<String>('keypad-$digit'),
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.lightGreen[200],
          shape: const RoundedRectangleBorder(
            //borderRadius: BorderRadius.circular(20),
            borderRadius: BorderRadius.zero, //Rectangular border
          ),
        ),
        onPressed: switch (onDigit) {
          final onDigit? => () => onDigit(digit),
          null => null,
        },
        child: Text(
          digit,
          style: const TextStyle(fontSize: 26, fontWeight: .w900),
        ),
      ),
    );
  }
}

/// Both teams' score buttons, with arrows between them.
class _TeamScores extends StatelessWidget {
  const _TeamScores({
    required this.homeTeam,
    required this.awayTeam,
    required this.homeScore,
    required this.awayScore,
    required this.activeField,
    required this.onChoose,
  });

  final String homeTeam;
  final String awayTeam;
  final String homeScore;
  final String awayScore;

  /// The team whose score the keypad enters, if one is chosen.
  final _ActiveScoreField? activeField;

  /// Given the team whose button is pressed.
  final ValueChanged<_ActiveScoreField> onChoose;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10.0),
      child: Table(
        defaultColumnWidth: const FlexColumnWidth(1.0),
        columnWidths: const {
          0: FlexColumnWidth(2.0),
          1: FlexColumnWidth(1.0),
          2: FlexColumnWidth(2.0),
        },
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          TableRow(
            children: [
              _ScoreButton(
                team: homeTeam,
                score: homeScore,
                selected: activeField == _ActiveScoreField.home,
                onPressed: () => onChoose(_ActiveScoreField.home),
              ),
              const Center(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.arrow_back, size: 30),
                    Icon(Icons.arrow_forward, size: 30),
                  ],
                ),
              ),
              _ScoreButton(
                team: awayTeam,
                score: awayScore,
                selected: activeField == _ActiveScoreField.away,
                onPressed: () => onChoose(_ActiveScoreField.away),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A team's name and the score being entered for it. Pressing it chooses the
/// team whose score the keypad enters, which is then [selected].
class _ScoreButton extends StatelessWidget {
  const _ScoreButton({
    required this.team,
    required this.score,
    required this.selected,
    required this.onPressed,
  });

  final String team;
  final String score;

  /// Whether the keypad is entering this team's score.
  final bool selected;

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: ElevatedButton(
        onPressed: onPressed,
        style: selected
            ? ElevatedButton.styleFrom(backgroundColor: Colors.lightGreen[200])
            : null,
        child: Column(
          children: [
            Text(team, textAlign: TextAlign.center),
            SizedBox(
              width: 100,
              child: Text(
                score,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 26, fontWeight: .w900),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The digit keys, backspace, and Cancel and Submit, in one table so their
/// columns line up.
class _Keypad extends StatelessWidget {
  const _Keypad({
    required this.onDigit,
    required this.backspaceReady,
    required this.onBackspace,
    required this.submitting,
    required this.onSubmit,
  });

  /// Given a digit when its key is pressed. Null while the keypad is off.
  final ValueChanged<String>? onDigit;

  /// Whether a team is chosen, which shows backspace in green.
  final bool backspaceReady;

  final VoidCallback onBackspace;

  /// Whether the scores are being saved, which shows a spinner on Submit.
  final bool submitting;

  /// Saves the scores. Null while there is nothing new to save.
  final VoidCallback? onSubmit;

  static const _digitRows = [
    ['1', '2', '3'],
    ['4', '5', '6'],
    ['7', '8', '9'],
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(30.0, 0.0, 30.0, 30.0),
      child: Table(
        defaultColumnWidth: const FlexColumnWidth(1.0),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final digits in _digitRows)
            TableRow(
              children: [
                for (final digit in digits)
                  _KeypadButton(digit, onDigit: onDigit),
              ],
            ),
          TableRow(
            children: [
              Container(),
              _KeypadButton('0', onDigit: onDigit),
              GestureDetector(
                onTap: onBackspace,
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Icon(
                    Icons.backspace,
                    size: 40,
                    color: backspaceReady ? Colors.lightGreen : Colors.grey,
                  ),
                ),
              ),
            ],
          ),
          TableRow(
            children: [
              _ActionButton(
                // Closes the modal without saving.
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel', style: TextStyle(fontSize: 15)),
              ),
              Container(),
              _ActionButton(
                onPressed: onSubmit,
                child: submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Submit', style: TextStyle(fontSize: 15)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Cancel or Submit: smaller than the keys, with less padding.
class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.onPressed, required this.child});

  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(100, 36),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        child: child,
      ),
    );
  }
}
