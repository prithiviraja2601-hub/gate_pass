import 'package:material_ui/material_ui.dart';

import '../models/leave_record.dart';
import '../models/leave_status.dart';
import '../models/session_user.dart';
import '../models/student_record.dart';
import '../services/auth_service.dart';
import '../services/device_security_service.dart';
import '../services/gate_service.dart';
import '../services/student_directory.dart';
import '../theme/app_theme.dart';
import '../widgets/status_banner.dart';
import 'student_scan_screen.dart';

class StudentHomeScreen extends StatefulWidget {
  const StudentHomeScreen({
    required this.session,
    required this.auth,
    required this.directory,
    super.key,
  });

  final SessionUser session;
  final AuthService auth;
  final StudentDirectory directory;

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  late final GateService _gateService = GateService();
  late Future<DeviceState?> _localDeviceFuture =
      _gateService.deviceSecurity.getDeviceState();
  bool _registering = false;
  String? _deviceError;

  void _reloadDeviceState() {
    setState(() {
      _localDeviceFuture = _gateService.deviceSecurity.getDeviceState();
    });
  }

  Future<void> _registerDevice(String secId) async {
    setState(() {
      _registering = true;
      _deviceError = null;
    });
    try {
      await _gateService.registerThisDevice(secId);
      _reloadDeviceState();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Device registered and verified.')),
      );
    } on GateFailure catch (e) {
      if (!mounted) return;
      setState(() => _deviceError = e.message);
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gate pass'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            onPressed: widget.auth.signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: SafeArea(
        child: StreamBuilder<StudentRecord?>(
          stream: widget.directory.watchStudent(widget.session.loginId),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _Message(
                title: 'Could not load your record',
                body:
                    'Sign out and try again. If this keeps happening, the emulator rules are blocking the read.',
              );
            }
            if (!snapshot.hasData &&
                snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            final student = snapshot.data;
            if (student == null) {
              return _Message(
                title: 'No record for ${widget.session.loginId}',
                body: 'Seed the local emulator, then sign in again.',
              );
            }

            return FutureBuilder<DeviceState?>(
              future: _localDeviceFuture,
              builder: (context, deviceSnap) {
                final localDevice = deviceSnap.data;
                final serverDeviceId = student.deviceId;
                final deviceBoundHere = serverDeviceId != null &&
                    localDevice != null &&
                    localDevice.deviceId == serverDeviceId;
                final wrongDevice = serverDeviceId != null &&
                    (localDevice == null || localDevice.deviceId != serverDeviceId);

                final hasLeave = student.status == LeaveStatus.leaveGranted ||
                    student.status == LeaveStatus.onLeave;
                final canScan = hasLeave && deviceBoundHere;
                final isLateBlocked = student.status == LeaveStatus.notEntered;

                final buttonLabel = switch (student.status) {
                  LeaveStatus.leaveGranted => 'Scan gate QR to exit',
                  LeaveStatus.onLeave => 'Scan gate QR to enter',
                  LeaveStatus.notEntered => 'Entry blocked (late return)',
                  LeaveStatus.entered => 'Scan gate QR',
                };

                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                      children: [
                        Text(
                          student.name,
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${student.secId} · Year ${student.year}',
                          style: const TextStyle(
                            fontSize: 16,
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 20),
                        StatusBanner(status: student.status),
                        if (student.activeLeaveId != null) ...[
                          const SizedBox(height: 16),
                          StreamBuilder<LeaveRecord?>(
                            stream: widget.directory
                                .watchLeave(student.activeLeaveId!),
                            builder: (context, leaveSnap) {
                              final leave = leaveSnap.data;
                              if (leave == null) return const SizedBox.shrink();
                              return Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${leave.leaveTypeLabel} · ${leave.fromDate} to ${leave.toDate}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        leave.reason,
                                        style: const TextStyle(
                                          color: AppColors.text,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Granted by ${leave.grantedByName} (${leave.grantedByStaffId})',
                                        style: const TextStyle(
                                          color: AppColors.muted,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                        const SizedBox(height: 16),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      deviceBoundHere
                                          ? Icons.verified_user
                                          : wrongDevice
                                              ? Icons.phonelink_lock
                                              : Icons.fingerprint,
                                      color: deviceBoundHere
                                          ? AppColors.allowed
                                          : wrongDevice
                                              ? AppColors.blocked
                                              : AppColors.primary,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        deviceBoundHere
                                            ? 'This device is registered'
                                            : wrongDevice
                                                ? 'Different device registered'
                                                : 'Device not registered',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  deviceBoundHere
                                      ? 'Protected by hardware-backed WebCrypto key and WebAuthn biometric/PIN.'
                                      : wrongDevice
                                          ? 'Only one device per student is allowed. Ask the warden to reset your device.'
                                          : 'Register this phone/browser once using your device PIN or biometrics before scanning at the gate.',
                                  style: const TextStyle(
                                    color: AppColors.muted,
                                    fontSize: 13,
                                    height: 1.4,
                                  ),
                                ),
                                if (serverDeviceId == null) ...[
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: _registering
                                        ? null
                                        : () => _registerDevice(student.secId),
                                    icon: const Icon(Icons.fingerprint),
                                    label: Text(
                                      _registering
                                          ? 'Registering...'
                                          : 'Register this device',
                                    ),
                                  ),
                                ],
                                if (_deviceError != null) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    _deviceError!,
                                    style: const TextStyle(
                                      color: AppColors.blocked,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                FilledButton.icon(
                                  style: isLateBlocked
                                      ? FilledButton.styleFrom(
                                          disabledBackgroundColor: AppColors
                                              .blocked
                                              .withValues(alpha: 0.15),
                                          disabledForegroundColor:
                                              AppColors.blocked,
                                        )
                                      : null,
                                  onPressed: canScan
                                      ? () => Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) => StudentScanScreen(
                                                gateService: _gateService,
                                              ),
                                            ),
                                          )
                                      : null,
                                  icon: Icon(
                                    canScan
                                        ? Icons.qr_code_scanner
                                        : (isLateBlocked
                                            ? Icons.block
                                            : Icons.lock_outline),
                                  ),
                                  label: Text(buttonLabel),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  canScan
                                      ? 'Scan the live QR displayed at the hostel gate.'
                                      : isLateBlocked
                                          ? 'Your leave ended without a return scan. Report to the warden to record a reason and clear your status.'
                                          : wrongDevice
                                              ? 'Locked because this is not your registered device.'
                                              : serverDeviceId == null && hasLeave
                                                  ? 'Register this device above to unlock scanning.'
                                                  : 'Locked until the warden grants leave.',
                                  style: TextStyle(
                                    color: isLateBlocked
                                        ? AppColors.blocked
                                        : AppColors.text,
                                    fontSize: 15,
                                    height: 1.4,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Students cannot request leave. Exit and entry open only after the warden grants it.',
                                  style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: 14,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
