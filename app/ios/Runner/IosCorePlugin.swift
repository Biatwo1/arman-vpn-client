#if !KARING_APP
import Flutter
import Foundation
import Mobile
import NetworkExtension
import UIKit

final class IosCorePlugin: NSObject, FlutterPlugin {
    private let channel: FlutterMethodChannel
    private let store = SharedVPNStore.shared
    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?

    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "app/ios",
            binaryMessenger: registrar.messenger()
        )
        let instance = IosCorePlugin(channel: channel)
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    init(channel: FlutterMethodChannel) {
        self.channel = channel
        super.init()
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleVPNStatusChange()
        }
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "dataDir":
            complete(result) {
                try ArmanConfig.dataDirectory().path
            }
        case "startCore":
            startCore(result)
        case "isRunning":
            result(MobileRunning())
        case "dashboardAddress":
            let shared = store.dashboardAddress
            result(shared.isEmpty ? MobileDashboardAddress() : shared)
        case "vpnActive":
            loadManager { [weak self] manager in
                guard let self, let manager else {
                    result(false)
                    return
                }
                result(self.isActive(manager.connection.status))
            }
        case "setOn":
            guard let args = call.arguments as? [String: Any] else {
                result(FlutterError(code: "invalid_arguments", message: nil, details: nil))
                return
            }
            setVPN(on: args["on"] as? Bool ?? false, result: result)
        case "openUrl":
            guard let args = call.arguments as? [String: Any],
                  let value = args["url"] as? String,
                  let url = URL(string: value),
                  ["http", "https", "tg"].contains(url.scheme?.lowercased() ?? "")
            else {
                result(false)
                return
            }
            UIApplication.shared.open(url, options: [:]) { opened in
                result(opened)
            }
        case "abi":
            result("arm64")
        case "isTv":
            result(false)
        case "setWebViewProxy":
            result(false)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func startCore(_ result: @escaping FlutterResult) {
        if MobileRunning() {
            result(nil)
            return
        }
        worker.async { [weak self] in
            guard let self else {
                result(nil)
                return
            }
            do {
                let directory = try ArmanConfig.dataDirectory()
                try MobileCore.start(dataDir: directory.path, on: false)
                self.store.phase = "disconnected"
                self.store.lastError = ""
                self.main.async { result(nil) }
            } catch {
                self.main.async {
                    result((error as NSError).localizedDescription)
                }
            }
        }
    }

    private func setVPN(on: Bool, result: @escaping FlutterResult) {
        store.desiredOn = on
        loadManager { [weak self] manager in
            guard let self, let manager else {
                result(FlutterError(
                    code: "vpn_unavailable",
                    message: "The VPN configuration could not be loaded",
                    details: nil
                ))
                return
            }
            self.manager = manager
            manager.localizedDescription = "Arman VPN"
            if !on {
                MobileStop()
                store.dashboardAddress = ""
                store.phase = "disconnected"
                manager.connection.stopVPNTunnel()
                restartLocalCore(result)
                return
            }

            MobileStop()
            store.dashboardAddress = ""
            store.phase = "connecting"
            store.lastError = ""

            let protocol = NETunnelProviderProtocol()
            protocol.providerBundleIdentifier = ArmanConfig.tunnelBundleIdentifier
            protocol.serverAddress = "Arman VPN"
            do {
                protocol.providerConfiguration = [
                    "dataDir": try ArmanConfig.dataDirectory().path,
                ]
            } catch {
                result(FlutterError(code: "vpn_configuration", message: error.localizedDescription, details: nil))
                return
            }
            manager.protocolConfiguration = protocol
            manager.isEnabled = true
            manager.isOnDemandEnabled = false
            manager.saveToPreferences { error in
                self.main.async {
                    if let error {
                        self.store.phase = "disconnected"
                        self.store.lastError = error.localizedDescription
                        result(FlutterError(code: "vpn_configuration", message: error.localizedDescription, details: nil))
                        return
                    }
                    do {
                        try manager.connection.startVPNTunnel(options: nil)
                        self.waitForTunnel(result)
                    } catch {
                        self.store.phase = "disconnected"
                        self.store.lastError = error.localizedDescription
                        result(FlutterError(code: "vpn_denied", message: error.localizedDescription, details: nil))
                    }
                }
            }
        }
    }

    private func restartLocalCore(_ result: @escaping FlutterResult) {
        worker.async { [weak self] in
            guard let self else { return }
            for _ in 0..<100 {
                if let manager = self.manager, self.isActive(manager.connection.status) {
                    Thread.sleep(forTimeInterval: 0.1)
                } else {
                    break
                }
            }
            var lastError = "The VPN core did not stop in time"
            for _ in 0..<50 {
                do {
                    let directory = try ArmanConfig.dataDirectory()
                    if !MobileRunning() {
                        try MobileCore.start(dataDir: directory.path, on: false)
                    }
                    for _ in 0..<50 where MobileDashboardAddress().isEmpty {
                        Thread.sleep(forTimeInterval: 0.1)
                    }
                    guard !MobileDashboardAddress().isEmpty else {
                        lastError = MobileLastError().isEmpty ? "The local API did not start" : MobileLastError()
                        continue
                    }
                    self.store.dashboardAddress = ""
                    self.store.phase = "disconnected"
                    self.store.lastError = ""
                    self.main.async { result(nil) }
                    return
                } catch {
                    lastError = error.localizedDescription
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            self.main.async {
                result(FlutterError(code: "core_restart_failed", message: lastError, details: nil))
            }
        }
    }

    private func waitForTunnel(_ result: @escaping FlutterResult) {
        worker.async { [weak self] in
            guard let self else { return }
            for _ in 0..<600 {
                if !self.store.dashboardAddress.isEmpty {
                    self.main.async { result(nil) }
                    return
                }
                if !self.store.lastError.isEmpty {
                    let message = self.store.lastError
                    self.main.async {
                        result(FlutterError(code: "vpn_failed", message: message, details: nil))
                    }
                    return
                }
                if let manager = self.manager,
                   manager.connection.status == .disconnected || manager.connection.status == .invalid {
                    self.main.async {
                        result(FlutterError(
                            code: "vpn_denied",
                            message: "The VPN configuration was rejected",
                            details: nil
                        ))
                    }
                    return
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
            self.main.async {
                result(FlutterError(
                    code: "vpn_timeout",
                    message: "The VPN core did not become ready in time",
                    details: nil
                ))
            }
        }
    }

    private func loadManager(completion: @escaping (NETunnelProviderManager?) -> Void) {
        if let manager {
            manager.loadFromPreferences { error in
                self.main.async {
                    completion(error == nil ? manager : nil)
                }
            }
            return
        }
        let created = NETunnelProviderManager()
        created.loadFromPreferences { [weak self] error in
            self?.main.async {
                if error == nil {
                    self?.manager = created
                }
                completion(error == nil ? created : nil)
            }
        }
    }

    private func handleVPNStatusChange() {
        guard let connection = manager?.connection else { return }
        let active = isActive(connection.status)
        if active {
            store.phase = connection.status == .connected ? "connected" : "connecting"
            return
        }
        store.dashboardAddress = ""
        if !store.desiredOn {
            store.phase = "disconnected"
        } else if connection.status == .disconnected {
            store.phase = "disconnected"
        }
    }

    private func isActive(_ status: NEVPNStatus) -> Bool {
        switch status {
        case .connecting, .connected, .reasserting:
            return true
        default:
            return false
        }
    }

    private func complete(
        _ result: @escaping FlutterResult,
        _ body: () throws -> Any?
    ) {
        do {
            result(try body())
        } catch {
            result(FlutterError(code: "ios_error", message: error.localizedDescription, details: nil))
        }
    }

    private let worker = DispatchQueue(label: "com.arman.vpn.core", qos: .utility)
    private let main = DispatchQueue.main
}
#endif
