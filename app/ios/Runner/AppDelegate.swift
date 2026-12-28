import Flutter
import QuickLook
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  QLPreviewControllerDataSource, QLPreviewControllerDelegate {
  private var previewItem: NSURL?

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
    previewItem == nil ? 0 : 1
  }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    previewItem!
  }

  func previewControllerDidDismiss(_ controller: QLPreviewController) {
    previewItem = nil
  }

  private func preview(_ path: String) -> Bool {
    let file = NSURL(fileURLWithPath: path)
    guard QLPreviewController.canPreview(file),
      let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive }),
      let root = scene.keyWindow?.rootViewController,
      root.presentedViewController == nil else { return false }

    let viewer = QLPreviewController()
    previewItem = file
    viewer.dataSource = self
    viewer.delegate = self
    root.present(viewer, animated: true)
    return true
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let files = FlutterMethodChannel(name: "com.jeerovan.uft/files",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    files.setMethodCallHandler { [weak self] call, result in
      guard call.method == "open", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.preview(path) ?? false)
    }
    let wifi = WifiLink()
    let channel = FlutterMethodChannel(name: "com.jeerovan.uft/wifi",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      if call.method == "link" { result(wifi.address()) }
      else { result(FlutterMethodNotImplemented) }
    }
  }
}
