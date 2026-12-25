import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/gate_log_record.dart';
import '../models/session_user.dart';
import '../services/gate_service.dart';
import '../theme/app_theme.dart';

class WatchmanGateScreen extends StatefulWidget {
  const WatchmanGateScreen({
    required this.session,
    required this.gateService,
    super.key,
  });

  final SessionUser session;
  final GateService gateService;

  @override
  State<WatchmanGateScreen> createState() => _WatchmanGateScreenState();
}

class _WatchmanGateScreenState extends State<WatchmanGateScreen> {
  GateQrToken? _currentToken;
  String? _error;
  bool _loading = true;
  bool _fullScreenQr = false;
  int _secondsLeft = 30;
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    _refreshToken();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final token = _currentToken;
      if (token == null) return;
      final remainingMs = token.expiresAtMs - DateTime.now().millisecondsSinceEpoch;
      final remainingSec = (remainingMs / 1000).ceil().clamp(0, 120);
      if (remainingSec <= 0) {
        _refreshToken();
      } else if (mounted) {
        setState(() => _secondsLeft = remainingSec);
      }
    });
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  Future<void> _refreshToken() async {
    if (!mounted) return;
    setState(() {
      _loading = _currentToken == null;
      _error = null;
    });
    try {
      final next = await widget.gateService.issueGateQrToken();
      if (!mounted) return;
      setState(() {
        _currentToken = next;
        _secondsLeft = next.ttlSeconds;
        _loading = false;
      });
    } on GateFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<GateLogRecord>>(
      stream: widget.gateService.watchRecentLogs(limit: 15),
      builder: (context, logSnap) {
        final logs = logSnap.data ?? const <GateLogRecord>[];
        final latest = logs.isNotEmpty ? logs.first : null;

        if (_fullScreenQr) {
          return Container(
            color: AppColors.background,
            width: double.infinity,
            height: double.infinity,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Sairam Hostel Gate · Scan to Exit / Enter',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _fullScreenQr = false),
                      icon: const Icon(Icons.fullscreen_exit),
                      label: const Text('Exit full screen'),
                    ),
                  ],
                ),
                const Spacer(),
                if (_currentToken != null)
                  QrImageView(
                    data: _currentToken!.token,
                    version: QrVersions.auto,
                    size: 360,
                    backgroundColor: Colors.white,
                  )
                else
                  const CircularProgressIndicator(),
                const SizedBox(height: 20),
                Text(
                  'Refreshes in $_secondsLeft s',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
                const Spacer(),
                if (latest != null) _LiveResultBanner(log: latest),
              ],
            ),
          );
        }

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Gate desk',
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text,
                          ),
                        ),
                        Text(
                          '${widget.session.displayName} (${widget.session.loginId}) · Watchman (cannot grant or change leave)',
                          style: const TextStyle(color: AppColors.muted, fontSize: 15),
                        ),
                      ],
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                      onPressed: () => setState(() => _fullScreenQr = true),
                      icon: const Icon(Icons.fullscreen),
                      label: const Text('Full-screen QR'),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 820;
                    final qrCard = _QrCard(
                      token: _currentToken,
                      secondsLeft: _secondsLeft,
                      loading: _loading,
                      error: _error,
                      onRefresh: _refreshToken,
                    );
                    final liveCard = _LiveFeedCard(
                      latest: latest,
                      logs: logs,
                      hasError: logSnap.hasError,
                    );
                    if (!wide) {
                      return Column(
                        children: [
                          qrCard,
                          const SizedBox(height: 16),
                          liveCard,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 380, child: qrCard),
                        const SizedBox(width: 20),
                        Expanded(child: liveCard),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _QrCard extends StatelessWidget {
  const _QrCard({
    required this.token,
    required this.secondsLeft,
    required this.loading,
    required this.error,
    required this.onRefresh,
  });

  final GateQrToken? token;
  final int secondsLeft;
  final bool loading;
  final String? error;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final ttl = token?.ttlSeconds ?? 30;
    final progress = (secondsLeft / ttl).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const Text(
              'Live gate QR',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'Server-signed token rotates every 30 seconds.',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            if (loading)
              const SizedBox(
                height: 240,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  children: [
                    Text(
                      error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.blocked,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: onRefresh,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (token != null) ...[
              QrImageView(
                data: token!.token,
                version: QrVersions.auto,
                size: 240,
                backgroundColor: Colors.white,
              ),
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: progress,
                color: AppColors.action,
                backgroundColor: AppColors.surface,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Expires in $secondsLeft s',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: token!.token));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('QR token copied')),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy token'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LiveFeedCard extends StatelessWidget {
  const _LiveFeedCard({
    required this.latest,
    required this.logs,
    required this.hasError,
  });

  final GateLogRecord? latest;
  final List<GateLogRecord> logs;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Live scan result',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            if (hasError)
              const Text(
                'Could not read gateLogs. Check Firestore rules.',
                style: TextStyle(color: AppColors.blocked),
              )
            else if (latest == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'Waiting for the first student scan...',
                  style: TextStyle(color: AppColors.muted, fontSize: 15),
                ),
              )
            else
              _LiveResultBanner(log: latest!),
            if (logs.length > 1) ...[
              const SizedBox(height: 18),
              const Text(
                'Recent scans',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              for (final log in logs.skip(1).take(8)) ...[
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    log.allowed ? Icons.check_circle : Icons.cancel,
                    color: log.allowed ? AppColors.allowed : AppColors.blocked,
                  ),
                  title: Text(
                    '${log.studentName} (${log.secId}) · Year ${log.studentYear}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('${log.resultStatus} · ${log.reason}'),
                ),
                const Divider(height: 1),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _LiveResultBanner extends StatelessWidget {
  const _LiveResultBanner({required this.log});

  final GateLogRecord log;

  @override
  Widget build(BuildContext context) {
    final color = log.allowed ? AppColors.allowed : AppColors.blocked;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color, width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              log.allowed ? Icons.check_circle : Icons.block,
              color: color,
              size: 40,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${log.studentName} (${log.secId}) · Year ${log.studentYear}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${log.allowed ? 'ALLOWED' : 'BLOCKED'} · Status: ${log.resultStatus}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    log.reason,
                    style: const TextStyle(color: AppColors.text, fontSize: 14),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
