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
    registerNetwork(messenger: engineBridge.applicationRegistrar.messenger())
    GeminiSettingsStore.register(messenger: engineBridge.applicationRegistrar.messenger())
    voice = VoiceMedia(messenger: engineBridge.applicationRegistrar.messenger())
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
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
