import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  static var channel: FlutterMethodChannel?
  /// A file passed by Finder before the Flutter side was ready to take it.
  static var pendingFile: String?

  override func application(_ application: NSApplication, open urls: [URL]) {
    guard let path = urls.first?.path else { return }
    AppDelegate.pendingFile = path
    AppDelegate.channel?.invokeMethod("open", arguments: path)
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    // Come to the front however the app was started; video frames are only
    // rendered (and can only be captured) while the window is on screen.
    NSApp.activate(ignoringOtherApps: true)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
