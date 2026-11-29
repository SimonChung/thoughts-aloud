import Flutter
import Security

enum GeminiSettingsStore {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "io.github.simonchung.thoughts_aloud/gemini-settings",
                                      binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "ThoughtsAloud") + ".gemini",
        kSecAttrAccount as String: "settings",
        kSecAttrSynchronizable as String: false
      ]
      var status: OSStatus
      switch call.method {
      case "read":
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { result(nil); return }
        if status == errSecSuccess, let data = item as? Data, let text = String(data: data, encoding: .utf8) {
          result(text)
          return
        }
        result(FlutterError(code: "storage", message: nil, details: nil))
        return
      case "write":
        guard let text = call.arguments as? String else {
          result(FlutterError(code: "storage", message: nil, details: nil))
          return
        }
        let attributes: [String: Any] = [
          kSecValueData as String: Data(text.utf8),
          kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
          status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
      case "remove":
        status = SecItemDelete(query as CFDictionary)
        if status == errSecItemNotFound { status = errSecSuccess }
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(status == errSecSuccess ? nil : FlutterError(code: "storage", message: nil, details: nil))
    }
  }
}
