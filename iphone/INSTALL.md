# Arman VPN · iPhone

在 GitHub Actions 的 **iPhone IPA** 成功记录中下载 **Arman-iPhone**，先解压 ZIP，再把里面的 `Arman-iPhone-unsigned.ipa` 导入手机签名工具。构建不使用证书和密码。

## 企业签名

默认主程序 ID 为 `com.biatwo.armanvpn`，扩展 ID 为 `com.biatwo.armanvpn.tunnel`，共享组为 `group.com.biatwo.armanvpn`。

1. 在签名工具里保留 `PlugIns/PacketTunnel.appex`。分别为主程序和扩展选择对应的企业描述文件，两份描述文件应属于同一团队并覆盖各自的 Bundle ID。
2. 两个目标都要有 `com.apple.developer.networking.networkextension` 中的 `packet-tunnel-provider`，并获准使用同一个 App Group。压缩包中的 `Host.entitlements` 和 `Tunnel.entitlements` 列出本次构建需要的权限。签名工具还需按描述文件补上各自的 application-identifier 和团队标识，并签署内嵌框架、扩展和主程序。
3. 如果你的团队注册了其他标识符，使用仓库变量 `IPHONE_BUNDLE_ID` 与 `IPHONE_APP_GROUP` 重建，扩展 ID 自动附加 `.tunnel`。只改外层包名会导致系统找不到扩展。描述文件权限由 Apple 签发，编辑 plist 无法增加授权。
4. 安装后，首次打开并添加自己的 Mozilla 账号。点连接时允许添加 VPN 配置。若系统要求验证企业开发者，请通过“设置 → 通用 → VPN 与设备管理”确认你认识的签发机构。

## 首次真机验证

- 断开其他 VPN，先在本应用关闭连接的状态下检查账号和节点列表。
- 选择节点并点连接，等待应用的连接测试成功。在 Safari 打开网页，再回应用核对出口地区和流量计数。
- 锁屏后解锁，再切换 Wi-Fi 和蜂窝网络，检查核心能恢复连接。
- 断开后再连一次，确认账号和设置仍在。可以把备份导出到“文件”，随后用导入预览检查内容。
- “仅代理”模式只服务显式配置为使用本机代理的客户端。普通个人 iPhone 支持域名/IP 分流，按受管应用分配 VPN 由 MDM 管理。上游服务的地区、流量和端口限制仍适用。

源码基于 [Arman VPN 1.0.20](https://github.com/armanlife/arman-vpn-client/commit/48228f9277d10067fcc231de68938d838c485694)。[Apple Packet Tunnel 文档](https://developer.apple.com/documentation/networkextension/nepackettunnelprovider)。
