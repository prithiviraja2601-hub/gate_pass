import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/gate_log_record.dart';
import 'backend_client.dart';
import 'device_security_service.dart';

class GateFailure implements Exception {
  GateFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

class GateQrToken {
  const GateQrToken({
    required this.token,
    required this.expiresAtMs,
    required this.ttlSeconds,
  });

  final String token;
  final int expiresAtMs;
  final int ttlSeconds;
}

class ScanOutcome {
  const ScanOutcome({
    required this.allowed,
    required this.action,
    required this.status,
    required this.reason,
    required this.secId,
    required this.studentName,
    required this.studentYear,
  });

  final bool allowed;
  final String action;
  final String status;
  final String reason;
  final String secId;
  final String studentName;
  final int studentYear;
}

class GateService {
  GateService({
    BackendClient? backend,
    FirebaseFirestore? firestore,
    DeviceSecurityService? deviceSecurity,
  })  : _backend = backend ?? BackendClient(),
        _firestore = firestore ?? FirebaseFirestore.instance,
        _deviceSecurity = deviceSecurity ?? DeviceSecurityService();

  final BackendClient _backend;
  final FirebaseFirestore _firestore;
  final DeviceSecurityService _deviceSecurity;

  DeviceSecurityService get deviceSecurity => _deviceSecurity;

  Future<GateQrToken> issueGateQrToken() async {
    try {
      final data = await _backend.call(
        'issueGateQrToken',
        const <String, dynamic>{},
      );
      return GateQrToken(
        token: data['token'] as String,
        expiresAtMs: (data['expiresAtMs'] as num).toInt(),
        ttlSeconds: ((data['ttlSeconds'] as num?) ?? 30).toInt(),
      );
    } on BackendException catch (e) {
      throw GateFailure(e.message);
    } catch (e) {
      throw GateFailure('Could not issue gate QR: $e');
    }
  }

  /// Registers this browser/device (non-extractable WebCrypto key + WebAuthn platform authenticator).
  Future<String> registerThisDevice(String secId) async {
    try {
      final existing = await _deviceSecurity.getDeviceState();
      if (existing != null &&
          existing.boundSecId != null &&
          existing.boundSecId != secId) {
        throw GateFailure(
          'This device is already bound to ${existing.boundSecId}. Only one SEC ID is allowed per device.',
        );
      }
      final keyInfo = await _deviceSecurity.ensureDeviceKey(
        secId,
        forceReset: existing != null,
      );

      final beginData = await _backend.call(
        'beginDeviceRegistration',
        {'deviceId': keyInfo.deviceId},
      );
      final options = Map<String, dynamic>.from(beginData['options'] as Map);

      final attestation = await _deviceSecurity.createWebAuthnCredential(options);

      await _backend.call('finishDeviceRegistration', {
        'deviceId': keyInfo.deviceId,
        'publicKeySpkiBase64': keyInfo.publicKeySpkiBase64,
        'attestationResponse': attestation,
      });

      return keyInfo.deviceId;
    } on GateFailure {
      rethrow;
    } on BackendException catch (e) {
      throw GateFailure(e.message);
    } catch (e) {
      throw GateFailure('Device registration failed: $e');
    }
  }

  /// Performs WebAuthn assertion, WebCrypto signature, GPS read, and server QR verification.
  Future<ScanOutcome> scanGateQr(String token) async {
    try {
      final state = await _deviceSecurity.getDeviceState();
      if (state == null) {
        throw GateFailure('This device is not registered. Register it first.');
      }
      final deviceId = state.deviceId;

      final beginData = await _backend.call(
        'beginGateScanAssertion',
        {'deviceId': deviceId},
      );
      final options = Map<String, dynamic>.from(beginData['options'] as Map);

      final assertion = await _deviceSecurity.getWebAuthnAssertion(options);
      final signatureBase64 = await _deviceSecurity.signPayload('$token|$deviceId');
      final position = await _deviceSecurity.getCurrentPosition();

      final data = await _backend.call('scanGateQr', {
        'token': token,
        'deviceId': deviceId,
        'signatureBase64': signatureBase64,
        'assertionResponse': assertion,
        if (position != null) 'latitude': position.latitude,
        if (position != null) 'longitude': position.longitude,
      });
      return ScanOutcome(
        allowed: (data['allowed'] as bool?) ?? false,
        action: (data['action'] as String?) ?? '',
        status: (data['status'] as String?) ?? '',
        reason: (data['reason'] as String?) ?? '',
        secId: (data['secId'] as String?) ?? '',
        studentName: (data['studentName'] as String?) ?? '',
        studentYear: ((data['studentYear'] as num?) ?? 1).toInt(),
      );
    } on GateFailure {
      rethrow;
    } on BackendException catch (e) {
      throw GateFailure(e.message);
    } catch (e) {
      throw GateFailure('Scan failed: $e');
    }
  }

  Stream<List<GateLogRecord>> watchRecentLogs({int limit = 20}) {
    return _firestore
        .collection('gateLogs')
        .orderBy('scannedAtMs', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs.map(GateLogRecord.fromDoc).toList());
  }
}
