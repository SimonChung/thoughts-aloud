import AppTrackingTransparency
import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let network = NWPathMonitor()
  private var voice: VoiceMedia?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    let analytics = FlutterMethodChannel(
      name: "io.github.simonchung.thoughts_aloud/analytics",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    analytics.setMethodCallHandler { call, result in
      guard call.method == "requestTracking" else { result(FlutterMethodNotImplemented); return }
      ATTrackingManager.requestTrackingAuthorization { _ in
        DispatchQueue.main.async { result(nil) }
      }
    }
    let language = FlutterMethodChannel(
      name: "io.github.simonchung.thoughts_aloud/language",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    language.setMethodCallHandler { call, result in
      switch call.method {
      case "read": result(UserDefaults.standard.string(forKey: "appLanguage"))
      case "write":
        UserDefaults.standard.set(call.arguments as? String, forKey: "appLanguage")
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TranscriptShare") {
      registerShare(registrar: registrar)
    }
    registerNetwork(messenger: engineBridge.applicationRegistrar.messenger())
    GeminiSettingsStore.register(messenger: engineBridge.applicationRegistrar.messenger())
    voice = VoiceMedia(messenger: engineBridge.applicationRegistrar.messenger())
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  private func registerShare(registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "io.github.simonchung.thoughts_aloud/share", binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "shareText" else { result(FlutterMethodNotImplemented); return }
      guard let args = call.arguments as? [String: Any], let text = args["text"] as? String,
            let x = args["x"] as? CGFloat, let y = args["y"] as? CGFloat,
            let presenter = registrar.viewController, presenter.viewIfLoaded?.window != nil,
            presenter.presentedViewController == nil else {
        result(FlutterError(code: "share", message: "Share sheet unavailable", details: nil))
        return
      }
      let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
      if let popover = sheet.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(x: x, y: y, width: 1, height: 1)
      }
      presenter.present(sheet, animated: true) { result(nil) }
    }
  }

  private func registerNetwork(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "io.github.simonchung.thoughts_aloud/network", binaryMessenger: messenger)
    func route(_ path: NWPath) -> String {
      guard path.status != .unsatisfied else { return "offline" }
      if path.usesInterfaceType(.cellular) { return "cellular" }
      if path.usesInterfaceType(.wifi) { return "wifi" }
      if path.usesInterfaceType(.wiredEthernet) { return "ethernet" }
      return "other"
    }
    network.pathUpdateHandler = { path in
      channel.invokeMethod("routeChanged", arguments: route(path))
    }
    network.start(queue: .main)
    channel.setMethodCallHandler { [network] call, result in
      switch call.method {
      case "route": result(route(network.currentPath))
      case "readMobileData": result(UserDefaults.standard.bool(forKey: "allowMobileData"))
      case "setMobileData":
        guard let value = call.arguments as? Bool else {
          result(FlutterError(code: "argument", message: "Expected a Boolean", details: nil))
          return
        }
        UserDefaults.standard.set(value, forKey: "allowMobileData")
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}
