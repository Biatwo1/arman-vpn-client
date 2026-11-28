import 'dart:convert';

import 'proxy_node.dart';

class ClashConfigGenerator {
  static String generate(
    List<ProxyNode> nodes, {
    required String rules,
    List<String> dnsServers = const [
      'https://1.1.1.1/dns-query',
      'https://dns.alidns.com/dns-query',
    ],
  }) {
    if (nodes.isEmpty) throw const FormatException('Add at least one node');
    final uniqueNames = _uniqueNames(nodes);
    final lines = <String>['mode: rule', 'log-level: warning', 'proxies:'];
    for (var i = 0; i < nodes.length; i++) {
      lines.addAll(_proxyLines(nodes[i], uniqueNames[i]));
    }
    lines.addAll([
      'proxy-groups:',
      '  - name: AUTO',
      '    type: url-test',
      '    url: https://www.gstatic.com/generate_204',
      '    interval: 300',
      '    tolerance: 50',
      '    proxies:',
      for (final name in uniqueNames) '      - ${_quote(name)}',
      '  - name: PROXY',
      '    type: select',
      '    proxies:',
      '      - AUTO',
      for (final name in uniqueNames) '      - ${_quote(name)}',
      'rules:',
    ]);
    final ruleLines = const LineSplitter()
        .convert(rules)
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.startsWith('#'));
    lines.addAll(ruleLines.map((line) => '  - ${_quote(line)}'));
    if (lines.last == 'rules:') lines.add('  - ${_quote('MATCH,PROXY')}');
    lines.addAll([
      'dns:',
      '  enable: true',
      '  enhanced-mode: fake-ip',
      '  nameserver:',
      for (final server in dnsServers) '    - ${_quote(server)}',
    ]);
    return '${lines.join('\n')}\n';
  }

  static List<String> _proxyLines(ProxyNode node, String name) {
    final lines = <String>[
      '  - name: ${_quote(name)}',
      '    type: ${node.type}',
      '    server: ${_quote(node.server)}',
      '    port: ${node.port}',
    ];
    switch (node.protocol) {
      case ProxyProtocol.vless:
        lines.add('    uuid: ${_quote(node.uuid)}');
        lines.add('    udp: true');
      case ProxyProtocol.vmess:
        lines.add('    uuid: ${_quote(node.uuid)}');
        lines.add('    cipher: ${_quote(node.cipher)}');
        lines.add('    alterId: 0');
        lines.add('    udp: true');
      case ProxyProtocol.trojan:
        lines.add('    password: ${_quote(node.password)}');
        lines.add('    udp: true');
      case ProxyProtocol.shadowsocks:
        lines.add('    cipher: ${_quote(node.cipher)}');
        lines.add('    password: ${_quote(node.password)}');
        lines.add('    udp: true');
    }
    if (node.tls) lines.add('    tls: true');
    if (node.sni.isNotEmpty) lines.add('    servername: ${_quote(node.sni)}');
    if (node.allowInsecure) lines.add('    skip-cert-verify: true');
    if (node.clientFingerprint.isNotEmpty) {
      lines.add('    client-fingerprint: ${_quote(node.clientFingerprint)}');
    }
    if (node.flow.isNotEmpty) lines.add('    flow: ${_quote(node.flow)}');
    if (node.network.isNotEmpty && node.network != 'tcp') {
      lines.add('    network: ${_quote(node.network)}');
    }
    if (node.network == 'ws') {
      lines.addAll([
        '    ws-opts:',
        '      path: ${_quote(node.wsPath)}',
        if (node.wsHost.isNotEmpty) ...[
          '      headers:',
          '        Host: ${_quote(node.wsHost)}',
        ],
      ]);
    }
    if (node.network == 'grpc' && node.grpcServiceName.isNotEmpty) {
      lines.addAll([
        '    grpc-opts:',
        '      grpc-service-name: ${_quote(node.grpcServiceName)}',
      ]);
    }
    if (node.realityPublicKey.isNotEmpty) {
      lines.addAll([
        '    reality-opts:',
        '      public-key: ${_quote(node.realityPublicKey)}',
        if (node.realityShortId.isNotEmpty)
          '      short-id: ${_quote(node.realityShortId)}',
      ]);
    }
    if (node.plugin.isNotEmpty) {
      lines.add('    plugin: ${_quote(node.plugin)}');
      if (node.pluginMode.isNotEmpty || node.pluginHost.isNotEmpty) {
        lines.add('    plugin-opts:');
        if (node.pluginMode.isNotEmpty) {
          lines.add('      mode: ${_quote(node.pluginMode)}');
        }
        if (node.pluginHost.isNotEmpty) {
          lines.add('      host: ${_quote(node.pluginHost)}');
        }
      }
    }
    return lines;
  }

  static List<String> _uniqueNames(List<ProxyNode> nodes) {
    final used = <String>{};
    return [
      for (final node in nodes)
        () {
          var name = node.name.isEmpty
              ? '${node.type}-${node.server}'
              : node.name;
          var suffix = 2;
          while (!used.add(name)) {
            name = '${node.name}-${suffix++}';
          }
          return name;
        }(),
    ];
  }

  static String _quote(String value) => jsonEncode(value);
}
