import 'package:flutter/services.dart';

import 'core_api.dart';

class IosCore {
  static const _channel = MethodChannel('app/ios');

  static Future<String> dataDir() async =>
      await _channel.invokeMethod<String>('dataDir') ?? '';

  static Future<void> setOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setOn', {'on': on});
    } on PlatformException catch (e) {
      if (e.code == 'vpn_denied') throw const VpnNotAllowed();
      throw CoreApiException(0, e.message ?? e.code);
    }
  }

  static Future<bool> isRunning() async =>
      await _channel.invokeMethod<bool>('isRunning') ?? false;

  static Future<bool> vpnActive() async =>
      await _channel.invokeMethod<bool>('vpnActive') ?? false;

  static Future<String> dashboardAddress() async =>
      await _channel.invokeMethod<String>('dashboardAddress') ?? '';

  static Future<bool> openUrl(String url) async =>
      await _channel.invokeMethod<bool>('openUrl', {'url': url}) ?? false;

  static Future<String> abi() async =>
      await _channel.invokeMethod<String>('abi') ?? 'arm64';

  IosCore(this._dataDir);

  final String _dataDir;

  /// Uses the extension's core while the VPN is active; otherwise starts the
  /// core in the app process so sign-in and settings work before connecting.
  Future<CoreApi> connect() async {
    if (!await isRunning()) {
      final address = await dashboardAddress();
      if (address.isEmpty && await vpnActive()) {
        throw const CoreUnavailable(CoreProblem.starting);
      }
      if (address.isEmpty) {
        final error = await _channel.invokeMethod<String>('startCore');
        if (error != null && error.isNotEmpty) {
          throw CoreUnavailable(CoreProblem.exited, error);
        }
        throw const CoreUnavailable(CoreProblem.starting);
      }
    }
    final listen = await dashboardAddress();
    if (listen.isEmpty) throw const CoreUnavailable(CoreProblem.starting);
    final api = CoreApi(await CoreLocator.locate(_dataDir, listen: listen));
    try {
      await api.status();
      return api;
    } on Exception {
      api.close();
      rethrow;
    }
  }
}
