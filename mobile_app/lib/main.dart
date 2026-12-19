import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'services/biometric_auth_service.dart';
import 'services/gate_connection_service.dart';
import 'services/nearby_wifi_scan_service.dart';
import 'widgets/gate_status_tiles.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GateSmartlockApp());
}

class GateSmartlockApp extends StatelessWidget {
  const GateSmartlockApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ESP32 Gate Smartlock',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0B111E),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF3B82F6),
          secondary: Color(0xFF10B981),
          surface: Color(0xFF131C2E),
        ),
        useMaterial3: true,
      ),
      home: const GateHomePage(),
    );
  }
}

class GateHomePage extends StatefulWidget {
  const GateHomePage({super.key});

  @override
  State<GateHomePage> createState() => _GateHomePageState();
}

class _GateHomePageState extends State<GateHomePage> {
  final GateConnectionService _gate = GateConnectionService();
  final BiometricAuthService _bio = BiometricAuthService();
  final NearbyWifiScanService _wifiScanner = const NearbyWifiScanService();

  final TextEditingController _pinCtrl = TextEditingController();
  final TextEditingController _newPinCtrl = TextEditingController();
  final TextEditingController _holdSecCtrl = TextEditingController(text: '4');
  final TextEditingController _lanHostCtrl = TextEditingController();
  final TextEditingController _wifiSsidCtrl = TextEditingController();
  final TextEditingController _wifiPassCtrl = TextEditingController();
  final TextEditingController _mqttHostCtrl = TextEditingController();
  final TextEditingController _mqttPortCtrl =
      TextEditingController(text: '1883');
  final TextEditingController _mqttUserCtrl = TextEditingController();
  final TextEditingController _mqttPassCtrl = TextEditingController();
  final TextEditingController _mqttPrefixCtrl = TextEditingController();

  int _tabIndex = 0;
  String _bioCapability = 'Đang kiểm tra sinh trắc học...';
  bool _bioReady = false;
  bool _wifiScanLoading = false;
  NearbyWifiScanStatus? _wifiScanStatus;
  List<NearbyWifiNetwork> _nearbyWifiNetworks = const [];

  @override
  void initState() {
    super.initState();
    _gate.addListener(_onGateChanged);
    _initAll();
  }

  Future<void> _initAll() async {
    await _gate.init();
    _pinCtrl.text = _gate.pin;
    _lanHostCtrl.text = _gate.lanHost;
    _mqttHostCtrl.text = _gate.mqttHost;
    _mqttPortCtrl.text = _gate.mqttPort.toString();
    _mqttUserCtrl.text = _gate.mqttUser;
    _mqttPassCtrl.text = _gate.mqttPass;
    _mqttPrefixCtrl.text = _gate.mqttPrefix;

    final ready = await _bio.isBiometricAvailable();
    final desc = await _bio.describeCapabilities();
    if (mounted) {
      setState(() {
        _bioReady = ready;
        _bioCapability = desc;
      });
    }
  }

  void _onGateChanged() {
    if (_gate.status.ipAddress.isNotEmpty &&
        _lanHostCtrl.text == 'esp32-gate.local') {
      _lanHostCtrl.text = _gate.status.ipAddress;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _gate.removeListener(_onGateChanged);
    _gate.dispose();
    _pinCtrl.dispose();
    _newPinCtrl.dispose();
    _holdSecCtrl.dispose();
    _lanHostCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _wifiPassCtrl.dispose();
    _mqttHostCtrl.dispose();
    _mqttPortCtrl.dispose();
    _mqttUserCtrl.dispose();
    _mqttPassCtrl.dispose();
    _mqttPrefixCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<bool> _verifyBiometric(String reason) async {
    if (!_bioReady) {
      _showSnack('Thiết bị chưa cài đặt Vân tay / Khuôn mặt.');
      return false;
    }
    final ok = await _bio.authenticate(
      reason: reason,
      biometricOnly: _gate.biometricOnly,
    );
    if (!ok) {
      _showSnack('Xác thực Vân tay / Khuôn mặt không thành công.');
    }
    return ok;
  }

  Future<void> _updateBiometricPolicy(bool biometricOnly) async {
    if (!_bioReady) {
      _showSnack('Thiết bị chưa cài đặt Vân tay / Khuôn mặt.');
      return;
    }

    final enrolled = await _bio.hasEnrolledBiometrics();
    if (enrolled == null) {
      _showSnack('Không thể kiểm tra sinh trắc học.');
      return;
    }

    final ok = await _bio.authenticate(
      reason: 'Xác thực để thay đổi yêu cầu xác thực',
      biometricOnly: !biometricOnly && enrolled,
    );
    if (!ok) {
      _showSnack('Xác thực không thành công.');
      return;
    }
    await _gate.saveBiometricOnly(biometricOnly);
  }

  Future<void> _biometricUnlock() async {
    if (!await _verifyBiometric('Xác thực Vân tay / Khuôn mặt để MỞ CỔNG'))
      return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    await _gate.unlockPulse();
  }

  Future<void> _biometricHoldOpen() async {
    if (!await _verifyBiometric('Xác thực để GIỮ MỞ CỔNG liên tục')) return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    await _gate.holdOpen();
  }

  Future<void> _biometricLockNow() async {
    if (!await _verifyBiometric('Xác thực để KHÓA CỔNG ngay')) return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    await _gate.lockNow();
  }

  Future<void> _biometricAuxChime() async {
    if (!await _verifyBiometric('Xác thực để bật đèn hoặc chuông cổng')) return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    await _gate.auxChime();
  }

  Future<void> _biometricAuthPing() async {
    if (!await _verifyBiometric('Xác thực để kiểm tra PIN thiết bị')) return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    await _gate.authPing();
  }

  Future<void> _saveHoldSeconds() async {
    final sec = int.tryParse(_holdSecCtrl.text.trim());
    if (sec == null || sec < 1 || sec > 30) {
      _showSnack('Thời gian giữ mở phải từ 1 đến 30 giây.');
      return;
    }
    if (!await _verifyBiometric('Xác thực để lưu thời gian mở cổng')) return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    await _gate.setHoldMs(sec * 1000);
  }

  Future<void> _changePin() async {
    final newPin = _newPinCtrl.text.trim();
    if (newPin.length < 4 || newPin.length > 16) {
      _showSnack('Mã PIN mới phải từ 4 đến 16 ký tự.');
      return;
    }
    if (!await _verifyBiometric('Xác thực để đổi mã PIN thiết bị')) return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    final ok = await _gate.changePin(newPin);
    if (ok) {
      _pinCtrl.text = newPin;
      _newPinCtrl.clear();
      _showSnack('Đã cập nhật mã PIN mới.');
    }
  }

  Future<void> _pushWifiConfig() async {
    final ssid = _wifiSsidCtrl.text.trim();
    final pass = _wifiPassCtrl.text;
    if (ssid.isEmpty) {
      _showSnack('Vui lòng nhập tên Wi-Fi (SSID).');
      return;
    }
    if (!await _verifyBiometric('Xác thực để nạp cấu hình Wi-Fi xuống ESP32'))
      return;
    await _gate.savePinLocal(_pinCtrl.text.trim());
    await _gate.pushWifiToEsp32(ssid, pass);
  }

  Future<void> _scanNearbyWifi() async {
    if (_wifiScanLoading) return;
    setState(() {
      _wifiScanLoading = true;
      _wifiScanStatus = null;
      _nearbyWifiNetworks = const [];
    });

    final result = await _wifiScanner.scan();
    if (!mounted) return;
    setState(() {
      _wifiScanLoading = false;
      _wifiScanStatus = result.status;
      _nearbyWifiNetworks = result.networks;
    });
  }

  Future<void> _openAppSettings() async {
    if (!await openAppSettings()) {
      _showSnack('Không mở được cài đặt ứng dụng.');
    }
  }

  String _wifiScanStatusMessage(NearbyWifiScanStatus status) {
    switch (status) {
      case NearbyWifiScanStatus.ready:
        return 'Chọn mạng Wi-Fi để điền tên mạng.';
      case NearbyWifiScanStatus.empty:
        return 'Không tìm thấy mạng Wi-Fi. Hãy thử lại hoặc nhập SSID thủ công.';
      case NearbyWifiScanStatus.unsupported:
        return 'Thiết bị hoặc nền tảng này không hỗ trợ quét Wi-Fi. Hãy nhập SSID thủ công.';
      case NearbyWifiScanStatus.permissionDenied:
        return 'Cần cấp quyền Vị trí khi dùng ứng dụng để quét Wi-Fi. Bạn vẫn có thể nhập SSID thủ công.';
      case NearbyWifiScanStatus.locationDisabled:
        return 'Hãy bật dịch vụ Vị trí trên điện thoại rồi quét lại, hoặc nhập SSID thủ công.';
      case NearbyWifiScanStatus.wifiDisabled:
        return 'Hãy bật Wi-Fi trên điện thoại rồi quét lại, hoặc nhập SSID thủ công.';
      case NearbyWifiScanStatus.failed:
        return 'Không quét được Wi-Fi. Quét có thể bị giới hạn bởi Android; hãy thử lại hoặc nhập SSID thủ công.';
    }
  }

  Future<void> _saveAndPushMqtt() async {
    final host = _mqttHostCtrl.text.trim();
    final port = int.tryParse(_mqttPortCtrl.text.trim()) ?? 1883;
    final user = _mqttUserCtrl.text.trim();
    final pass = _mqttPassCtrl.text;
    final prefix = _mqttPrefixCtrl.text.trim();

    if (!await _verifyBiometric('Xác thực để lưu cấu hình MQTT')) return;
    await _gate.savePinLocal(_pinCtrl.text.trim());

    final stored = await _gate.saveMqttSettings(
      host: host,
      port: port,
      user: user,
      pass: pass,
      prefix: prefix,
    );
    if (!stored) {
      _showSnack('Không lưu được mật khẩu MQTT an toàn trên điện thoại.');
      return;
    }

    if (host.isEmpty) {
      _showSnack('Đã lưu cấu hình MQTT cục bộ (Host trống).');
      return;
    }

    if (_gate.isReadyForCommands) {
      await _gate.pushMqttToEsp32(
        host: host,
        port: port,
        user: user,
        pass: pass,
        prefix: prefix.isEmpty ? 'motogate/esp32-gate' : prefix,
      );
    } else {
      _showSnack('Đã lưu cấu hình MQTT trên điện thoại.');
    }
  }

  Widget _card(Widget child) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFFFFFFFF).withValues(alpha: 0.14),
                const Color(0xFF91C8FF).withValues(alpha: 0.07),
              ],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: const Color(0xFFFFFFFF).withValues(alpha: 0.16),
            ),
          ),
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );
  }

  Widget _connectionIndicator() {
    final connected = _gate.isEsp32Connected;
    final checking = (_gate.mode == TransportMode.ble &&
            (_gate.isBleScanning || _gate.isBleConnecting)) ||
        (_gate.mode == TransportMode.wifiLan && _gate.isLanChecking) ||
        (_gate.mode == TransportMode.mqtt && _gate.isMqttConnecting);
    final color = connected
        ? const Color(0xFF34D399)
        : checking
            ? const Color(0xFFFBBF24)
            : const Color(0xFFF87171);
    final status = connected
        ? (_gate.mode == TransportMode.mqtt
            ? 'Đã nhận trạng thái ESP32 qua MQTT'
            : 'ESP32 đã kết nối')
        : checking
            ? 'Đang kết nối ESP32'
            : 'Chưa kết nối ESP32';
    final detail =
        _gate.mode == TransportMode.mqtt && _gate.isMqttConnected && !connected
            ? 'Đã kết nối broker, đang chờ trạng thái ESP32'
            : null;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.45)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(connected ? Icons.check_circle : Icons.cloud_off,
                color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(status,
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.bold)),
                  if (detail != null)
                    Text(detail,
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF8B9BB8))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlTab() {
    final st = _gate.status;
    final unlocked = !st.locked;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _card(
          Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Trạng thái cổng',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Sinh trắc học: $_bioCapability',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF8B9BB8)),
                      ),
                    ],
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: !_gate.isEsp32Connected
                          ? const Color(0xFF22304A)
                          : unlocked
                              ? const Color(0x2810B981)
                              : const Color(0x28EF4444),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      !_gate.isEsp32Connected
                          ? 'CHƯA CÓ DỮ LIỆU'
                          : st.latchOpen
                              ? 'GIỮ MỞ'
                              : (unlocked ? 'ĐÃ MỞ KHÓA' : 'ĐANG KHÓA'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: !_gate.isEsp32Connected
                            ? const Color(0xFF8B9BB8)
                            : unlocked
                                ? const Color(0xFF34D399)
                                : const Color(0xFFF87171),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GateStatusTiles(
                doorStatus: !_gate.isEsp32Connected
                    ? 'Chưa có dữ liệu'
                    : st.doorOpen
                        ? (st.alarmActive ? 'MỞ QUÁ LÂU!' : 'ĐANG MỞ')
                        : 'ĐÃ ĐÓNG',
                bleStatus: _gate.isBleConnected ? '${st.bleRssi} dBm' : 'Ngắt',
                wifiStatus: st.wifiConnected
                    ? (st.ipAddress.isEmpty ? 'Online' : st.ipAddress)
                    : 'Offline',
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    padding: const EdgeInsets.symmetric(vertical: 18),
                  ),
                  onPressed: (_gate.isReadyForCommands && !_gate.isBusy)
                      ? _biometricUnlock
                      : null,
                  icon: const Icon(Icons.fingerprint, size: 28),
                  label: const Text(
                    'MỞ CỔNG (VÂN TAY / KHUÔN MẶT)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFEF4444),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: (_gate.isReadyForCommands && !_gate.isBusy)
                          ? _biometricLockNow
                          : null,
                      icon: const Icon(Icons.lock),
                      label: const Text('Khóa ngay'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF59E0B),
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: (_gate.isReadyForCommands && !_gate.isBusy)
                          ? _biometricHoldOpen
                          : null,
                      icon: const Icon(Icons.lock_open),
                      label: const Text('Giữ mở cổng'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: (_gate.isReadyForCommands && !_gate.isBusy)
                      ? _biometricAuxChime
                      : null,
                  icon: const Icon(Icons.notifications_active),
                  label: const Text('Bật đèn / Chuông cổng (Aux)'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'NHẬT KÝ SỰ KIỆN',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF8B9BB8)),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF070B14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF22304A)),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    _gate.logs.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: Color(0xFF93C5FD),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConnectionTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'KÊNH KẾT NỐI',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF8B9BB8)),
              ),
              const SizedBox(height: 8),
              _connectionIndicator(),
              const SizedBox(height: 12),
              SegmentedButton<TransportMode>(
                segments: const [
                  ButtonSegment(
                      value: TransportMode.ble,
                      label: Text('BLE'),
                      icon: Icon(Icons.bluetooth)),
                  ButtonSegment(
                      value: TransportMode.wifiLan,
                      label: Text('Wi-Fi'),
                      icon: Icon(Icons.wifi)),
                  ButtonSegment(
                      value: TransportMode.mqtt,
                      label: Text('MQTT'),
                      icon: Icon(Icons.cloud)),
                ],
                selected: {_gate.mode},
                onSelectionChanged: (s) => _gate.setMode(s.first),
              ),
              const SizedBox(height: 12),
              if (_gate.mode == TransportMode.ble)
                (!_gate.isBleConnected
                    ? FilledButton.icon(
                        onPressed:
                            (_gate.isBleScanning || _gate.isBleConnecting)
                                ? null
                                : () => _gate.connectBle(),
                        icon: const Icon(Icons.bluetooth_searching),
                        label: Text(_gate.isBleScanning
                            ? 'Đang quét BLE...'
                            : 'Kết nối BLE'),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => _gate.disconnectBle(),
                        icon: const Icon(Icons.bluetooth_disabled),
                        label: const Text('Ngắt kết nối BLE'),
                      )),
              if (_gate.mode == TransportMode.wifiLan) ...[
                TextField(
                  controller: _lanHostCtrl,
                  decoration: const InputDecoration(
                    labelText: 'IP hoặc mDNS',
                    filled: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => _gate.saveLanHost(v),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () async {
                    await _gate.saveLanHost(_lanHostCtrl.text);
                    await _gate.refreshLanStatus();
                  },
                  child: const Text('Kiểm tra kết nối Wi-Fi'),
                ),
              ],
              if (_gate.mode == TransportMode.mqtt)
                (!_gate.isMqttConnected
                    ? FilledButton.icon(
                        onPressed: _gate.isMqttConnecting
                            ? null
                            : () => _gate.connectMqtt(),
                        icon: const Icon(Icons.cloud_done),
                        label: const Text('Kết nối MQTT'),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => _gate.disconnectMqtt(),
                        icon: const Icon(Icons.cloud_off),
                        label: const Text('Ngắt MQTT'),
                      )),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'SINH TRẮC HỌC & MÃ PIN BẢO MẬT',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF8B9BB8)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Chỉ dùng Vân tay / Khuôn mặt'),
                subtitle: const Text(
                    'Tắt nếu muốn cho phép nhập mật khẩu điện thoại khi tay ướt'),
                value: _gate.biometricOnly,
                onChanged: _updateBiometricPolicy,
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pinCtrl,
                      obscureText: true,
                      maxLength: 16,
                      decoration: const InputDecoration(
                        counterText: '',
                        labelText: 'PIN hiện tại (mặc định 123456)',
                        filled: true,
                        fillColor: Color(0xFF0D1524),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed:
                        _gate.isReadyForCommands ? _biometricAuthPing : null,
                    child: const Text('Thử PIN'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _newPinCtrl,
                      obscureText: true,
                      maxLength: 16,
                      decoration: const InputDecoration(
                        counterText: '',
                        labelText: 'PIN mới (4–16 ký tự)',
                        filled: true,
                        fillColor: Color(0xFF0D1524),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _gate.isReadyForCommands ? _changePin : null,
                    child: const Text('Đổi PIN'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _holdSecCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Thời gian nhả chốt mở (giây, 1–30s)',
                        filled: true,
                        fillColor: Color(0xFF0D1524),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed:
                        _gate.isReadyForCommands ? _saveHoldSeconds : null,
                    child: const Text('Lưu'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'CẤU HÌNH WI-FI CHO ESP32 (ĐẨY QUA BLE)',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF8B9BB8)),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _wifiScanLoading ? null : _scanNearbyWifi,
                  icon: _wifiScanLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_find),
                  label: Text(_wifiScanLoading
                      ? 'Đang quét Wi-Fi...'
                      : 'Quét Wi-Fi lân cận'),
                ),
              ),
              if (_wifiScanStatus != null) ...[
                const SizedBox(height: 4),
                Text(
                  _wifiScanStatusMessage(_wifiScanStatus!),
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFF8B9BB8)),
                ),
                if (_wifiScanStatus == NearbyWifiScanStatus.permissionDenied)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _openAppSettings,
                      child: const Text('Mở cài đặt quyền'),
                    ),
                  ),
              ],
              if (_nearbyWifiNetworks.isNotEmpty) ...[
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView.separated(
                    primary: false,
                    shrinkWrap: true,
                    itemCount: _nearbyWifiNetworks.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 1, color: Color(0xFF22304A)),
                    itemBuilder: (context, index) {
                      final network = _nearbyWifiNetworks[index];
                      final selected = _wifiSsidCtrl.text == network.ssid;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        selected: selected,
                        leading: const Icon(Icons.wifi, size: 20),
                        title: Text(
                          network.ssid,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle:
                            Text('${network.rssi} dBm · ${network.security}'),
                        trailing:
                            selected ? const Icon(Icons.check, size: 20) : null,
                        onTap: () {
                          setState(() {
                            _wifiSsidCtrl.text = network.ssid;
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _wifiSsidCtrl,
                decoration: const InputDecoration(
                  labelText: 'Tên Wi-Fi nhà (2.4GHz SSID)',
                  filled: true,
                  fillColor: Color(0xFF0D1524),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _wifiPassCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Mật khẩu Wi-Fi',
                  filled: true,
                  fillColor: Color(0xFF0D1524),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Danh sách là kết quả quét từ điện thoại; trạng thái kết nối Wi-Fi của ESP32 được cập nhật riêng.',
                style: TextStyle(fontSize: 11, color: Color(0xFF8B9BB8)),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _gate.isReadyForCommands ? _pushWifiConfig : null,
                  child: const Text('Lưu Wi-Fi xuống ESP32'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'CẤU HÌNH MQTT MỞ CỔNG TỪ XA',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF8B9BB8)),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _mqttHostCtrl,
                      decoration: const InputDecoration(
                        labelText: 'MQTT Broker Host (vd: broker.hivemq.com)',
                        filled: true,
                        fillColor: Color(0xFF0D1524),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _mqttPortCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Port',
                        filled: true,
                        fillColor: Color(0xFF0D1524),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _mqttUserCtrl,
                      decoration: const InputDecoration(
                        labelText: 'MQTT Username (tùy chọn)',
                        filled: true,
                        fillColor: Color(0xFF0D1524),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _mqttPassCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'MQTT Password',
                        filled: true,
                        fillColor: Color(0xFF0D1524),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _mqttPrefixCtrl,
                decoration: const InputDecoration(
                  labelText: 'Topic Prefix (nên đặt chuỗi riêng tư)',
                  filled: true,
                  fillColor: Color(0xFF0D1524),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saveAndPushMqtt,
                  child: const Text('Lưu & Gửi MQTT xuống ESP32'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text('ESP32 Gate Smartlock'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF102445),
              Color(0xFF090D18),
              Color(0xFF17152F),
            ],
          ),
        ),
        child: SafeArea(
          child: switch (_tabIndex) {
            0 => _buildControlTab(),
            1 => _buildConnectionTab(),
            _ => _buildSettingsTab(),
          },
        ),
      ),
      bottomNavigationBar: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: NavigationBar(
            backgroundColor: const Color(0xFF0B111E).withValues(alpha: 0.72),
            indicatorColor: const Color(0xFF60A5FA).withValues(alpha: 0.22),
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            destinations: const [
              NavigationDestination(
                  icon: Icon(Icons.door_sliding), label: 'Điều khiển'),
              NavigationDestination(
                  icon: Icon(Icons.swap_horiz), label: 'Kết nối'),
              NavigationDestination(
                  icon: Icon(Icons.settings), label: 'Cài đặt'),
            ],
          ),
        ),
      ),
    );
  }
}
