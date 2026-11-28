import 'dart:convert';
import 'dart:io';

import 'package:arman_vpn/karing/clash_config.dart';
import 'package:arman_vpn/karing/karing_bridge.dart';
import 'package:arman_vpn/karing/karing_store.dart';
import 'package:arman_vpn/karing/proxy_node.dart';
import 'package:arman_vpn/karing/proxy_uri.dart';
import 'package:arman_vpn/karing/subscription_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses a VLESS WebSocket node', () {
    final node = ProxyUriParser.parse(
      'vless://11111111-1111-1111-1111-111111111111@example.com:443'
      '?type=ws&security=tls&sni=cdn.example.com&host=cdn.example.com'
      '&path=%2Fws&fp=chrome#VLESS%20Node',
    );
    expect(node.protocol, ProxyProtocol.vless);
    expect(node.name, 'VLESS Node');
    expect(node.server, 'example.com');
    expect(node.port, 443);
    expect(node.tls, isTrue);
    expect(node.network, 'ws');
    expect(node.wsHost, 'cdn.example.com');
    expect(node.wsPath, '/ws');
    expect(node.clientFingerprint, 'chrome');
  });

  test('parses a VMess JSON node', () {
    final json = jsonEncode({
      'v': '2',
      'ps': 'VMess Node',
      'add': 'vmess.example.com',
      'port': '443',
      'id': '22222222-2222-2222-2222-222222222222',
      'aid': '0',
      'scy': 'auto',
      'net': 'grpc',
      'type': 'none',
      'host': '',
      'path': 'grpc-service',
      'tls': 'tls',
      'sni': 'vmess.example.com',
    });
    final node = ProxyUriParser.parse(
      'vmess://${base64Url.encode(utf8.encode(json))}',
    );
    expect(node.protocol, ProxyProtocol.vmess);
    expect(node.name, 'VMess Node');
    expect(node.network, 'grpc');
    expect(node.grpcServiceName, 'grpc-service');
    expect(node.tls, isTrue);
  });

  test('parses Trojan and SIP002 Shadowsocks nodes', () {
    final trojan = ProxyUriParser.parse(
      'trojan://secret@trojan.example.com:443?sni=cdn.example.com#Trojan',
    );
    expect(trojan.protocol, ProxyProtocol.trojan);
    expect(trojan.password, 'secret');
    expect(trojan.sni, 'cdn.example.com');

    final credentials = base64Url.encode(utf8.encode('aes-128-gcm:password'));
    final ss = ProxyUriParser.parse(
      'ss://$credentials@ss.example.com:8388#Shadowsocks',
    );
    expect(ss.protocol, ProxyProtocol.shadowsocks);
    expect(ss.cipher, 'aes-128-gcm');
    expect(ss.password, 'password');
    expect(ss.port, 8388);
  });

  test('decodes a base64 subscription', () {
    final links = [
      'trojan://secret@one.example.com:443#One',
      'ss://${base64Url.encode(utf8.encode('aes-256-gcm:secret'))}@two.example.com:8388#Two',
    ].join('\n');
    final uris = SubscriptionService.parseSubscription(
      base64Url.encode(utf8.encode(links)),
    );
    expect(uris, hasLength(2));
    expect(uris.first.scheme, 'trojan');
    expect(uris.last.scheme, 'ss');
  });

  test('generates Clash proxies, groups, DNS and rules', () {
    final nodes = [
      ProxyUriParser.parse(
        'vless://11111111-1111-1111-1111-111111111111@example.com:443'
        '?type=ws&security=tls&sni=cdn.example.com&host=cdn.example.com&path=%2Fws#Node',
      ),
      ProxyUriParser.parse('trojan://secret@two.example.com:443#Two'),
    ];
    final yaml = ClashConfigGenerator.generate(
      nodes,
      rules: 'GEOIP,CN,DIRECT\nMATCH,PROXY',
    );
    expect(yaml, contains('type: vless'));
    expect(yaml, contains('uuid: "11111111-1111-1111-1111-111111111111"'));
    expect(yaml, contains('type: trojan'));
    expect(yaml, contains('name: AUTO'));
    expect(yaml, contains('type: url-test'));
    expect(yaml, contains('name: PROXY'));
    expect(yaml, contains('"GEOIP,CN,DIRECT"'));
    expect(yaml, contains('"MATCH,PROXY"'));
    expect(yaml, contains('enhanced-mode: fake-ip'));
  });

  test('stores and restores Karing preferences', () async {
    final directory = await Directory.systemTemp.createTemp(
      'karing-store-test',
    );
    addTearDown(() => directory.delete(recursive: true));
    final store = KaringStore(directory);
    final node = ProxyUriParser.parse('trojan://secret@example.com:443#Saved');
    final preferences = KaringPreferences(
      nodes: [node],
      workerUrl: 'https://config.example.workers.dev',
      uploadToken: 'token',
      configName: 'Test Config',
    );
    await store.save(preferences);
    final restored = await store.load();
    expect(restored.nodes.single.name, 'Saved');
    expect(restored.nodes.single.password, 'secret');
    expect(restored.workerUrl, preferences.workerUrl);
    expect(restored.uploadToken, 'token');
    expect(restored.configName, 'Test Config');
  });

  test('builds Karing install URL through the platform channel', () async {
    const channel = MethodChannel('app/karing');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? opened;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openUrl');
      opened = (call.arguments as Map)['url'] as String;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final result = await KaringBridge.installConfig(
      'https://config.example.workers.dev/c/abc',
      'My Config',
    );
    expect(result, isTrue);
    final uri = Uri.parse(opened!);
    expect(uri.scheme, 'karing');
    expect(uri.host, 'install-config');
    expect(
      uri.queryParameters['url'],
      'https://config.example.workers.dev/c/abc',
    );
    expect(uri.queryParameters['name'], 'My Config');
  });
}
