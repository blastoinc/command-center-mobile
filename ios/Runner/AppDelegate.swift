import Flutter
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        CommandCenter.shared.register(engineBridge.applicationRegistrar.messenger()) { carplay in
            try? SessionVault.read(carplay ? SessionVault.carplay : SessionVault.mobile)
        }
    }
}

// Keychain entries for the provisioned sessions and the Core sign-in.
enum SessionVault {
    static let mobile = "dev.blasto.command.center.session"
    static let carplay = "dev.blasto.command.center.session.carplay"
    static let core = "dev.blasto.command.center.session.core"

    struct Failure: Error {}

    private static func query(_ service: String) -> [String:Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    // A locked keychain throws, so it is never mistaken for a missing entry.
    static func read(_ service: String) throws -> String? {
        var request = query(service)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure() }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String, _ service: String) throws {
        let values: [String:Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query(service) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            let entry = query(service).merging(values, uniquingKeysWith: { _, new in new })
            status = SecItemAdd(entry as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure() }
    }

    static func remove(_ services: [String]) throws {
        let results = services.map { SecItemDelete(query($0) as CFDictionary) }
        guard results.allSatisfy({ $0 == errSecSuccess || $0 == errSecItemNotFound }) else { throw Failure() }
    }
}

class SceneDelegate: FlutterSceneDelegate {}
