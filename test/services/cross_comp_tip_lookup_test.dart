import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/team.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/models/tipperrole.dart';
import 'package:daufootytipping/services/cross_comp_tip_lookup.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockDatabaseReference extends Mock implements DatabaseReference {}

class _MockDataSnapshot extends Mock implements DataSnapshot {}

void main() {
  late _MockDatabaseReference db;
  late Tipper tipper;
  late Game game;
  late Map<String, int> reads;
  late DateTime now;

  /// A lookup on [db] whose clock is [now].
  CrossCompTipLookup lookup() => CrossCompTipLookup(db, now: () => now);

  /// Makes [compKey]'s tip node for [tipperKey] answer [value], counting reads.
  void storeTip(
    String compKey,
    Object? value, {
    String tipperKey = 'tipper-1',
  }) {
    final path = '${p.tipsPathRoot}/$compKey/$tipperKey/nrl-01-001';
    final ref = _MockDatabaseReference();
    final snapshot = _MockDataSnapshot();
    when(() => db.child(path)).thenReturn(ref);
    when(() => ref.get()).thenAnswer((_) async {
      reads[compKey] = (reads[compKey] ?? 0) + 1;
      return snapshot;
    });
    when(() => snapshot.exists).thenReturn(value != null);
    when(() => snapshot.value).thenReturn(value);
  }

  Tipper tipperWithKey(String dbkey) => Tipper(
    dbkey: dbkey,
    compsPaidFor: const [],
    authuid: 'auth-$dbkey',
    name: 'Tipper',
    email: '$dbkey@example.com',
    tipperRole: TipperRole.tipper,
  );

  setUp(() {
    db = _MockDatabaseReference();
    reads = {};
    now = DateTime.utc(2026, 5, 1, 12);
    tipper = tipperWithKey('tipper-1');
    game = Game(
      dbkey: 'nrl-01-001',
      league: League.nrl,
      homeTeam: Team(dbkey: 'home', name: 'Home', league: League.nrl),
      awayTeam: Team(dbkey: 'away', name: 'Away', league: League.nrl),
      location: 'Stadium',
      startTimeUTC: DateTime.parse('2025-03-10T10:00:00Z'),
      fixtureRoundNumber: 1,
      fixtureMatchNumber: 1,
      scoring: Scoring(),
    );
  });

  DAUComp comp(String? dbkey) => DAUComp(
    dbkey: dbkey,
    name: 'Comp $dbkey',
    aflFixtureJsonURL: Uri.parse('https://example.com/afl'),
    nrlFixtureJsonURL: Uri.parse('https://example.com/nrl'),
    daurounds: const [],
  );

  test('a comp with no key is passed over for the next one', () async {
    storeTip('comp-2025', {'r': 'a', 't': 1});

    final tip = await lookup().find(game, tipper, [
      comp(null),
      comp('comp-2025'),
    ]);

    expect(tip?.tip.name, 'a');
  });

  test('a comp with no tip is passed over, the first with one wins, and '
      'both answers are kept', () async {
    storeTip('comp-2024', null);
    storeTip('comp-2025', {'r': 'a', 't': 1});
    storeTip('comp-2026', {'r': 'e', 't': 1});
    final tips = lookup();
    final comps = [comp('comp-2024'), comp('comp-2025'), comp('comp-2026')];

    final first = await tips.find(game, tipper, comps);
    final second = await tips.find(game, tipper, comps);

    expect(first?.tip.name, 'a');
    expect(second?.tip.name, 'a');
    expect(reads, {'comp-2024': 1, 'comp-2025': 1});
  });

  test('a stored value that is not a tip counts as no tip', () async {
    storeTip('comp-2025', 'not a map');
    final tips = lookup();

    expect(await tips.find(game, tipper, [comp('comp-2025')]), isNull);
    expect(await tips.find(game, tipper, [comp('comp-2025')]), isNull);
    expect(reads, {'comp-2025': 1});
  });

  test('another tipper is looked up afresh', () async {
    storeTip('comp-2025', {'r': 'a', 't': 1});
    storeTip('comp-2025', {'r': 'e', 't': 1}, tipperKey: 'tipper-2');
    final tips = lookup();

    final mine = await tips.find(game, tipper, [comp('comp-2025')]);
    final theirs = await tips.find(game, tipperWithKey('tipper-2'), [
      comp('comp-2025'),
    ]);

    expect((mine?.tip.name, theirs?.tip.name), ('a', 'e'));
  });

  test('answers are kept for five minutes, then read again', () async {
    storeTip('comp-2025', null);
    final tips = lookup();

    await tips.find(game, tipper, [comp('comp-2025')]);
    now = now.add(const Duration(minutes: 5));
    await tips.find(game, tipper, [comp('comp-2025')]);
    expect(reads, {'comp-2025': 1});

    now = now.add(const Duration(seconds: 1));
    await tips.find(game, tipper, [comp('comp-2025')]);
    expect(reads, {'comp-2025': 2});
  });

  test('clear forgets every answer', () async {
    storeTip('comp-2025', {'r': 'a', 't': 1});
    final tips = lookup();

    await tips.find(game, tipper, [comp('comp-2025')]);
    tips.clear();
    await tips.find(game, tipper, [comp('comp-2025')]);

    expect(reads, {'comp-2025': 2});
  });
}
