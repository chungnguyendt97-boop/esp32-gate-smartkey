import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum NearbyWifiScanStatus {
  ready,
  empty,
  unsupported,
  permissionDenied,
  locationDisabled,
  wifiDisabled,
  failed,
}

class NearbyWifiNetwork {
  const NearbyWifiNetwork({
    required this.ssid,
    required this.rssi,
    required this.security,
  });

  final String ssid;
  final int rssi;
  final String security;
}

class NearbyWifiScanResult {
  const NearbyWifiScanResult(this.status, [this.networks = const []]);

  final NearbyWifiScanStatus status;
  final List<NearbyWifiNetwork> networks;
}

class NearbyWifiScanService {
  const NearbyWifiScanService();

  static const _channel = MethodChannel('gate_smartlock/wifi_scan');

  Future<NearbyWifiScanResult> scan() async {
    if (kIsWeb || !Platform.isAndroid) {
      return const NearbyWifiScanResult(NearbyWifiScanStatus.unsupported);
    }

    try {
      var permission = await Permission.locationWhenInUse.status;
      if (!permission.isGranted) {
        permission = await Permission.locationWhenInUse.request();
      }
      if (!permission.isGranted) {
        return const NearbyWifiScanResult(NearbyWifiScanStatus.permissionDenied);
      }

      final response = await _channel
          .invokeMapMethod<String, dynamic>('scanNearbyWifi')
          .timeout(const Duration(seconds: 20));
      final status = switch (response?['status']) {
        'ready' => NearbyWifiScanStatus.ready,
        'empty' => NearbyWifiScanStatus.empty,
        'unsupported' => NearbyWifiScanStatus.unsupported,
        'permissionDenied' => NearbyWifiScanStatus.permissionDenied,
        'locationDisabled' => NearbyWifiScanStatus.locationDisabled,
        'wifiDisabled' => NearbyWifiScanStatus.wifiDisabled,
        _ => NearbyWifiScanStatus.failed,
      };
      if (status != NearbyWifiScanStatus.ready) {
        return NearbyWifiScanResult(status);
      }

      final rawAccessPoints = response?['accessPoints'];
      if (rawAccessPoints is! List) {
        return const NearbyWifiScanResult(NearbyWifiScanStatus.failed);
      }

      final strongestBySsid = <String, NearbyWifiNetwork>{};
      for (final entry in rawAccessPoints) {
        if (entry is! Map) continue;
        final ssid = entry['ssid'];
        final rssi = entry['rssi'];
        final capabilities = entry['capabilities'];
        if (ssid is! String || ssid.trim().isEmpty || rssi is! num) continue;

        final security = capabilities is String
            ? _securityLabel(capabilities)
            : 'Không rõ bảo mật';
        final network = NearbyWifiNetwork(
          ssid: ssid,
          rssi: rssi.toInt(),
          security: security,
        );
        final current = strongestBySsid[ssid];
        if (current == null || network.rssi > current.rssi) {
          strongestBySsid[ssid] = network;
        }
      }

      final networks = strongestBySsid.values.toList()
        ..sort((a, b) => b.rssi.compareTo(a.rssi));
      return NearbyWifiScanResult(
        networks.isEmpty ? NearbyWifiScanStatus.empty : NearbyWifiScanStatus.ready,
        networks,
      );
    } on PlatformException {
      return const NearbyWifiScanResult(NearbyWifiScanStatus.failed);
    } on Exception {
      return const NearbyWifiScanResult(NearbyWifiScanStatus.failed);
    }
  }

  String _securityLabel(String capabilities) {
    if (capabilities.isEmpty) return 'Không rõ bảo mật';
    final isSecure = RegExp(
      r'(WEP|WPA|SAE|PSK|EAP|OWE)',
      caseSensitive: false,
    ).hasMatch(capabilities);
    return isSecure ? 'Bảo mật' : 'Mở';
  }
}
