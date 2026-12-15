import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/services/package_info_service.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:universal_platform/universal_platform.dart';

/// Keeps a record of each accepted tip in Firestore (`tipLogs2`), with the app
/// version and platform it came from.
class FirestoreTipAuditLog {
  FirestoreTipAuditLog(this._packageInfo);

  final PackageInfoService _packageInfo;

  /// Writes the record of [tip] in [comp], made by [submittedBy].
  Future<void> write({
    required Tip tip,
    required DAUComp comp,
    required Tipper? submittedBy,
  }) async {
    // When the tipper made the tip, which differs from now for a tip sent late.
    final submittedAtUTC = tip.submittedTimeUTC.toUtc();
    final gameStartTimeUTC = tip.game.startTimeUTC.toUtc();
    final packageInfo = await _packageInfo.packageInfo;
    final DateTime? installTime = packageInfo.installTime;
    final DateTime? updateTime = packageInfo.updateTime;

    await FirebaseFirestore.instance.collection('tipLogs2').add({
      'createdAt': FieldValue.serverTimestamp(),
      'submittedAtUTC': Timestamp.fromDate(submittedAtUTC),
      'submittedAtIsoUTC': submittedAtUTC.toIso8601String(),
      'seasonYear': tip.game.startTimeUTC.year,
      'round': tip.game.getDAURound(comp)?.dAUroundNumber,
      'compId': comp.dbkey,
      'compName': comp.name,
      'tipperId': tip.tipper.dbkey,
      'tipperName': tip.tipper.name,
      'gameId': tip.game.dbkey,
      'league': tip.game.league.name,
      'homeTeam': tip.game.homeTeam.name,
      'awayTeam': tip.game.awayTeam.name,
      'gameStartTimeUTC': Timestamp.fromDate(gameStartTimeUTC),
      'gameStartTimeIsoUTC': gameStartTimeUTC.toIso8601String(),
      'tipResult': tip.tip.name,
      'tip': tip.game.league == League.afl ? tip.tip.afl : tip.tip.nrl,
      'submittedByTipperId': submittedBy?.dbkey,
      'submittedBy': submittedBy?.name,
      'appVersion': packageInfo.version,
      'buildNumber': packageInfo.buildNumber,
      'installTimeUTC': installTime == null
          ? null
          : Timestamp.fromDate(installTime.toUtc()),
      'lastUpdateTimeUTC': updateTime == null
          ? null
          : Timestamp.fromDate(updateTime.toUtc()),
      'platform': UniversalPlatform.operatingSystem,
    });
    log(
      'FirestoreTipAuditLog: logged tip for ${tip.tipper.name}, game '
      '${tip.game.dbkey}',
    );
  }
}

/// Logs an analytics event with Firebase Analytics.
Future<void> logFirebaseAnalyticsEvent(
  String name,
  Map<String, Object> parameters,
) => FirebaseAnalytics.instance.logEvent(name: name, parameters: parameters);
