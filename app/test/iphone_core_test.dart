import 'dart:io';

import 'package:arman_vpn/core/core_api.dart';
import 'package:arman_vpn/core/iphone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(IPhoneCore.channel, null));

  test('an unavailable extension endpoint is retried without using the desktop port', () async {
    messenger.setMockMethodCallHandler(IPhoneCore.channel, (_) async => null);
    await expectLater(
      IPhoneCore('').connect(),
      throwsA(
        isA<CoreUnavailable>().having(
          (e) => e.problem,
          'problem',
          CoreProblem.starting,
        ),
      ),
    );
  });

  test('each process handoff uses a fresh endpoint and token', () async {
    final dir = await Directory.systemTemp.createTemp('arman-iphone');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/${CoreLocator.tokenFile}');
    var address = '127.0.0.1:51001';
    messenger.setMockMethodCallHandler(IPhoneCore.channel, (call) async {
      expect(call.method, 'endpoint');
      return address;
    });
    final core = IPhoneCore(dir.path);
    for (final token in ['offline-owner', 'extension-owner']) {
      await file.writeAsString(token);
      final api = await core.connect();
      try {
        expect(api.endpoint.baseUri.authority, address);
        expect(api.endpoint.token, token);
      } finally {
        api.close();
      }
      address = '127.0.0.1:51002';
    }
  });

  test('iOS start errors reach the user', () async {
    messenger.setMockMethodCallHandler(IPhoneCore.channel, (_) async {
      throw PlatformException(code: 'iphone', message: 'missing entitlement');
    });
    await expectLater(
      IPhoneCore.setOn(true),
      throwsA(
        isA<CoreApiException>().having(
          (e) => e.message,
          'message',
          'missing entitlement',
        ),
      ),
    );
  });
}
