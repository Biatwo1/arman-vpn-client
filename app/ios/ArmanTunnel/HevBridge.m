#import "HevBridge.h"

#include "hev-socks5-tunnel.h"

int arman_hev_run(const char *configPath, int32_t fileDescriptor)
{
    return hev_socks5_tunnel_main(configPath, fileDescriptor);
}

void arman_hev_quit(void)
{
    hev_socks5_tunnel_quit();
}
