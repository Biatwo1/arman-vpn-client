import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'karing_bridge.dart';
import 'proxy_node.dart';

class KaringPreferences {
  const KaringPreferences({
    this.nodes = const [],
    this.rules = defaultRules,
    this.workerUrl = '',
    this.uploadToken = '',
    this.configName = 'Arman Karing',
  });

  final List<ProxyNode> nodes;
  final String rules;
  final String workerUrl;
  final String uploadToken;
  final String configName;

  static const defaultRules = '''
# 国内流量直连，其余交给 AUTO 节点组
GEOIP,CN,DIRECT
MATCH,PROXY
''';

  KaringPreferences copyWith({
    List<ProxyNode>? nodes,
    String? rules,
    String? workerUrl,
    String? uploadToken,
    String? configName,
  }) => KaringPreferences(
    nodes: nodes ?? this.nodes,
    rules: rules ?? this.rules,
    workerUrl: workerUrl ?? this.workerUrl,
    uploadToken: uploadToken ?? this.uploadToken,
    configName: configName ?? this.configName,
  );

  Map<String, Object?> toJson() => {
    'nodes': nodes.map((node) => node.toJson()).toList(),
    'rules': rules,
    'workerUrl': workerUrl,
    'uploadToken': uploadToken,
    'configName': configName,
  };

  factory KaringPreferences.fromJson(Map<String, Object?> json) {
    final nodes = json['nodes'];
    return KaringPreferences(
      nodes: nodes is List
          ? nodes
                .whereType<Map>()
                .map(
                  (item) => ProxyNode.fromJson(Map<String, Object?>.from(item)),
                )
                .toList()
          : const [],
      rules: json['rules'] as String? ?? defaultRules,
      workerUrl: json['workerUrl'] as String? ?? '',
      uploadToken: json['uploadToken'] as String? ?? '',
      configName: json['configName'] as String? ?? 'Arman Karing',
    );
  }
}

class KaringStore {
  KaringStore(this.directory);

  final Directory directory;

  File get file =>
      File('${directory.path}${Platform.pathSeparator}karing.json');

  Future<KaringPreferences> load() async {
    try {
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, Object?>
          ? KaringPreferences.fromJson(json)
          : const KaringPreferences();
    } on FileSystemException {
      return const KaringPreferences();
    } on FormatException {
      return const KaringPreferences();
    }
  }

  Future<void> save(KaringPreferences preferences) async {
    await directory.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(preferences.toJson()),
      flush: true,
    );
    try {
      await KaringBridge.excludeFromBackup(file.path);
    } on MissingPluginException {
      // Desktop tests and non-iOS hosts do not have the native backup API.
    } on PlatformException {
      // The file remains protected by the app sandbox and data protection.
    }
  }
}
