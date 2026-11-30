import NetworkExtension
import Network
import Darwin

// Only the serial queue touches a descriptor, a packet flow or the session state.
// HEV owns the other end of the datagram pair until its blocking call returns.
final class PacketTunnel: NEPacketTunnelProvider {
    private let queue = DispatchQueue(label: "arman.packet-flow")
    private var generation = 0
    private var peer: Int32 = -1
    private var reader: DispatchSourceRead?
    private var monitor: NWPathMonitor?
    private var health: DispatchSourceTimer?
    private var worker: DispatchGroup?
    private var starting: ((Error?) -> Void)?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        queue.async {
            self.generation += 1
            let id = self.generation
            self.starting = completionHandler
            do {
                try SharedCore.start(online: true)
                let mtu = AVMTU()
                var config: UnsafeMutablePointer<CChar>?
                if let reason = SharedCore.take(AVTunConfig(mtu, &config)) { throw ClientFailure(reason) }
                guard let path = SharedCore.take(config) else { throw ClientFailure("缺少隧道配置") }
                let proxyOnly = (self.protocolConfiguration as? NETunnelProviderProtocol)?
                    .providerConfiguration?["proxyOnly"] as? Bool ?? false
                let settings = self.settings(mtu: Int(mtu), proxyOnly: proxyOnly)
                self.setTunnelNetworkSettings(settings) { error in
                    self.queue.async {
                        guard id == self.generation else { return }
                        do {
                            if let error { throw error }
                            if !proxyOnly { try self.startPump(path: path, id: id) }
                            self.observe()
                            self.finishStart(nil)
                        } catch { self.failStart(error) }
                    }
                }
            } catch { self.failStart(error) }
        }
    }

    private func settings(mtu: Int, proxyOnly: Bool) -> NEPacketTunnelNetworkSettings {
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let v4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        v4.includedRoutes = proxyOnly ? [] : [NEIPv4Route.default()]
        s.ipv4Settings = v4
        if !proxyOnly {
            let v6 = NEIPv6Settings(addresses: ["fdfe:dcba:9876::1"], networkPrefixLengths: [126])
            v6.includedRoutes = [NEIPv6Route.default()]
            s.ipv6Settings = v6
            let dns = NEDNSSettings(servers: ["172.19.0.2"])
            dns.matchDomains = [""]
            s.dnsSettings = dns
        }
        s.mtu = NSNumber(value: mtu)
        return s
    }

    private func startPump(path: String, id: Int) throws {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &pair) == 0 else { throw POSIXError(.EMFILE) }
        let socket = pair[0], engine = pair[1]
        guard fcntl(socket, F_SETFL, O_NONBLOCK) == 0 else {
            close(socket); close(engine); throw POSIXError(.EIO)
        }
        peer = socket
        let group = DispatchGroup()
        worker = group
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            let code = hev_socks5_tunnel_main_from_file(path, engine)
            close(engine)
            self.queue.async {
                if id == self.generation { self.cancelTunnelWithError(ClientFailure("隧道引擎已退出 (\(code))")) }
            }
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: queue)
        source.setEventHandler { [weak self] in self?.receive(socket, id: id) }
        // The source, including previously queued events, finishes before close.
        source.setCancelHandler { close(socket) }
        reader = source
        source.resume()
        readDevice(id)
    }

    private func readDevice(_ id: Int) {
        packetFlow.readPackets { packets, families in
            self.queue.async {
                guard id == self.generation, self.peer >= 0 else { return }
                for (packet, number) in zip(packets, families) {
                    var family = number.uint32Value.bigEndian
                    var frame = withUnsafeBytes(of: &family) { Data($0) }
                    frame.append(packet)
                    let count = frame.withUnsafeBytes { send(self.peer, $0.baseAddress, $0.count, 0) }
                    if count < 0 && errno != ENOBUFS && errno != EAGAIN && errno != EINTR {
                        self.cancelTunnelWithError(ClientFailure("写入隧道失败 (\(errno))"))
                        return
                    }
                }
                self.readDevice(id)
            }
        }
    }

    private func receive(_ socket: Int32, id: Int) {
        guard id == generation, socket == peer else { return }
        var buffer = [UInt8](repeating: 0, count: 65_540)
        var packets = [Data](), families = [NSNumber]()
        for _ in 0..<64 {
            let n = buffer.withUnsafeMutableBytes { recv(socket, $0.baseAddress, $0.count, 0) }
            if n < 0 && (errno == EAGAIN || errno == EINTR) { break }
            if n < 0 { cancelTunnelWithError(ClientFailure("读取隧道失败 (\(errno))")); return }
            guard n > 4, buffer[0...2].allSatisfy({ $0 == 0 }) else { continue }
            let family = Int32(buffer[3])
            guard family == AF_INET || family == AF_INET6 else { continue }
            packets.append(Data(buffer[4..<n]))
            families.append(NSNumber(value: family))
        }
        if !packets.isEmpty { _ = packetFlow.writePackets(packets, withProtocols: families) }
    }

    private func observe() {
        let path = NWPathMonitor()
        path.pathUpdateHandler = { p in AVNetwork(p.status == .satisfied ? 1 : 0) }
        path.start(queue: queue)
        monitor = path
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 3, repeating: 3)
        timer.setEventHandler { [weak self] in
            if AVHealthy() == 0 { self?.cancelTunnelWithError(ClientFailure("代理核心已停止，请查看连接日志。")) }
        }
        timer.resume()
        health = timer
    }

    override func handleAppMessage(_ data: Data, completionHandler: ((Data?) -> Void)?) {
        queue.async {
            guard data == Data("endpoint".utf8), let endpoint = SharedCore.take(AVEndpoint()) else {
                completionHandler?(nil); return
            }
            completionHandler?(Data(endpoint.utf8))
        }
    }

    private func finishStart(_ error: Error?) {
        let callback = starting
        starting = nil
        callback?(error)
    }

    private func failStart(_ error: Error) {
        stop()
        finishStart(error)
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        queue.async {
            self.stop()
            self.finishStart(ClientFailure("启动被取消"))
            completionHandler()
        }
    }

    private func stop() {
        generation += 1
        monitor?.cancel(); monitor = nil
        health?.cancel(); health = nil
        reader?.cancel(); reader = nil
        peer = -1
        if let worker {
            hev_socks5_tunnel_quit()
            worker.wait()
            self.worker = nil
        }
        AVStop()
    }
}
