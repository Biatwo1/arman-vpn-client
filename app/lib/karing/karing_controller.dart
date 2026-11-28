import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'clash_config.dart';
import 'config_host.dart';
import 'karing_bridge.dart';
import 'karing_store.dart';
import 'proxy_node.dart';
import 'proxy_uri.dart';
import 'subscription_service.dart';

class KaringController extends ChangeNotifier {
  KaringController(this.store);

  final KaringStore store;
  KaringPreferences preferences = const KaringPreferences();
  final Map<String, int?> latency = {};
  final Set<String> testingNodes = {};
  bool busy = false;
  String? message;
  bool karingInstalled = false;
  String? hostedConfigId;

  Future<void> load() async {
    preferences = await store.load();
    karingInstalled = await KaringBridge.canOpenKaring();
    notifyListeners();
  }

  Future<void> importText(String text) async {
    final nodes = ProxyUriParser.parseMany(text);
    await _run(() async {
      preferences = preferences.copyWith(
        nodes: _merge(preferences.nodes, nodes),
      );
      await store.save(preferences);
      message = 'Imported ${nodes.length} node(s)';
    });
  }

  Future<void> importSubscription(String url) async {
    await _run(() async {
      final uris = await SubscriptionService.fetchNodeUris(url);
      final nodes = uris
          .map((uri) => ProxyUriParser.parse(uri.toString()))
          .toList();
      preferences = preferences.copyWith(
        nodes: _merge(preferences.nodes, nodes),
      );
      await store.save(preferences);
      message = 'Subscription updated: ${nodes.length} node(s)';
    });
  }

  Future<void> removeNode(String name) async {
    await _run(() async {
      preferences = preferences.copyWith(
        nodes: preferences.nodes.where((node) => node.name != name).toList(),
      );
      latency.remove(name);
      await store.save(preferences);
    });
  }

  Future<void> saveRules(String rules) async {
    await _run(() async {
      preferences = preferences.copyWith(rules: rules);
      await store.save(preferences);
      message = 'Routing rules saved';
    });
  }

  Future<void> saveWorker({required String url, required String token}) async {
    await _run(() async {
      preferences = preferences.copyWith(workerUrl: url, uploadToken: token);
      await store.save(preferences);
      message = 'Config worker saved';
    });
  }

  Future<void> saveName(String name) async {
    await _run(() async {
      preferences = preferences.copyWith(configName: name);
      await store.save(preferences);
    });
  }

  Future<int?> testNode(ProxyNode node) async {
    final key = '${node.name}\u0000${node.server}\u0000${node.port}';
    latency[key] = null;
    testingNodes.add(key);
    notifyListeners();
    final stopwatch = Stopwatch()..start();
    int? result;
    try {
      final socket = await Socket.connect(
        node.server,
        node.port,
        timeout: const Duration(seconds: 8),
      );
      socket.destroy();
      result = stopwatch.elapsedMilliseconds;
      return result;
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    } finally {
      stopwatch.stop();
      latency[key] = result;
      testingNodes.remove(key);
      notifyListeners();
    }
  }

  Future<void> testAll() async {
    await _run(() async {
      await Future.wait(preferences.nodes.map(testNode));
    });
  }

  String yaml() => ClashConfigGenerator.generate(
    preferences.nodes,
    rules: preferences.rules,
  );

  Future<void> installConfig({String? manualUrl}) async {
    await _run(() async {
      final url = manualUrl?.trim().isNotEmpty == true
          ? manualUrl!.trim()
          : await _upload();
      final opened = await KaringBridge.installConfig(
        url,
        preferences.configName,
      );
      if (!opened) {
        throw const FormatException(
          'Karing is not installed or cannot be opened',
        );
      }
      message = 'Karing opened; confirm the import there';
    });
  }

  Future<String> _upload() async {
    if (preferences.workerUrl.isEmpty || preferences.uploadToken.isEmpty) {
      throw const FormatException('Configure the HTTPS config worker first');
    }
    final host = ConfigHost(
      workerUrl: preferences.workerUrl,
      uploadToken: preferences.uploadToken,
    );
    if (hostedConfigId != null) await host.delete(hostedConfigId!);
    final hosted = await host.upload(preferences.configName, yaml());
    hostedConfigId = hosted.id;
    return hosted.url;
  }

  Future<void> deleteHostedConfig() async {
    final id = hostedConfigId;
    if (id == null || preferences.workerUrl.isEmpty) return;
    await ConfigHost(
      workerUrl: preferences.workerUrl,
      uploadToken: preferences.uploadToken,
    ).delete(id);
    hostedConfigId = null;
  }

  Future<void> connect() => _karingAction(KaringBridge.connect, 'Connect');

  Future<void> disconnect() =>
      _karingAction(KaringBridge.disconnect, 'Disconnect');

  Future<void> reconnect() =>
      _karingAction(KaringBridge.reconnect, 'Reconnect');

  Future<void> shareYaml() async {
    await KaringBridge.shareText(yaml());
    message = 'Config exported';
    notifyListeners();
  }

  Future<void> refreshInstallState() async {
    karingInstalled = await KaringBridge.canOpenKaring();
    notifyListeners();
  }

  Future<void> _karingAction(
    Future<bool> Function() action,
    String label,
  ) async {
    await _run(() async {
      final opened = await action();
      if (!opened) {
        throw const FormatException(
          'Karing is not installed or cannot be opened',
        );
      }
      message = '$label request sent to Karing';
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    message = null;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      message = error
          .toString()
          .replaceFirst('FormatException: ', '')
          .replaceFirst('HttpException: ', '');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  List<ProxyNode> _merge(List<ProxyNode> current, List<ProxyNode> incoming) {
    final result = [...current];
    final keys = current.map(_nodeKey).toSet();
    for (final node in incoming) {
      final key = _nodeKey(node);
      if (keys.add(key)) result.add(node);
    }
    return result;
  }

  static String _nodeKey(ProxyNode node) =>
      '${node.type}\u0000${node.server}\u0000${node.port}\u0000${node.uuid}\u0000${node.password}';
}
