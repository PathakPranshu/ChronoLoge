import CoreMotion
import Flutter
import UIKit
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let tripMotion = CMMotionActivityManager()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    WorkmanagerPlugin.registerLaunchHandlers()
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChronoLogeTripMotion") {
      let channel = FlutterMethodChannel(name: "chronologe/trip_motion", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(FlutterMethodNotImplemented)
          return
        }
        switch call.method {
        case "requestAccess": self.requestTripMotionAccess(result)
        case "getChanges": self.readTripMotion(call, result)
        default: result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  // A history query prompts for Motion & Fitness access on first use.
  private func requestTripMotionAccess(_ result: @escaping FlutterResult) {
    guard CMMotionActivityManager.isActivityAvailable() else {
      result(false)
      return
    }
    switch CMMotionActivityManager.authorizationStatus() {
    case .authorized: result(true)
    case .notDetermined:
      let now = Date()
      tripMotion.queryActivityStarting(from: now.addingTimeInterval(-60), to: now, to: .main) { _, _ in
        result(CMMotionActivityManager.authorizationStatus() == .authorized)
      }
    default: result(false)
    }
  }

  // Core Motion keeps its own history, so no continuous Dart listener is needed.
  private func readTripMotion(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard CMMotionActivityManager.isActivityAvailable(),
          CMMotionActivityManager.authorizationStatus() == .authorized,
          let args = call.arguments as? [String: Any],
          let start = args["fromMs"] as? NSNumber,
          let end = args["toMs"] as? NSNumber else {
      result([])
      return
    }
    let from = Date(timeIntervalSince1970: start.doubleValue / 1000)
    let to = Date(timeIntervalSince1970: end.doubleValue / 1000)
    tripMotion.queryActivityStarting(from: from, to: to, to: .main) { activities, _ in
      result((activities ?? []).sorted { $0.startDate < $1.startDate }.map { activity -> [String: Any] in
        let modes = [
          activity.walking && !activity.running ? "walking" : nil,
          activity.cycling ? "cycling" : nil,
          activity.automotive ? "driving" : nil
        ].compactMap { $0 }
        let mode = activity.confidence != .low && modes.count == 1 ? modes[0] : "moved"
        return ["atMs": Int64(activity.startDate.timeIntervalSince1970 * 1000), "mode": mode]
      })
    }
  }
}
