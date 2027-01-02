import CoreMotion
import Flutter
import UIKit
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIFontPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  private let tripMotion = CMMotionActivityManager()
  private var pendingFontChoice: FlutterResult?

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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChronoLogeFonts") {
      let channel = FlutterMethodChannel(name: "chronologe/fonts", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "hasFamily":
          let name = call.arguments as? String ?? ""
          result(!UIFont.fontNames(forFamilyName: name).isEmpty)
        case "pickFamily":
          guard let self = self, self.pendingFontChoice == nil,
                let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
                var presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            result(FlutterError(code: "unavailable", message: "Font picker unavailable", details: nil))
            return
          }
          while let top = presenter.presentedViewController { presenter = top }
          let picker = UIFontPickerViewController(configuration: UIFontPickerViewController.Configuration())
          self.pendingFontChoice = result
          picker.delegate = self
          presenter.present(picker, animated: true)
          picker.presentationController?.delegate = self
        default: result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChronoLogeScreenLock") {
      lockWithPhone(registrar.messenger())
    }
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

  // Tells the app lock when the phone locks.
  private func lockWithPhone(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "chronologe/screen_lock", binaryMessenger: messenger)
    NotificationCenter.default.addObserver(
      forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main
    ) { _ in
      channel.invokeMethod("locked", arguments: nil)
    }
  }

  func fontPickerViewControllerDidPickFont(_ viewController: UIFontPickerViewController) {
    let family = viewController.selectedFontDescriptor.map { UIFont(descriptor: $0, size: 17).familyName }
    viewController.dismiss(animated: true)
    finishFontChoice(family)
  }

  func fontPickerViewControllerDidCancel(_ viewController: UIFontPickerViewController) {
    viewController.dismiss(animated: true)
    finishFontChoice(nil)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if presentationController.presentedViewController is UIFontPickerViewController { finishFontChoice(nil) }
  }

  private func finishFontChoice(_ family: String?) {
    let callback = pendingFontChoice
    pendingFontChoice = nil
    callback?(family)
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
