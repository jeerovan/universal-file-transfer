import Flutter
import Photos
import QuickLook
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  QLPreviewControllerDataSource, QLPreviewControllerDelegate {
  private var previewItem: NSURL?

  // Add only the selected file. No read access to the photo library is needed.
  private func addPhoto(_ path: String, video: Bool, result: @escaping FlutterResult) {
    let url = URL(fileURLWithPath: path)
    PHPhotoLibrary.shared().performChanges({
      let request = PHAssetCreationRequest.forAsset()
      request.addResource(with: video ? .video : .photo, fileURL: url, options: nil)
    }, completionHandler: { success, _ in
      DispatchQueue.main.async { result(success) }
    })
  }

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
    // Previous receipts cannot be reopened after a cold start. Only clear
    // our temporary previews, never received Documents or Photos originals.
    let previews = FileManager.default.temporaryDirectory.appendingPathComponent("uft-previews")
    try? FileManager.default.removeItem(at: previews)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let files = FlutterMethodChannel(name: "com.jeerovan.uft/files",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    files.setMethodCallHandler { [weak self] call, result in
      if call.method == "requestPhotos" {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
          DispatchQueue.main.async { result(status == .authorized || status == .limited) }
        }
        return
      }
      if call.method == "addPhoto", let args = call.arguments as? [String: Any],
        let path = args["path"] as? String, let video = args["video"] as? Bool,
        let self = self {
        self.addPhoto(path, video: video, result: result)
        return
      }
      guard call.method == "open", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.preview(path) ?? false)
    }
    let lan = LanLinks()
    let channel = FlutterMethodChannel(name: "com.jeerovan.uft/wifi",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      if call.method == "links" { result(lan.addresses()) }
      else { result(FlutterMethodNotImplemented) }
    }
  }
}
