import Foundation

enum StableKeychainAccess {
    static func read(service: String, account: String) -> String? {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MoroWavesKeychainBridge")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = helper
        process.arguments = [service, account]
        process.standardOutput = output
        process.standardError = Pipe()
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0, let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
            return value
        } catch { return nil }
    }
}
