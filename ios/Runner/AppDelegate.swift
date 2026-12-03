import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The Google iOS client and the URL schemes from Info.plist, so Dart only
    // offers Google when the callback scheme is registered (without it the
    // Google SDK raises an exception that ends the app).
    let channel = FlutterMethodChannel(
      name: "neoauth_console/native-config",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "read" else { result(FlutterMethodNotImplemented); return }
      let info = Bundle.main.infoDictionary ?? [:]
      let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
      result([
        "googleIosClientId": info["GIDClientID"] as? String ?? "",
        "urlSchemes": types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] },
      ])
    }
  }
}
