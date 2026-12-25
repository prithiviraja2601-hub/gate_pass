import 'device_security_service.dart';

Future<DeviceKeyInfo> ensureDeviceKey(
  String secId, {
  bool forceReset = false,
}) {
  throw UnsupportedError('Device security is only supported on Flutter Web.');
}

Future<DeviceState?> getDeviceState() async => null;

Future<void> clearDeviceKey() async {}

Future<String> signPayload(String payload) {
  throw UnsupportedError('Device security is only supported on Flutter Web.');
}

Future<Map<String, dynamic>> createWebAuthnCredential(
  Map<String, dynamic> options,
) {
  throw UnsupportedError('WebAuthn is only supported on Flutter Web.');
}

Future<Map<String, dynamic>> getWebAuthnAssertion(
  Map<String, dynamic> options,
) {
  throw UnsupportedError('WebAuthn is only supported on Flutter Web.');
}

Future<GeoPoint?> getCurrentPosition() async => null;
