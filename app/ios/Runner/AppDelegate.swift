import Flutter
import NetworkExtension
import UniformTypeIdentifiers
import UIKit
import ArmanCore

/// The Flutter UI's platform side (channel "app/ios"): dataDir, startCore,
/// dashboardAddress, isRunning, setOn, openUrl, saveFile, openFile —
/// MainActivity.kt's channel on Android. The UI talks to the core itself
/// through its HTTP API on loopback, as everywhere else.
@main
class AppDelegate: FlutterAppDelegate {
    private var channel: FlutterMethodChannel?

    /// A backup waiting for the place the user picks to save it, and its
    /// answer to Dart.
    private var pendingSave: (bytes: Data, result: FlutterResult)?
    private var pendingOpen: FlutterResult?

    /// The channel goes up once the scene has its Flutter view (the app
    /// uses the scene lifecycle; SceneDelegate calls this).
    func setUpChannel(_ controller: FlutterViewController?) {
        guard let controller else { return }
        let channel = FlutterMethodChannel(
            name: "app/ios", binaryMessenger: controller.binaryMessenger)
        channel.setMethodCallHandler(handle)
        self.channel = channel
    }

    /// The app closing (its card swiped away): nothing needs this
    /// process's core once the UI is gone, MainActivity's onDestroy. (The
    /// extension keeps its own while the VPN is up.)
    override func applicationWillTerminate(_ application: UIApplication) {
        if MobileRunning() {
            MobileStop()
        }
        super.applicationWillTerminate(application)
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "dataDir":
            result(dataDir())
        case "startCore":
            startCore(result)
        case "isRunning":
            isRunning(result)
        case "dashboardAddress":
            result(MobileRunning() ? MobileDashboardAddress() : savedDashboardAddress())
        case "setOn":
            let on = (call.arguments as? [String: Any])?["on"] as? Bool ?? false
            setOn(on, result: result)
        case "openUrl":
            let url = (call.arguments as? [String: Any])?["url"] as? String ?? ""
            openUrl(url, result: result)
        case "saveFile":
            saveFile(call, result: result)
        case "openFile":
            openFile(result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - The core

    /// The core's data folder in the app group the app and the tunnel
    /// extension share (CoreService's files/core on Android).
    private func dataDir() -> String? {
        guard
            let group = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: Vpn.appGroup)
        else { return nil }
        return group.appendingPathComponent("core").path
    }

    /// Starts the core in this process, with the proxy off, when none runs
    /// here already (the extension's core answers through isRunning while
    /// the VPN is up, and the UI never comes here then). An error's message,
    /// or nil.
    private func startCore(_ result: @escaping FlutterResult) {
        if MobileRunning() {
            result(nil)
            return
        }
        guard let dir = dataDir() else {
            result("the app group is missing (the app was signed without it)")
            return
        }
        // MobileStart is the C form gobind generates: the error comes out as
        // its third argument, not as a Swift throw.
        var startError: NSError?
        if MobileStart(dir, false, &startError) {
            result(nil)
        } else {
            result(startError.map { "\($0)" } ?? "the core did not start")
        }
    }

    /// Whether a core answers: one in this process, or the extension's
    /// while the VPN is up.
    private func isRunning(_ result: @escaping FlutterResult) {
        if MobileRunning() {
            result(true)
            return
        }
        Vpn.sessionState { state in
            let active =
                state == .connected || state == .connecting || state == .reasserting
            result(active)
        }
    }

    /// The address the extension's core wrote (local-api.address), which
    /// the UI reaches over loopback from this process.
    private func savedDashboardAddress() -> String? {
        guard
            let dir = dataDir(),
            let address = try? String(
                contentsOfFile: dir + "/local-api.address", encoding: .utf8)
        else { return nil }
        return address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - The VPN

    /// Turns the VPN (the extension and its core) on or off: while it is up
    /// this process runs no core of its own, so the extension's owns the
    /// data folder; turned off with the UI open, this process's core starts
    /// so the settings and the accounts keep working.
    private func setOn(_ on: Bool, result: @escaping FlutterResult) {
        if on {
            Vpn.turnOn { error in
                if let error {
                    result(FlutterError(code: "start_failed", message: "\(error)", details: nil))
                } else {
                    result(nil)
                }
            }
        } else {
            Vpn.turnOff {
                // The UI keeps talking to a core: start this process's own.
                if let dir = self.dataDir() {
                    var startError: NSError?
                    _ = MobileStart(dir, false, &startError)
                }
                result(nil)
            }
        }
    }

    // MARK: - Files and URLs

    private func openUrl(_ url: String, result: @escaping FlutterResult) {
        guard let url = URL(string: url) else {
            result(false)
            return
        }
        UIApplication.shared.open(url) { opened in
            result(opened)
        }
    }

    /// Saves [bytes] as a file where the user picks, with the system's
    /// picker; the file's name, or null when the user backs out.
    private func saveFile(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any]
        guard let bytes = (args?["bytes"] as? FlutterStandardTypedData)?.data else {
            result(FlutterError(code: "no_data", message: "nothing to save", details: nil))
            return
        }
        pendingSave?.result(nil)
        pendingSave = (bytes, result)
        let name = (args?["name"] as? String) ?? "backup"
        let picker = UIDocumentPickerViewController(
            forExporting: [URL(fileURLWithPath: "/" + name)], asCopy: false)
        picker.delegate = self
        present(picker)
    }

    /// The bytes of a file the user picks with the system's picker, or null
    /// when the user backs out. Read to the end: the picker's reported size
    /// can be wrong for a file it saved itself.
    private func openFile(_ result: @escaping FlutterResult) {
        pendingOpen?(nil)
        pendingOpen = result
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [UTType.zip, UTType.data], asCopy: true)
        picker.delegate = self
        present(picker)
    }

    /// The picker the channel's calls show, over the Flutter view (which
    /// the scene owns, not the app delegate).
    private func present(_ picker: UIDocumentPickerViewController) {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        guard let root = window?.rootViewController else { return }
        picker.modalPresentationStyle = .fullScreen
        root.present(picker, animated: true)
    }
}

// MARK: - The picker's answers

extension AppDelegate: UIDocumentPickerDelegate {
    func documentPicker(
        _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
    ) {
        if let saved = pendingSave {
            pendingSave = nil
            guard let url = urls.first else {
                saved.result(nil)
                return
            }
            do {
                try saved.bytes.write(to: url)
                saved.result(url.lastPathComponent)
            } catch {
                saved.result(
                    FlutterError(code: "write_failed", message: "\(error)", details: nil))
            }
        } else if let result = pendingOpen {
            pendingOpen = nil
            guard let url = urls.first, let data = try? Data(contentsOf: url) else {
                result(nil)
                return
            }
            result(data)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pendingSave?.result(nil)
        pendingSave = nil
        pendingOpen?(nil)
        pendingOpen = nil
    }
}

// MARK: - The VPN's configuration and session

/// The saved VPN profile (NETunnelProviderManager) the app turns on and
/// off. iOS asks for the VPN permission at the first save.
enum Vpn {
    /// The app group the app and the extension share.
    static let appGroup = "group.com.arman.firefoxvpn"

    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? ""

    /// The extension's bundle id: the app's own with ".tunnel" after it.
    static var providerIdentifier: String { bundleIdentifier + ".tunnel" }

    /// The session's state, or .invalid when the profile is not there yet.
    static func sessionState(_ completion: @escaping (NEVPNStatus) -> Void) {
        load { managers, _ in
            completion(
                (managers?.first as? NETunnelProviderManager)?
                    .connection.status ?? .invalid)
        }
    }

    static func turnOn(_ completion: @escaping (Error?) -> Void) {
        // The in-process core (if any) goes first, so the extension's owns
        // the data folder alone.
        MobileStopTun()
        MobileStop()
        load { managers, _ in
            let manager = managers?.first ?? makeManager()
            manager.isEnabled = true
            manager.saveToPreferences { error in
                if let error {
                    completion(error)
                    return
                }
                manager.loadFromPreferences { error in
                    if let error {
                        completion(error)
                        return
                    }
                    let session = manager.connection as? NETunnelProviderSession
                    do {
                        try session?.startTunnel()
                        completion(nil)
                    } catch {
                        completion(error)
                    }
                }
            }
        }
    }

    static func turnOff(_ completion: @escaping () -> Void) {
        load { managers, _ in
            guard
                let manager = managers?.first,
                let session = manager.connection as? NETunnelProviderSession,
                session.status == .connected || session.status == .connecting
                    || session.status == .reasserting
            else {
                completion()
                return
            }
            session.stopTunnel()
            // The extension's core takes a moment to stop; give it the
            // time, so this process's own does not collide with it on the
            // data folder.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                completion()
            }
        }
    }

    private static func load(
        _ completion: @escaping ([NEVPNManager]?, Error?) -> Void
    ) {
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
            completion(managers, error)
        }
    }

    /// A profile of ours, with the extension as its provider.
    private static func makeManager() -> NETunnelProviderManager {
        let manager = NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = providerIdentifier
        manager.protocolConfiguration = proto
        manager.localizedDescription = "Arman VPN"
        return manager
    }
}
