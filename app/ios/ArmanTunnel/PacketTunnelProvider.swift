import Darwin
import Foundation
import Mobile
import Network
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let stateQueue = DispatchQueue(label: "com.arman.vpn.tunnel.state")
    private let ioQueue = DispatchQueue(label: "com.arman.vpn.tunnel.io")
    private let store = SharedVPNStore.shared
    private let monitorQueue = DispatchQueue(label: "com.arman.vpn.tunnel.network")

    private var socketPair: [Int32] = [-1, -1]
    private var tunnelSource: DispatchSourceRead?
    private var pathMonitor: NWPathMonitor?
    private var healthTimer: DispatchSourceTimer?
    private var hevThread: Thread?
    private var hevFinished: DispatchSemaphore?
    private var running = false
    private var pumpGeneration = 0
    private var coreStarted = false

    override func startTunnel(
        options: [String: Any]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let dataDir = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["dataDir"] as? String,
            !dataDir.isEmpty
        else {
            finish(completionHandler, ArmanError.configuration("Missing shared data directory"))
            return
        }

        setNetworkSettings { [weak self] error in
            guard let self else {
                completionHandler(ArmanError.tunnel("The tunnel provider stopped"))
                return
            }
            if let error {
                self.finish(completionHandler, error)
                return
            }
            self.startPipeline(dataDir: dataDir, startCore: true, completionHandler)
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        stateQueue.async { [weak self] in
            guard let self else {
                completionHandler()
                return
            }
            self.shutdown(stopCore: true)
            self.store.dashboardAddress = ""
            self.store.phase = "disconnected"
            completionHandler()
        }
    }

    override func sleepTunnel(completionHandler: @escaping () -> Void) {
        stateQueue.async { [weak self] in
            guard let self else {
                completionHandler()
                return
            }
            self.shutdown(stopCore: false)
            self.setPendingTunnelRestart()
            completionHandler()
        }
    }

    override func wakeTunnel(completionHandler: @escaping () -> Void) {
        guard let dataDir = (protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["dataDir"] as? String,
            !dataDir.isEmpty
        else {
            completionHandler(ArmanError.configuration("Missing shared data directory"))
            return
        }
        startPipeline(dataDir: dataDir, startCore: false, completionHandler)
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        completionHandler?(nil)
    }

    private func setNetworkSettings(_ completion: @escaping (Error?) -> Void) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "172.19.0.1")
        settings.mtu = 1500

        let ipv4 = NEIPv4Settings(
            addresses: ["172.19.0.1"],
            subnetMasks: ["255.255.255.252"]
        )
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: "0.0.0.0", subnetMask: "0.0.0.0")]
        ipv4.excludedRoutes = []
        settings.ipv4Settings = ipv4

        let ipv6 = NEIPv6Settings(
            addresses: ["fdfe:dcba:9876::1"],
            networkPrefixLengths: [126]
        )
        ipv6.includedRoutes = [NEIPv6Route(destinationAddress: "::", networkPrefixLengths: 0)]
        ipv6.excludedRoutes = []
        settings.ipv6Settings = ipv6

        settings.dnsSettings = NEDNSSettings(servers: ["172.19.0.2"])
        settings.dnsSettings?.matchDomains = [""]
        setTunnelNetworkSettings(settings, completionHandler: completion)
    }

    private func startPipeline(
        dataDir: String,
        startCore: Bool,
        _ completionHandler: @escaping (Error?) -> Void
    ) {
        worker.async { [weak self] in
            guard let self else {
                completionHandler(ArmanError.tunnel("The tunnel provider stopped"))
                return
            }
            do {
                if startCore || !self.coreStarted || !MobileRunning() {
                    if !MobileRunning() {
                        try MobileCore.start(dataDir: dataDir, on: true)
                    }
                    self.coreStarted = true
                }
                MobileConnect()
                try self.waitForDashboard(dataDir: dataDir)
                let configPath = try MobileTunConfig(1500)
                try self.openSocketPair()
                let generation = self.stateQueue.sync { () -> Int in
                    self.running = true
                    self.pumpGeneration += 1
                    return self.pumpGeneration
                }
                try self.startHev(configPath: configPath, generation: generation)
                self.startPacketPump(generation: generation)
                self.startPathMonitor()
                self.store.dashboardAddress = MobileDashboardAddress()
                self.store.phase = "connected"
                self.store.lastError = ""
                completionHandler(nil)
            } catch {
                self.store.lastError = error.localizedDescription
                self.fail(error)
                completionHandler(error)
            }
        }
    }

    private func waitForDashboard(dataDir: String) throws {
        let tokenURL = URL(fileURLWithPath: dataDir)
            .appendingPathComponent("local-api.token")
        for _ in 0..<300 {
            if !MobileDashboardAddress().isEmpty && FileManager.default.fileExists(atPath: tokenURL.path) {
                return
            }
            if !MobileRunning() {
                throw ArmanError.core(MobileLastError().isEmpty ? "The core stopped" : MobileLastError())
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw ArmanError.core("The local API did not start in time")
    }

    private func openSocketPair() throws {
        var fds: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &fds) == 0 else {
            throw ArmanError.tunnel("socketpair failed: \(String(cString: strerror(errno)))")
        }
        for fd in fds {
            var nonblocking: Int32 = 1
            if ioctl(fd, FIONBIO, &nonblocking) != 0 {
                close(fds[0])
                close(fds[1])
                throw ArmanError.tunnel("Could not make the packet socket non-blocking")
            }
        }
        socketPair = fds
    }

    private func startHev(configPath: String, generation: Int) throws {
        let libraryFD = socketPair[0]
        let finished = DispatchSemaphore(value: 0)
        hevFinished = finished
        let thread = Thread { [weak self] in
            let result = configPath.withCString { path in
                arman_hev_run(path, libraryFD)
            }
            finished.signal()
            if result != 0 && self?.isCurrent(generation) == true {
                self?.store.lastError = "hev-socks5-tunnel exited with code \(result)"
                self?.fail(ArmanError.tunnel("hev-socks5-tunnel exited with code \(result)"))
            }
        }
        thread.name = "com.arman.vpn.hev"
        thread.qualityOfService = .userInitiated
        hevThread = thread
        thread.start()
    }

    private func startPacketPump(generation: Int) {
        let fileDescriptor = socketPair[1]
        let source = DispatchSource.makeReadSource(
            fileDescriptor: fileDescriptor,
            queue: ioQueue
        )
        source.setEventHandler { [weak self] in
            self?.drainTunnelPackets(generation: generation, fileDescriptor: fileDescriptor)
        }
        source.setCancelHandler { [weak self] in
            self?.closeTunnelSocket(fileDescriptor)
        }
        tunnelSource = source
        source.resume()
        readSystemPackets(generation, fileDescriptor: fileDescriptor)
    }

    private func readSystemPackets(_ generation: Int, fileDescriptor: Int32) {
        packetFlow.readPacketObjects { [weak self] packets in
            guard let self,
                  self.isRunning,
                  self.isCurrent(generation)
            else { return }
            for packet in packets {
                self.writeSystemPacket(
                    packet,
                    generation: generation,
                    fileDescriptor: fileDescriptor
                )
            }
            self.readSystemPackets(generation, fileDescriptor: fileDescriptor)
        }
    }

    private func writeSystemPacket(
        _ packet: NEPacket,
        generation: Int,
        fileDescriptor: Int32
    ) {
        let family: sa_family_t = packet.protocolFamily == sa_family_t(AF_INET6)
            ? sa_family_t(AF_INET6)
            : sa_family_t(AF_INET)
        var prefix = UInt32(family)
        var datagram = Data()
        withUnsafeBytes(of: &prefix) { bytes in
            datagram.append(contentsOf: bytes)
        }
        datagram.append(packet.data)
        var writeError: Int32?
        stateQueue.sync {
            guard pumpGeneration == generation, socketPair[1] == fileDescriptor else { return }
            let written = datagram.withUnsafeBytes { bytes in
                write(fileDescriptor, bytes.baseAddress, bytes.count)
            }
            if written < 0 {
                writeError = errno
            }
        }
        if let writeError,
           writeError != EAGAIN,
           writeError != EWOULDBLOCK,
           isCurrent(generation) {
            fail(ArmanError.tunnel("Writing to hev failed: \(String(cString: strerror(writeError)))"))
        }
    }

    private func drainTunnelPackets(generation: Int, fileDescriptor: Int32) {
        guard isCurrent(generation), stateQueue.sync(execute: { socketPair[1] == fileDescriptor }) else {
            return
        }
        let capacity = 65535
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 1)
        defer { buffer.deallocate() }

        for _ in 0..<64 {
            guard isCurrent(generation) else { return }
            let count = read(fileDescriptor, buffer, capacity)
            if count <= 0 { return }
            guard count > MemoryLayout<UInt32>.size else { continue }
            let prefix = buffer.load(as: UInt32.self)
            let family = sa_family_t(ntohl(prefix))
            let data = Data(bytes: buffer.advanced(by: MemoryLayout<UInt32>.size), count: count - MemoryLayout<UInt32>.size)
            let packet = NEPacket(data: data, protocolFamily: family)
            packetFlow.writePackets([packet], withProtocolFamilies: [family])
        }
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            MobileNetworkChanged(path.status == .satisfied)
            if path.status != .satisfied {
                self?.store.phase = "connecting"
            } else if self?.isRunning == true {
                self?.store.phase = "connected"
            }
        }
        monitor.start(queue: monitorQueue)
        pathMonitor = monitor
        startHealthTimer()
    }

    private func startHealthTimer() {
        let timer = DispatchSource.makeTimerSource(queue: worker)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self, self.isRunning else { return }
            if !MobileRunning() {
                self.fail(ArmanError.core(MobileLastError().isEmpty ? "The core stopped" : MobileLastError()))
            } else if !MobileIsOn() && !MobileConnectPending() {
                self.fail(ArmanError.core("The VPN connection failed"))
            }
        }
        healthTimer = timer
        timer.resume()
    }

    private func shutdown(stopCore: Bool) {
        running = false
        pumpGeneration += 1
        pathMonitor?.cancel()
        pathMonitor = nil
        healthTimer?.cancel()
        healthTimer = nil
        tunnelSource?.cancel()
        tunnelSource = nil

        if socketPair[1] >= 0 {
            Darwin.shutdown(socketPair[1], SHUT_RDWR)
        }
        if hevThread != nil {
            arman_hev_quit()
            if let finished = hevFinished {
                _ = finished.wait(timeout: .now() + 2)
            }
        }
        hevFinished = nil
        hevThread = nil
        closeSocketPair()
        MobileStopTun()
        if stopCore {
            MobileStop()
            coreStarted = false
        }
    }

    private func closeSocketPair() {
        for index in 0..<2 where socketPair[index] >= 0 {
            close(socketPair[index])
            socketPair[index] = -1
        }
    }

    private func closeTunnelSocket(_ fileDescriptor: Int32) {
        stateQueue.sync {
            guard socketPair[1] == fileDescriptor else { return }
            close(fileDescriptor)
            socketPair[1] = -1
        }
    }

    private func fail(_ error: Error) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.running = false
            self.pumpGeneration += 1
            self.store.lastError = error.localizedDescription
            self.store.phase = "disconnected"
            self.cancelTunnelWithError(error)
        }
    }

    private func finish(
        _ completionHandler: @escaping (Error?) -> Void,
        _ error: Error
    ) {
        store.lastError = error.localizedDescription
        store.phase = "disconnected"
        completionHandler(error)
    }

    private var isRunning: Bool {
        stateQueue.sync { running }
    }

    private func isCurrent(_ generation: Int) -> Bool {
        stateQueue.sync { pumpGeneration == generation }
    }

    private let worker = DispatchQueue(label: "com.arman.vpn.tunnel.worker", qos: .utility)
}
