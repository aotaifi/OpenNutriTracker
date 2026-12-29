import UIKit
import Flutter
import UserNotifications
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    registerReceiptOcr(self.registrar(forPlugin: "ReceiptOcr")!.messenger())
    // Required by flutter_local_notifications so foreground notifications
    // are displayed instead of being silently dropped (#312).
    // FlutterAppDelegate already conforms to UNUserNotificationCenterDelegate,
    // so the direct assignment type-checks at compile time. The previous
    // shape used `self as? UNUserNotificationCenterDelegate`, which would
    // silently resolve to nil (and drop foreground notifications) if a
    // future Flutter / plugin reorganisation ever lost the conformance.
    // With the unconditional assignment, that scenario surfaces as a
    // compile error instead.
    UNUserNotificationCenter.current().delegate = self
    // Exclude the documents folder from iCloud backup.
    try! setExcludeFromiCloudBackup(isExcluded: true)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

private func setExcludeFromiCloudBackup(isExcluded: Bool) throws {
    var fileOrDirectoryURL = try! FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = isExcluded
    try fileOrDirectoryURL.setResourceValues(values)
}

// Receipt text recognition with Apple's on-device Vision framework. ML Kit
// aborts on iOS when its model bundle is missing; Vision ships with iOS.
private func registerReceiptOcr(_ messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(name: "ont/receipt_ocr", binaryMessenger: messenger)
  channel.setMethodCallHandler { call, result in
    guard call.method == "read", let path = call.arguments as? String else {
      return result(FlutterMethodNotImplemented)
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let reply: Any
      do { reply = try readText(path) } catch {
        reply = FlutterError(code: "ocr", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async { result(reply) }
    }
  }
}

private func readText(_ path: String) throws -> [[String: Any]] {
  guard let image = UIImage(contentsOfFile: path), let cg = image.cgImage else {
    throw NSError(domain: "ocr", code: 1, userInfo: [NSLocalizedDescriptionKey: "unreadable image"])
  }
  let orientation = CGImagePropertyOrientation(image.imageOrientation)
  let sideways = [.left, .leftMirrored, .right, .rightMirrored].contains(orientation)
  let width = Double(sideways ? cg.height : cg.width)
  let height = Double(sideways ? cg.width : cg.height)
  let request = VNRecognizeTextRequest()
  request.recognitionLevel = .accurate
  request.recognitionLanguages = ["de-DE", "en-US"]
  request.usesLanguageCorrection = false
  try VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([request])
  return (request.results ?? []).compactMap { obs in
    guard let text = obs.topCandidates(1).first?.string else { return nil }
    let box = obs.boundingBox // normalised, origin bottom-left
    return [
      "text": text,
      "left": box.minX * width, "right": box.maxX * width,
      "top": (1 - box.maxY) * height, "bottom": (1 - box.minY) * height,
    ]
  }
}

private extension CGImagePropertyOrientation {
  init(_ o: UIImage.Orientation) {
    switch o {
    case .up: self = .up
    case .upMirrored: self = .upMirrored
    case .down: self = .down
    case .downMirrored: self = .downMirrored
    case .left: self = .left
    case .leftMirrored: self = .leftMirrored
    case .right: self = .right
    case .rightMirrored: self = .rightMirrored
    @unknown default: self = .up
    }
  }
}
