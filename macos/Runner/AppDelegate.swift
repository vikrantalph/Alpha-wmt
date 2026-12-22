import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationDidFinishLaunching(_ notification: Notification) {
    // FlutterAppDelegate on macOS does not implement applicationDidFinishLaunching.
    // Calling super here raises NSInvalidArgumentException and leaves the window black.
    NSApplication.shared.registerForRemoteNotifications()
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
