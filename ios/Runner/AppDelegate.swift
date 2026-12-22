import Flutter
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        CommandCenter.shared.register(engineBridge.applicationRegistrar.messenger()) {
            let query: [String:Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "dev.blasto.command.center.session",
                kSecReturnData as String: true
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }
}

class SceneDelegate: FlutterSceneDelegate {}
