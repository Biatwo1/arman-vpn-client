import Network
import NetworkExtension
import ArmanCore

/// The VPN on iOS: this extension (its process) runs the Go core
/// (ArmanCore.xcframework, gomobile's build of core/mobile) with the proxy
/// on, and hev-socks5-tunnel turns the VPN's packets into SOCKS5
/// connections to it — Android's CoreService and Tun2Socks in one. The
/// provider's own traffic does not go through the VPN, as on Android,
/// where the app itself is left out of it.
///
/// The UI (the Runner app) talks to the core the extension runs through
/// the same HTTP API on loopback, whose address and token the core writes
/// into the shared data folder (local-api.address, local-api.token).
class PacketTunnelProvider: NEPacketTunnelProvider {

    /// The app group the app and the extension share the data folder in.
    private static let appGroup = "group.com.arman.firefoxvpn"

    /// The VPN's interface (CoreService.kt's builder): the tunnel answers
    /// DNS on 172.19.0.2 with addresses that stand for names, which the
    /// core routes by domain.
    private static let dns = "172.19.0.2"

    private var engineSocket: Int32 = -1
    private var writeThread: Thread?
    private var pathMonitor: NWPathMonitor?
    private var watchTimer: DispatchSourceTimer?

    /// Started once the tunnel is up.
    private var started = false

    // MARK: - The VPN's life

    override func startTunnel(
        options: [String: NSObject]? = nil,
        completionHandler: @escaping (Error?) -> Void
    ) {
        do { try start() } catch {
            teardown()
            completionHandler(error)
            return
        }
        completionHandler(nil)
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        teardown()
        completionHandler()
    }

    private func start() throws {
        let dataDir = try self.dataDir()
        // The core, in this process, with the proxy on: it keeps the
        // connection to Mozilla, which iOS keeps alive with the extension.
        // MobileStart and MobileTunConfig are the C forms gobind
        // generates: their errors come out as the last argument, not as
        // Swift throws.
        var startError: NSError?
        if !MobileStart(dataDir, true, &startError) {
            if let startError = startError {
                throw startError
            }
            throw ProviderError.engine("the core did not start")
        }

        // The VPN's interface: tun.mtu when the user set one, else ours.
        var mtu = MobileTunMTU()
        if mtu <= 0 { mtu = 1500 }
        var configError: NSError?
        let config = MobileTunConfig(mtu, &configError)
        if let configError = configError {
            throw configError
        }

        // The tunnel fd the engine works on: one end of a datagram
        // socketpair, in the utun protocol's form (a 4-byte address family
        // before each IP packet). This provider pumps the other end.
        var fds: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, Int32(SOCK_DGRAM), 0, &fds) == 0 else {
            MobileStop()
            throw ProviderError.engine("socketpair failed (\(errno))")
        }
        engineSocket = fds[1]
        if hev_bridge_start(config, fds[0]) != 0 {
            MobileStop()
            throw ProviderError.engine("the tunnel engine did not start")
        }

        setNetworkSettings(mtu: Int(mtu))

        readPackets()
        startWriteThread()
        watchNetwork()
        watchEngine()
        started = true
    }

    private func teardown() {
        started = false
        watchTimer?.cancel(); watchTimer = nil
        pathMonitor?.cancel(); pathMonitor = nil
        if let thread = writeThread {
            // Closing the socket ends the thread's blocking recv.
            if engineSocket >= 0 { close(engineSocket) }
            engineSocket = -1
            thread.cancel()
        }
        writeThread = nil
        hev_bridge_stop()
        MobileStopTun()
        MobileStop()
    }

    // MARK: - The interface

    private func setNetworkSettings(mtu: Int) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")

        let v4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        v4.includedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = v4

        let v6 = NEIPv6Settings(addresses: ["fdfe:dcba:9876::1"], networkPrefixLengths: [126])
        v6.includedRoutes = [NEIPv6Route.default()]
        settings.ipv6Settings = v6

        // The interface's MTU (NEPacketTunnelNetworkSettings', not the
        // address settings').
        settings.mtu = NSNumber(value: mtu)

        // DNS sent into the tunnel the engine answers with addresses that
        // stand for names (the mapped DNS, tun2socks.yml's mapdns).
        let dns = NEDNSSettings(servers: [Self.dns])
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        // setTunnelNetworkSettings has no throwing form here; wait for it,
        // so the packets that follow have an interface to arrive on.
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        setTunnelNetworkSettings(settings) { error in
            failure = error
            done.signal()
        }
        done.wait()
        // A failure shows at the next step or nowhere; the tunnel is up.
        _ = failure
    }

    // MARK: - The packet pump

    /// The device's packets, into the engine's socket (the utun protocol:
    /// the packet's address family as a 4-byte header).
    private func readPackets() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self, self.started else { return }
            for packet in packets {
                guard !packet.isEmpty else { continue }
                var frame = Data(count: 4 + packet.count)
                let family: UInt32 = (packet[0] >> 4) == 6
                    ? UInt32(AF_INET6) : UInt32(AF_INET)
                withUnsafeBytes(of: family.bigEndian) {
                    frame.replaceSubrange(0..<4, with: $0)
                }
                frame.replaceSubrange(4..., with: packet)
                frame.withUnsafeBytes { raw in
                    _ = send(self.engineSocket, raw.bindMemory(to: CChar.self, capacity: raw.count), raw.count, 0)
                }
            }
            self.readPackets()
        }
    }

    /// The engine's packets, into the device.
    private func startWriteThread() {
        let thread = Thread { [weak self] in
            guard let self else { return }
            var buffer = [UInt8](repeating: 0, count: 65536 + 4)
            while self.started {
                let n = recv(self.engineSocket, &buffer, buffer.count, 0)
                if n <= 4 { continue }  // an empty or closed read; keep on.
                let family = UInt32(buffer[0]) << 24 | UInt32(buffer[1]) << 16
                    | UInt32(buffer[2]) << 8 | UInt32(buffer[3])
                let protocolFamily: Int32 = family == UInt32(AF_INET6) ? AF_INET6 : AF_INET
                let packet = Data(buffer[4..<n])
                self.packetFlow.writePackets([packet], withProtocols: [NSNumber(value: protocolFamily)])
            }
        }
        thread.name = "hev-pump"
        thread.start()
        writeThread = thread
    }

    // MARK: - The network and the engine

    /// Tells the core about the network, as Android's ConnectivityManager
    /// watcher does (it reconnects to Mozilla at once on a new network).
    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            MobileNetworkChanged(path.status == .satisfied)
        }
        monitor.start(queue: DispatchQueue(label: "path"))
        pathMonitor = monitor
    }

    /// The engine or the core ended by itself: the VPN goes too (Android's
    /// watchCountry), rather than holding the phone's traffic and carrying
    /// none of it.
    private func watchEngine() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "watch"))
        timer.schedule(deadline: .now(), repeating: .seconds(3))
        timer.setEventHandler { [weak self] in
            guard let self, self.started else { return }
            if !MobileRunning() || !MobileIsOn() || hev_bridge_running() == 0 {
                self.cancelTunnelWithError(ProviderError.engine("the tunnel ended"))
                return
            }
        }
        timer.resume()
        watchTimer = timer
    }

    // MARK: - Places

    private func dataDir() throws -> String {
        guard
            let group = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: Self.appGroup)
        else {
            throw ProviderError.noAppGroup
        }
        let dir = group.appendingPathComponent("core")
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir.path
    }
}

enum ProviderError: LocalizedError {
    case noAppGroup
    case engine(String)

    var errorDescription: String? {
        switch self {
        case .noAppGroup:
            return "the app group is missing (the app was signed without it)"
        case .engine(let why):
            return why
        }
    }
}
