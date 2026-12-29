import Cocoa
import FlutterMacOS
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate, UNUserNotificationCenterDelegate {
  override func applicationDidFinishLaunching(_ notification: Notification) {
    // FlutterAppDelegate on macOS does not implement applicationDidFinishLaunching.
    // Calling super here raises NSInvalidArgumentException and leaves the window black.
    NSApplication.shared.registerForRemoteNotifications()
    takeNotificationCenter()
    // Firebase Messaging and local notifications both replace the delegate
    // while plugins start. Keep taking it back so a running Mac still shows
    // the popup banner instead of only adding the item to Notification Center.
    for delay in [0.2, 0.6, 1.2, 2.5, 5.0] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        self?.takeNotificationCenter()
      }
    }
  }

  override func applicationDidBecomeActive(_ notification: Notification) {
    takeNotificationCenter()
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Keep the process alive so a closed window can still show chat and admin alerts.
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      for window in sender.windows {
        window.makeKeyAndOrderFront(self)
      }
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Plugins register after launch and replace the notification delegate.
  /// The local notifications plugin then ignores a remote push and never
  /// answers the system, so the banner stays hidden while the Mac app is open.
  func takeNotificationCenter() {
    if #available(macOS 10.14, *) {
      UNUserNotificationCenter.current().delegate = self
    }
  }

  @available(macOS 10.14, *)
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .list, .sound, .badge])
    } else {
      completionHandler([.alert, .sound, .badge])
    }
  }

  @available(macOS 10.14, *)
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let content = response.notification.request.content
    let info = content.userInfo
    let link = (info["payload"] as? String) ?? (info["room_id"] as? String) ?? ""
    if response.actionIdentifier != UNNotificationDismissActionIdentifier,
       link.hasPrefix("taskchat:") || content.title == "Mention in task chat" {
      let tap = ["link": link, "title": content.title, "body": content.body]
      DispatchQueue.main.async {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window is MainFlutterWindow {
          if window.isMiniaturized { window.deminiaturize(nil) }
          window.makeKeyAndOrderFront(nil)
        }
        NotificationTap.deliver(tap)
      }
    }
    completionHandler()
  }
}

/// Hands notification taps to Flutter, holding one until Flutter listens.
enum NotificationTap {
  private static var channel: FlutterMethodChannel?
  private static var waiting: [String: String]?
  private static var listening = false

  static func attach(to messenger: FlutterBinaryMessenger) {
    let tapChannel = FlutterMethodChannel(
      name: "alpha_wmt/notification_tap", binaryMessenger: messenger)
    tapChannel.setMethodCallHandler { call, result in
      guard call.method == "take" else {
        result(FlutterMethodNotImplemented)
        return
      }
      listening = true
      result(waiting)
      waiting = nil
    }
    channel = tapChannel
  }

  static func deliver(_ tap: [String: String]) {
    if listening, let channel = channel {
      channel.invokeMethod("tapped", arguments: tap)
    } else {
      waiting = tap
    }
  }
}
