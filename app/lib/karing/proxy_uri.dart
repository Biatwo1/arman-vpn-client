import 'dart:convert';

import 'proxy_node.dart';

class ProxyUriParser {
  static ProxyNode parse(String input) {
    final value = input.trim();
    if (value.isEmpty) throw const FormatException('Empty proxy URI');
    if (value.toLowerCase().startsWith('vmess://')) return _vmess(value);
    if (value.toLowerCase().startsWith('vless://')) return _vless(value);
    if (value.toLowerCase().startsWith('trojan://')) return _trojan(value);
    if (value.toLowerCase().startsWith('ss://')) return _shadowsocks(value);
    throw const FormatException('Unsupported proxy URI');
  }

  static List<ProxyNode> parseMany(String input) {
    final nodes = <ProxyNode>[];
    final errors = <String>[];
    for (final line in const LineSplitter().convert(input)) {
      final value = line.trim();
      if (value.isEmpty || value.startsWith('#')) continue;
      try {
        nodes.add(parse(value));
      } on FormatException catch (error) {
        errors.add('$value: ${error.message}');
      }
    }
    if (nodes.isEmpty && errors.isNotEmpty) {
      throw FormatException(errors.join('\n'));
    }
    return nodes;
  }

  static ProxyNode _vless(String value) {
    final uri = Uri.parse(value);
    final port = uri.hasPort ? uri.port : 0;
    final uuid = uri.userInfo.isNotEmpty ? uri.userInfo : '';
    if (uuid.isEmpty || uri.host.isEmpty || port == 0) {
      throw const FormatException('Invalid VLESS URI');
    }
    final query = uri.queryParameters;
    final security = (query['security'] ?? '').toLowerCase();
    final network = (query['type'] ?? 'tcp').toLowerCase();
    return ProxyNode(
      name: _name(uri.fragment, uri.host),
      protocol: ProxyProtocol.vless,
      server: uri.host,
      port: port,
      uuid: uuid,
      tls: security == 'tls' || security == 'reality' || query['tls'] == '1',
      sni: query['sni'] ?? query['serverName'] ?? '',
      allowInsecure: query['allowInsecure'] == '1' || query['insecure'] == '1',
      network: network,
      wsPath: query['path'] ?? '/',
      wsHost: query['host'] ?? '',
      grpcServiceName: query['serviceName'] ?? '',
      realityPublicKey: query['pbk'] ?? '',
      realityShortId: query['sid'] ?? '',
      flow: query['flow'] ?? '',
      clientFingerprint: query['fp'] ?? '',
    );
  }

  static ProxyNode _trojan(String value) {
    final uri = Uri.parse(value);
    final port = uri.hasPort ? uri.port : 0;
    if (uri.userInfo.isEmpty || uri.host.isEmpty || port == 0) {
      throw const FormatException('Invalid Trojan URI');
    }
    final query = uri.queryParameters;
    return ProxyNode(
      name: _name(uri.fragment, uri.host),
      protocol: ProxyProtocol.trojan,
      server: uri.host,
      port: port,
      password: uri.userInfo,
      tls: true,
      sni: query['sni'] ?? query['peer'] ?? '',
      allowInsecure: query['allowInsecure'] == '1' || query['insecure'] == '1',
      network: (query['type'] ?? 'tcp').toLowerCase(),
      wsPath: query['path'] ?? '/',
      wsHost: query['host'] ?? '',
      grpcServiceName: query['serviceName'] ?? '',
      clientFingerprint: query['fp'] ?? '',
    );
  }

  static ProxyNode _vmess(String value) {
    final encoded = value.substring('vmess://'.length).split('#').first;
    final json = jsonDecode(_decodeBase64(encoded));
    if (json is! Map<String, Object?>) {
      throw const FormatException('Invalid VMess JSON');
    }
    final server = '${json['add'] ?? ''}';
    final port = int.tryParse('${json['port'] ?? ''}') ?? 0;
    final uuid = '${json['id'] ?? ''}';
    if (server.isEmpty || port == 0 || uuid.isEmpty) {
      throw const FormatException('Incomplete VMess node');
    }
    final network = '${json['net'] ?? 'tcp'}'.toLowerCase();
    final tlsValue = '${json['tls'] ?? ''}'.toLowerCase();
    final tls =
        tlsValue.isNotEmpty && tlsValue != 'none' && tlsValue != 'false';
    final insecure = json['allowInsecure'];
    return ProxyNode(
      name: _name('${json['ps'] ?? ''}', server),
      protocol: ProxyProtocol.vmess,
      server: server,
      port: port,
      uuid: uuid,
      cipher: '${json['scy'] ?? 'auto'}',
      tls: tls,
      sni: '${json['sni'] ?? json['host'] ?? ''}',
      allowInsecure: insecure == true || insecure == 1 || insecure == '1',
      network: network,
      wsPath: '${json['path'] ?? '/'}',
      wsHost: '${json['host'] ?? ''}',
      grpcServiceName: '${json['path'] ?? ''}',
      clientFingerprint: '${json['fp'] ?? ''}',
    );
  }

  static ProxyNode _shadowsocks(String value) {
    final raw = value.substring('ss://'.length);
    final hash = raw.lastIndexOf('#');
    final fragment = hash >= 0
        ? Uri.decodeComponent(raw.substring(hash + 1))
        : '';
    final body = hash >= 0 ? raw.substring(0, hash) : raw;
    final queryIndex = body.indexOf('?');
    final query = queryIndex >= 0
        ? Uri.splitQueryString(body.substring(queryIndex + 1))
        : <String, String>{};
    final main = queryIndex >= 0 ? body.substring(0, queryIndex) : body;
    final at = main.lastIndexOf('@');
    late String userInfo;
    late String host;
    late int port;
    if (at >= 0) {
      userInfo = _decodeBase64(main.substring(0, at));
      final endpoint = Uri.parse('ss://${main.substring(at + 1)}');
      host = endpoint.host;
      port = endpoint.hasPort ? endpoint.port : 0;
    } else {
      final decoded = _decodeBase64(main);
      final decodedAt = decoded.lastIndexOf('@');
      if (decodedAt < 0) throw const FormatException('Invalid Shadowsocks URI');
      userInfo = decoded.substring(0, decodedAt);
      final endpoint = Uri.parse('ss://${decoded.substring(decodedAt + 1)}');
      host = endpoint.host;
      port = endpoint.hasPort ? endpoint.port : 0;
    }
    final separator = userInfo.indexOf(':');
    if (separator <= 0 || host.isEmpty || port == 0) {
      throw const FormatException('Invalid Shadowsocks credentials');
    }
    final plugin = query['plugin'] ?? '';
    final pluginParts = plugin.split(';');
    return ProxyNode(
      name: _name(fragment, host),
      protocol: ProxyProtocol.shadowsocks,
      server: host,
      port: port,
      cipher: userInfo.substring(0, separator),
      password: userInfo.substring(separator + 1),
      plugin: pluginParts.isNotEmpty ? pluginParts.first : '',
      pluginMode:
          _option(pluginParts, 'obfs') ?? _option(pluginParts, 'mode') ?? '',
      pluginHost: _option(pluginParts, 'obfs-host') ?? '',
    );
  }

  static String? _option(List<String> parts, String key) {
    for (final part in parts.skip(1)) {
      if (part.startsWith('$key=')) return part.substring(key.length + 1);
    }
    return null;
  }

  static String _name(String fragment, String fallback) {
    final value = fragment.trim();
    if (value.isEmpty) return fallback;
    try {
      return Uri.decodeComponent(value);
    } on FormatException {
      return value;
    }
  }

  static String _decodeBase64(String value) {
    final normalized = value.trim().replaceAll('-', '+').replaceAll('_', '/');
    final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
    return utf8.decode(base64.decode(padded));
  }
}
