import 'dart:convert';
import 'dart:js_interop';

import 'device_security_service.dart';

@JS('sairamGateSecurity.ensureDeviceKey')
external JSPromise<JSString> _jsEnsureDeviceKey(JSString secId, JSBoolean forceReset);

@JS('sairamGateSecurity.getDeviceState')
external JSPromise<JSString?> _jsGetDeviceState();

@JS('sairamGateSecurity.clearDeviceKey')
external JSPromise<JSBoolean> _jsClearDeviceKey();

@JS('sairamGateSecurity.signPayload')
external JSPromise<JSString> _jsSignPayload(JSString payload);

@JS('sairamGateSecurity.createWebAuthnCredential')
external JSPromise<JSString> _jsCreateWebAuthnCredential(JSString optionsJson);

@JS('sairamGateSecurity.getWebAuthnAssertion')
external JSPromise<JSString> _jsGetWebAuthnAssertion(JSString optionsJson);

@JS('sairamGateSecurity.getCurrentPosition')
external JSPromise<JSString?> _jsGetCurrentPosition();

Future<DeviceKeyInfo> ensureDeviceKey(
  String secId, {
  bool forceReset = false,
}) async {
  final raw = (await _jsEnsureDeviceKey(secId.toJS, forceReset.toJS).toDart).toDart;
  final map = jsonDecode(raw) as Map<String, dynamic>;
  return DeviceKeyInfo(
    deviceId: map['deviceId'] as String,
    publicKeySpkiBase64: map['publicKeySpkiBase64'] as String,
    boundSecId: map['boundSecId'] as String?,
  );
}

Future<DeviceState?> getDeviceState() async {
  final jsVal = await _jsGetDeviceState().toDart;
  if (jsVal == null) return null;
  final map = jsonDecode(jsVal.toDart) as Map<String, dynamic>;
  return DeviceState(
    deviceId: map['deviceId'] as String,
    boundSecId: map['boundSecId'] as String?,
  );
}

Future<void> clearDeviceKey() async {
  await _jsClearDeviceKey().toDart;
}

Future<String> signPayload(String payload) async {
  return (await _jsSignPayload(payload.toJS).toDart).toDart;
}

Future<Map<String, dynamic>> createWebAuthnCredential(
  Map<String, dynamic> options,
) async {
  final raw =
      (await _jsCreateWebAuthnCredential(jsonEncode(options).toJS).toDart).toDart;
  return jsonDecode(raw) as Map<String, dynamic>;
}

Future<Map<String, dynamic>> getWebAuthnAssertion(
  Map<String, dynamic> options,
) async {
  final raw =
      (await _jsGetWebAuthnAssertion(jsonEncode(options).toJS).toDart).toDart;
  return jsonDecode(raw) as Map<String, dynamic>;
}

Future<GeoPoint?> getCurrentPosition() async {
  final jsVal = await _jsGetCurrentPosition().toDart;
  if (jsVal == null) return null;
  final map = jsonDecode(jsVal.toDart) as Map<String, dynamic>;
  return GeoPoint(
    latitude: (map['latitude'] as num).toDouble(),
    longitude: (map['longitude'] as num).toDouble(),
  );
}
