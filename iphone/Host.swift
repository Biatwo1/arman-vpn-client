import Flutter
import Network
import NetworkExtension
import UIKit
import WebKit

@MainActor
final class IPhoneHost: NSObject, UIDocumentPickerDelegate {
    static let shared = IPhoneHost()
    private let engine = DispatchQueue(label: "arman.host-core")
    private var manager: NETunnelProviderManager?
    private var transition = false
    private var exportJob: (URL, FlutterResult)?
    private var providerID: String { Bundle.main.bundleIdentifier! + ".tunnel" }

    func attach(_ messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "arman/iphone", binaryMessenger: messenger)
        channel.setMethodCallHandler { call, result in
            Task { @MainActor in await self.handle(call, result) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(background),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(statusChanged),
            name: .NEVPNStatusDidChange, object: nil)
    }

    @objc private func background() { engine.async { AVStop() } }
    @objc private func statusChanged(_ event: Notification) {
        guard let session = event.object as? NETunnelProviderSession,
              session.status == .connecting || session.status == .connected else { return }
        engine.async { AVStop() }
    }

    private func profile() async throws -> NETunnelProviderManager? {
        if let manager { return manager }
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        manager = all.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?
            .providerBundleIdentifier == providerID }
        return manager
    }

    private func snapshot() async throws -> String? {
        guard !transition, UIApplication.shared.applicationState != .background else { return nil }
        let profile = try await profile()
        guard !transition else { return nil }
        switch profile?.connection.status ?? .disconnected {
        case .connected, .reasserting:
            guard let session = profile?.connection as? NETunnelProviderSession else { return nil }
            return try await withCheckedThrowingContinuation { continuation in
                do {
                    try session.sendProviderMessage(Data("endpoint".utf8)) { data in
                        continuation.resume(returning: data.flatMap { String(data: $0, encoding: .utf8) })
                    }
                } catch { continuation.resume(throwing: error) }
            }
        case .disconnected, .invalid:
            return try await withCheckedThrowingContinuation { continuation in
                engine.async {
                    do {
                        try SharedCore.start(online: false)
                        continuation.resume(returning: SharedCore.take(AVEndpoint()))
                    } catch { continuation.resume(throwing: error) }
                }
            }
        default: return nil
        }
    }

    private func power(_ on: Bool) async throws {
        guard !transition else { throw ClientFailure("正在切换连接，请稍候") }
        transition = true
        defer { transition = false }
        let saved = try await profile()
        if !on && saved == nil { return }
        let m = saved ?? NETunnelProviderManager()
        if on {
            if m.connection.status == .connected { return }
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = providerID
            proto.serverAddress = "Arman VPN"
            proto.providerConfiguration = ["proxyOnly": UserDefaults.standard.bool(forKey: "proxyOnly")]
            m.protocolConfiguration = proto
            m.localizedDescription = "Arman VPN"
            m.isEnabled = true
            try await m.saveToPreferences()
            try await m.loadFromPreferences()
            manager = m
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                engine.async { AVStop(); c.resume() }
            }
            guard let session = m.connection as? NETunnelProviderSession else { throw ClientFailure("系统没有返回 VPN 会话") }
            try session.startTunnel()
        } else {
            m.connection.stopVPNTunnel()
        }
        let target: NEVPNStatus = on ? .connected : .disconnected
        for tick in 0..<150 {
            let status = m.connection.status
            if status == target || (!on && status == .invalid) { return }
            if on && tick > 8 && (status == .disconnected || status == .invalid) {
                if #available(iOS 16.0, *) { try await m.connection.fetchLastDisconnectError() }
                throw ClientFailure("iOS 未能启动隧道，请检查扩展签名和 App Group。")
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        if on { m.connection.stopVPNTunnel() }
        throw ClientFailure("等待系统 VPN 状态超时")
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) async {
        let args = call.arguments as? [String: Any] ?? [:]
        do {
            switch call.method {
            case "directory": result(try SharedCore.directory().path)
            case "endpoint": result(try await snapshot())
            case "power": try await power(args["on"] as? Bool == true); result(nil)
            case "mode": result(UserDefaults.standard.bool(forKey: "proxyOnly") ? "proxy" : "vpn")
            case "setMode":
                let m = try await profile()
                let live = m?.connection.status == .connected
                if live { try await power(false) }
                UserDefaults.standard.set(args["mode"] as? String == "proxy", forKey: "proxyOnly")
                if live { try await power(true) }
                result(nil)
            case "open":
                guard let url = URL(string: args["url"] as? String ?? ""),
                      ["https","http","tg","mailto"].contains(url.scheme?.lowercased() ?? "") else { result(false); return }
                result(await UIApplication.shared.open(url))
            case "webProxy":
                guard #available(iOS 17.0, *) else { result(false); return }
                let store = WKWebsiteDataStore.default()
                if let address = args["address"] as? String {
                    guard let split = address.lastIndex(of: ":"), String(address[..<split]) == "127.0.0.1",
                          let port = UInt16(address[address.index(after: split)...]), port > 0,
                          let endpoint = NWEndpoint.Port(rawValue: port) else { result(false); return }
                    store.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: endpoint))]
                } else { store.proxyConfigurations = [] }
                result(true)
            case "export":
                guard exportJob == nil, let bytes = args["bytes"] as? FlutterStandardTypedData,
                      let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
                      var view = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
                    throw ClientFailure("无法打开文件选择器")
                }
                while let next = view.presentedViewController { view = next }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let name = URL(fileURLWithPath: args["name"] as? String ?? "Arman-backup.zip").lastPathComponent
                let file = dir.appendingPathComponent(name)
                do { try bytes.data.write(to: file, options: [.atomic, .completeFileProtection]) }
                catch { try? FileManager.default.removeItem(at: dir); throw error }
                exportJob = (dir, result)
                let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
                picker.delegate = self
                view.present(picker, animated: true)
            default: result(FlutterMethodNotImplemented)
            }
        } catch {
            result(FlutterError(code: "iphone", message: error.localizedDescription, details: nil))
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { endExport(urls.first?.lastPathComponent) }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { endExport(nil) }
    private func endExport(_ value: String?) {
        guard let (directory, callback) = exportJob else { return }
        exportJob = nil
        try? FileManager.default.removeItem(at: directory)
        callback(value)
    }
}
