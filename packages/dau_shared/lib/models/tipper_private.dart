import 'tipperrole.dart';

/// The fields of a tipper record that every signed-in user may read. They stay
/// at `/AllTippers/{tipperId}`.
const List<String> tipperPublicFieldNames = <String>[
  'name',
  'photoURL',
  'compsParticipatedIn',
];

/// The fields only the tipper and administrators may read. They live at
/// `/TipperPrivate/{tipperId}`. Every field the app writes is in exactly one of
/// the two lists.
const List<String> tipperPrivateFieldNames = <String>[
  'authuid',
  'tipperRole',
  'email',
  'logon',
  'isAnonymous',
  'acctCreatedUTC',
  'acctLoggedOnUTC',
];

/// The public name of a tipper who has deleted their account. Their tips and
/// scores stay in the competition, so their record stays, but nothing that says
/// who they were does. It is never claimed in the alias index, and
/// [isValidAlias] refuses it as a chosen name.
const String deletedTipperName = 'Deleted tipper';

/// The private-only field that says a tipper deleted their account, and when
/// (a time in the form of the other account times). Written only by the account
/// deletion and read only by administrators, so it is deliberately in none of
/// the field lists above.
const String tipperAccountDeletedField = 'accountDeletedUTC';

/// The private part of a tipper record, at `/TipperPrivate/{tipperId}`.
///
/// [authuid] is null for a historical tipper who has not yet signed in with a
/// real account. A missing or unrecognised [tipperRole] is an ordinary tipper;
/// nothing here can grant administrator rights by accident.
class TipperPrivate {
  const TipperPrivate({
    this.authuid,
    this.tipperRole = TipperRole.tipper,
    this.email,
    this.logon,
    this.isAnonymous = false,
    this.acctCreatedUTC,
    this.acctLoggedOnUTC,
  });

  final String? authuid;
  final TipperRole tipperRole;
  final String? email;
  final String? logon;
  final bool isAnonymous;
  final DateTime? acctCreatedUTC;
  final DateTime? acctLoggedOnUTC;

  factory TipperPrivate.fromJson(Map<String, Object?> json) {
    return TipperPrivate(
      authuid: _text(json['authuid']),
      tipperRole: _role(json['tipperRole']),
      email: _text(json['email']),
      logon: _text(json['logon']),
      isAnonymous: json['isAnonymous'] == true,
      acctCreatedUTC: _time(json['acctCreatedUTC']),
      acctLoggedOnUTC: _time(json['acctLoggedOnUTC']),
    );
  }

  /// The record as stored. Absent values are left out, as the database would
  /// drop them anyway.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      if (authuid != null) 'authuid': authuid,
      'tipperRole': tipperRole.name,
      if (email != null) 'email': email,
      if (logon != null) 'logon': logon,
      'isAnonymous': isAnonymous,
      if (acctCreatedUTC != null)
        'acctCreatedUTC': acctCreatedUTC!.toUtc().toIso8601String(),
      if (acctLoggedOnUTC != null)
        'acctLoggedOnUTC': acctLoggedOnUTC!.toUtc().toIso8601String(),
    };
  }

  static String? _text(Object? raw) =>
      raw is String && raw.isNotEmpty ? raw : null;

  static DateTime? _time(Object? raw) =>
      raw is String ? DateTime.tryParse(raw) : null;

  static TipperRole _role(Object? raw) {
    for (final role in TipperRole.values) {
      if (role.name == raw) {
        return role;
      }
    }
    return TipperRole.tipper;
  }
}
