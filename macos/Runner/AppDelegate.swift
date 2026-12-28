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
    completionHandler()
  }
}
