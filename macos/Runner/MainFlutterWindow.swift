import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // No title bar of its own, as in XEEP Vault: the content runs to the top
    // edge and the three window buttons sit in the app's own 52-point row.
    // An empty unified toolbar is what gives the title area that height and
    // centres the buttons in it.
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    self.toolbar = NSToolbar(identifier: "main")
    self.toolbar?.showsBaselineSeparator = false
    self.toolbarStyle = .unified
    self.backgroundColor = NSColor(red: 0.051, green: 0.063, blue: 0.141, alpha: 1)
    self.minSize = NSSize(width: 640, height: 440)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Small bridge for things Flutter cannot do itself: bringing the window to
    // the front and receiving files opened through Finder ("Open With", Dock).
    let channel = FlutterMethodChannel(
      name: "cover_frame/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "activate":
        NSApp.activate(ignoringOtherApps: true)
        self?.makeKeyAndOrderFront(nil)
        result(nil)
      case "fileChanged":
        // Ask Finder to re-read the file so its thumbnail picks up the new cover.
        if let path = call.arguments as? String {
          NSWorkspace.shared.noteFileSystemChanged(path)
          NSWorkspace.shared.noteFileSystemChanged((path as NSString).deletingLastPathComponent)
        }
        result(nil)
      case "initialFile":
        result(AppDelegate.pendingFile)
        AppDelegate.pendingFile = nil
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    AppDelegate.channel = channel
    self.delegate = self

    super.awakeFromNib()
  }

  /// Closing the window quits the app; go through "quit" while the window is
  /// still there, so the app can ask about unfinished jobs.
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    NSApp.terminate(nil)
    return false
  }
}
