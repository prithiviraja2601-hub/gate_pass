import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import '../models/leave_record.dart';
import '../models/leave_status.dart';
import '../models/student_record.dart';
import '../services/device_security_service.dart';
import '../services/kolkata_date.dart';
import '../services/student_directory.dart';
import '../services/warden_service.dart';
import '../theme/app_theme.dart';
import 'status_banner.dart';

Future<String?> _pickKolkataDate(
  BuildContext context, {
  required String initialDate,
  required DateTime firstDate,
}) async {
  final initial = KolkataDate.parse(initialDate);
  final picked = await showDatePicker(
    context: context,
    initialDate: initial.isBefore(firstDate) ? firstDate : initial,
    firstDate: firstDate,
    lastDate: DateTime(KolkataDate.now().year + 2, 12, 31),
  );
  if (picked == null) return null;
  return KolkataDate.format(picked);
}

class GrantOrEditLeaveDialog extends StatefulWidget {
  const GrantOrEditLeaveDialog({
    required this.student,
    required this.wardenService,
    this.existingLeave,
    super.key,
  });

  final StudentRecord student;
  final WardenService wardenService;
  final LeaveRecord? existingLeave;

  @override
  State<GrantOrEditLeaveDialog> createState() => _GrantOrEditLeaveDialogState();
}

class _GrantOrEditLeaveDialogState extends State<GrantOrEditLeaveDialog> {
  late String _fromDate;
  late String _toDate;
  late final TextEditingController _reasonController;
  bool _isMedical = false;
  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.existingLeave != null;
  bool get _canEditFromDate =>
      !_isEdit || widget.existingLeave!.status == 'granted';

  @override
  void initState() {
    super.initState();
    final today = KolkataDate.todayString();
    final leave = widget.existingLeave;
    if (leave != null) {
      _fromDate = leave.fromDate;
      _toDate = leave.toDate;
      _isMedical = leave.leaveType == 'medical';
      _reasonController = TextEditingController(text: leave.reason);
    } else {
      _fromDate = today;
      _toDate = today;
      _reasonController = TextEditingController();
    }
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _reasonController.text.trim();
    if (reason.isEmpty) {
      setState(() => _error = 'Enter a reason for the leave.');
      return;
    }
    if (_fromDate.compareTo(_toDate) > 0) {
      setState(() => _error = 'From date cannot be after To date.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_isEdit) {
        await widget.wardenService.editLeave(
          leaveId: widget.existingLeave!.id,
          fromDate: _fromDate,
          toDate: _toDate,
          reason: reason,
        );
      } else {
        await widget.wardenService.grantLeave(
          secId: widget.student.secId,
          fromDate: _fromDate,
          toDate: _toDate,
          reason: reason,
          isMedical: _isMedical,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on WardenFailure catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = KolkataDate.parse(KolkataDate.todayString());
    return AlertDialog(
      title: Text(
        _isEdit
            ? 'Edit leave · ${widget.student.secId}'
            : 'Grant leave · ${widget.student.secId}',
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.student.name} · Year ${widget.student.year}',
                style: const TextStyle(color: AppColors.muted, fontSize: 14),
              ),
              const SizedBox(height: 12),
              if (!_isEdit)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('1-day medical leave'),
                  subtitle: const Text('Locks From and To date to a single day'),
                  value: _isMedical,
                  onChanged: _busy
                      ? null
                      : (val) {
                          setState(() {
                            _isMedical = val;
                            if (val) {
                              _toDate = _fromDate;
                              if (_reasonController.text.trim().isEmpty) {
                                _reasonController.text = 'Medical leave';
                              }
                            }
                          });
                        },
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy || !_canEditFromDate
                          ? null
                          : () async {
                              final picked = await _pickKolkataDate(
                                context,
                                initialDate: _fromDate,
                                firstDate: today.subtract(const Duration(days: 7)),
                              );
                              if (picked != null) {
                                setState(() {
                                  _fromDate = picked;
                                  if (_isMedical || _toDate.compareTo(picked) < 0) {
                                    _toDate = picked;
                                  }
                                });
                              }
                            },
                      icon: const Icon(Icons.calendar_today, size: 18),
                      label: Text('From: $_fromDate'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy || _isMedical
                          ? null
                          : () async {
                              final picked = await _pickKolkataDate(
                                context,
                                initialDate: _toDate,
                                firstDate: KolkataDate.parse(_fromDate),
                              );
                              if (picked != null) {
                                setState(() => _toDate = picked);
                              }
                            },
                      icon: const Icon(Icons.event, size: 18),
                      label: Text('To: $_toDate'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _reasonController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Reason',
                  hintText: 'e.g. Home visit, Medical checkup',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.blocked,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : Text(_isEdit ? 'Save changes' : 'Grant leave'),
        ),
      ],
    );
  }
}

class FestivalLeaveDialog extends StatefulWidget {
  const FestivalLeaveDialog({
    required this.allStudents,
    required this.wardenService,
    super.key,
  });

  final List<StudentRecord> allStudents;
  final WardenService wardenService;

  @override
  State<FestivalLeaveDialog> createState() => _FestivalLeaveDialogState();
}

class _FestivalLeaveDialogState extends State<FestivalLeaveDialog> {
  final Set<int> _selectedYears = {1, 2, 3, 4};
  final Set<String> _excludedSecIds = {};
  final _reasonController = TextEditingController(text: 'Festival leave');
  final _excludeSearchController = TextEditingController();
  late String _fromDate;
  late String _toDate;
  bool _confirming = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = KolkataDate.todayString();
    _fromDate = today;
    _toDate = today;
  }

  @override
  void dispose() {
    _reasonController.dispose();
    _excludeSearchController.dispose();
    super.dispose();
  }

  List<StudentRecord> get _eligibleStudents {
    return widget.allStudents.where((s) {
      return _selectedYears.contains(s.year) &&
          s.status == LeaveStatus.entered &&
          !_excludedSecIds.contains(s.secId);
    }).toList();
  }

  List<StudentRecord> get _matchingForExclusion {
    final q = _excludeSearchController.text.trim().toUpperCase();
    return widget.allStudents.where((s) {
      if (!_selectedYears.contains(s.year)) return false;
      if (q.isEmpty) return _excludedSecIds.contains(s.secId);
      return s.secId.contains(q) || s.name.toUpperCase().contains(q);
    }).take(12).toList();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.wardenService.grantFestivalLeave(
        years: _selectedYears.toList()..sort(),
        excludeSecIds: _excludedSecIds.toList()..sort(),
        fromDate: _fromDate,
        toDate: _toDate,
        reason: _reasonController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on WardenFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _confirming = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = KolkataDate.parse(KolkataDate.todayString());
    final eligible = _eligibleStudents;

    return AlertDialog(
      title: Text(_confirming ? 'Confirm festival leave' : 'One-tap festival leave'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: _confirming
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Grant leave to ${eligible.length} Entered students?',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text('Years: ${(_selectedYears.toList()..sort()).join(', ')}'),
                    Text('Dates: $_fromDate to $_toDate (Asia/Kolkata)'),
                    Text('Reason: ${_reasonController.text.trim()}'),
                    Text('Excluded SEC IDs: ${_excludedSecIds.isEmpty ? 'None' : (_excludedSecIds.toList()..sort()).join(', ')}'),
                    const SizedBox(height: 10),
                    const Text(
                      'Students who already have leave or are Not entered will be skipped.',
                      style: TextStyle(color: AppColors.muted, fontSize: 13),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Filter by year',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final y in [1, 2, 3, 4])
                          FilterChip(
                            label: Text('Year $y'),
                            selected: _selectedYears.contains(y),
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _selectedYears.add(y);
                                } else {
                                  _selectedYears.remove(y);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              final picked = await _pickKolkataDate(
                                context,
                                initialDate: _fromDate,
                                firstDate: today.subtract(const Duration(days: 7)),
                              );
                              if (picked != null) {
                                setState(() {
                                  _fromDate = picked;
                                  if (_toDate.compareTo(picked) < 0) {
                                    _toDate = picked;
                                  }
                                });
                              }
                            },
                            icon: const Icon(Icons.calendar_today, size: 18),
                            label: Text('From: $_fromDate'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              final picked = await _pickKolkataDate(
                                context,
                                initialDate: _toDate,
                                firstDate: KolkataDate.parse(_fromDate),
                              );
                              if (picked != null) {
                                setState(() => _toDate = picked);
                              }
                            },
                            icon: const Icon(Icons.event, size: 18),
                            label: Text('To: $_toDate'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _reasonController,
                      decoration: const InputDecoration(labelText: 'Festival / reason'),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _excludeSearchController,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Exclude students (search SEC ID or name)',
                        prefixIcon: Icon(Icons.person_off_outlined),
                      ),
                    ),
                    if (_matchingForExclusion.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final s in _matchingForExclusion)
                            FilterChip(
                              label: Text('${s.secId} (${s.name})'),
                              selected: _excludedSecIds.contains(s.secId),
                              onSelected: (exclude) {
                                setState(() {
                                  if (exclude) {
                                    _excludedSecIds.add(s.secId);
                                  } else {
                                    _excludedSecIds.remove(s.secId);
                                  }
                                });
                              },
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      'Ready to grant to ${eligible.length} Entered students (${_excludedSecIds.length} excluded).',
                      style: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        style: const TextStyle(
                          color: AppColors.blocked,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
      actions: [
        if (_confirming)
          TextButton(
            onPressed: _busy ? null : () => setState(() => _confirming = false),
            child: const Text('Back'),
          )
        else
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel'),
          ),
        if (_confirming)
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Confirm & grant'),
          )
        else
          FilledButton(
            onPressed: () {
              if (_selectedYears.isEmpty) {
                setState(() => _error = 'Select at least one year.');
                return;
              }
              if (_reasonController.text.trim().isEmpty) {
                setState(() => _error = 'Enter a reason.');
                return;
              }
              if (eligible.isEmpty) {
                setState(() => _error = 'No Entered students match these filters.');
                return;
              }
              setState(() {
                _error = null;
                _confirming = true;
              });
            },
            child: const Text('Review & confirm'),
          ),
      ],
    );
  }
}

class PromoteStudentsDialog extends StatefulWidget {
  const PromoteStudentsDialog({
    required this.allStudents,
    required this.wardenService,
    super.key,
  });

  final List<StudentRecord> allStudents;
  final WardenService wardenService;

  @override
  State<PromoteStudentsDialog> createState() => _PromoteStudentsDialogState();
}

class _PromoteStudentsDialogState extends State<PromoteStudentsDialog> {
  final Set<int> _years = {1, 2, 3};
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final affected = widget.allStudents.where((s) => _years.contains(s.year)).length;
    return AlertDialog(
      title: const Text('Promote students to next year'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Select which years to promote (1 -> 2, 2 -> 3, 3 -> 4). Year 4 stays at Year 4.',
              style: TextStyle(color: AppColors.muted, fontSize: 14),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final y in [1, 2, 3])
                  FilterChip(
                    label: Text('Year $y -> ${y + 1}'),
                    selected: _years.contains(y),
                    onSelected: _busy
                        ? null
                        : (selected) {
                            setState(() {
                              if (selected) {
                                _years.add(y);
                              } else {
                                _years.remove(y);
                              }
                            });
                          },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              '$affected students will be promoted.',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: AppColors.blocked)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || _years.isEmpty
              ? null
              : () async {
                  setState(() {
                    _busy = true;
                    _error = null;
                  });
                  try {
                    final count = await widget.wardenService.promoteStudents(
                      _years.toList()..sort(),
                    );
                    if (!context.mounted) return;
                    Navigator.of(context).pop(count);
                  } on WardenFailure catch (e) {
                    if (!mounted) return;
                    setState(() => _error = e.message);
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Text('Confirm promotion'),
        ),
      ],
    );
  }
}

class StudentDetailDialog extends StatefulWidget {
  const StudentDetailDialog({
    required this.secId,
    required this.directory,
    required this.wardenService,
    super.key,
  });

  final String secId;
  final StudentDirectory directory;
  final WardenService wardenService;

  @override
  State<StudentDetailDialog> createState() => _StudentDetailDialogState();
}

class _StudentDetailDialogState extends State<StudentDetailDialog> {
  bool _busy = false;
  String? _feedback;
  bool _isError = false;

  void _setFeedback(String msg, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _feedback = msg;
      _isError = error;
    });
  }

  Future<void> _clearLateReturn(StudentRecord student) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Clear late return · ${student.secId}'),
        content: TextField(
          controller: controller,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Late return reason (required)',
            hintText: 'e.g. Train delayed, parent informed',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Record & clear'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || reason.isEmpty) return;

    setState(() => _busy = true);
    try {
      await widget.wardenService.clearLateReturn(
        secId: student.secId,
        reason: reason,
      );
      _setFeedback('Late return recorded and cleared to Entered.');
    } on WardenFailure catch (e) {
      _setFeedback(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelLeave(LeaveRecord leave) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel leave?'),
        content: Text(
          'Cancel ${leave.fromDate} to ${leave.toDate} leave for ${leave.secId}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.blocked),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Cancel leave'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _busy = true);
    try {
      await widget.wardenService.cancelLeave(leaveId: leave.id);
      _setFeedback('Leave cancelled. Student is back to Entered.');
    } on WardenFailure catch (e) {
      _setFeedback(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetDevice(StudentRecord student) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reset device · ${student.secId}?'),
        content: const Text(
          'This removes the student\'s registered device binding so they can register a new phone/browser.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset device'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _busy = true);
    try {
      final removed = await widget.wardenService.resetStudentDevice(student.secId);
      _setFeedback('Device reset ($removed binding removed).');
    } on WardenFailure catch (e) {
      _setFeedback(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 720),
        child: StreamBuilder<StudentRecord?>(
          stream: widget.directory.watchStudent(widget.secId),
          builder: (context, studentSnap) {
            final student = studentSnap.data;
            if (student == null) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return StreamBuilder<List<LeaveRecord>>(
              stream: widget.directory.watchLeavesForStudent(widget.secId),
              builder: (context, leavesSnap) {
                final leaves = leavesSnap.data ?? const <LeaveRecord>[];
                LeaveRecord? activeLeave;
                if (student.activeLeaveId != null) {
                  for (final l in leaves) {
                    if (l.id == student.activeLeaveId) {
                      activeLeave = l;
                      break;
                    }
                  }
                }

                return Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${student.name} (${student.secId})',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Year ${student.year} · Device: ${student.deviceId ?? 'Not bound'}',
                                  style: const TextStyle(color: AppColors.muted),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      StatusBanner(status: student.status),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (student.status == LeaveStatus.entered)
                            FilledButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      final granted = await showDialog<bool>(
                                        context: context,
                                        builder: (_) => GrantOrEditLeaveDialog(
                                          student: student,
                                          wardenService: widget.wardenService,
                                        ),
                                      );
                                      if (granted == true) {
                                        _setFeedback('Leave granted.');
                                      }
                                    },
                              icon: const Icon(Icons.add_circle_outline),
                              label: const Text('Grant leave'),
                            ),
                          if (activeLeave != null && activeLeave.isEditable)
                            OutlinedButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      final edited = await showDialog<bool>(
                                        context: context,
                                        builder: (_) => GrantOrEditLeaveDialog(
                                          student: student,
                                          existingLeave: activeLeave,
                                          wardenService: widget.wardenService,
                                        ),
                                      );
                                      if (edited == true) {
                                        _setFeedback('Leave updated.');
                                      }
                                    },
                              icon: const Icon(Icons.edit_outlined),
                              label: const Text('Edit leave'),
                            ),
                          if (activeLeave != null && activeLeave.isCancellable)
                            OutlinedButton.icon(
                              onPressed: _busy ? null : () => _cancelLeave(activeLeave!),
                              icon: const Icon(Icons.cancel_outlined, color: AppColors.blocked),
                              label: const Text(
                                'Cancel leave',
                                style: TextStyle(color: AppColors.blocked),
                              ),
                            ),
                          if (student.status == LeaveStatus.notEntered)
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.blocked,
                              ),
                              onPressed: _busy ? null : () => _clearLateReturn(student),
                              icon: const Icon(Icons.warning_amber_rounded),
                              label: const Text('Clear late return'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _resetDevice(student),
                            icon: const Icon(Icons.phonelink_erase_outlined),
                            label: const Text('Reset device'),
                          ),
                        ],
                      ),
                      if (_feedback != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _feedback!,
                          style: TextStyle(
                            color: _isError ? AppColors.blocked : AppColors.allowed,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      const Text(
                        'Leave history',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: leaves.isEmpty
                            ? const Center(
                                child: Text(
                                  'No leaves recorded yet.',
                                  style: TextStyle(color: AppColors.muted),
                                ),
                              )
                            : ListView.separated(
                                itemCount: leaves.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 8),
                                itemBuilder: (context, index) {
                                  final leave = leaves[index];
                                  return Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  '${leave.fromDate} to ${leave.toDate} · ${leave.leaveTypeLabel}',
                                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                                ),
                                              ),
                                              Text(
                                                leave.status.toUpperCase(),
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: AppColors.muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(leave.reason),
                                          const SizedBox(height: 4),
                                          Text(
                                            'Granted by: ${leave.grantedByName} (${leave.grantedByStaffId})',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.muted,
                                            ),
                                          ),
                                          if (leave.lateReason != null &&
                                              leave.lateReason!.isNotEmpty)
                                            Text(
                                              'Late return reason: ${leave.lateReason}',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: AppColors.blocked,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          if (leave.history.isNotEmpty) ...[
                                            const SizedBox(height: 6),
                                            for (final h in leave.history)
                                              Text(
                                                '• ${h.action} by ${h.byName} (${h.byStaffId}): ${h.note ?? ''}',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: AppColors.muted,
                                                ),
                                              ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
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

class GateConfigDialog extends StatefulWidget {
  const GateConfigDialog({
    required this.wardenService,
    super.key,
  });

  final WardenService wardenService;

  @override
  State<GateConfigDialog> createState() => _GateConfigDialogState();
}

class _GateConfigDialogState extends State<GateConfigDialog> {
  final _ipsController = TextEditingController();
  final _latController = TextEditingController();
  final _lonController = TextEditingController();
  final _radiusController = TextEditingController(text: '150');
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ipsController.dispose();
    _latController.dispose();
    _lonController.dispose();
    _radiusController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('config')
          .doc('gate')
          .get();
      final data = doc.data() ?? const <String, dynamic>{};
      final ips = (data['campusWifiPublicIps'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .join(', ');
      _ipsController.text = ips;
      if (data['gateLatitude'] != null) {
        _latController.text = data['gateLatitude'].toString();
      }
      if (data['gateLongitude'] != null) {
        _lonController.text = data['gateLongitude'].toString();
      }
      if (data['radiusMeters'] != null) {
        _radiusController.text = data['radiusMeters'].toString();
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _useCurrentGps() async {
    final pos = await DeviceSecurityService().getCurrentPosition();
    if (!mounted) return;
    if (pos == null) {
      setState(() => _error = 'Could not read browser GPS.');
      return;
    }
    setState(() {
      _error = null;
      _latController.text = pos.latitude.toStringAsFixed(6);
      _lonController.text = pos.longitude.toStringAsFixed(6);
    });
  }

  Future<void> _save() async {
    final ips = _ipsController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final latText = _latController.text.trim();
    final lonText = _lonController.text.trim();
    final lat = latText.isEmpty ? null : double.tryParse(latText);
    final lon = lonText.isEmpty ? null : double.tryParse(lonText);
    if ((latText.isNotEmpty && lat == null) ||
        (lonText.isNotEmpty && lon == null) ||
        ((lat == null) != (lon == null))) {
      setState(() => _error = 'Enter valid latitude and longitude, or leave both blank.');
      return;
    }
    final radius = double.tryParse(_radiusController.text.trim()) ?? 150;

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final detectedIp = await widget.wardenService.updateGateConfig(
        campusWifiPublicIps: ips,
        gateLatitude: lat,
        gateLongitude: lon,
        radiusMeters: radius,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gate location saved (your IP: $detectedIp).'),
        ),
      );
    } on WardenFailure catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Gate location & Wi-Fi settings'),
      content: SizedBox(
        width: 480,
        child: _loading
            ? const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Scans are allowed when the student is on Campus Wi-Fi public IP OR within the GPS radius of the gate.',
                      style: TextStyle(color: AppColors.muted, fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _ipsController,
                      decoration: const InputDecoration(
                        labelText: 'Campus Wi-Fi public IPs (comma-separated)',
                        hintText: 'e.g. 127.0.0.1, ::1, 203.0.113.10',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () {
                          final current = _ipsController.text.trim();
                          if (!current.contains('127.0.0.1')) {
                            _ipsController.text =
                                current.isEmpty ? '127.0.0.1, ::1' : '$current, 127.0.0.1, ::1';
                          }
                        },
                        child: const Text('Add localhost (127.0.0.1, ::1) for emulator'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _latController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Gate latitude'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _lonController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Gate longitude'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _radiusController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'GPS radius (meters)'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: _useCurrentGps,
                          icon: const Icon(Icons.my_location, size: 18),
                          label: const Text('Use my GPS'),
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        style: const TextStyle(
                          color: AppColors.blocked,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving || _loading ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save settings'),
        ),
      ],
    );
  }
}
