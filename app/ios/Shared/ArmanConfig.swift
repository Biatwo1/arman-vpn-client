import Foundation
import Mobile

enum MobileCore {
    static func start(dataDir: String, on: Bool) throws {
        guard try MobileStart(dataDir, on) else {
            let message = MobileLastError().isEmpty ? "The core could not start" : MobileLastError()
            throw ArmanError.core(message)
        }
    }
}

enum ArmanConfig {
    static var appGroupIdentifier: String {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String
            ?? "group.com.arman.firefoxvpn"
    }

    static var tunnelBundleIdentifier: String {
        Bundle.main.object(forInfoDictionaryKey: "TunnelBundleIdentifier") as? String
            ?? "com.arman.firefoxvpn.tunnel"
    }

    static func dataDirectory() throws -> URL {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else {
            throw ArmanError.configuration("The shared app group is unavailable")
        }
        let directory = container.appendingPathComponent("ArmanVPN", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        return directory
    }
}

enum ArmanError: LocalizedError {
    case configuration(String)
    case core(String)
    case tunnel(String)

    var errorDescription: String? {
        switch self {
        case .configuration(let message), .core(let message), .tunnel(let message):
            return message
        }
    }
}

final class SharedVPNStore {
    static let shared = SharedVPNStore()

    private let defaults: UserDefaults

    init(defaults: UserDefaults? = UserDefaults(suiteName: ArmanConfig.appGroupIdentifier)) {
        self.defaults = defaults ?? .standard
    }

    var desiredOn: Bool {
        get { defaults.bool(forKey: "vpn.desiredOn") }
        set { defaults.set(newValue, forKey: "vpn.desiredOn") }
    }

    var dashboardAddress: String {
        get { defaults.string(forKey: "vpn.dashboardAddress") ?? "" }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: "vpn.dashboardAddress")
            } else {
                defaults.set(newValue, forKey: "vpn.dashboardAddress")
            }
        }
    }

    var phase: String {
        get { defaults.string(forKey: "vpn.phase") ?? "disconnected" }
        set { defaults.set(newValue, forKey: "vpn.phase") }
    }

    var lastError: String {
        get { defaults.string(forKey: "vpn.lastError") ?? "" }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: "vpn.lastError")
            } else {
                defaults.set(newValue, forKey: "vpn.lastError")
            }
        }
    }
}
