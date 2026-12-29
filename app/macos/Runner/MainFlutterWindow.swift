import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    backgroundColor = NSColor(name: nil) { appearance in
      if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
        return NSColor(srgbRed: 24/255, green: 24/255, blue: 18/255, alpha: 1)
      }
      return NSColor(srgbRed: 1, green: 1, blue: 240/255, alpha: 1)
    }
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let files = FlutterMethodChannel(name: "com.jeerovan.uft/files",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    files.setMethodCallHandler { call, result in
      guard call.method == "open", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(NSWorkspace.shared.open(URL(fileURLWithPath: path)))
    }
    let lan = LanLinks()
    let channel = FlutterMethodChannel(name: "com.jeerovan.uft/wifi",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "links" { result(lan.addresses()) }
      else { result(FlutterMethodNotImplemented) }
    }

    super.awakeFromNib()
  }
}
