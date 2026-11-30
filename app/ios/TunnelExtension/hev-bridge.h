/*
 * hev-bridge: hev-socks5-tunnel (app/android/hev-socks5-tunnel) behind a
 * plain C API for the iOS tunnel extension (hev-jni.c is Android's). The
 * engine runs on a thread of its own, on a file descriptor that stands for
 * the VPN interface: a datagram socketpair the extension fills from and
 * drains into NEPacketTunnelFlow, in the utun protocol's form (each
 * datagram is a 4-byte address family followed by one IP packet).
 *
 * The fd is the engine's to poll and read; the extension owns it and
 * closes it after hev_bridge_stop: the engine only borrows it (tun_fd_local
 * stays 0, so its own tunnel_fini closes nothing).
 */

#ifndef HEV_BRIDGE_H
#define HEV_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

/* Runs the engine on a thread with the configuration at [config_path] and
 * the tunnel [fd]; 0 on success, -1 when it is running already or the
 * thread could not start. */
int hev_bridge_start (const char *config_path, int fd);

/* Stops the engine, ending its connections, and joins its thread; 0 on
 * success. The caller closes the fd. */
int hev_bridge_stop (void);

/* Whether the engine's thread runs: false once it could not start or
 * ended by itself (its configuration, or no memory). */
int hev_bridge_running (void);

#ifdef __cplusplus
}
#endif

#endif /* HEV_BRIDGE_H */
