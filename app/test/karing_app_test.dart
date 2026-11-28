import 'dart:io';

import 'package:arman_vpn/karing/karing_app.dart';
import 'package:arman_vpn/karing/karing_controller.dart';
import 'package:arman_vpn/karing/karing_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app/karing');

  testWidgets('imports a node into the Karing companion UI', (tester) async {
    final directory = Directory.systemTemp.createTempSync('karing-app-test');
    addTearDown(() => directory.deleteSync(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'excludeFromBackup') return null;
      fail('Unexpected platform call: ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final controller = KaringController(KaringStore(directory));
    await tester.pumpWidget(KaringApp(controller: controller));
    await tester.pump();
    expect(find.text('Arman Karing'), findsOneWidget);

    await tester.tap(find.text('节点'));
    await tester.pump();
    const linksText =
        'vless://11111111-1111-1111-1111-111111111111@example.com:443#VLESS%20Node';
    await tester.enterText(find.byType(TextField).first, linksText);
    await tester.runAsync(() => controller.importText(linksText));
    await tester.pump();
    await tester.pump();

    expect(
      controller.preferences.nodes,
      hasLength(1),
      reason: controller.message ?? 'import did not finish',
    );
    expect(find.text('VLESS Node'), findsOneWidget);
    expect(find.text('已保存 1 个节点'), findsOneWidget);
  });
}
