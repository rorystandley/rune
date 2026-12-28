import '../state/app_settings.dart';
import 'declared_age_range.dart';

/// Platform calls used by [AgeSignalFlow].
///
/// iOS uses [DeclaredAgeRangeBridge]. Other platforms report the API as
/// missing. No age data crosses this interface.
abstract class AgeSignalApi {
  Future<bool> isApiAvailable();

  Future<DeclaredAgeRangeEligibility> checkEligibility();

  Future<DeclaredAgeRangeOutcome> requestAgeRange();
}

/// Adapts the iOS Declared Age Range bridge to [AgeSignalApi].
class DeclaredAgeRangeApi implements AgeSignalApi {
  const DeclaredAgeRangeApi([this.bridge = const DeclaredAgeRangeBridge()]);

  final DeclaredAgeRangeBridge bridge;

  @override
  Future<bool> isApiAvailable() => bridge.isApiAvailable();

  @override
  Future<DeclaredAgeRangeEligibility> checkEligibility() =>
      bridge.checkEligibility();

  @override
  Future<DeclaredAgeRangeOutcome> requestAgeRange() => bridge.requestAgeRange();
}

/// Process-local memory of the last age-signal error day.
///
/// Errors are never written to disk. A new process starts empty, so a later
/// launch may retry; within one process the flow retries at most once per day.
class AgeSignalErrorMemory {
  String? lastErrorDay;
}

/// Asks for an age signal once where the OS says it is required.
///
/// Call [runAfterUnlock] only after the vault is created or unlocked. The
/// caller must not await this on the unlock path. The response is discarded.
/// On success the only persisted fields are [AppSettings.ageSignalRequested]
/// and [AppSettings.ageSignalRequestedOn].
class AgeSignalFlow {
  AgeSignalFlow({
    required this.api,
    required this.settingsStore,
    DateTime Function()? clock,
    AgeSignalErrorMemory? errorMemory,
  }) : clock = clock ?? DateTime.now,
       errorMemory = errorMemory ?? AgeSignalErrorMemory();

  final AgeSignalApi api;
  final SettingsStore settingsStore;
  final DateTime Function() clock;
  final AgeSignalErrorMemory errorMemory;

  bool _ranThisLaunch = false;
  Future<void>? _inFlight;

  /// Runs the eligibility / request sequence at most once per launch.
  ///
  /// Safe to call more than once: later calls in the same launch return
  /// immediately. Failures are swallowed so unlock is never affected.
  Future<void> runAfterUnlock() {
    return _inFlight ??= _run().whenComplete(() {
      _inFlight = null;
    });
  }

  Future<void> _run() async {
    try {
      if (_ranThisLaunch) return;

      final settings = await settingsStore.load();
      if (settings.ageSignalRequested) {
        _ranThisLaunch = true;
        return;
      }

      final today = ageSignalDay(clock());
      if (errorMemory.lastErrorDay == today) {
        return;
      }

      if (!await api.isApiAvailable()) {
        _ranThisLaunch = true;
        return;
      }

      _ranThisLaunch = true;
      final eligibility = await api.checkEligibility();
      if (eligibility.isEligible) {
        final outcome = await api.requestAgeRange();
        if (outcome.kind == DeclaredAgeRangeOutcomeKind.requested) {
          await _recordRequested(today);
          return;
        }
        if (outcome.kind == DeclaredAgeRangeOutcomeKind.error) {
          errorMemory.lastErrorDay = today;
        }
        return;
      }

      if (eligibility.outcome?.kind == DeclaredAgeRangeOutcomeKind.error) {
        errorMemory.lastErrorDay = today;
      }
    } catch (_) {
      errorMemory.lastErrorDay = ageSignalDay(clock());
    }
  }

  Future<void> _recordRequested(String day) async {
    final current = await settingsStore.load();
    if (current.ageSignalRequested) return;
    await settingsStore.save(
      current.copyWith(ageSignalRequested: true, ageSignalRequestedOn: day),
    );
  }
}

/// Local calendar day as `YYYY-MM-DD`.
String ageSignalDay(DateTime time) {
  final local = time.toLocal();
  final year = local.year.toString().padLeft(4, '0');
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}
