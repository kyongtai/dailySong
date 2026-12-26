import Foundation
import Security

@main
struct KeychainBridgeMain {
    static func main() {
        guard CommandLine.arguments.count == 3 else {
            fputs("Invalid arguments\\n", stderr)
            exit(2)
        }
        let service = CommandLine.arguments[1]
        let account = CommandLine.arguments[2]
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            fputs("Keychain read failed: \\(status)\\n", stderr)
            exit(1)
        }
        FileHandle.standardOutput.write(data)
    }
}
