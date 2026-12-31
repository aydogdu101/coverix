import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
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
      case "setIcon":
        // Finder has no thumbnail for MKV or WMV, so the cover is also set as
        // the file's Finder icon. This is Finder metadata beside the file's
        // data (its resource fork; on a Windows share an alternate stream);
        // the video itself is not changed.
        guard let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          let data = (args["image"] as? FlutterStandardTypedData)?.data,
          let image = NSImage(data: data)
        else {
          result(false)
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let ok = NSWorkspace.shared.setIcon(image, forFile: path, options: [])
          DispatchQueue.main.async { result(ok) }
        }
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
