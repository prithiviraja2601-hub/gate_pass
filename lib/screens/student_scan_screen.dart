import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/gate_service.dart';
import '../theme/app_theme.dart';

class StudentScanScreen extends StatefulWidget {
  const StudentScanScreen({
    required this.gateService,
    super.key,
  });

  final GateService gateService;

  @override
  State<StudentScanScreen> createState() => _StudentScanScreenState();
}

class _StudentScanScreenState extends State<StudentScanScreen> {
  final MobileScannerController _scannerController = MobileScannerController();
  final TextEditingController _manualController = TextEditingController();
  bool _submitting = false;
  ScanOutcome? _outcome;
  String? _error;

  @override
  void dispose() {
    _scannerController.dispose();
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _submitToken(String raw) async {
    final token = raw.trim();
    if (token.isEmpty || _submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.gateService.scanGateQr(token);
      if (!mounted) return;
      setState(() => _outcome = result);
    } on GateFailure catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan gate QR')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (_outcome != null) ...[
                  _ScanResultCard(outcome: _outcome!),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done'),
                  ),
                ] else ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      height: 300,
                      child: MobileScanner(
                        controller: _scannerController,
                        onDetect: (capture) {
                          if (_submitting) return;
                          for (final barcode in capture.barcodes) {
                            final code = barcode.rawValue;
                            if (code != null && code.trim().isNotEmpty) {
                              _submitToken(code);
                              break;
                            }
                          }
                        },
                        errorBuilder: (context, error, child) {
                          return Container(
                            color: AppColors.surface,
                            padding: const EdgeInsets.all(20),
                            alignment: Alignment.center,
                            child: Text(
                              'Camera unavailable (${error.errorCode.name}). Allow camera permission or paste the gate QR token below.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AppColors.muted),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_submitting)
                    const Center(child: CircularProgressIndicator()),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: AppColors.blocked,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  const Divider(),
                  const SizedBox(height: 12),
                  const Text(
                    'Emulator / no-camera fallback',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _manualController,
                    decoration: const InputDecoration(
                      labelText: 'Paste live gate QR token',
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: _submitting
                        ? null
                        : () => _submitToken(_manualController.text),
                    child: const Text('Submit token'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScanResultCard extends StatelessWidget {
  const _ScanResultCard({required this.outcome});

  final ScanOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final color = outcome.allowed ? AppColors.allowed : AppColors.blocked;
    return Card(
      color: color.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: color, width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(
              outcome.allowed ? Icons.check_circle : Icons.block,
              color: color,
              size: 54,
            ),
            const SizedBox(height: 12),
            Text(
              outcome.allowed ? 'ALLOWED' : 'BLOCKED',
              style: TextStyle(
                color: color,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Status: ${outcome.status}',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              outcome.reason,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.text, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
