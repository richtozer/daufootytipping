import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/game.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:firebase_database/firebase_database.dart';

/// Reads a tipper's tip for a game from competitions other than the one on
/// show, remembering each answer, a tip or none, for a few minutes.
class CrossCompTipLookup {
  /// [now] tells the time for the cache; tests pass their own clock.
  CrossCompTipLookup(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DatabaseReference _db;
  final DateTime Function() _now;

  /// How long an answer is kept before it is read again.
  static const Duration cacheTtl = Duration(minutes: 5);

  final Map<String, _CachedTip> _cache = {};

  /// Forgets every answer, so the next lookups read afresh.
  void clear() => _cache.clear();

  /// The tip found in the first of [comps] that has one, or null.
  Future<Tip?> find(Game game, Tipper tipper, Iterable<DAUComp> comps) async {
    for (final comp in comps) {
      final compDbKey = comp.dbkey;
      if (compDbKey == null) {
        continue;
      }

      final cacheKey =
          '$compDbKey|${tipper.dbkey}|${game.dbkey}|${game.startTimeUTC.toUtc().millisecondsSinceEpoch}';
      if (_cache[cacheKey] case final cachedEntry?) {
        final cacheAge = _now().toUtc().difference(cachedEntry.cachedAtUtc);
        if (cacheAge <= cacheTtl) {
          if (cachedEntry.tip != null) {
            return cachedEntry.tip;
          }
          continue;
        }
        _cache.remove(cacheKey);
      }

      final loadedTip = await _read(compDbKey, game, tipper);
      _cache[cacheKey] = _CachedTip(
        tip: loadedTip,
        cachedAtUtc: _now().toUtc(),
      );
      if (loadedTip != null) {
        return loadedTip;
      }
    }
    return null;
  }

  Future<Tip?> _read(String compDbKey, Game game, Tipper tipper) async {
    final snapshot = await _db
        .child('${p.tipsPathRoot}/$compDbKey/${tipper.dbkey}/${game.dbkey}')
        .get();
    final value = snapshot.value;
    if (!snapshot.exists || value is! Map) {
      return null;
    }
    return Tip.fromJson(
      Map<String, dynamic>.from(value),
      game.dbkey,
      tipper,
      game,
    );
  }
}

class _CachedTip {
  const _CachedTip({required this.tip, required this.cachedAtUtc});

  final Tip? tip;
  final DateTime cachedAtUtc;
}
