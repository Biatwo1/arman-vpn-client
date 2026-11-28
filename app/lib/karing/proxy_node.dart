enum ProxyProtocol { vless, vmess, trojan, shadowsocks }

class ProxyNode {
  const ProxyNode({
    required this.name,
    required this.protocol,
    required this.server,
    required this.port,
    this.uuid = '',
    this.password = '',
    this.cipher = 'auto',
    this.tls = false,
    this.sni = '',
    this.allowInsecure = false,
    this.network = 'tcp',
    this.wsPath = '/',
    this.wsHost = '',
    this.grpcServiceName = '',
    this.realityPublicKey = '',
    this.realityShortId = '',
    this.flow = '',
    this.clientFingerprint = '',
    this.plugin = '',
    this.pluginMode = '',
    this.pluginHost = '',
  });

  final String name;
  final ProxyProtocol protocol;
  final String server;
  final int port;
  final String uuid;
  final String password;
  final String cipher;
  final bool tls;
  final String sni;
  final bool allowInsecure;
  final String network;
  final String wsPath;
  final String wsHost;
  final String grpcServiceName;
  final String realityPublicKey;
  final String realityShortId;
  final String flow;
  final String clientFingerprint;
  final String plugin;
  final String pluginMode;
  final String pluginHost;

  String get type => switch (protocol) {
    ProxyProtocol.vless => 'vless',
    ProxyProtocol.vmess => 'vmess',
    ProxyProtocol.trojan => 'trojan',
    ProxyProtocol.shadowsocks => 'ss',
  };

  Map<String, Object?> toJson() => {
    'name': name,
    'type': type,
    'server': server,
    'port': port,
    'uuid': uuid,
    'password': password,
    'cipher': cipher,
    'tls': tls,
    'sni': sni,
    'allowInsecure': allowInsecure,
    'network': network,
    'wsPath': wsPath,
    'wsHost': wsHost,
    'grpcServiceName': grpcServiceName,
    'realityPublicKey': realityPublicKey,
    'realityShortId': realityShortId,
    'flow': flow,
    'clientFingerprint': clientFingerprint,
    'plugin': plugin,
    'pluginMode': pluginMode,
    'pluginHost': pluginHost,
  };

  factory ProxyNode.fromJson(Map<String, Object?> json) {
    final type = json['type'];
    return ProxyNode(
      name: json['name'] as String? ?? 'Node',
      protocol: switch (type) {
        'vless' => ProxyProtocol.vless,
        'vmess' => ProxyProtocol.vmess,
        'trojan' => ProxyProtocol.trojan,
        'ss' || 'shadowsocks' => ProxyProtocol.shadowsocks,
        _ => throw FormatException('Unknown proxy type: $type'),
      },
      server: json['server'] as String? ?? '',
      port: json['port'] as int? ?? 0,
      uuid: json['uuid'] as String? ?? '',
      password: json['password'] as String? ?? '',
      cipher: json['cipher'] as String? ?? 'auto',
      tls: json['tls'] as bool? ?? false,
      sni: json['sni'] as String? ?? '',
      allowInsecure: json['allowInsecure'] as bool? ?? false,
      network: json['network'] as String? ?? 'tcp',
      wsPath: json['wsPath'] as String? ?? '/',
      wsHost: json['wsHost'] as String? ?? '',
      grpcServiceName: json['grpcServiceName'] as String? ?? '',
      realityPublicKey: json['realityPublicKey'] as String? ?? '',
      realityShortId: json['realityShortId'] as String? ?? '',
      flow: json['flow'] as String? ?? '',
      clientFingerprint: json['clientFingerprint'] as String? ?? '',
      plugin: json['plugin'] as String? ?? '',
      pluginMode: json['pluginMode'] as String? ?? '',
      pluginHost: json['pluginHost'] as String? ?? '',
    );
  }
}
