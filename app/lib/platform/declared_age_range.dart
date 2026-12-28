import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Outcome of a Declared Age Range bridge call.
///
/// Age range bounds and the declaration source are discarded in Swift and
/// never stored on this type. [lowerBound], [upperBound], and [declaration]
/// exist only so tests can assert they stay empty. They are never populated.
class DeclaredAgeRangeOutcome {
  const DeclaredAgeRangeOutcome.unsupportedOS()
    : kind = DeclaredAgeRangeOutcomeKind.unsupportedOS,
      errorCode = null;

  const DeclaredAgeRangeOutcome.notEligible()
    : kind = DeclaredAgeRangeOutcomeKind.notEligible,
      errorCode = null;

  const DeclaredAgeRangeOutcome.requested()
    : kind = DeclaredAgeRangeOutcomeKind.requested,
      errorCode = null;

  const DeclaredAgeRangeOutcome.error(this.errorCode)
    : kind = DeclaredAgeRangeOutcomeKind.error;

  final DeclaredAgeRangeOutcomeKind kind;
  final String? errorCode;

  /// Never populated. Age bounds never cross the platform channel.
  int? get lowerBound => null;

  /// Never populated. Age bounds never cross the platform channel.
  int? get upperBound => null;

  /// Never populated. Declaration source never crosses the platform channel.
  String? get declaration => null;

  @override
  bool operator ==(Object other) {
    return other is DeclaredAgeRangeOutcome &&
        other.kind == kind &&
        other.errorCode == errorCode;
  }

  @override
  int get hashCode => Object.hash(kind, errorCode);

  @override
  String toString() {
    if (kind == DeclaredAgeRangeOutcomeKind.error) {
      return 'DeclaredAgeRangeOutcome.error($errorCode)';
    }
    return 'DeclaredAgeRangeOutcome.${kind.name}';
  }
}

enum DeclaredAgeRangeOutcomeKind {
  unsupportedOS,
  notEligible,
  requested,
  error,
}

/// Result of [DeclaredAgeRangeBridge.checkEligibility].
///
/// When [isEligible] is true, [outcome] is null. Failures use the same
/// outcome values as the rest of the bridge. No age data is included.
class DeclaredAgeRangeEligibility {
  const DeclaredAgeRangeEligibility.eligible()
    : isEligible = true,
      outcome = null;

  const DeclaredAgeRangeEligibility.outcome(this.outcome) : isEligible = false;

  final bool isEligible;
  final DeclaredAgeRangeOutcome? outcome;
}

/// Maps a raw channel payload to a [DeclaredAgeRangeOutcome].
///
/// Unknown strings, null, wrong types, and maps without a recognised
/// `outcome` become `error` with code `malformed`. Extra keys such as age
/// bounds are ignored and never copied onto the result.
DeclaredAgeRangeOutcome mapDeclaredAgeRangeOutcome(Object? payload) {
  if (payload is String) {
    return _outcomeFromName(payload, code: null);
  }
  if (payload is Map) {
    final outcome = payload['outcome'];
    if (outcome is! String) {
      return const DeclaredAgeRangeOutcome.error('malformed');
    }
    final rawCode = payload['code'];
    final code = rawCode is String ? _sanitizeErrorCode(rawCode) : null;
    return _outcomeFromName(outcome, code: code);
  }
  return const DeclaredAgeRangeOutcome.error('malformed');
}

DeclaredAgeRangeOutcome _outcomeFromName(String name, {required String? code}) {
  switch (name) {
    case 'unsupportedOS':
      return const DeclaredAgeRangeOutcome.unsupportedOS();
    case 'notEligible':
      return const DeclaredAgeRangeOutcome.notEligible();
    case 'requested':
      return const DeclaredAgeRangeOutcome.requested();
    case 'error':
      return DeclaredAgeRangeOutcome.error(code ?? 'unknown');
    default:
      return const DeclaredAgeRangeOutcome.error('malformed');
  }
}

String _sanitizeErrorCode(String code) {
  final trimmed = code.trim();
  if (trimmed.isEmpty) return 'unknown';
  final valid = RegExp(r'^[A-Za-z][A-Za-z0-9_]*$');
  if (!valid.hasMatch(trimmed)) return 'unknown';
  return trimmed;
}

/// Dart wrapper around the iOS Declared Age Range method channel.
///
/// Launch and the unlock path do not call this type. After the vault is
/// created or unlocked, [AgeSignalFlow] may call it without blocking access
/// to notes. Tests and [debugRequestDeclaredAgeRange] may also call it.
class DeclaredAgeRangeBridge {
  const DeclaredAgeRangeBridge({this.channel});

  static const String channelName = 'rune/declared_age_range';

  final MethodChannel? channel;

  MethodChannel get _methodChannel =>
      channel ?? const MethodChannel(channelName);

  bool get _isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether the Declared Age Range API exists on this OS version.
  Future<bool> isApiAvailable() async {
    if (!_isIOS) return false;
    try {
      final result = await _methodChannel.invokeMethod<Object?>(
        'isApiAvailable',
      );
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Calls `AgeRangeService.shared.isEligibleForAgeFeatures` on iOS 26.2+.
  Future<DeclaredAgeRangeEligibility> checkEligibility() async {
    if (!_isIOS) {
      return const DeclaredAgeRangeEligibility.outcome(
        DeclaredAgeRangeOutcome.unsupportedOS(),
      );
    }
    try {
      final result = await _methodChannel.invokeMethod<Object?>(
        'isEligibleForAgeFeatures',
      );
      if (result is Map && result['outcome'] == 'eligible') {
        return const DeclaredAgeRangeEligibility.eligible();
      }
      return DeclaredAgeRangeEligibility.outcome(
        mapDeclaredAgeRangeOutcome(result),
      );
    } on MissingPluginException {
      return const DeclaredAgeRangeEligibility.outcome(
        DeclaredAgeRangeOutcome.error('missingPlugin'),
      );
    } on PlatformException catch (error) {
      return DeclaredAgeRangeEligibility.outcome(
        DeclaredAgeRangeOutcome.error(_sanitizeErrorCode(error.code)),
      );
    }
  }

  /// Calls `requestAgeRange` with gates 13, 16 and 18.
  ///
  /// A system response, whether the person shared or declined, maps to
  /// [DeclaredAgeRangeOutcome.requested]. Age bounds never appear here.
  Future<DeclaredAgeRangeOutcome> requestAgeRange() async {
    if (!_isIOS) {
      return const DeclaredAgeRangeOutcome.unsupportedOS();
    }
    try {
      final result = await _methodChannel.invokeMethod<Object?>(
        'requestAgeRange',
      );
      return mapDeclaredAgeRangeOutcome(result);
    } on MissingPluginException {
      return const DeclaredAgeRangeOutcome.error('missingPlugin');
    } on PlatformException catch (error) {
      return DeclaredAgeRangeOutcome.error(_sanitizeErrorCode(error.code));
    }
  }
}

/// Debug-only hook for manual checks. Release builds refuse to call the API.
Future<DeclaredAgeRangeOutcome> debugRequestDeclaredAgeRange({
  DeclaredAgeRangeBridge bridge = const DeclaredAgeRangeBridge(),
}) {
  if (kReleaseMode) {
    return Future<DeclaredAgeRangeOutcome>.value(
      const DeclaredAgeRangeOutcome.error('debugHookDisabled'),
    );
  }
  return bridge.requestAgeRange();
}
