import 'dart:io';

import 'package:arman_vpn/core/core_api.dart';
import 'package:arman_vpn/core/ios_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app/ios');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('uses the extension core while the VPN is starting', () async {
    final dir = await Directory.systemTemp.createTemp('ios-core-test');
    addTearDown(() => dir.delete(recursive: true));
    final sep = Platform.pathSeparator;
    await File('${dir.path}$sep${CoreLocator.tokenFile}')
        .writeAsString('test-profile-token');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? token;
    server.listen((request) async {
      token = request.headers.value('X-Local-Token');
      request.response
        ..headers.contentType = ContentType.json
        ..write('{"state":{"phase":"off"}}');
      await request.response.close();
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'isRunning' => false,
        'dashboardAddress' => '127.0.0.1:${server.port}',
        'vpnActive' => true,
        _ => fail('Unexpected platform call: ${call.method}'),
      };
    });
    final api = await HttpOverrides.runWithHttpOverrides(
      () => IosCore(dir.path).connect(),
      _LoopbackHttpOverrides(),
    );
    addTearDown(api.close);
    expect(token, 'test-profile-token');
  });

  test('starts the app core when no tunnel owns it', () {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'isRunning' => false,
        'dashboardAddress' => '',
        'vpnActive' => false,
        'startCore' => 'cannot create the shared directory',
        _ => fail('Unexpected platform call: ${call.method}'),
      };
    });
    return expectLater(
      IosCore('').connect(),
      throwsA(
        isA<CoreUnavailable>()
            .having((e) => e.problem, 'problem', CoreProblem.exited)
            .having(
              (e) => e.detail,
              'detail',
              'cannot create the shared directory',
            ),
      ),
    );
  });

  test('surfaces a denied VPN permission', () {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setOn');
      expect(call.arguments, {'on': true});
      throw PlatformException(code: 'vpn_denied', message: 'denied');
    });
    return expectLater(IosCore.setOn(true), throwsA(isA<VpnNotAllowed>()));
  });
}
