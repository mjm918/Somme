import Flutter
import LocalAuthentication
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // The core asks the system for this device's name, and a phone's own
    // answer there is "localhost". Its owner's name for it is kept from apps.
    // It is set before the core starts.
    setenv("SOMME_DEVICE_NAME", "Phone", 0)
    keepOutOfBackups()
    PhoneAlerts.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SommePhone") else { return }
    let channel = FlutterMethodChannel(name: "somme/phone", binaryMessenger: registrar.messenger())
    PhoneAlerts.shared.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "biometry": result(Self.biometry())
      case "confirm": Self.confirm(call.arguments as? String ?? "", then: result)
      case "alerts": PhoneAlerts.shared.turnOn(ask: call.arguments as? Bool ?? false, then: result)
      case "tappedAlert": result(PhoneAlerts.shared.takeTapped())
      case "clearAlerts":
        PhoneAlerts.shared.clear()
        result(nil)
      case "stopAlerts":
        UIApplication.shared.unregisterForRemoteNotifications()
        PhoneAlerts.shared.clear()
        result(nil)
      case "alertSettings":
        if let page = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(page) }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    PhoneAlerts.shared.registered(deviceToken)
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    PhoneAlerts.shared.failed(error)
  }

  /// How this phone knows its owner: `face`, `finger`, or nil when neither
  /// is set up.
  private static func biometry() -> String? {
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
    switch context.biometryType {
    case .faceID, .opticID: return "face"
    case .touchID: return "finger"
    default: return nil
    }
  }

  /// Asks whether the owner holds the phone, by face, finger or the phone's
  /// code. A phone without a code can't tell, and says yes: Somme's own
  /// password opened the vault there.
  private static func confirm(_ why: String, then: @escaping FlutterResult) {
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return then(true) }
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why) { yes, _ in
      DispatchQueue.main.async { then(yes) }
    }
  }

  /// Somme's folder holds this phone's own key and a copy of the account's
  /// data. A phone restored from a backup gets a key of its own, and the
  /// data comes back with the sign-in.
  private func keepOutOfBackups() {
    let files = FileManager.default
    guard let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
    var folder = support.appendingPathComponent("app.somme.desktop", isDirectory: true)
    try? files.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
  }
}
