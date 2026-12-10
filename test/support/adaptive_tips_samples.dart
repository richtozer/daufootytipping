// cspell:words Freo Penrith Rabbitohs
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/widgets/tips/adaptive_tips_card.dart';

/// Synthetic equivalents of the supplied screenshots. No personal/live data.
List<TipsCardDisplay> tipsSamples({
  required Map<String, GameResult> selections,
  required Set<String> saving,
  bool loading = false,
  bool longNames = false,
  bool kickoff = false,
}) {
  final builder = _SampleCardBuilder(
    selections: selections,
    saving: saving,
    loading: loading,
    longNames: longNames,
    kickoff: kickoff,
  );
  return [...builder.round24(), ...builder.round25(), ...builder.round27()];
}

class _CardState {
  const _CardState({
    this.status = TipsStatus.finalScore,
    this.selected = GameResult.e,
    this.result = GameResult.d,
    this.load = false,
  });

  final TipsStatus status;
  final GameResult selected;
  final GameResult? result;
  final bool load;
}

class _SampleCardBuilder {
  const _SampleCardBuilder({
    required this.selections,
    required this.saving,
    required this.loading,
    required this.longNames,
    required this.kickoff,
  });

  final Map<String, GameResult> selections;
  final Set<String> saving;
  final bool loading;
  final bool longNames;
  final bool kickoff;

  TipsCardDisplay card(
    String id,
    League league,
    TipsTeamDisplay home,
    TipsTeamDisplay away, {
    _CardState state = const _CardState(),
  }) => TipsCardDisplay(
    id: id,
    league: league,
    home: home,
    away: away,
    selected: selections[id] ?? state.selected,
    result: state.result,
    status: state.status,
    info: longNames
        ? 'Kickoff: Friday 25 September 7:50 pm 🏉 A very long stadium name in a regional sporting complex 🏉 Fixture: round 27, match 201'
        : 'Kickoff: Fri 25 Sep 19:50 🏉 Stadium Australia 🏉 Fixture: round 27, match 201',
    points: '1 / 2',
    average: '1.2 / 2',
    percentages: const [1.8, 42.1, 0, 54.4, 1.8],
    loading: loading || state.load,
    saving: saving.contains(id),
    canTip:
        state.status == TipsStatus.upcoming || state.status == TipsStatus.today,
  );

  List<TipsCardDisplay> round24() => [
    card(
      '24-1',
      League.afl,
      _afl('Tigers', 'Richmond', score: 22),
      _afl('Dragons', 'Sydney Swans', score: 24, winner: true),
    ),
    card(
      '24-2',
      League.afl,
      _afl('Freo', 'Fremantle', score: 112, winner: true),
      _afl('Crows', 'Adelaide Crows', score: 88),
      state: const _CardState(load: true, result: GameResult.b),
    ),
    card(
      '24-3',
      League.afl,
      _afl('Tigers', 'Richmond', score: 45),
      _afl('Saints', 'St Kilda', score: 94, winner: true),
      state: const _CardState(result: GameResult.e),
    ),
    card(
      '24-4',
      League.afl,
      _afl('Norths', 'North Melbourne', score: 110),
      _afl('Cats', 'Geelong Cats', score: 125, winner: true),
    ),
  ];

  List<TipsCardDisplay> round25() => [
    card(
      '25-1',
      League.nrl,
      _nrl('Storm', 'Storm', score: 14),
      _nrl('Panthers', 'Panthers', score: 22, winner: true),
    ),
    card(
      '25-2',
      League.nrl,
      _nrl('Raiders', 'Raiders', score: 30),
      _nrl('Broncos', 'Broncos', score: 34, winner: true),
    ),
    card(
      '25-3',
      League.nrl,
      _nrl('Knights', 'Knights', score: 0),
      _nrl('Manly', 'Sea Eagles', score: 0),
      state: const _CardState(
        status: TipsStatus.live,
        result: GameResult.z,
        selected: GameResult.d,
      ),
    ),
    card(
      '25-4',
      League.nrl,
      _nrl('Rabbitohs', 'Rabbitohs', score: 0),
      _nrl('Warriors', 'Warriors', score: 0),
      state: const _CardState(status: TipsStatus.live, result: GameResult.z),
    ),
  ];

  List<TipsCardDisplay> round27() => [
    card(
      '27-1',
      League.nrl,
      _nrl('Warriors', 'Warriors', score: 31),
      _nrl('Manly', 'Sea Eagles', score: 30),
      state: const _CardState(
        status: TipsStatus.interim,
        result: GameResult.b,
        selected: GameResult.a,
      ),
    ),
    card(
      '27-2',
      League.nrl,
      _nrl(
        longNames ? 'North Queensland Cowboys' : 'Cowboys',
        'Cowboys',
        score: 30,
      ),
      _nrl('Raiders', 'Raiders', score: 50),
      state: const _CardState(status: TipsStatus.interim, result: GameResult.e),
    ),
    card(
      '27-3',
      League.nrl,
      _nrl('Dragons', 'Dragons', rank: '17th'),
      _nrl('Eels', 'Eels', rank: '13th'),
      state: _CardState(
        status: kickoff ? TipsStatus.live : TipsStatus.today,
        result: kickoff ? GameResult.z : null,
      ),
    ),
    card(
      '27-4',
      League.nrl,
      _nrl('Panthers', 'Panthers', rank: '2nd'),
      _nrl('Tigers', 'Wests Tigers', rank: '15th'),
      state: const _CardState(status: TipsStatus.upcoming, result: null),
    ),
  ];
}

TipsTeamDisplay _nrl(
  String name,
  String dbTeamName, {
  int? score,
  String? rank,
  bool winner = false,
}) => TipsTeamDisplay(
  name,
  'nrl-$dbTeamName',
  score: score,
  rank: rank,
  winner: winner,
);

TipsTeamDisplay _afl(
  String name,
  String dbTeamName, {
  required int score,
  bool winner = false,
}) => TipsTeamDisplay(name, 'afl-$dbTeamName', score: score, winner: winner);
