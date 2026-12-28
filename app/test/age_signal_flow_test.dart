import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/platform/age_signal_flow.dart';
import 'package:notes_app/platform/audio_recorder.dart';
import 'package:notes_app/platform/biometric_unlock_store.dart';
import 'package:notes_app/platform/declared_age_range.dart';
import 'package:notes_app/state/app_controller.dart';
import 'package:notes_app/state/app_settings.dart';
import 'package:notes_core/notes_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late SettingsStore settingsStore;
  late _FakeAgeSignalApi api;
  late AgeSignalErrorMemory errorMemory;
  var now = DateTime(2026, 12, 28, 15);

  AgeSignalFlow buildFlow() {
    return AgeSignalFlow(
      api: api,
      settingsStore: settingsStore,
      clock: () => now,
      errorMemory: errorMemory,
    );
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('age_signal_flow_');
    settingsStore = SettingsStore(File('${root.path}/settings.json'));
    await settingsStore.save(const AppSettings(autoLockMinutes: 0));
    api = _FakeAgeSignalApi();
    errorMemory = AgeSignalErrorMemory();
    now = DateTime(2026, 12, 28, 15);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(DeclaredAgeRangeBridge.channelName),
          null,
        );
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<Map<String, dynamic>> readSettingsJson() async {
    final file = File('${root.path}/settings.json');
    return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }

  group('AgeSignalFlow', () {
    test('unsupported OS is a no-op and never requests', () async {
      api.available = false;

      await buildFlow().runAfterUnlock();

      expect(api.availabilityCalls, 1);
      expect(api.eligibilityCalls, 0);
      expect(api.requestCalls, 0);
      final json = await readSettingsJson();
      expect(json.containsKey('ageSignalRequested'), isFalse);
      expect(json.containsKey('ageSignalRequestedOn'), isFalse);
    });

    test('non-iOS platforms never request', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      var invoked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(DeclaredAgeRangeBridge.channelName),
            (call) async {
              invoked = true;
              return <String, Object?>{'outcome': 'requested'};
            },
          );

      final flow = AgeSignalFlow(
        api: const DeclaredAgeRangeApi(),
        settingsStore: settingsStore,
        clock: () => now,
      );
      await flow.runAfterUnlock();

      expect(invoked, isFalse);
      final json = await readSettingsJson();
      expect(json.containsKey('ageSignalRequested'), isFalse);
    });

    test('not eligible records nothing and never requests', () async {
      api.eligibility = const DeclaredAgeRangeEligibility.outcome(
        DeclaredAgeRangeOutcome.notEligible(),
      );

      await buildFlow().runAfterUnlock();

      expect(api.eligibilityCalls, 1);
      expect(api.requestCalls, 0);
      final json = await readSettingsJson();
      expect(json.containsKey('ageSignalRequested'), isFalse);
      expect(json.containsKey('ageSignalRequestedOn'), isFalse);
    });

    test('eligible and shared records only that a request was made', () async {
      api.eligibility = const DeclaredAgeRangeEligibility.eligible();
      api.requestOutcome = const DeclaredAgeRangeOutcome.requested();

      await buildFlow().runAfterUnlock();

      expect(api.requestCalls, 1);
      final json = await readSettingsJson();
      expect(json['ageSignalRequested'], isTrue);
      expect(json['ageSignalRequestedOn'], '2026-12-28');
    });

    test(
      'eligible and declined records only that a request was made',
      () async {
        // Shared and declined both arrive as requested; the bridge discards
        // which one it was.
        api.eligibility = const DeclaredAgeRangeEligibility.eligible();
        api.requestOutcome = const DeclaredAgeRangeOutcome.requested();

        await buildFlow().runAfterUnlock();

        expect(api.requestCalls, 1);
        final json = await readSettingsJson();
        expect(json['ageSignalRequested'], isTrue);
        expect(json['ageSignalRequestedOn'], '2026-12-28');
        expect(json.containsKey('outcome'), isFalse);
        expect(json.containsKey('declined'), isFalse);
      },
    );

    test(
      'eligibility error records nothing and retries at most once per day',
      () async {
        api.eligibility = const DeclaredAgeRangeEligibility.outcome(
          DeclaredAgeRangeOutcome.error('notAvailable'),
        );

        await buildFlow().runAfterUnlock();
        expect(api.eligibilityCalls, 1);
        expect(api.requestCalls, 0);
        var json = await readSettingsJson();
        expect(json.containsKey('ageSignalRequested'), isFalse);
        expect(json.containsKey('ageSignalRequestedOn'), isFalse);

        await buildFlow().runAfterUnlock();
        expect(api.eligibilityCalls, 1);
        expect(api.requestCalls, 0);
        json = await readSettingsJson();
        expect(json.containsKey('ageSignalRequested'), isFalse);

        now = DateTime(2026, 12, 29, 9);
        api.eligibility = const DeclaredAgeRangeEligibility.eligible();
        api.requestOutcome = const DeclaredAgeRangeOutcome.requested();
        await buildFlow().runAfterUnlock();
        expect(api.eligibilityCalls, 2);
        expect(api.requestCalls, 1);
        json = await readSettingsJson();
        expect(json['ageSignalRequested'], isTrue);
        expect(json['ageSignalRequestedOn'], '2026-12-29');
      },
    );

    test(
      'request error records nothing and retries at most once per day',
      () async {
        api.eligibility = const DeclaredAgeRangeEligibility.eligible();
        api.requestOutcome = const DeclaredAgeRangeOutcome.error(
          'notAvailable',
        );

        await buildFlow().runAfterUnlock();
        expect(api.requestCalls, 1);
        var json = await readSettingsJson();
        expect(json.containsKey('ageSignalRequested'), isFalse);
        expect(json.containsKey('ageSignalRequestedOn'), isFalse);

        await buildFlow().runAfterUnlock();
        expect(api.requestCalls, 1);
        json = await readSettingsJson();
        expect(json.containsKey('ageSignalRequested'), isFalse);

        now = DateTime(2026, 12, 29, 9);
        api.requestOutcome = const DeclaredAgeRangeOutcome.requested();
        await buildFlow().runAfterUnlock();
        expect(api.requestCalls, 2);
        json = await readSettingsJson();
        expect(json['ageSignalRequested'], isTrue);
        expect(json['ageSignalRequestedOn'], '2026-12-29');
      },
    );

    test('already requested never calls the API again', () async {
      await settingsStore.save(
        const AppSettings(
          autoLockMinutes: 0,
          ageSignalRequested: true,
          ageSignalRequestedOn: '2026-12-01',
        ),
      );
      api.eligibility = const DeclaredAgeRangeEligibility.eligible();
      api.requestOutcome = const DeclaredAgeRangeOutcome.requested();

      await buildFlow().runAfterUnlock();
      await buildFlow().runAfterUnlock();

      expect(api.availabilityCalls, 0);
      expect(api.eligibilityCalls, 0);
      expect(api.requestCalls, 0);
    });

    test('eligibility is checked at most once per launch', () async {
      api.eligibility = const DeclaredAgeRangeEligibility.outcome(
        DeclaredAgeRangeOutcome.notEligible(),
      );
      final flow = buildFlow();

      await flow.runAfterUnlock();
      await flow.runAfterUnlock();
      await flow.runAfterUnlock();

      expect(api.eligibilityCalls, 1);
      expect(api.requestCalls, 0);

      // A later launch may check again, because nothing was recorded.
      await buildFlow().runAfterUnlock();
      expect(api.eligibilityCalls, 2);
      expect(api.requestCalls, 0);
    });
  });

  group('privacy', () {
    test(
      'settings.json gains only the two request fields and nothing else stores age data',
      () async {
        final before = await readSettingsJson();
        final beforeKeys = before.keys.toSet();

        api.eligibility = const DeclaredAgeRangeEligibility.eligible();
        api.requestOutcome = const DeclaredAgeRangeOutcome.requested();

        final logs = <String>[];
        final originalDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logs.add(message);
        };
        addTearDown(() => debugPrint = originalDebugPrint);

        final printed = <String>[];
        await runZoned(
          () => buildFlow().runAfterUnlock(),
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => printed.add(line),
          ),
        );

        final after = await readSettingsJson();
        final gained = after.keys.toSet().difference(beforeKeys);
        expect(gained, {'ageSignalRequested', 'ageSignalRequestedOn'});
        expect(after['ageSignalRequested'], isA<bool>());
        expect(after['ageSignalRequested'], isTrue);
        expect(after['ageSignalRequestedOn'], isA<String>());
        expect(
          after['ageSignalRequestedOn'],
          matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
        );
        for (final key in beforeKeys) {
          expect(after[key], before[key]);
        }

        const forbidden = <String>[
          'lowerBound',
          'upperBound',
          'ageRangeDeclaration',
          'selfDeclared',
          'guardianDeclared',
          'declinedSharing',
          'birthDate',
          'ageBracket',
        ];
        final settingsText = jsonEncode(after);
        for (final needle in forbidden) {
          expect(settingsText.contains(needle), isFalse);
        }

        await for (final entity in root.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final bytes = await entity.readAsBytes();
          final text = utf8.decode(bytes, allowMalformed: true);
          for (final needle in forbidden) {
            expect(
              text.contains(needle),
              isFalse,
              reason: '${entity.path} must not contain $needle',
            );
          }
        }

        final logText = [...logs, ...printed].join('\n');
        for (final needle in forbidden) {
          expect(logText.contains(needle), isFalse);
        }
        expect(logText.contains('ageSignal'), isFalse);
      },
    );

    test(
      'a later preference save keeps only the two recorded fields',
      () async {
        api.eligibility = const DeclaredAgeRangeEligibility.eligible();
        api.requestOutcome = const DeclaredAgeRangeOutcome.requested();
        await buildFlow().runAfterUnlock();

        final loaded = await settingsStore.load();
        await settingsStore.save(loaded.copyWith(autoLockMinutes: 15));

        final json = await readSettingsJson();
        expect(json['autoLockMinutes'], 15);
        expect(json['ageSignalRequested'], isTrue);
        expect(json['ageSignalRequestedOn'], '2026-12-28');
        expect(json.containsKey('lowerBound'), isFalse);
      },
    );
  });

  group('unlock is not blocked', () {
    const channel = MethodChannel(DeclaredAgeRangeBridge.channelName);

    Future<AppController> buildController({AgeSignalFlow? flow}) async {
      final settings = SettingsStore(File('${root.path}/settings.json'));
      await settings.save(const AppSettings(autoLockMinutes: 0));
      final controller = AppController(
        vaultDir: Directory('${root.path}/vault'),
        audioTempDir: Directory('${root.path}/audio'),
        exportsDir: Directory('${root.path}/exports'),
        settingsStore: settings,
        transcription: const StubTranscriptionService(),
        recorder: const UnavailableAudioRecorder(),
        biometricUnlockStore: _RecordingBiometricStore(),
        createKdfParams: CryptoService().newKdfParams(
          memoryKiB: 256,
          iterations: 1,
          parallelism: 1,
        ),
        ageSignalFlow: flow,
      );
      await controller.init();
      return controller;
    }

    test('createVault does not call the API before the vault exists', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      var invoked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            invoked = true;
            return true;
          });

      final controller = await buildController();
      addTearDown(controller.dispose);

      expect(controller.phase, AppPhase.needsCreation);
      expect(invoked, isFalse);
    });

    test('a hanging channel call does not delay vault creation', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final hang = Completer<Object?>();
      var invoked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) {
            invoked = true;
            return hang.future;
          });

      final controller = await buildController(
        flow: AgeSignalFlow(
          api: const DeclaredAgeRangeApi(),
          settingsStore: SettingsStore(File('${root.path}/settings.json')),
          clock: () => now,
        ),
      );
      addTearDown(controller.dispose);

      final stopwatch = Stopwatch()..start();
      await controller
          .createVault('passphrase123')
          .timeout(const Duration(seconds: 5));
      stopwatch.stop();

      expect(controller.phase, AppPhase.unlocked);
      expect(controller.vault.isUnlocked, isTrue);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(hang.isCompleted, isFalse);
      // The request may start after unlock; it must not have gated create.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(invoked, isTrue);
      hang.complete(false);
    });

    test('a throwing channel call does not delay unlock', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: 'notAvailable', message: 'ignored');
          });

      final settings = SettingsStore(File('${root.path}/settings.json'));
      final controller = await buildController(
        flow: AgeSignalFlow(
          api: const DeclaredAgeRangeApi(),
          settingsStore: settings,
          clock: () => now,
        ),
      );
      addTearDown(controller.dispose);

      await controller.createVault('passphrase123');
      expect(controller.phase, AppPhase.unlocked);
      controller.lock();

      final stopwatch = Stopwatch()..start();
      expect(
        await controller
            .unlock('passphrase123')
            .timeout(const Duration(seconds: 5)),
        isTrue,
      );
      stopwatch.stop();
      expect(controller.phase, AppPhase.unlocked);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));

      await Future<void>.delayed(const Duration(milliseconds: 50));
      final json =
          jsonDecode(await settings.file.readAsString())
              as Map<String, dynamic>;
      expect(json.containsKey('ageSignalRequested'), isFalse);
    });

    test('wrong passphrase does not start the age-signal flow', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      var invoked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            invoked = true;
            return true;
          });

      final controller = await buildController(
        flow: AgeSignalFlow(
          api: const DeclaredAgeRangeApi(),
          settingsStore: SettingsStore(File('${root.path}/settings.json')),
        ),
      );
      addTearDown(controller.dispose);
      await controller.createVault('passphrase123');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      invoked = false;
      controller.lock();

      expect(await controller.unlock('wrong-passphrase'), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.phase, AppPhase.locked);
      expect(invoked, isFalse);
    });

    test('biometric keychain writes contain no age data', () async {
      api.eligibility = const DeclaredAgeRangeEligibility.eligible();
      api.requestOutcome = const DeclaredAgeRangeOutcome.requested();
      final biometrics = _RecordingBiometricStore();
      final settings = SettingsStore(File('${root.path}/settings.json'));
      await settings.save(const AppSettings(autoLockMinutes: 0));
      final controller = AppController(
        vaultDir: Directory('${root.path}/vault'),
        audioTempDir: Directory('${root.path}/audio'),
        exportsDir: Directory('${root.path}/exports'),
        settingsStore: settings,
        transcription: const StubTranscriptionService(),
        recorder: const UnavailableAudioRecorder(),
        biometricUnlockStore: biometrics,
        createKdfParams: CryptoService().newKdfParams(
          memoryKiB: 256,
          iterations: 1,
          parallelism: 1,
        ),
        ageSignalFlow: buildFlow(),
      );
      addTearDown(controller.dispose);
      await controller.init();
      await controller.createVault('passphrase123');
      await controller.ageSignalFlow.runAfterUnlock();

      expect(api.requestCalls, 1);
      expect(biometrics.savedDek, isNull);
      final json =
          jsonDecode(await settings.file.readAsString())
              as Map<String, dynamic>;
      expect(json['ageSignalRequested'], isTrue);
      expect(json.containsKey('lowerBound'), isFalse);
    });
  });
}

class _FakeAgeSignalApi implements AgeSignalApi {
  bool available = true;
  DeclaredAgeRangeEligibility eligibility =
      const DeclaredAgeRangeEligibility.eligible();
  DeclaredAgeRangeOutcome requestOutcome =
      const DeclaredAgeRangeOutcome.requested();

  int availabilityCalls = 0;
  int eligibilityCalls = 0;
  int requestCalls = 0;

  @override
  Future<bool> isApiAvailable() async {
    availabilityCalls++;
    return available;
  }

  @override
  Future<DeclaredAgeRangeEligibility> checkEligibility() async {
    eligibilityCalls++;
    return eligibility;
  }

  @override
  Future<DeclaredAgeRangeOutcome> requestAgeRange() async {
    requestCalls++;
    return requestOutcome;
  }
}

class _RecordingBiometricStore implements BiometricUnlockStore {
  Uint8List? savedDek;
  String? savedBinding;

  @override
  Future<BiometricUnlockAvailability> checkAvailability() async {
    return const BiometricUnlockAvailability.unavailable('test');
  }

  @override
  Future<void> saveCachedDek({
    required String vaultBinding,
    required Uint8List dek,
  }) async {
    savedBinding = vaultBinding;
    savedDek = Uint8List.fromList(dek);
  }

  @override
  Future<Uint8List?> readCachedDek({required String vaultBinding}) async =>
      savedDek;

  @override
  Future<void> clearCachedDek() async {
    savedDek = null;
    savedBinding = null;
  }
}
