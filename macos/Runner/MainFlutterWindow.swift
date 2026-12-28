import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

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

    super.awakeFromNib()
  }
}
