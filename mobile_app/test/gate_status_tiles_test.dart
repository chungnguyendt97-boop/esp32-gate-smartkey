import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate_smartlock/widgets/gate_status_tiles.dart';

void main() {
  testWidgets('status tiles fit narrow screens with long values', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: SizedBox(
              width: 224,
              child: GateStatusTiles(
                doorStatus: 'MỞ QUÁ LÂU!',
                bleStatus: '-127 dBm',
                wifiStatus: '192.168.123.254 · Wi-Fi connected',
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('192.168.123.254 · Wi-Fi connected'), findsOneWidget);
    expect(find.text('Cảm biến cửa'), findsOneWidget);
  });
}
