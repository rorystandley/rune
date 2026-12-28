import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'declared_age_range.dart';

/// Dart wrapper around the Android age-signal method channel.
///
/// The `play` flavor asks Play Age Signals and discards the response. The
/// `fdroid` flavor reports the API as missing. Age bounds never cross this
/// channel. Launch and unlock do not call this type.
class AndroidAgeSignalBridge {
  const AndroidAgeSignalBridge({this.channel});

  static const String channelName = 'rune/age_signal';

  final MethodChannel? channel;

  MethodChannel get _methodChannel =>
      channel ?? const MethodChannel(channelName);

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  /// Whether this Android flavor can request an age signal.
  Future<bool> isApiAvailable() async {
    if (!_isAndroid) return false;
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

  /// Play has no separate eligibility gate. The native `play` handler
  /// reports eligible; `fdroid` reports unsupported.
  Future<DeclaredAgeRangeEligibility> checkEligibility() async {
    if (!_isAndroid) {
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

  /// Asks Play for age-signal access and discards the response.
  ///
  /// Shared, not shared, and verification-required all map to
  /// [DeclaredAgeRangeOutcome.requested]. Age bounds never appear here.
  Future<DeclaredAgeRangeOutcome> requestAgeRange() async {
    if (!_isAndroid) {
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

String _sanitizeErrorCode(String code) {
  final trimmed = code.trim();
  if (trimmed.isEmpty) return 'unknown';
  final valid = RegExp(r'^[A-Za-z][A-Za-z0-9_]*$');
  if (!valid.hasMatch(trimmed)) return 'unknown';
  return trimmed;
}
