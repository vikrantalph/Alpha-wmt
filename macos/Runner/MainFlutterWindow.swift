import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    MainFlutterWindow.keepSingleInstance()

    let flutterViewController = FlutterViewController()
    var windowFrame = self.frame
    self.contentViewController = flutterViewController
    if windowFrame.width < 1100 || windowFrame.height < 720 {
      windowFrame.size = NSSize(width: 1280, height: 820)
      self.setFrame(windowFrame, display: true)
      self.center()
    } else {
      self.setFrame(windowFrame, display: true)
    }
    self.minSize = NSSize(width: 1100, height: 720)

    RegisterGeneratedPlugins(registry: flutterViewController)
    NotificationTap.attach(to: flutterViewController.engine.binaryMessenger)
    // Local notifications registers last and would otherwise swallow remote banners.
    (NSApp.delegate as? AppDelegate)?.takeNotificationCenter()

    // `flutter run` starts the binary directly, and its own `open` call can
    // reach the app before it accepts events, leaving the window behind.
    NotificationCenter.default.addObserver(
      forName: NSApplication.didFinishLaunchingNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      NSApp.activate(ignoringOtherApps: true)
      self?.makeKeyAndOrderFront(nil)
    }

    super.awakeFromNib()
  }

  /// Two copies share one sandbox container, and Firestore aborts when its
  /// local database is already locked by the other copy.
  private static func keepSingleInstance() {
    guard let bundleId = Bundle.main.bundleIdentifier else { return }
    let me = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
      .filter { $0.processIdentifier != me }
    guard let running = others.first else { return }
    // The sandbox cannot quit the other copy, so this one steps aside.
    NSLog(
      "The Alpha Agency is already running (pid %d). Quit it and launch again.",
      running.processIdentifier)
    running.activate(options: [.activateAllWindows])
    exit(0)
  }
}
