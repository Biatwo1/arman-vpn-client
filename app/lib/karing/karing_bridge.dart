import 'package:flutter/services.dart';

class KaringBridge {
  static const _channel = MethodChannel('app/karing');

  static Future<String> dataDir() async =>
      await _channel.invokeMethod<String>('dataDir') ?? '';

  static Future<bool> canOpenKaring() async =>
      await _channel.invokeMethod<bool>('canOpenKaring') ?? false;

  static Future<bool> openKaring(
    String action, {
    Map<String, String>? query,
  }) async {
    final parameters = query == null || query.isEmpty ? null : query;
    final uri = Uri(
      scheme: 'karing',
      host: action,
      queryParameters: parameters,
    );
    return await _channel.invokeMethod<bool>('openUrl', {
          'url': uri.toString(),
        }) ??
        false;
  }

  static Future<bool> installConfig(String url, String name) =>
      openKaring('install-config', query: {'url': url, 'name': name});

  static Future<bool> connect() =>
      openKaring('connect', query: {'background': 'false'});

  static Future<bool> disconnect() =>
      openKaring('disconnect', query: {'background': 'false'});

  static Future<bool> reconnect() =>
      openKaring('reconnect', query: {'background': 'false'});

  static Future<void> shareText(String text) async {
    await _channel.invokeMethod<void>('shareText', {'text': text});
  }

  static Future<void> excludeFromBackup(String path) async {
    await _channel.invokeMethod<void>('excludeFromBackup', {'path': path});
  }
}
