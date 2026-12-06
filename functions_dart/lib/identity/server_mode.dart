import 'package:dart_functions/errors.dart';
import 'package:dart_functions/rtdb/rest_database.dart';
import 'package:dau_shared/constants/identity_reasons.dart';
import 'package:dau_shared/constants/paths.dart' as paths;

/// Where the identity server mode lives: `{ mode }`, with the
/// in-flight markers beneath it. Closed to every client under every ruleset;
/// only the functions (Admin credentials) and the owner's mode tool use it.
final String identityModePath = '${paths.serverConfigPath}/identity';

/// `/ServerConfig/identity/inflight/{operationId}`: one marker per admitted
/// mutating request, written before the mode is read and removed when the
/// request ends (DESIGN-database-rules-phase4.md, section 5).
final String inflightPath = '$identityModePath/inflight';

/// The mode changes are logged here, by the mode tool.
final String identityModeLogPath = '${paths.serverConfigPath}/identityModeLog';

/// The hard timeout every mutating identity callable is deployed with.
const Duration mutatingCallableTimeout = Duration(seconds: 60);

/// How long past the hard timeout a marker may stay before it is called stale.
/// Stale means "overdue", never "dead": a timed-out Cloud Run request can keep
/// running, so a stale marker is investigated, not deleted.
const Duration staleMarkerMargin = Duration(seconds: 30);

/// A marker older than this is stale: the hard timeout plus the margin.
const Duration staleMarkerAfter = Duration(seconds: 90);

/// What the mutating identity callables may do (section 5).
enum IdentityMode {
  /// Refuse everyone. The default, what an unreadable mode means, and the
  /// emergency stop for a callable defect.
  off('off'),

  /// Allow.
  finalShape('final');

  const IdentityMode(this.wire);

  /// The string stored in the database.
  final String wire;

  /// Whether this mode forbids something a request admitted earlier might still
  /// be doing, so the mode tool drains after switching to it.
  bool get needsDrain => this == IdentityMode.off;

  /// The mode stored as [raw], or null if it is not exactly a known mode.
  static IdentityMode? fromWire(Object? raw) {
    for (final mode in IdentityMode.values) {
      if (mode.wire == raw) {
        return mode;
      }
    }
    return null;
  }
}

/// The mode the callables follow.
class ServerModeConfig {
  const ServerModeConfig({required this.mode});

  /// Everything off: what a missing, unreadable or unknown mode means.
  const ServerModeConfig.off() : mode = IdentityMode.off;

  final IdentityMode mode;

  /// Reads the stored value. Anything that is not exactly a known mode is
  /// `off`, so a mistake in the database can only close things, never open them.
  static ServerModeConfig parse({Object? mode}) {
    final parsed = IdentityMode.fromWire(mode);
    return parsed == null
        ? const ServerModeConfig.off()
        : ServerModeConfig(mode: parsed);
  }
}

/// Reads the current mode: one leaf read, so the in-flight markers beneath the
/// node are never downloaded.
Future<ServerModeConfig> readServerMode(RestDatabase database) async =>
    ServerModeConfig.parse(
      mode: (await database.ref('$identityModePath/mode').once()).value,
    );

/// Throws the refusal the mode calls for, or returns if the caller may proceed.
void checkAdmission(ServerModeConfig config) {
  switch (config.mode) {
    case IdentityMode.off:
      throw FailedPreconditionError(
        'This is not available yet.',
        reason: identityReasonNotAvailable,
      );
    case IdentityMode.finalShape:
      return;
  }
}
