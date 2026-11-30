import Foundation
import Darwin

struct ClientFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum SharedCore {
    static func directory() throws -> URL {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ArmanAppGroup") as? String,
              let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw ClientFailure("企业签名未授权此 App Group。请核对主程序和隧道扩展的两个描述文件。")
        }
        let folder = root.appendingPathComponent("Arman", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = folder
        try directory.setResourceValues(values)
        return directory
    }

    // Every string returned by the Go ABI is allocated with malloc.
    static func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
        guard let raw else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }

    static func start(online: Bool) throws {
        let path = try directory().path
        guard let raw = strdup(path) else { throw ClientFailure("内存不足") }
        defer { free(raw) }
        if let message = take(AVStart(raw, online ? 1 : 0)) { throw ClientFailure(message) }
    }
}
