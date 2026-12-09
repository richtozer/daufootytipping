import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:daufootytipping/models/crowdsourcedscore.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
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

  const LiveScoringModal(this.tip, {super.key});

  @override
  State<LiveScoringModal> createState() => _LiveScoringModalState();
}

class _LiveScoringModalState extends State<LiveScoringModal> {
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
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                ),
              ],
            ),
          ],
        ),
        // 2
        Container(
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
                  _buildElevatedButton(
                    widget.tip.game.homeTeam.name,
                    homeScore,
                    () {
                      setState(() {
                        enableKeypad = true;
                        activeScoreField = _ActiveScoreField.home;
                      });
                    },
                    activeScoreField == _ActiveScoreField.home
                        ? ElevatedButton.styleFrom(
                            backgroundColor: Colors.lightGreen[200],
                          )
                        : null,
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
                  _buildElevatedButton(
                    widget.tip.game.awayTeam.name,
                    awayScore,
                    () {
                      setState(() {
                        enableKeypad = true;
                        activeScoreField = _ActiveScoreField.away;
                      });
                    },
                    activeScoreField == _ActiveScoreField.away
                        ? ElevatedButton.styleFrom(
                            backgroundColor: Colors.lightGreen[200],
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        const Text(
          'Enter score:',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        // 3 - keypad
        Container(
          padding: const EdgeInsets.fromLTRB(30.0, 0.0, 30.0, 30.0),
          child: Table(
            defaultColumnWidth: const FlexColumnWidth(1.0),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                children: [
                  _KeypadButton("1", onDigit: _onDigit),
                  _KeypadButton("2", onDigit: _onDigit),
                  _KeypadButton("3", onDigit: _onDigit),
                ],
              ),
              TableRow(
                children: [
                  _KeypadButton("4", onDigit: _onDigit),
                  _KeypadButton("5", onDigit: _onDigit),
                  _KeypadButton("6", onDigit: _onDigit),
                ],
              ),
              TableRow(
                children: [
                  _KeypadButton("7", onDigit: _onDigit),
                  _KeypadButton("8", onDigit: _onDigit),
                  _KeypadButton("9", onDigit: _onDigit),
                ],
              ),
              TableRow(
                children: [
                  Container(),
                  _KeypadButton("0", onDigit: _onDigit),
                  GestureDetector(
                    onTap: () {
                      if (_canBackspace) {
                        _backspace();
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Icon(
                        Icons.backspace,
                        size: 40,
                        color: activeScoreField != null
                            ? Colors.lightGreen
                            : Colors.grey,
                      ),
                    ),
                  ),
                ],
              ),
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: ElevatedButton(
                      onPressed: () {
                        // close the modal without saving
                        Navigator.pop(context);
                      },
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(100, 36), // Set a smaller size
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ), // Reduce padding
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontSize: 15),
                      ),
                    ),
                  ),
                  Container(),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: ElevatedButton(
                      onPressed:
                          isSubmitting ||
                              (homeScore == originalHomeScore &&
                                  awayScore == originalAwayScore)
                          ? null
                          : () async {
                              setState(() {
                                isSubmitting = true;
                              });
                              try {
                                await di<StatsViewModel>().submitLiveScores(
                                  tip: widget.tip,
                                  homeScore: homeScore,
                                  awayScore: awayScore,
                                  originalHomeScore: originalHomeScore,
                                  originalAwayScore: originalAwayScore,
                                );
                                if (context.mounted) {
                                  Navigator.pop(context);
                                }
                              } catch (error) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      backgroundColor: Colors.red,
                                      content: Text(
                                        liveScoreSaveFailureMessage(error),
                                      ),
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
                            },
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(100, 36), // Set a smaller size
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ), // Reduce padding
                      child: isSubmitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text(
                              'Submit',
                              style: TextStyle(fontSize: 15),
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  bool get _canBackspace {
    return switch (activeScoreField) {
      _ActiveScoreField.home => positionHomeScore > 0,
      _ActiveScoreField.away => positionAwayScore > 0,
      null => false,
    };
  }

  Widget _buildElevatedButton(
    String team,
    String score,
    VoidCallback onPressed,
    ButtonStyle? style,
  ) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: ElevatedButton(
        onPressed: onPressed,
        style: style,
        child: Column(
          children: [
            Text(team, textAlign: TextAlign.center),
            SizedBox(
              width: 100,
              child: Text(
                score,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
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
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
        ),
      ),
    );
  }
}
