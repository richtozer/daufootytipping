import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/models/tip.dart';
import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/services/tip_submitter.dart';

/// A [TipSubmitter] whose writes, analytics and audit log do nothing, with
/// tipping always open.
TipSubmitter testTipSubmitter() => TipSubmitter(
  writeTip: (_) async {},
  logAnalyticsEvent: (_, _) async {},
  writeAuditLog: ({
    required Tip tip,
    required DAUComp comp,
    required Tipper? submittedBy,
  }) async {},
  tippingIsOpen: (_) => true,
  tippingDeadline: (DateTime kickoff) => kickoff,
);
