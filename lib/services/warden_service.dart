import 'package:cloud_functions/cloud_functions.dart';

class WardenFailure implements Exception {
  WardenFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

class FestivalLeaveResult {
  const FestivalLeaveResult({
    required this.grantedCount,
    required this.skippedCount,
    required this.skippedSecIds,
  });

  final int grantedCount;
  final int skippedCount;
  final List<String> skippedSecIds;
}

class WardenService {
  WardenService({FirebaseFunctions? functions})
      : _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFunctions _functions;

  Future<T> _call<T>(
    String name,
    Map<String, dynamic> payload,
    T Function(Map<String, dynamic> data) parse,
  ) async {
    try {
      final callable = _functions.httpsCallable(name);
      final result = await callable.call<dynamic>(payload);
      final raw = result.data;
      if (raw is Map) {
        return parse(Map<String, dynamic>.from(raw));
      }
      return parse(const <String, dynamic>{});
    } on FirebaseFunctionsException catch (error) {
      throw WardenFailure(error.message ?? 'Action failed (${error.code}).');
    } catch (error) {
      throw WardenFailure('Action failed: $error');
    }
  }

  Future<String> grantLeave({
    required String secId,
    required String fromDate,
    required String toDate,
    required String reason,
    bool isMedical = false,
  }) {
    return _call(
      'grantLeave',
      {
        'secId': secId,
        'fromDate': fromDate,
        'toDate': toDate,
        'reason': reason,
        'leaveType': isMedical ? 'medical' : 'standard',
      },
      (data) => (data['leaveId'] as String?) ?? '',
    );
  }

  Future<FestivalLeaveResult> grantFestivalLeave({
    required List<int> years,
    required List<String> excludeSecIds,
    required String fromDate,
    required String toDate,
    required String reason,
  }) {
    return _call(
      'grantFestivalLeave',
      {
        'years': years,
        'excludeSecIds': excludeSecIds,
        'fromDate': fromDate,
        'toDate': toDate,
        'reason': reason,
      },
      (data) => FestivalLeaveResult(
        grantedCount: ((data['grantedCount'] as num?) ?? 0).toInt(),
        skippedCount: ((data['skippedCount'] as num?) ?? 0).toInt(),
        skippedSecIds: ((data['skippedSecIds'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      ),
    );
  }

  Future<void> editLeave({
    required String leaveId,
    required String fromDate,
    required String toDate,
    required String reason,
  }) {
    return _call(
      'editLeave',
      {
        'leaveId': leaveId,
        'fromDate': fromDate,
        'toDate': toDate,
        'reason': reason,
      },
      (_) {},
    );
  }

  Future<void> cancelLeave({
    required String leaveId,
    String? reason,
  }) {
    return _call(
      'cancelLeave',
      {
        'leaveId': leaveId,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
      (_) {},
    );
  }

  Future<int> syncOverdueLeaves() {
    return _call(
      'syncOverdueLeaves',
      const {},
      (data) => ((data['markedCount'] as num?) ?? 0).toInt(),
    );
  }

  Future<void> clearLateReturn({
    required String secId,
    required String reason,
  }) {
    return _call(
      'clearLateReturn',
      {'secId': secId, 'reason': reason},
      (_) {},
    );
  }

  Future<int> resetStudentDevice(String secId) {
    return _call(
      'resetStudentDevice',
      {'secId': secId},
      (data) => ((data['removedDevices'] as num?) ?? 0).toInt(),
    );
  }

  Future<int> promoteStudents(List<int> fromYears) {
    return _call(
      'promoteStudents',
      {'fromYears': fromYears},
      (data) => ((data['promotedCount'] as num?) ?? 0).toInt(),
    );
  }

  Future<String> updateGateConfig({
    required List<String> campusWifiPublicIps,
    required double? gateLatitude,
    required double? gateLongitude,
    required double radiusMeters,
  }) {
    return _call(
      'updateGateConfig',
      {
        'campusWifiPublicIps': campusWifiPublicIps,
        'gateLatitude': gateLatitude,
        'gateLongitude': gateLongitude,
        'radiusMeters': radiusMeters,
      },
      (data) => (data['detectedIp'] as String?) ?? '',
    );
  }
}
