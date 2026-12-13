import 'package:flutter_test/flutter_test.dart';
import 'package:gate_smartlock/services/gate_connection_service.dart';

void main() {
  group('GateStatus.fromJson', () {
    test('parses status fields', () {
      final status = GateStatus.fromJson({
        'locked': 0,
        'latch': 1,
        'door': 1,
        'alarm': 1,
        'holdMs': 2500,
        'bleRssi': -62,
        'wifi': 1,
        'ip': '192.168.1.20',
        'wifiRssi': -48,
        'mqtt': 1,
        'evt': 'UNLOCKED',
      });

      expect(status.locked, isFalse);
      expect(status.latchOpen, isTrue);
      expect(status.doorOpen, isTrue);
      expect(status.alarmActive, isTrue);
      expect(status.unlockHoldMs, 2500);
      expect(status.bleRssi, -62);
      expect(status.wifiConnected, isTrue);
      expect(status.ipAddress, '192.168.1.20');
      expect(status.wifiRssi, -48);
      expect(status.mqttConnected, isTrue);
      expect(status.lastEvent, 'UNLOCKED');
    });

    test('uses defaults for missing fields', () {
      final status = GateStatus.fromJson({});

      expect(status.locked, isTrue);
      expect(status.latchOpen, isFalse);
      expect(status.doorOpen, isFalse);
      expect(status.alarmActive, isFalse);
      expect(status.unlockHoldMs, 4000);
      expect(status.bleRssi, -127);
      expect(status.wifiConnected, isFalse);
      expect(status.ipAddress, isEmpty);
      expect(status.wifiRssi, -127);
      expect(status.mqttConnected, isFalse);
      expect(status.lastEvent, isEmpty);
    });
  });
}
