import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/platform/age_signal_flow.dart';
import 'package:notes_app/platform/android_age_signal.dart';
import 'package:notes_app/platform/audio_recorder.dart';
import 'package:notes_app/platform/biometric_unlock_store.dart';
import 'package:notes_app/platform/declared_age_range.dart';
import 'package:notes_app/state/app_controller.dart';
import 'package:notes_app/state/app_settings.dart';
import 'package:notes_core/notes_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(AndroidAgeSignalBridge.channelName);

  late Directory root;
  late SettingsStore settingsStore;
  late AgeSignalErrorMemory errorMemory;
  var now = DateTime(2026, 12, 28, 15);

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    root = await Directory.systemTemp.createTemp('android_age_signal_');
    settingsStore = SettingsStore(File('${root.path}/settings.json'));
    await settingsStore.save(const AppSettings(autoLockMinutes: 0));
    errorMemory = AgeSignalErrorMemory();
    now = DateTime(2026, 12, 28, 15);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<Map<String, dynamic>> readSettingsJson() async {
    final file = File('${root.path}/settings.json');
    return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }

  AgeSignalFlow playFlow() {
    return AgeSignalFlow(
      api: const AndroidAgeSignalApi(),
      settingsStore: settingsStore,
      clock: () => now,
      errorMemory: errorMemory,
    );
  }

  void mockPlayChannel({
    required Future<Object?> Function(MethodCall call) handler,
  }) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  void mockFdroidChannel({List<String>? methods}) {
    mockPlayChannel(
      handler: (call) async {
        methods?.add(call.method);
        switch (call.method) {
          case 'isApiAvailable':
            return false;
          case 'isEligibleForAgeFeatures':
          case 'requestAgeRange':
            return <String, Object?>{'outcome': 'unsupportedOS'};
          default:
            return null;
        }
      },
    );
  }

  void mockPlaySuccess({List<String>? methods}) {
    mockPlayChannel(
      handler: (call) async {
        methods?.add(call.method);
        switch (call.method) {
          case 'isApiAvailable':
            return true;
          case 'isEligibleForAgeFeatures':
            return <String, Object?>{'outcome': 'eligible'};
          case 'requestAgeRange':
            return <String, Object?>{
              'outcome': 'requested',
              'ageLower': 13,
              'ageUpper': 15,
              'installId': 'should-never-be-stored',
            };
          default:
            return null;
        }
      },
    );
  }

  group('AndroidAgeSignalBridge', () {
    test(
      'non-Android platforms return unsupportedOS without the channel',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        var invoked = false;
        mockPlayChannel(
          handler: (call) async {
            invoked = true;
            return true;
          },
        );

        const bridge = AndroidAgeSignalBridge();
        expect(await bridge.isApiAvailable(), isFalse);
        expect(
          (await bridge.checkEligibility()).outcome,
          const DeclaredAgeRangeOutcome.unsupportedOS(),
        );
        expect(
          await bridge.requestAgeRange(),
          const DeclaredAgeRangeOutcome.unsupportedOS(),
        );
        expect(invoked, isFalse);
      },
    );

    test(
      'play channel maps a discarded request and drops age fields',
      () async {
        mockPlaySuccess();
        expect(await const AndroidAgeSignalBridge().isApiAvailable(), isTrue);
        expect(
          (await const AndroidAgeSignalBridge().checkEligibility()).isEligible,
          isTrue,
        );
        final outcome = await const AndroidAgeSignalBridge().requestAgeRange();
        expect(outcome, const DeclaredAgeRangeOutcome.requested());
        expect(outcome.lowerBound, isNull);
        expect(outcome.upperBound, isNull);
      },
    );

    test('fdroid channel reports unavailable and unsupportedOS', () async {
      mockFdroidChannel();
      expect(await const AndroidAgeSignalBridge().isApiAvailable(), isFalse);
      expect(
        (await const AndroidAgeSignalBridge().checkEligibility()).outcome,
        const DeclaredAgeRangeOutcome.unsupportedOS(),
      );
      expect(
        await const AndroidAgeSignalBridge().requestAgeRange(),
        const DeclaredAgeRangeOutcome.unsupportedOS(),
      );
    });
  });

  group('AgeSignalFlow through the Android channel', () {
    test(
      'play asks at most once per install and writes only two fields',
      () async {
        final methods = <String>[];
        mockPlaySuccess(methods: methods);
        final before = await readSettingsJson();
        final beforeKeys = before.keys.toSet();

        await playFlow().runAfterUnlock();
        await playFlow().runAfterUnlock();

        expect(methods.where((m) => m == 'requestAgeRange').length, 1);
        final after = await readSettingsJson();
        expect(after.keys.toSet().difference(beforeKeys), {
          'ageSignalRequested',
          'ageSignalRequestedOn',
        });
        expect(after['ageSignalRequested'], isTrue);
        expect(after['ageSignalRequestedOn'], '2026-12-28');
        expect(after.containsKey('ageLower'), isFalse);
        expect(after.containsKey('installId'), isFalse);
        expect(jsonEncode(after).contains('should-never-be-stored'), isFalse);
      },
    );

    test(
      'play records a request for shared, not shared, or verification',
      () async {
        for (final status in ['shared', 'notShared', 'verificationRequired']) {
          await settingsStore.save(const AppSettings(autoLockMinutes: 0));
          mockPlayChannel(
            handler: (call) async {
              switch (call.method) {
                case 'isApiAvailable':
                  return true;
                case 'isEligibleForAgeFeatures':
                  return <String, Object?>{'outcome': 'eligible'};
                case 'requestAgeRange':
                  // Native discards SHARED / NOT_SHARED / VERIFICATION_REQUIRED
                  // and returns only requested. Status stays off the channel.
                  return <String, Object?>{'outcome': 'requested'};
                default:
                  fail('unexpected method ${call.method} for $status');
              }
            },
          );

          await playFlow().runAfterUnlock();
          final json = await readSettingsJson();
          expect(json['ageSignalRequested'], isTrue, reason: status);
          expect(json['ageSignalRequestedOn'], '2026-12-28', reason: status);
          expect(json.containsKey('ageSignalsStatus'), isFalse, reason: status);
          expect(jsonEncode(json).contains(status), isFalse, reason: status);
        }
      },
    );

    test(
      'play error records nothing and retries at most once per day',
      () async {
        var requests = 0;
        mockPlayChannel(
          handler: (call) async {
            switch (call.method) {
              case 'isApiAvailable':
                return true;
              case 'isEligibleForAgeFeatures':
                return <String, Object?>{'outcome': 'eligible'};
              case 'requestAgeRange':
                requests++;
                return <String, Object?>{
                  'outcome': 'error',
                  'code': 'notAvailable',
                };
              default:
                return null;
            }
          },
        );

        await playFlow().runAfterUnlock();
        expect(requests, 1);
        var json = await readSettingsJson();
        expect(json.containsKey('ageSignalRequested'), isFalse);
        expect(json.containsKey('ageSignalRequestedOn'), isFalse);

        await playFlow().runAfterUnlock();
        expect(requests, 1);

        now = DateTime(2026, 12, 29, 9);
        mockPlaySuccess();
        await playFlow().runAfterUnlock();
        json = await readSettingsJson();
        expect(json['ageSignalRequested'], isTrue);
        expect(json['ageSignalRequestedOn'], '2026-12-29');
      },
    );

    test('fdroid is a no-op and writes nothing', () async {
      final methods = <String>[];
      mockFdroidChannel(methods: methods);

      await playFlow().runAfterUnlock();
      await playFlow().runAfterUnlock();

      expect(methods, ['isApiAvailable', 'isApiAvailable']);
      expect(methods.contains('requestAgeRange'), isFalse);
      expect(methods.contains('isEligibleForAgeFeatures'), isFalse);
      final json = await readSettingsJson();
      expect(json.containsKey('ageSignalRequested'), isFalse);
      expect(json.containsKey('ageSignalRequestedOn'), isFalse);
    });

    test(
      'play request stores no age data and logs nothing about age',
      () async {
        mockPlaySuccess();
        final logs = <String>[];
        final originalDebugPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logs.add(message);
        };
        addTearDown(() => debugPrint = originalDebugPrint);

        final printed = <String>[];
        await runZoned(
          () => playFlow().runAfterUnlock(),
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => printed.add(line),
          ),
        );

        const forbidden = <String>[
          'ageLower',
          'ageUpper',
          'installId',
          'ageRangeSource',
          'should-never-be-stored',
          'verificationRequired',
        ];
        await for (final entity in root.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final text = utf8.decode(
            await entity.readAsBytes(),
            allowMalformed: true,
          );
          for (final needle in forbidden) {
            expect(text.contains(needle), isFalse, reason: entity.path);
          }
        }
        final logText = [...logs, ...printed].join('\n');
        for (final needle in forbidden) {
          expect(logText.contains(needle), isFalse);
        }
      },
    );
  });

  group('unlock is not blocked on Android', () {
    Future<AppController> buildController() async {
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
        ageSignalFlow: AgeSignalFlow(
          api: const AndroidAgeSignalApi(),
          settingsStore: settings,
          clock: () => now,
        ),
      );
      await controller.init();
      return controller;
    }

    test(
      'a hanging Android channel call does not delay vault creation',
      () async {
        final hang = Completer<Object?>();
        var invoked = false;
        mockPlayChannel(
          handler: (call) {
            invoked = true;
            return hang.future;
          },
        );

        final controller = await buildController();
        addTearDown(controller.dispose);

        final stopwatch = Stopwatch()..start();
        await controller
            .createVault('passphrase123')
            .timeout(const Duration(seconds: 5));
        stopwatch.stop();

        expect(controller.phase, AppPhase.unlocked);
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
        expect(hang.isCompleted, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(invoked, isTrue);
        hang.complete(false);
      },
    );

    test('a throwing Android channel call does not delay unlock', () async {
      mockPlayChannel(
        handler: (call) async {
          throw PlatformException(code: 'notAvailable', message: 'ignored');
        },
      );

      final settings = SettingsStore(File('${root.path}/settings.json'));
      final controller = await buildController();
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
  });

  group('native flavor sources', () {
    test('play discards the Play response and never opens the store', () {
      final play = File(
        'android/app/src/play/kotlin/co/rorystandley/notes_app/AgeSignalBridge.kt',
      ).readAsStringSync();
      expect(play.contains('requestAgeSignalsAccess'), isTrue);
      expect(play.contains('checkAgeSignals'), isTrue);
      expect(play.contains('ageLower'), isFalse);
      expect(play.contains('ageUpper'), isFalse);
      expect(play.contains('installId'), isFalse);
      expect(play.contains('Intent'), isFalse);
      expect(play.contains('play.google.com'), isFalse);
      expect(
        play.contains('["outcome": "requested"]') ||
            play.contains('"outcome" to "requested"'),
        isTrue,
      );
    });

    test('fdroid handler is unsupported and imports no Play classes', () {
      final fdroid = File(
        'android/app/src/fdroid/kotlin/co/rorystandley/notes_app/AgeSignalBridge.kt',
      ).readAsStringSync();
      expect(fdroid.contains('com.google.android.play'), isFalse);
      expect(fdroid.contains('AgeSignals'), isFalse);
      expect(
        fdroid.contains('isApiAvailable" -> result.success(false)'),
        isTrue,
      );
      expect(fdroid.contains('unsupportedOS'), isTrue);
    });

    test('only the play flavor depends on the Play Age Signals library', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle.contains('create("play")'), isTrue);
      expect(gradle.contains('create("fdroid")'), isTrue);
      expect(
        gradle.contains(
          '"playImplementation"("com.google.android.play:age-signals:0.0.6")',
        ),
        isTrue,
      );
      expect(
        gradle.contains('fdroidImplementation("com.google.android.play'),
        isFalse,
      );
      expect(
        RegExp(
          r'(?<!play)implementation\("com\.google\.android\.play',
        ).hasMatch(gradle),
        isFalse,
      );
    });
  });
}

class _RecordingBiometricStore implements BiometricUnlockStore {
  @override
  Future<BiometricUnlockAvailability> checkAvailability() async {
    return const BiometricUnlockAvailability.unavailable('test');
  }

  @override
  Future<void> saveCachedDek({
    required String vaultBinding,
    required Uint8List dek,
  }) async {}

  @override
  Future<Uint8List?> readCachedDek({required String vaultBinding}) async =>
      null;

  @override
  Future<void> clearCachedDek() async {}
}
