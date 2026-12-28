import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/platform/declared_age_range.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(DeclaredAgeRangeBridge.channelName);

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('mapDeclaredAgeRangeOutcome', () {
    test('maps unsupportedOS', () {
      expect(
        mapDeclaredAgeRangeOutcome('unsupportedOS'),
        const DeclaredAgeRangeOutcome.unsupportedOS(),
      );
      expect(
        mapDeclaredAgeRangeOutcome(<String, Object?>{
          'outcome': 'unsupportedOS',
        }),
        const DeclaredAgeRangeOutcome.unsupportedOS(),
      );
    });

    test('maps notEligible', () {
      expect(
        mapDeclaredAgeRangeOutcome('notEligible'),
        const DeclaredAgeRangeOutcome.notEligible(),
      );
      expect(
        mapDeclaredAgeRangeOutcome(<String, Object?>{'outcome': 'notEligible'}),
        const DeclaredAgeRangeOutcome.notEligible(),
      );
    });

    test('maps requested', () {
      expect(
        mapDeclaredAgeRangeOutcome('requested'),
        const DeclaredAgeRangeOutcome.requested(),
      );
      expect(
        mapDeclaredAgeRangeOutcome(<String, Object?>{'outcome': 'requested'}),
        const DeclaredAgeRangeOutcome.requested(),
      );
    });

    test('maps error with a non-identifying code', () {
      expect(
        mapDeclaredAgeRangeOutcome(<String, Object?>{
          'outcome': 'error',
          'code': 'notAvailable',
        }),
        const DeclaredAgeRangeOutcome.error('notAvailable'),
      );
    });

    test('maps error without a code to a generic code', () {
      expect(
        mapDeclaredAgeRangeOutcome(<String, Object?>{'outcome': 'error'}),
        const DeclaredAgeRangeOutcome.error('unknown'),
      );
    });

    test('maps null to error', () {
      expect(
        mapDeclaredAgeRangeOutcome(null),
        const DeclaredAgeRangeOutcome.error('malformed'),
      );
    });

    test('maps a wrong type to error', () {
      expect(
        mapDeclaredAgeRangeOutcome(42),
        const DeclaredAgeRangeOutcome.error('malformed'),
      );
      expect(
        mapDeclaredAgeRangeOutcome(true),
        const DeclaredAgeRangeOutcome.error('malformed'),
      );
      expect(
        mapDeclaredAgeRangeOutcome(<Object?>['requested']),
        const DeclaredAgeRangeOutcome.error('malformed'),
      );
    });

    test('maps an unknown string to error', () {
      expect(
        mapDeclaredAgeRangeOutcome('sharing'),
        const DeclaredAgeRangeOutcome.error('malformed'),
      );
      expect(
        mapDeclaredAgeRangeOutcome(<String, Object?>{'outcome': 'declined'}),
        const DeclaredAgeRangeOutcome.error('malformed'),
      );
    });

    test(
      'maps a payload with age bounds to requested and drops the bounds',
      () {
        final outcome = mapDeclaredAgeRangeOutcome(<String, Object?>{
          'outcome': 'requested',
          'lowerBound': 13,
          'upperBound': 15,
          'ageRangeDeclaration': 'selfDeclared',
          'declaration': 'guardianDeclared',
        });

        expect(outcome, const DeclaredAgeRangeOutcome.requested());
        expect(outcome.lowerBound, isNull);
        expect(outcome.upperBound, isNull);
        expect(outcome.declaration, isNull);
      },
    );

    test('maps a bounds-only payload with no outcome to error', () {
      expect(
        mapDeclaredAgeRangeOutcome(<String, Object?>{
          'lowerBound': 18,
          'upperBound': null,
          'ageRangeDeclaration': 'selfDeclared',
        }),
        const DeclaredAgeRangeOutcome.error('malformed'),
      );
    });
  });

  group('DeclaredAgeRangeBridge', () {
    test(
      'non-iOS platforms return unsupportedOS without using the channel',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        var invoked = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              invoked = true;
              return <String, Object?>{'outcome': 'requested'};
            });

        const bridge = DeclaredAgeRangeBridge();
        expect(await bridge.isApiAvailable(), isFalse);
        final eligibility = await bridge.checkEligibility();
        expect(eligibility.isEligible, isFalse);
        expect(
          eligibility.outcome,
          const DeclaredAgeRangeOutcome.unsupportedOS(),
        );
        expect(
          await bridge.requestAgeRange(),
          const DeclaredAgeRangeOutcome.unsupportedOS(),
        );
        expect(invoked, isFalse);
      },
    );

    test('maps channel outcomes for every request result', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'requestAgeRange');
            return <String, Object?>{'outcome': 'requested'};
          });

      expect(
        await const DeclaredAgeRangeBridge().requestAgeRange(),
        const DeclaredAgeRangeOutcome.requested(),
      );
    });

    test('maps a missing plugin to error', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(
        await const DeclaredAgeRangeBridge().requestAgeRange(),
        const DeclaredAgeRangeOutcome.error('missingPlugin'),
      );
    });

    test('maps a platform exception to error with its code', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: 'notAvailable', message: 'ignored');
          });

      expect(
        await const DeclaredAgeRangeBridge().requestAgeRange(),
        const DeclaredAgeRangeOutcome.error('notAvailable'),
      );
    });

    test('eligibility true is reported without age fields', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'isEligibleForAgeFeatures');
            return <String, Object?>{
              'outcome': 'eligible',
              'lowerBound': 16,
              'upperBound': 17,
            };
          });

      final result = await const DeclaredAgeRangeBridge().checkEligibility();
      expect(result.isEligible, isTrue);
      expect(result.outcome, isNull);
    });

    test('eligibility false maps to notEligible', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            return <String, Object?>{'outcome': 'notEligible'};
          });

      final result = await const DeclaredAgeRangeBridge().checkEligibility();
      expect(result.isEligible, isFalse);
      expect(result.outcome, const DeclaredAgeRangeOutcome.notEligible());
    });
  });

  group('privacy and launch isolation', () {
    test('the Dart outcome type has no age bound or declaration fields', () {
      const outcome = DeclaredAgeRangeOutcome.requested();
      expect(outcome.lowerBound, isNull);
      expect(outcome.upperBound, isNull);
      expect(outcome.declaration, isNull);

      final dartSource = File(
        'lib/platform/declared_age_range.dart',
      ).readAsStringSync();
      expect(
        dartSource.contains('Never populated'),
        isTrue,
        reason: 'age fields must stay documented as discarded',
      );

      final swiftSource = File(
        'ios/Runner/DeclaredAgeRangeBridge.swift',
      ).readAsStringSync();
      expect(swiftSource.contains('lowerBound'), isFalse);
      expect(swiftSource.contains('upperBound'), isFalse);
      expect(swiftSource.contains('ageRangeDeclaration'), isFalse);
      expect(swiftSource.contains('["outcome": "requested"]'), isTrue);
    });

    test('launch and unlock screens do not call the age-range bridge', () {
      const launchFiles = <String>[
        'lib/main.dart',
        'lib/app.dart',
        'lib/ui/screens/unlock_screen.dart',
        'lib/ui/screens/create_vault_screen.dart',
        'lib/ui/screens/home_screen.dart',
      ];
      for (final path in launchFiles) {
        final source = File(path).readAsStringSync();
        expect(
          source.contains('declared_age_range'),
          isFalse,
          reason: '$path must not import the age-range bridge',
        );
        expect(
          source.contains('DeclaredAgeRange'),
          isFalse,
          reason: '$path must not call the age-range bridge',
        );
        expect(
          source.contains('AgeSignalFlow'),
          isFalse,
          reason: '$path must not start the age-signal flow',
        );
      }

      final controller = File(
        'lib/state/app_controller.dart',
      ).readAsStringSync();
      expect(
        controller.contains('unawaited(_requestAgeSignalAfterUnlock())'),
        isTrue,
        reason: 'unlock must not await the age-signal flow',
      );
      expect(controller.contains('Future<void> init()'), isTrue);
      final initStart = controller.indexOf('Future<void> init()');
      final initEnd = controller.indexOf(
        '// ---------------------------------------------------------------- vault ---',
      );
      final initBody = controller.substring(initStart, initEnd);
      expect(initBody.contains('ageSignal'), isFalse);
      expect(initBody.contains('AgeSignal'), isFalse);
    });

    test('the debug hook is a no-op in release builds', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      var invoked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            invoked = true;
            return <String, Object?>{'outcome': 'requested'};
          });

      final outcome = await debugRequestDeclaredAgeRange();
      if (kReleaseMode) {
        expect(
          outcome,
          const DeclaredAgeRangeOutcome.error('debugHookDisabled'),
        );
        expect(invoked, isFalse);
      } else {
        expect(outcome, const DeclaredAgeRangeOutcome.requested());
        expect(invoked, isTrue);
      }
    });
  });
}
