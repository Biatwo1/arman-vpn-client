"""Send a real DNS query through HEV using the same Darwin framing as PacketTunnel."""
import ctypes
import ipaddress
import socket
import struct
import sys
import threading

engine = ctypes.CDLL(sys.argv[1])
engine.hev_socks5_tunnel_main_from_str.argtypes = [ctypes.c_char_p, ctypes.c_uint, ctypes.c_int]
engine.hev_socks5_tunnel_quit.argtypes = []
engine.hev_socks5_tunnel_quit.restype = None
config = b"""tunnel:
  mtu: 1500
socks5:
  address: 127.0.0.1
  port: 10800
mapdns:
  address: 172.19.0.2
  port: 53
  network: 198.18.0.0
  netmask: 255.254.0.0
"""
dns = struct.pack("!6H", 0x6711, 0x100, 1, 0, 0, 0) + b"\x07example\x03org\0\0\1\0\1"
udp = struct.pack("!4H", 45100, 53, 8 + len(dns), 0) + dns
src, dst = map(socket.inet_aton, ("172.19.0.1", "172.19.0.2"))
ip = bytearray(struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(udp), 12, 0, 64, 17, 0, src, dst))
total = sum(struct.unpack("!10H", ip))
total = (total & 0xffff) + (total >> 16)
struct.pack_into("!H", ip, 10, (~total) & 0xffff)
family = struct.pack("!I", socket.AF_INET)
device, tunnel = socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM)
with device, tunnel:
    device.settimeout(1)
    outcome = []
    def run():
        outcome.append(engine.hev_socks5_tunnel_main_from_str(config, len(config), tunnel.fileno()))
    thread = threading.Thread(target=run, daemon=True)
    thread.start()
    try:
        for _ in range(8):
            device.send(family + ip + udp)
            try:
                response = device.recv(65539)
            except TimeoutError:
                continue
            # lwIP also sends IPv6 neighbor discovery on its new link.
            if response[:4] == struct.pack("!I", socket.AF_INET6):
                assert len(response) >= 44 and response[4] >> 4 == 6, response[:48].hex()
                continue
            assert response[:4] == family, response[:48].hex()
            packet = response[4:]
            assert packet[12:20] == dst + src and packet[9] == 17, packet[:32].hex()
            offset = (packet[0] & 15) * 4
            assert struct.unpack_from("!2H", packet, offset) == (53, 45100)
            answer = packet[offset + 8:]
            ident, flags, _, answers = struct.unpack_from("!4H", answer)
            assert ident == 0x6711 and flags & 0x8000 and flags & 15 == 0 and answers > 0
            assert ipaddress.ip_address(answer[-4:]) in ipaddress.ip_network("198.18.0.0/15")
            break
        else:
            raise RuntimeError("no DNS response through the packet engine")
    finally:
        engine.hev_socks5_tunnel_quit()
        thread.join(5)
    assert not thread.is_alive() and outcome == [0], outcome
print("Darwin packet engine: UDP/DNS round trip and clean shutdown passed.")
