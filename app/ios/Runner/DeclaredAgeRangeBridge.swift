import Flutter
import UIKit

#if canImport(DeclaredAgeRange)
import DeclaredAgeRange
#endif

/// Method-channel bridge for Apple's Declared Age Range API.
///
/// The channel returns only an outcome. Age bounds and declaration source
/// stay in Swift and are discarded. Nothing from the response is written to
/// disk, logged, or attached to crash output.
enum DeclaredAgeRangeBridge {
  static let channelName = "rune/declared_age_range"

  private static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      handle(call, result: result)
    }
    self.channel = channel
  }

  private static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isApiAvailable":
      result(isApiAvailable())
    case "isEligibleForAgeFeatures":
      Task { @MainActor in
        result(await eligibilityOutcome())
      }
    case "requestAgeRange":
      Task { @MainActor in
        result(await requestOutcome())
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func isApiAvailable() -> Bool {
    #if canImport(DeclaredAgeRange)
    if #available(iOS 26.0, *) {
      return true
    }
    #endif
    return false
  }

  @MainActor
  private static func eligibilityOutcome() async -> [String: String] {
    #if canImport(DeclaredAgeRange)
    if #available(iOS 26.2, *) {
      do {
        let eligible = try await AgeRangeService.shared.isEligibleForAgeFeatures
        return ["outcome": eligible ? "eligible" : "notEligible"]
      } catch {
        return errorOutcome(error)
      }
    }
    if #available(iOS 26.0, *) {
      return ["outcome": "error", "code": "eligibilityUnavailable"]
    }
    #endif
    return ["outcome": "unsupportedOS"]
  }

  @MainActor
  private static func requestOutcome() async -> [String: String] {
    #if canImport(DeclaredAgeRange)
    if #available(iOS 26.0, *) {
      guard let viewController = activeViewController() else {
        return ["outcome": "error", "code": "missingViewController"]
      }
      do {
        let response = try await AgeRangeService.shared.requestAgeRange(
          ageGates: 13,
          16,
          18,
          in: viewController
        )
        // Discard the response. Shared and declined both count as requested.
        switch response {
        case .sharing:
          break
        case .declinedSharing:
          break
        @unknown default:
          break
        }
        return ["outcome": "requested"]
      } catch {
        return errorOutcome(error)
      }
    }
    #endif
    return ["outcome": "unsupportedOS"]
  }

  private static func errorOutcome(_ error: Error) -> [String: String] {
    #if canImport(DeclaredAgeRange)
    if #available(iOS 26.0, *) {
      if let ageError = error as? AgeRangeService.Error {
        switch ageError {
        case .invalidRequest:
          return ["outcome": "error", "code": "invalidRequest"]
        case .notAvailable:
          return ["outcome": "error", "code": "notAvailable"]
        default:
          // Later SDK cases stay non-identifying. Do not forward descriptions.
          return ["outcome": "error", "code": "unknown"]
        }
      }
    }
    #endif
    return ["outcome": "error", "code": "unknown"]
  }

  @MainActor
  private static func activeViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene =
      scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
    var controller = window?.rootViewController
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    return controller
  }
}
