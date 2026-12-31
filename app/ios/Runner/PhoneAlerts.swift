import Flutter
import UIKit
import UserNotifications

/// Alerts from the user's computers while Somme is put away. They come
/// through Apple and say only that something happened: what it is, Somme asks
/// the computer itself once it is open.
final class PhoneAlerts: NSObject, UNUserNotificationCenterDelegate {
  static let shared = PhoneAlerts()

  /// Tells the app that an alert was tapped.
  var channel: FlutterMethodChannel?

  /// The alert that was tapped, until the app asks for it. It may have started
  /// Somme, and the app is not there yet then.
  private var tapped: [String: String]?

  private var waiting: [FlutterResult] = []
  private var round = 0

  func start() { UNUserNotificationCenter.current().delegate = self }

  func takeTapped() -> [String: String]? {
    defer { tapped = nil }
    return tapped
  }

  /// What Somme showed is seen once it is open.
  func clear() { UNUserNotificationCenter.current().removeAllDeliveredNotifications() }

  /// Gives where this phone gets alerts, or `why` there are none: `unasked`,
  /// `denied` or `failed`. With `ask` the phone asks its owner, once.
  func turnOn(ask: Bool, then: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .notDetermined where ask:
        center.requestAuthorization(options: [.alert, .sound]) { yes, _ in
          DispatchQueue.main.async { yes ? self.register(then) : then(["why": "denied"]) }
        }
      case .notDetermined: DispatchQueue.main.async { then(["why": "unasked"]) }
      case .denied: DispatchQueue.main.async { then(["why": "denied"]) }
      default: DispatchQueue.main.async { self.register(then) }
      }
    }
  }

  private func register(_ then: @escaping FlutterResult) {
    waiting.append(then)
    round += 1
    let this = round
    UIApplication.shared.registerForRemoteNotifications()
    // Without a network Apple may say nothing at all.
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
      if self.round == this { self.answer(["why": "failed"]) }
    }
  }

  func registered(_ token: Data) {
    answer(["token": token.map { String(format: "%02x", $0) }.joined(), "trial": Self.trial])
  }

  func failed(_ error: Error) {
    NSLog("Somme: no alerts: %@", error.localizedDescription)
    answer(["why": "failed"])
  }

  private func answer(_ what: [String: Any]) {
    round += 1
    let all = waiting
    waiting = []
    for one in all { one(what) }
  }

  /// Apple sends alerts for apps from Xcode through a server of its own. An
  /// app from the store has no such file.
  private static let trial: Bool = {
    guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
      let data = FileManager.default.contents(atPath: path), let text = String(data: data, encoding: .isoLatin1),
      let key = text.range(of: "<key>aps-environment</key>")
    else { return false }
    return text[key.upperBound...].prefix(80).contains("development")
  }()

  /// With Somme in front, the page itself shows what goes on.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) { done([]) }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void
  ) {
    let said = response.notification.request.content.userInfo
    if let about = said["about"] as? String, let on = said["on"] as? String {
      tapped = ["about": about, "on": on]
      channel?.invokeMethod("alertTapped", arguments: nil)
    }
    done()
  }
}
