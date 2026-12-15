import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/dauround.dart';
import 'package:daufootytipping/constants/paths.dart' as p;

class DaucompsRoundsParser {
  const DaucompsRoundsParser();

  List<DAURound> parseRounds(Map<Object?, Object?> daucompAsJSON) {
    final daurounds = <DAURound>[];
    final combinedRounds =
        daucompAsJSON[p.combinedRoundsPath] as List<Object?>?;
    if (combinedRounds != null) {
      for (var i = 0; i < combinedRounds.length; i++) {
        daurounds.add(
          DAURound.fromJson(Map.from(combinedRounds[i] as Map), i + 1),
        );
      }
    }
    return daurounds;
  }

  DateTime? computeGreaterEndDate(DAUComp comp) {
    if (comp.aflRegularCompEndDateUTC != null &&
        comp.nrlRegularCompEndDateUTC != null) {
      return comp.aflRegularCompEndDateUTC!.isAfter(
            comp.nrlRegularCompEndDateUTC!,
          )
          ? comp.aflRegularCompEndDateUTC!
          : comp.nrlRegularCompEndDateUTC!;
    }
    return null;
  }

  void applyCutoffFilter(DAUComp comp) {
    final greaterEndDate = computeGreaterEndDate(comp);
    if (greaterEndDate == null) return;
    comp.daurounds.removeWhere(
      (round) => round.getRoundStartDate().isAfter(greaterEndDate),
    );
  }
}
