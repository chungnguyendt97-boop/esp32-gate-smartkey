import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TransportMode { ble, wifiLan, mqtt }

class GateBleUuids {
  static final Guid service = Guid('b4e10001-7a3c-4f2e-9b1d-6e5f4a3c2b10');
  static final Guid challenge = Guid('b4e10002-7a3c-4f2e-9b1d-6e5f4a3c2b10');
  static final Guid command = Guid('b4e10003-7a3c-4f2e-9b1d-6e5f4a3c2b10');
  static final Guid status = Guid('b4e10004-7a3c-4f2e-9b1d-6e5f4a3c2b10');
}

class GateCmd {
  static const int unlockPulse = 0x01;
  static const int lockNow = 0x02;
  static const int holdOpen = 0x03;
  static const int auxChime = 0x04;
  static const int authPing = 0x05;
  static const int setHoldMs = 0x06;
  static const int changePin = 0x07;
  static const int setWifi = 0x08;
  static const int setMqtt = 0x09;
}

class GateStatus {
  final bool locked;
  final bool latchOpen;
  final bool doorOpen;
  final bool alarmActive;
  final int unlockHoldMs;
  final int bleRssi;
  final bool wifiConnected;
  final String ipAddress;
  final int wifiRssi;
  final bool mqttConnected;
  final String lastEvent;

  const GateStatus({
    this.locked = true,
    this.latchOpen = false,
    this.doorOpen = false,
    this.alarmActive = false,
    this.unlockHoldMs = 4000,
    this.bleRssi = -127,
    this.wifiConnected = false,
    this.ipAddress = '',
    this.wifiRssi = -127,
    this.mqttConnected = false,
    this.lastEvent = 'READY',
  });

  factory GateStatus.fromJson(Map<String, dynamic> json) {
    return GateStatus(
      locked: (json['locked'] ?? 1) == 1,
      latchOpen: (json['latch'] ?? 0) == 1,
      doorOpen: (json['door'] ?? 0) == 1,
      alarmActive: (json['alarm'] ?? 0) == 1,
      unlockHoldMs: (json['holdMs'] as num?)?.toInt() ?? 4000,
      bleRssi: (json['bleRssi'] as num?)?.toInt() ?? -127,
      wifiConnected: (json['wifi'] ?? 0) == 1,
      ipAddress: (json['ip'] as String?) ?? '',
      wifiRssi: (json['wifiRssi'] as num?)?.toInt() ?? -127,
      mqttConnected: (json['mqtt'] ?? 0) == 1,
      lastEvent: (json['evt'] as String?) ?? '',
    );
  }
}

class GateConnectionService extends ChangeNotifier {
  static const _secPinKey = 'gate_smartlock_pin';
  static const _prefLanHost = 'gate_lan_host';
  static const _prefMqttHost = 'gate_mqtt_host';
  static const _prefMqttPort = 'gate_mqtt_port';
  static const _prefMqttUser = 'gate_mqtt_user';
  // Legacy key retained only to migrate existing installs.
  static const _prefMqttPass = 'gate_mqtt_pass';
  static const _secMqttPassKey = 'gate_mqtt_password';
  static const _prefMqttPrefix = 'gate_mqtt_prefix';
  static const _prefBioOnly = 'gate_bio_only';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  TransportMode _mode = TransportMode.ble;
  GateStatus _status = const GateStatus();
  final List<String> _logs = <String>[];

  String _pin = '123456';
  bool _biometricOnly = true;

  // Wi-Fi LAN config
  String _lanHost = 'esp32-gate.local';

  // MQTT config
  String _mqttHost = '';
  int _mqttPort = 1883;
  String _mqttUser = '';
  String _mqttPass = '';
  String _mqttPrefix = 'motogate/esp32-gate';

  // BLE state
  BluetoothDevice? _bleDevice;
  BluetoothCharacteristic? _bleChallengeChar;
  BluetoothCharacteristic? _bleCommandChar;
  BluetoothCharacteristic? _bleStatusChar;
  StreamSubscription<BluetoothConnectionState>? _bleConnSub;
  StreamSubscription<List<int>>? _bleChallengeSub;
  StreamSubscription<List<int>>? _bleStatusSub;
  StreamSubscription<List<ScanResult>>? _bleScanSub;
  Uint8List? _bleNonce;
  bool _bleScanning = false;
  bool _bleConnecting = false;
  bool _bleConnected = false;
  bool _lanConnected = false;
  bool _lanChecking = false;
  bool _disposed = false;
  Timer? _lanStatusTimer;

  // MQTT state
  MqttServerClient? _mqttClient;
  StreamSubscription<List<MqttReceivedMessage<MqttMessage>>>? _mqttSub;
  bool _mqttConnecting = false;
  bool _mqttConnected = false;
  bool _mqttDeviceSeen = false;
  Uint8List? _mqttNonce;
  Completer<Uint8List>? _mqttNonceCompleter;

  bool _busy = false;

  TransportMode get mode => _mode;
  GateStatus get status => _status;
  List<String> get logs => List.unmodifiable(_logs);
  String get pin => _pin;
  bool get biometricOnly => _biometricOnly;
  String get lanHost => _lanHost;
  String get mqttHost => _mqttHost;
  int get mqttPort => _mqttPort;
  String get mqttUser => _mqttUser;
  String get mqttPass => _mqttPass;
  String get mqttPrefix => _mqttPrefix;

  bool get isBleScanning => _bleScanning;
  bool get isBleConnecting => _bleConnecting;
  bool get isBleConnected => _bleConnected;
  bool get isMqttConnecting => _mqttConnecting;
  bool get isMqttConnected => _mqttConnected;
  bool get isLanChecking => _lanChecking;
  bool get isEsp32Connected => switch (_mode) {
        TransportMode.ble => _bleConnected,
        TransportMode.wifiLan => _lanConnected,
        TransportMode.mqtt => _mqttConnected && _mqttDeviceSeen,
      };
  bool get isBusy => _busy;

  bool get isReadyForCommands {
    switch (_mode) {
      case TransportMode.ble:
        return _bleConnected;
      case TransportMode.wifiLan:
        return _lanHost.trim().isNotEmpty;
      case TransportMode.mqtt:
        return _mqttConnected;
    }
  }

  Future<void> init() async {
    String? secureMqttPass;
    var secureStorageAvailable = false;
    try {
      final storedPin = await _secureStorage.read(key: _secPinKey);
      if (storedPin != null && storedPin.length >= 4) {
        _pin = storedPin;
      }
      secureMqttPass = await _secureStorage.read(key: _secMqttPassKey);
      secureStorageAvailable = true;
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    _lanHost = prefs.getString(_prefLanHost) ?? 'esp32-gate.local';
    _mqttHost = prefs.getString(_prefMqttHost) ?? '';
    _mqttPort = prefs.getInt(_prefMqttPort) ?? 1883;
    _mqttUser = prefs.getString(_prefMqttUser) ?? '';
    final legacyMqttPass = prefs.getString(_prefMqttPass) ?? '';
    if (secureStorageAvailable &&
        secureMqttPass == null &&
        legacyMqttPass.isNotEmpty) {
      try {
        await _secureStorage.write(key: _secMqttPassKey, value: legacyMqttPass);
        secureMqttPass = legacyMqttPass;
        await prefs.remove(_prefMqttPass);
      } catch (_) {
        // Keep the legacy value so a later launch can retry migration.
      }
    } else if (secureStorageAvailable && secureMqttPass != null) {
      try {
        await prefs.remove(_prefMqttPass);
      } catch (_) {}
    }
    _mqttPass = secureStorageAvailable ? (secureMqttPass ?? '') : '';
    if (legacyMqttPass.isNotEmpty && _mqttPass.isEmpty) {
      _addLog(
          'Không truy cập được mật khẩu MQTT an toàn; hãy nhập lại mật khẩu trong Cài đặt.');
    }
    _mqttPrefix = prefs.getString(_prefMqttPrefix) ?? 'motogate/esp32-gate';
    _biometricOnly = prefs.getBool(_prefBioOnly) ?? true;

    _addLog('Đã tải cấu hình bảo mật. Sẵn sàng kết nối.');
    notifyListeners();
  }

  void setMode(TransportMode next) {
    _mode = next;
    _lanStatusTimer?.cancel();
    if (next == TransportMode.wifiLan) {
      refreshLanStatus(quiet: true);
      _lanStatusTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        refreshLanStatus(quiet: true);
      });
    } else {
      _lanConnected = false;
    }
    notifyListeners();
  }

  Future<void> savePinLocal(String newPin) async {
    _pin = newPin;
    try {
      await _secureStorage.write(key: _secPinKey, value: newPin);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> saveBiometricOnly(bool val) async {
    _biometricOnly = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefBioOnly, val);
    notifyListeners();
  }

  Future<void> saveLanHost(String host) async {
    final next = host.trim();
    if (_lanHost != next) _lanConnected = false;
    _lanHost = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLanHost, _lanHost);
    notifyListeners();
  }

  Future<bool> saveMqttSettings({
    required String host,
    required int port,
    required String user,
    required String pass,
    required String prefix,
  }) async {
    _mqttHost = host.trim();
    _mqttPort = port <= 0 ? 1883 : port;
    _mqttUser = user.trim();
    _mqttPass = pass;
    _mqttPrefix = prefix.trim().isEmpty ? 'motogate/esp32-gate' : prefix.trim();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefMqttHost, _mqttHost);
    await prefs.setInt(_prefMqttPort, _mqttPort);
    await prefs.setString(_prefMqttUser, _mqttUser);
    await prefs.setString(_prefMqttPrefix, _mqttPrefix);
    try {
      if (_mqttPass.isEmpty) {
        await _secureStorage.delete(key: _secMqttPassKey);
      } else {
        await _secureStorage.write(key: _secMqttPassKey, value: _mqttPass);
      }
      await prefs.remove(_prefMqttPass);
    } catch (_) {
      _addLog(
          'Không lưu được mật khẩu MQTT vào vùng lưu trữ bảo mật của điện thoại.');
      return false;
    }
    notifyListeners();
    return true;
  }

  void _addLog(String message) {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    _logs.insert(0, '[$hh:$mm:$ss] $message');
    if (_logs.length > 80) _logs.removeLast();
    notifyListeners();
  }

  bool _applyStatusJson(String jsonStr) {
    try {
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      if (!map.containsKey('locked')) return false;
      final parsed = GateStatus.fromJson(map);
      final prevEvt = _status.lastEvent;
      _status = parsed;
      if (parsed.ipAddress.isNotEmpty && _lanHost == 'esp32-gate.local') {
        _lanHost = parsed.ipAddress;
      }
      if (parsed.lastEvent.isNotEmpty && parsed.lastEvent != prevEvt) {
        _addLog(
            'ESP32: ${parsed.lastEvent} | Cửa: ${parsed.doorOpen ? "MỞ" : "ĐÓNG"}');
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ========================================================================
  // BLE Transport
  // ========================================================================
  Future<bool> _ensureBlePermissions() async {
    if (!Platform.isAndroid) return true;
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();
    final scanOk = statuses[Permission.bluetoothScan]?.isGranted ?? true;
    final connOk = statuses[Permission.bluetoothConnect]?.isGranted ?? true;
    if (!scanOk || !connOk) {
      _addLog('Thiếu quyền Bluetooth trên Android.');
      return false;
    }
    return true;
  }

  Future<void> connectBle() async {
    if (_bleScanning || _bleConnecting) return;
    if (!await _ensureBlePermissions()) return;

    final adapterState = await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      _addLog('Vui lòng bật Bluetooth trên điện thoại.');
      return;
    }

    _bleScanning = true;
    _addLog('Đang quét BLE tìm ESP32-GATE-LOCK...');
    notifyListeners();

    await _bleScanSub?.cancel();
    _bleScanSub = FlutterBluePlus.scanResults.listen((results) async {
      if (results.isNotEmpty && !_bleConnecting && !_bleConnected) {
        final target = results.first.device;
        await FlutterBluePlus.stopScan();
        _bleScanning = false;
        await _connectBleDevice(target);
      }
    });

    try {
      await FlutterBluePlus.startScan(
        withServices: [GateBleUuids.service],
        timeout: const Duration(seconds: 8),
      );
    } catch (e) {
      _addLog('Lỗi quét BLE: $e');
    } finally {
      _bleScanning = false;
      notifyListeners();
    }
  }

  Future<void> _connectBleDevice(BluetoothDevice device) async {
    _bleConnecting = true;
    _bleDevice = device;
    notifyListeners();

    try {
      await _bleConnSub?.cancel();
      _bleConnSub = device.connectionState.listen((state) {
        if (_bleConnected && state != BluetoothConnectionState.connected) {
          _bleConnected = false;
          _addLog('Đã ngắt kết nối BLE.');
          notifyListeners();
        }
      });

      await device.connect(
          timeout: const Duration(seconds: 10), autoConnect: false);
      if (Platform.isAndroid) {
        try {
          await device.requestMtu(247);
        } catch (_) {}
      }

      final services = await device.discoverServices();
      final svc = services.firstWhere(
        (s) => s.uuid == GateBleUuids.service,
        orElse: () => throw Exception('Không tìm thấy GATT Service'),
      );

      for (final c in svc.characteristics) {
        if (c.uuid == GateBleUuids.challenge) _bleChallengeChar = c;
        if (c.uuid == GateBleUuids.command) _bleCommandChar = c;
        if (c.uuid == GateBleUuids.status) _bleStatusChar = c;
      }
      if (_bleChallengeChar == null ||
          _bleCommandChar == null ||
          _bleStatusChar == null) {
        throw Exception('Thiếu Characteristic BLE bắt buộc');
      }

      await _bleChallengeSub?.cancel();
      await _bleChallengeChar!.setNotifyValue(true);
      _bleChallengeSub = _bleChallengeChar!.onValueReceived.listen((bytes) {
        if (bytes.isNotEmpty) _bleNonce = Uint8List.fromList(bytes);
      });

      await _bleStatusSub?.cancel();
      await _bleStatusChar!.setNotifyValue(true);
      _bleStatusSub = _bleStatusChar!.onValueReceived.listen((bytes) {
        if (bytes.isNotEmpty) _applyStatusJson(utf8.decode(bytes));
      });

      _bleNonce = Uint8List.fromList(await _bleChallengeChar!.read());
      final stBytes = await _bleStatusChar!.read();
      _applyStatusJson(utf8.decode(stBytes));

      _bleConnected = true;
      _addLog('Kết nối BLE thành công.');
    } catch (e) {
      _addLog('Kết nối BLE thất bại: $e');
      await disconnectBle();
    } finally {
      _bleConnecting = false;
      notifyListeners();
    }
  }

  Future<void> disconnectBle() async {
    await _bleChallengeSub?.cancel();
    await _bleStatusSub?.cancel();
    await _bleConnSub?.cancel();
    try {
      await _bleDevice?.disconnect();
    } catch (_) {}
    _bleConnected = false;
    _bleChallengeChar = null;
    _bleCommandChar = null;
    _bleStatusChar = null;
    _bleNonce = null;
    notifyListeners();
  }

  // ========================================================================
  // Wi-Fi LAN HTTP Transport
  // ========================================================================
  Uri _lanUri(String path) {
    final host = _lanHost
        .trim()
        .replaceAll(RegExp(r'^https?://'), '')
        .replaceAll('/', '');
    return Uri.parse('http://$host$path');
  }

  Future<void> refreshLanStatus({bool quiet = false}) async {
    if (_disposed || _lanChecking || _lanHost.isEmpty) return;
    final host = _lanHost;
    _lanChecking = true;
    notifyListeners();
    try {
      final res = await http
          .get(_lanUri('/api/status'))
          .timeout(const Duration(seconds: 4));
      if (_disposed || _lanHost != host || _mode != TransportMode.wifiLan) {
        return;
      }
      if (res.statusCode == 200) {
        _lanConnected = _applyStatusJson(res.body);
        if (!quiet) _addLog('Đã kiểm tra trạng thái qua Wi-Fi LAN.');
      } else {
        _lanConnected = false;
        if (!quiet) _addLog('Wi-Fi LAN trả về mã ${res.statusCode}');
      }
    } catch (e) {
      if (_lanHost == host) _lanConnected = false;
      if (!_disposed && !quiet) {
        _addLog('Không kết nối được Wi-Fi LAN ($host): $e');
      }
    } finally {
      _lanChecking = false;
      if (!_disposed) notifyListeners();
    }
  }

  // ========================================================================
  // MQTT Remote Transport
  // ========================================================================
  Future<void> connectMqtt() async {
    if (_mqttHost.trim().isEmpty) {
      _addLog('Chưa cấu hình địa chỉ MQTT Broker.');
      return;
    }
    if (_mqttConnecting) return;
    _mqttConnecting = true;
    notifyListeners();

    try {
      await disconnectMqtt();
      final clientId = 'GateApp-${DateTime.now().millisecondsSinceEpoch}';
      final client =
          MqttServerClient.withPort(_mqttHost.trim(), clientId, _mqttPort);
      client.keepAlivePeriod = 20;
      client.connectTimeoutPeriod = 5000;
      client.onDisconnected = () {
        _mqttConnected = false;
        _mqttDeviceSeen = false;
        _addLog('Đã ngắt kết nối MQTT.');
        notifyListeners();
      };

      final connMsg =
          MqttConnectMessage().withClientIdentifier(clientId).startClean();
      if (_mqttUser.isNotEmpty) {
        connMsg.authenticateAs(_mqttUser, _mqttPass);
      }
      client.connectionMessage = connMsg;

      await client.connect();
      if (client.connectionStatus?.state != MqttConnectionState.connected) {
        throw Exception('Trạng thái MQTT: ${client.connectionStatus?.state}');
      }

      _mqttClient = client;
      _mqttConnected = true;

      client.subscribe('$_mqttPrefix/challenge', MqttQos.atLeastOnce);
      client.subscribe('$_mqttPrefix/status', MqttQos.atLeastOnce);

      await _mqttSub?.cancel();
      _mqttSub = client.updates?.listen((events) {
        for (final msg in events) {
          final rec = msg.payload as MqttPublishMessage;
          final text =
              MqttPublishPayload.bytesToStringAsString(rec.payload.message)
                  .trim();
          if (msg.topic == '$_mqttPrefix/challenge') {
            final bytes = _hexToBytes(text);
            if (bytes != null) {
              _mqttNonce = bytes;
              if (_mqttNonceCompleter != null &&
                  !_mqttNonceCompleter!.isCompleted) {
                _mqttNonceCompleter!.complete(bytes);
              }
            }
          } else if (msg.topic == '$_mqttPrefix/status') {
            if (_applyStatusJson(text)) {
              _mqttDeviceSeen = true;
              notifyListeners();
            }
          }
        }
      });

      // Request current challenge & status
      final builder = MqttClientPayloadBuilder()..addString('CHALLENGE');
      client.publishMessage(
          '$_mqttPrefix/req', MqttQos.atLeastOnce, builder.payload!);
      _addLog('Đã kết nối MQTT tới $_mqttHost:$_mqttPort');
    } catch (e) {
      _addLog('Kết nối MQTT thất bại: $e');
      await disconnectMqtt();
    } finally {
      _mqttConnecting = false;
      notifyListeners();
    }
  }

  Future<void> disconnectMqtt() async {
    await _mqttSub?.cancel();
    try {
      _mqttClient?.disconnect();
    } catch (_) {}
    _mqttClient = null;
    _mqttConnected = false;
    _mqttDeviceSeen = false;
    _mqttNonce = null;
    notifyListeners();
  }

  // ========================================================================
  // Packet Signing & Unified Command Sending
  // ========================================================================
  Uint8List _signPacket(Uint8List nonce, int cmdByte, List<int> extraBytes) {
    final signedMsg = <int>[cmdByte, ...extraBytes];
    final fullInput = <int>[...nonce, ...signedMsg];
    final mac = Hmac(sha256, utf8.encode(_pin)).convert(fullInput).bytes;
    return Uint8List.fromList(<int>[...mac, ...signedMsg]);
  }

  static String _bytesToHex(Uint8List bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List? _hexToBytes(String hex) {
    if (hex.length % 2 != 0 || hex.isEmpty) return null;
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final val = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      if (val == null) return null;
      out[i] = val;
    }
    return out;
  }

  Future<bool> sendCommand(int cmdByte,
      {List<int> extraBytes = const []}) async {
    if (_pin.length < 4 || _pin.length > 16) {
      _addLog('Mã PIN không hợp lệ (4–16 ký tự).');
      return false;
    }
    if (_busy) {
      _addLog('Đang gửi lệnh khác, vui lòng đợi...');
      return false;
    }

    _busy = true;
    notifyListeners();

    try {
      switch (_mode) {
        case TransportMode.ble:
          if (!_bleConnected ||
              _bleChallengeChar == null ||
              _bleCommandChar == null) {
            _addLog('Chưa kết nối BLE tới ESP32.');
            return false;
          }
          _bleNonce = Uint8List.fromList(await _bleChallengeChar!.read());
          final packet = _signPacket(_bleNonce!, cmdByte, extraBytes);
          await _bleCommandChar!.write(packet, withoutResponse: false);
          return true;

        case TransportMode.wifiLan:
          final chRes = await http
              .get(_lanUri('/api/challenge'))
              .timeout(const Duration(seconds: 4));
          if (chRes.statusCode != 200) {
            _addLog('Không lấy được challenge từ Wi-Fi LAN.');
            return false;
          }
          final chJson = jsonDecode(chRes.body) as Map<String, dynamic>;
          final nonce = _hexToBytes((chJson['nonce'] as String?) ?? '');
          if (nonce == null) {
            _addLog('Nonce từ ESP32 không hợp lệ.');
            return false;
          }
          final packet = _signPacket(nonce, cmdByte, extraBytes);
          final cmdRes = await http
              .post(
                _lanUri('/api/command'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({'packet': _bytesToHex(packet)}),
              )
              .timeout(const Duration(seconds: 4));

          final body = jsonDecode(cmdRes.body) as Map<String, dynamic>;
          if (body['status'] is Map<String, dynamic>) {
            _applyStatusJson(jsonEncode(body['status']));
          }
          return body['ok'] == true;

        case TransportMode.mqtt:
          if (!_mqttConnected || _mqttClient == null) {
            _addLog('Chưa kết nối MQTT.');
            return false;
          }
          _mqttNonceCompleter = Completer<Uint8List>();
          final reqBuilder = MqttClientPayloadBuilder()..addString('CHALLENGE');
          _mqttClient!.publishMessage(
              '$_mqttPrefix/req', MqttQos.atLeastOnce, reqBuilder.payload!);
          final nonce = await _mqttNonceCompleter!.future.timeout(
            const Duration(seconds: 4),
            onTimeout: () => _mqttNonce ?? Uint8List(0),
          );
          if (nonce.isEmpty) {
            _addLog('Hết thời gian chờ challenge qua MQTT.');
            return false;
          }
          final packet = _signPacket(nonce, cmdByte, extraBytes);
          final cmdBuilder = MqttClientPayloadBuilder()
            ..addString(_bytesToHex(packet));
          _mqttClient!.publishMessage(
              '$_mqttPrefix/cmd', MqttQos.atLeastOnce, cmdBuilder.payload!);
          return true;
      }
    } catch (e) {
      if (cmdByte == GateCmd.setWifi) {
        _addLog('Lỗi gửi cấu hình Wi-Fi.');
      } else {
        _addLog('Lỗi gửi lệnh: $e');
      }
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> unlockPulse() => sendCommand(GateCmd.unlockPulse);
  Future<bool> lockNow() => sendCommand(GateCmd.lockNow);
  Future<bool> holdOpen() => sendCommand(GateCmd.holdOpen);
  Future<bool> auxChime() => sendCommand(GateCmd.auxChime);
  Future<bool> authPing() => sendCommand(GateCmd.authPing);

  Future<bool> setHoldMs(int ms) {
    final clamped = ms.clamp(1000, 30000);
    return sendCommand(
      GateCmd.setHoldMs,
      extraBytes: <int>[(clamped >> 8) & 0xFF, clamped & 0xFF],
    );
  }

  Future<bool> changePin(String newPin) async {
    final ok =
        await sendCommand(GateCmd.changePin, extraBytes: utf8.encode(newPin));
    if (ok) await savePinLocal(newPin);
    return ok;
  }

  Future<bool> pushWifiToEsp32(String ssid, String pass) {
    return sendCommand(GateCmd.setWifi,
        extraBytes: utf8.encode('$ssid\n$pass'));
  }

  Future<bool> pushMqttToEsp32({
    required String host,
    required int port,
    required String user,
    required String pass,
    required String prefix,
  }) {
    final payload = '$host\n$port\n$user\n$pass\n$prefix';
    return sendCommand(GateCmd.setMqtt, extraBytes: utf8.encode(payload));
  }

  @override
  void dispose() {
    _disposed = true;
    _lanStatusTimer?.cancel();
    _bleScanSub?.cancel();
    _bleChallengeSub?.cancel();
    _bleStatusSub?.cancel();
    _bleConnSub?.cancel();
    _mqttSub?.cancel();
    super.dispose();
  }
}
