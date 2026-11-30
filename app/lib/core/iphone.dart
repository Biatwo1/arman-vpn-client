import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'core_api.dart';

class IPhoneCore {
  IPhoneCore(this.directory);
  final String directory;
  static const channel = MethodChannel('arman/iphone');
  static final mode = ValueNotifier<String>('vpn');

  Future<CoreApi> connect() async {
    try {
      final address = await channel
          .invokeMethod<String>('endpoint')
          .timeout(const Duration(seconds: 12));
      if (address == null || address.isEmpty) {
        throw const CoreUnavailable(CoreProblem.starting);
      }
      return CoreApi(await CoreLocator.locate(directory, listen: address));
    } on PlatformException catch (error) {
      throw CoreUnavailable(CoreProblem.exited, error.message ?? error.code);
    } on TimeoutException {
      throw const CoreUnavailable(CoreProblem.notAnswering);
    }
  }

  static Future<void> setOn(bool on) async {
    try {
      await channel.invokeMethod<void>('power', {'on': on});
    } on PlatformException catch (error) {
      throw CoreApiException(0, error.message ?? error.code);
    }
  }

  static Future<void> setMode(String value) async {
    try {
      await channel.invokeMethod<void>('setMode', {'mode': value});
    } finally {
      mode.value = await channel.invokeMethod<String>('mode') ?? 'vpn';
    }
  }
}
