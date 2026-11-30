import 'package:flutter/services.dart';

import 'core_api.dart';
/// The user did not allow the app to set up a VPN.
class VpnNotAllowed implements Exception {
  const VpnNotAllowed();
}

/// The core on iOS: while the UI is open and the VPN is off, the core runs
/// in this app's process (as on Android, with the proxy off, so settings and
/// accounts work). Turned on, the VPN is a Network Extension (the tunnel
/// provider in ios/TunnelExtension) that runs its own copy of the core in
/// the extension's process and stays up while the UI is closed; the UI then
/// talks to that core through the same HTTP API, whose address and token
/// the core writes into the shared data folder.
class IosCore {
  static const _channel = MethodChannel('app/ios');

  /// The core's data folder in the app group container, shared with the
  /// tunnel extension.
  static Future<String> dataDir() async =>
      await _channel.invokeMethod<String>('dataDir') ?? '';

  IosCore(this._dataDir);

  final String _dataDir;

  /// Opens a client of the core, starting the core (off) in this process
  /// when neither it nor the extension's core runs; it throws
  /// [CoreUnavailable] until the core answers. When the VPN is up, the
  /// extension's core answers and this process runs none.
  Future<CoreApi> connect() async {
    if (await _channel.invokeMethod<bool>('isRunning') != true) {
      final error = await _channel.invokeMethod<String>('startCore');
      if (error != null) throw CoreUnavailable(CoreProblem.exited, error);
      throw const CoreUnavailable(CoreProblem.starting);
    }
    final listen = await _channel.invokeMethod<String>('dashboardAddress');
    if (listen == null || listen.isEmpty) {
      throw const CoreUnavailable(CoreProblem.starting);
    }
    final api = CoreApi(await CoreLocator.locate(_dataDir, listen: listen));
    try {
      await api.status();
      return api;
    } on Exception {
      api.close();
      rethrow;
    }
  }

  /// Turns the VPN (and its core in the extension) on or off. It throws
  /// [VpnNotAllowed] when the user refuses iOS's VPN permission.
  static Future<void> setOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setOn', {'on': on});
    } on PlatformException catch (e) {
      if (e.code == 'vpn_denied') throw const VpnNotAllowed();
      throw CoreApiException(0, e.message ?? e.code);
    }
  }

  /// Opens [url] in the app that handles it (such as a tg:// link).
  static Future<bool> openUrl(String url) async =>
      await _channel.invokeMethod<bool>('openUrl', {'url': url}) ?? false;

  /// Saves [bytes] as a file where the user picks with the system's dialog
  /// (UIDocumentPicker); the file's name, or null when the user backed out.
  static Future<String?> saveFile(String name, Uint8List bytes) =>
      _channel.invokeMethod<String>('saveFile', {
        'name': name,
        'bytes': bytes,
      });

  /// The bytes of a file the user picks with the system's dialog, or null
  /// when the user backed out. Read to the end: the picker's reported size
  /// can be wrong for a file saved through it.
  static Future<Uint8List?> openFile() =>
      _channel.invokeMethod<Uint8List>('openFile');
}
