import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

class BiometricAuthService {
  final LocalAuthentication _auth = LocalAuthentication();

  Future<bool> isBiometricAvailable() async {
    try {
      final canCheck = await _auth.canCheckBiometrics;
      final supported = await _auth.isDeviceSupported();
      if (!canCheck && !supported) return false;
      final enrolled = await _auth.getAvailableBiometrics();
      return enrolled.isNotEmpty || supported;
    } on PlatformException {
      return false;
    }
  }

  Future<String> describeCapabilities() async {
    try {
      final list = await _auth.getAvailableBiometrics();
      if (list.isEmpty) {
        final supported = await _auth.isDeviceSupported();
        return supported
            ? 'Chỉ hỗ trợ khóa màn hình thiết bị'
            : 'Thiết bị chưa bật sinh trắc học';
      }
      final labels = <String>[];
      if (list.contains(BiometricType.face)) labels.add('Khuôn mặt');
      if (list.contains(BiometricType.fingerprint)) labels.add('Vân tay');
      if (labels.isEmpty) labels.add('Sinh trắc học');
      return labels.join(' & ');
    } on PlatformException {
      return 'Không thể kiểm tra sinh trắc học';
    }
  }

  Future<bool?> hasEnrolledBiometrics() async {
    try {
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> authenticate({
    required String reason,
    bool biometricOnly = true,
  }) async {
    try {
      final enrolled = await _auth.getAvailableBiometrics();
      // In strict mode, never silently fall back to the device passcode when
      // no biometric is enrolled. The user can explicitly allow that fallback
      // with the app's "biometric only" setting.
      if (biometricOnly && enrolled.isEmpty) return false;
      return await _auth.authenticate(
        localizedReason: reason,
        options: AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: biometricOnly,
          useErrorDialogs: true,
        ),
      );
    } on PlatformException {
      return false;
    }
  }
}
