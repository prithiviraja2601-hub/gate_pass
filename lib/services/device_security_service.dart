import 'device_security_stub.dart'
    if (dart.library.js_interop) 'device_security_web.dart' as impl;

class DeviceKeyInfo {
  const DeviceKeyInfo({
    required this.deviceId,
    required this.publicKeySpkiBase64,
    this.boundSecId,
  });

  final String deviceId;
  final String publicKeySpkiBase64;
  final String? boundSecId;
}

class DeviceState {
  const DeviceState({required this.deviceId, this.boundSecId});
  final String deviceId;
  final String? boundSecId;
}

class GeoPoint {
  const GeoPoint({required this.latitude, required this.longitude});
  final double latitude;
  final double longitude;
}

class DeviceSecurityService {
  Future<DeviceKeyInfo> ensureDeviceKey(
    String secId, {
    bool forceReset = false,
  }) =>
      impl.ensureDeviceKey(secId, forceReset: forceReset);

  Future<DeviceState?> getDeviceState() => impl.getDeviceState();

  Future<void> clearDeviceKey() => impl.clearDeviceKey();

  Future<String> signPayload(String payload) => impl.signPayload(payload);

  Future<Map<String, dynamic>> createWebAuthnCredential(
    Map<String, dynamic> options,
  ) =>
      impl.createWebAuthnCredential(options);

  Future<Map<String, dynamic>> getWebAuthnAssertion(
    Map<String, dynamic> options,
  ) =>
      impl.getWebAuthnAssertion(options);

  Future<GeoPoint?> getCurrentPosition() => impl.getCurrentPosition();
}
