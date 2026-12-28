import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show ThemeMode;

const Object _unchanged = Object();

/// Non-sensitive application preferences.
///
/// Stored UNENCRYPTED in `settings.json` because it contains no secrets — only
/// a lock timeout and a couple of toggles. This is documented in PRIVACY.md so
/// the choice is explicit rather than hidden.
class AppSettings {
  const AppSettings({
    this.autoLockMinutes = 5,
    this.lockOnBackground = true,
    this.keepAudioByDefault = false,
    this.biometricUnlockEnabled = false,
    this.biometricUnlockVaultBinding,
    this.themeMode = ThemeMode.system,
    this.textScale = 1.0,
    this.ageSignalRequested = false,
    this.ageSignalRequestedOn,
  });

  /// Bounds for the in-app reading text size. Kept modest so the layout stays
  /// intact at either extreme.
  static const double minTextScale = 0.85;
  static const double maxTextScale = 1.40;

  /// Inactivity timeout before auto-lock. 0 disables the timer.
  final int autoLockMinutes;

  /// Lock when the app is sent to the background.
  final bool lockOnBackground;

  /// Whether to keep the raw audio file after transcription. Defaults to false
  /// (privacy-first: discard the recording).
  final bool keepAudioByDefault;

  /// Opt-in toggle for caching the vault DEK behind platform authentication.
  final bool biometricUnlockEnabled;

  /// Non-secret binding for the vault header the cached DEK belongs to.
  final String? biometricUnlockVaultBinding;

  /// Light / Dark / System app theme. Defaults to following the OS.
  final ThemeMode themeMode;

  /// Reading text-size multiplier applied app-wide, in
  /// [minTextScale]..[maxTextScale]. 1.0 is the default size.
  final double textScale;

  /// True after this install has completed an age-signal request.
  ///
  /// Stores only that a request was made. No age bracket, bounds, birth date,
  /// declaration source, or share/decline outcome is kept.
  final bool ageSignalRequested;

  /// Day the request was recorded, as `YYYY-MM-DD`. Null until a request
  /// has been recorded. Day precision only.
  final String? ageSignalRequestedOn;

  AppSettings copyWith({
    int? autoLockMinutes,
    bool? lockOnBackground,
    bool? keepAudioByDefault,
    bool? biometricUnlockEnabled,
    Object? biometricUnlockVaultBinding = _unchanged,
    ThemeMode? themeMode,
    double? textScale,
    bool? ageSignalRequested,
    Object? ageSignalRequestedOn = _unchanged,
  }) => AppSettings(
    autoLockMinutes: autoLockMinutes ?? this.autoLockMinutes,
    lockOnBackground: lockOnBackground ?? this.lockOnBackground,
    keepAudioByDefault: keepAudioByDefault ?? this.keepAudioByDefault,
    biometricUnlockEnabled:
        biometricUnlockEnabled ?? this.biometricUnlockEnabled,
    biometricUnlockVaultBinding:
        identical(biometricUnlockVaultBinding, _unchanged)
        ? this.biometricUnlockVaultBinding
        : biometricUnlockVaultBinding as String?,
    themeMode: themeMode ?? this.themeMode,
    textScale: textScale == null
        ? this.textScale
        : textScale.clamp(minTextScale, maxTextScale),
    ageSignalRequested: ageSignalRequested ?? this.ageSignalRequested,
    ageSignalRequestedOn: identical(ageSignalRequestedOn, _unchanged)
        ? this.ageSignalRequestedOn
        : ageSignalRequestedOn as String?,
  );

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{
      'autoLockMinutes': autoLockMinutes,
      'lockOnBackground': lockOnBackground,
      'keepAudioByDefault': keepAudioByDefault,
      'biometricUnlockEnabled': biometricUnlockEnabled,
      'biometricUnlockVaultBinding': biometricUnlockVaultBinding,
      'themeMode': themeMode.name,
      'textScale': textScale,
    };
    // Written only after a completed request, and only these two keys.
    if (ageSignalRequested) {
      json['ageSignalRequested'] = true;
      if (ageSignalRequestedOn != null) {
        json['ageSignalRequestedOn'] = ageSignalRequestedOn;
      }
    }
    return json;
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    autoLockMinutes: (json['autoLockMinutes'] as int?) ?? 5,
    lockOnBackground: (json['lockOnBackground'] as bool?) ?? true,
    keepAudioByDefault: (json['keepAudioByDefault'] as bool?) ?? false,
    biometricUnlockEnabled: (json['biometricUnlockEnabled'] as bool?) ?? false,
    biometricUnlockVaultBinding: json['biometricUnlockVaultBinding'] as String?,
    themeMode: _themeModeFromName(json['themeMode'] as String?),
    textScale: ((json['textScale'] as num?)?.toDouble() ?? 1.0).clamp(
      minTextScale,
      maxTextScale,
    ),
    ageSignalRequested: json['ageSignalRequested'] == true,
    ageSignalRequestedOn: _ageSignalDay(json['ageSignalRequestedOn']),
  );

  static ThemeMode _themeModeFromName(String? name) {
    for (final mode in ThemeMode.values) {
      if (mode.name == name) return mode;
    }
    return ThemeMode.system;
  }

  static final RegExp _dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static String? _ageSignalDay(Object? value) {
    if (value is! String) return null;
    if (!_dayPattern.hasMatch(value)) return null;
    return value;
  }
}

/// Reads/writes [AppSettings] to a JSON file. Tolerant of a missing/corrupt
/// file (falls back to defaults) so a bad settings file can never lock the
/// user out of their notes.
class SettingsStore {
  SettingsStore(this.file);

  final File file;

  Future<AppSettings> load() async {
    try {
      if (!await file.exists()) return const AppSettings();
      return AppSettings.fromJson(
        jsonDecode(await file.readAsString()) as Map<String, dynamic>,
      );
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    await file.parent.create(recursive: true);
    // A concurrent preference write must not drop a request that was already
    // recorded. The two age-signal keys are the only extra fields allowed.
    var toWrite = settings;
    if (!settings.ageSignalRequested) {
      final existing = await load();
      if (existing.ageSignalRequested) {
        toWrite = settings.copyWith(
          ageSignalRequested: true,
          ageSignalRequestedOn: existing.ageSignalRequestedOn,
        );
      }
    }
    await file.writeAsString(jsonEncode(toWrite.toJson()), flush: true);
  }
}
